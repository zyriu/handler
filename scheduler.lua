-- Handler orchestration. Activity logic lives in the corresponding modules.
local N=Handler
local C=N.CFG
local S=N.state

function N.OnChatMessage()
    if N.OnGMChat then N.OnGMChat() end
    local msg = TriggerData and TriggerData.message
    if S.activity == "HoH" and N.OnHoHChat then N.OnHoHChat(msg) end
    if S.activity == "Cleanup" and N.OnCleanupChat then N.OnCleanupChat(msg) end
    if N.OnAchievementChat then N.OnAchievementChat(msg) end
end

function N.Stop()
    if not S.started then pcall(N.RestoreSound); return end
    S.stopping = true
    if S.ownsGate then
        pcall(function() if N.GateRunning() then N.InvokeGateMethod(N.GateStop) end end)
        S.ownsGate = false
    end
    if N.RestoreSaucySettings then pcall(N.RestoreSaucySettings) end
    if N.StopBigFish then pcall(N.StopBigFish) end
    if C.EnableFishing then
        pcall(function()
            if not N.FishingRunning() then
                N.SetAutoHookOcean(false)
                IPC.AutoHook.SetPluginState(false)
            end
        end)
    end
    if S.activity=="HoH" and N.StopHoH then pcall(N.StopHoH) end
    if S.ownsCleanup and N.StopInventoryCleanup then pcall(N.StopInventoryCleanup) end
    if S.ownsAR then
        -- Never abort an active venture processing action during shutdown.
        pcall(function() if not N.ARBusy() then Svc.Commands:ProcessCommand("/autoretainer d") end end)
    end
    if S.ownsBellPath then
        pcall(function() if not N.FishingRunning() and not N.ARBusy() then IPC.vnavmesh.Stop() end end)
        S.ownsBellPath=false
    end
    if S.breakStarted then
        N.stats.breakSeconds=N.stats.breakSeconds+math.max(0,os.time()-S.breakStarted)
        S.breakStarted=nil
    end
    pcall(N.RestoreSound)
    local ok,err=pcall(N.Report)
    if not ok then pcall(N.LogOnly,"Session report failed: "..tostring(err)) end
    S.started=false
    N.LogOnly("Scheduler stopped")
end


-- This order breaks ties and supplies the default priorities (1 is highest, 0 disables).
local activities = {
    { key = "BigFish", label = "Big Fish", plugins = {"GatherBuddyReborn", "AutoHook", "Lifestream"},
      plan = N.PlanBigFish, run = N.RunBigFish },
    { key = "Gates", label = "GATEs", plugins = {"Saucy", "MappingTheRealm", "vnavmesh"},
      plan = N.PlanGate, run = N.RunGate },
    { key = "Fishing", label = "Ocean Fishing", plugins = {"AutoHook", "Lifestream", "vnavmesh"}, plan = N.PlanFishing,
      run = function(plan) N.RunFishing(plan.Slot) end },
    { key = "Retainers", label = "Retainers", plugins = {"AutoRetainer", "Lifestream", "vnavmesh"},
      plan = N.PlanRetainers, run = N.RunRetainers },
    { key = "HoH", label = "HoH", plugins = {"vnavmesh"}, plan = N.PlanHoH, run = N.RunHoH },
}

local function SessionActivities()
    local ordered = {}
    for position, activity in ipairs(activities) do
        local priorityKey = activity.key .. "Priority"
        local enableKey = "Enable" .. activity.key
        local fallback = C[priorityKey]
        if fallback == nil then fallback = C[enableKey] == false and 0 or position end
        local rank = N.ReadPriority(priorityKey, fallback)
        C[priorityKey] = rank
        C[enableKey] = rank > 0
        if rank > 0 then
            activity.rank = rank
            activity.defaultRank = position
            ordered[#ordered + 1] = activity
        end
    end
    table.sort(ordered, function(a, b)
        if a.rank == b.rank then return a.defaultRank < b.defaultRank end
        return a.rank < b.rank
    end)
    for _, key in ipairs({"EnableBreaks", "EnableInventoryCleanup", "EnableGMAlert", "GMAlertStopRun", "GMAlertKillGame", "EnableHoardAchievements", "EnableTankAchievements", "StopOnAchievement"}) do
        C[key] = N.ReadSessionToggle(key, C[key] or false)
    end
    return ordered
end

local function CheckPlugins(ordered)
    N.plugins, N.pluginVersions = {}, {}
    for plugin in luanet.each(Svc.PluginInterface.InstalledPlugins) do
        if plugin.IsLoaded then
            local name = tostring(plugin.InternalName):lower()
            N.plugins[name] = true
            N.pluginVersions[name] = tostring(plugin.Version)
        end
    end
    for _, activity in ipairs(ordered) do
        for _, name in ipairs(activity.plugins) do
            if not N.plugins[name:lower()] then
                C["Enable" .. activity.key] = false
                N.Log(activity.label .. " disabled for this session. Missing plugin: " .. name)
                break
            end
        end
    end
end

local rest = { run = N.TakeBreak }
local function BreakReady(now, deadline)
    if N.PrepareBreak then return N.PrepareBreak(now, deadline) end
    return C.EnableBreaks and N.breakState.pending and now + N.breakState.pending + C.SafetyBuffer <= deadline
end

-- Timed events compete when ready. Filler must finish before the next higher-ranked departure.
-- Breaks never overlap any enabled timed event (big fish, GATE or ocean fishing), regardless of priority order.
-- Big fish windows are rare, so a lower-ranked timed event that would run into one is passed over.
function N.ChooseActivity(ordered, now)
    local plans = {}
    local breakDeadline = math.huge
    local enabled = false
    for i, activity in ipairs(ordered) do
        if C["Enable" .. activity.key] then
            enabled = true
            local plan = activity.plan(now)
            plans[i] = plan
            if plan and plan.ReadyAt then
                breakDeadline = math.min(breakDeadline, plan.ReadyAt)
            end
        end
    end
    local reserveAt, protectAt = math.huge, math.huge
    for i, activity in ipairs(ordered) do
        local plan = plans[i]
        if plan then
            if plan.ReadyAt then
                if (plan.EndsBy or now) <= protectAt then
                    if now >= plan.ReadyAt then return activity, plan end
                    reserveAt = math.min(reserveAt, plan.ReserveAt)
                    if plan.Protect then protectAt = math.min(protectAt, plan.ReserveAt) end
                end
            elseif now + plan.Duration + C.SafetyBuffer <= reserveAt then
                if BreakReady(now, breakDeadline) then return rest, { Deadline = breakDeadline } end
                if reserveAt < math.huge then plan.Deadline = reserveAt end
                return activity, plan
            end
        end
    end
    if enabled and BreakReady(now, breakDeadline) then return rest, { Deadline = breakDeadline } end
    return nil, nil, enabled
end

function N.Start()
    local ordered = SessionActivities()
    if #ordered == 0 then
        N.Log("No activities enabled. Set at least one activity priority above 0 in Handler settings.")
        return
    end
    CheckPlugins(ordered)
    N.InitializeHoH()
    local names = {}
    for _, activity in ipairs(ordered) do
        if C["Enable" .. activity.key] then names[#names + 1] = activity.label end
    end
    if #names == 0 then N.Log("No selected activities are available."); return end

    N.InitializeInterfaces()
    assert(N.Free(), "Start Handler while idle")
    assert(not N.FishingRunning(), "AutoHook already running a trip")
    assert(not N.GateRunning(), "Saucy GATE runner already active")
    assert(not N.ARBusy(), "AutoRetainer already busy")
    N.InitializeBigFish()
    if N.plugins.autoretainer then
        assert(not IPC.AutoRetainer.GetMultiModeEnabled(), "Disable AutoRetainer multi-mode")
    end
    N.ResetStats()
    S.stopping = false
    if N.ResetGM then N.ResetGM() end

    local ok, err = pcall(function()
        if N.CheckGM then N.CheckGM(true) end
        N.SampleQuickExplorations()
        local nextRetainerSample = os.time() + 30
        N.InitializeAchievements()
        if N.CheckGM then N.CheckGM() end
        if S.stopping or (S.gmTriggered and C.GMAlertStopRun) then return end
        if C.EnableFishing then
            N.SetAutoHookOcean(false)
            IPC.AutoHook.SetPluginState(false)
        end
        S.started = true
        N.MuteGame()
        N.Log("Handler v" .. N.VERSION .. " priority: " .. table.concat(names, " > "))
        if C.EnableGMAlert then
            N.LogOnly(string.format("Anti-GM watcher active (stop=%s, toast=%s, chat=%s, sound=%s, kill=%s)",
                tostring(C.GMAlertStopRun), tostring(C.GMAlertToast), tostring(C.GMAlertChat),
                tostring(C.GMAlertSound), tostring(C.GMAlertKillGame)))
        end
        N.InitBreaks()

        while not S.stopping do
            if N.CheckGM then N.CheckGM() end
            if S.stopping then return end
            local now = os.time()
            if C.EnableRetainers and now >= nextRetainerSample then
                N.SampleQuickExplorations()
                nextRetainerSample = now + 30
            end
            if not N.Free() or N.TravelBusy() or N.ARBusy() or N.FishingRunning() or N.GateRunning() then
                N.Sleep(C.PollInterval)
            elseif next(N.achievements.pendingRefresh) then
                N.ProcessPendingAchievementRefreshes()
            else
                local activity, plan, enabled = N.ChooseActivity(ordered, now)
                if activity == rest then
                    N.TakeBreak(plan and plan.Deadline)
                elseif activity then
                    N.RunTimed(activity.run, plan)
                elseif enabled then
                    N.Sleep(C.PollInterval)
                else
                    N.Log("All selected activities have finished.")
                    N.Stop()
                    return
                end
            end
        end
    end)
    if not ok then
        if (N.IsGMAbort and N.IsGMAbort(err)) or err == N.GM_ABORT then
            if S.started then pcall(N.Stop) end
            return
        end
        error(err, 0)
    end
end
