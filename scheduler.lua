-- Handler orchestration. Activity logic lives in the corresponding modules.
local N=Handler
local C=N.CFG
local S=N.state

function N.OnChatMessage()
    local msg = TriggerData and TriggerData.message
    if S.activity == "HoH" and N.OnHoHChat then N.OnHoHChat(msg) end
    if S.activity == "Cleanup" and N.OnCleanupChat then N.OnCleanupChat(msg) end
    if N.OnAchievementChat then N.OnAchievementChat(msg) end
end

function N.Stop()
    if not S.started then pcall(N.RestoreSound); return end
    S.stopping = true
    if S.ownsGate then pcall(function() if N.GateRunning() then N.GateStop:Invoke(nil,nil) end end) end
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


-- Default order for checked activities omitted from PriorityOrder.
local activities = {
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
    local byName = {}
    for _, activity in ipairs(activities) do
        local key = "Enable" .. activity.key
        C[key] = N.ReadSessionToggle(key, C[key])
        byName[activity.key:lower()] = activity
        byName[activity.label:lower()] = activity
    end

    local seen = {}
    local function append(activity)
        seen[activity] = true
        if C["Enable" .. activity.key] then ordered[#ordered + 1] = activity end
    end

    -- An older imported launcher can still be using separate numeric priorities.
    local ok, value = pcall(function()
        if Config.Exists("PriorityOrder") then return Config.GetString("PriorityOrder") end
    end)
    if ok and type(value) == "string" then
        for token in value:gmatch("[^,>]+") do
            local name = token:match("^%s*(.-)%s*$")
            if name ~= "" then
                local activity = byName[name:lower()]
                if not activity then return nil, "Unknown activity in PriorityOrder: " .. name end
                if seen[activity] then return nil, "Activity repeated in PriorityOrder: " .. name end
                append(activity)
            end
        end
        for _, activity in ipairs(activities) do
            if not seen[activity] then append(activity) end
        end
    else
        for position, activity in ipairs(activities) do
            activity.rank = N.ReadPriority(activity.key .. "Priority", position)
            activity.defaultRank = position
            append(activity)
        end
        table.sort(ordered, function(a, b)
            if a.rank == b.rank then return a.defaultRank < b.defaultRank end
            return a.rank < b.rank
        end)
    end
    for _, key in ipairs({"EnableBreaks", "EnableInventoryCleanup", "EnableHoardAchievements", "EnableTankAchievements", "StopOnAchievement"}) do
        C[key] = N.ReadSessionToggle(key, C[key] or false)
    end
    return ordered
end

local function CheckPlugins(ordered)
    N.plugins = {}
    for plugin in luanet.each(Svc.PluginInterface.InstalledPlugins) do
        if plugin.IsLoaded then N.plugins[tostring(plugin.InternalName):lower()] = true end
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
local function BreakFits(now, deadline)
    return C.EnableBreaks and N.breakState.pending and now + N.breakState.pending + C.SafetyBuffer <= deadline
end

-- Timed events compete when ready. Filler must finish before the next higher-ranked departure.
function N.ChooseActivity(ordered, now)
    local reserveAt, readyAt = math.huge, math.huge
    local enabled = false
    for _, activity in ipairs(ordered) do
        if C["Enable" .. activity.key] then
            enabled = true
            local plan = activity.plan(now)
            if plan then
                if plan.ReadyAt then
                    if now >= plan.ReadyAt then return activity, plan end
                    reserveAt = math.min(reserveAt, plan.ReserveAt)
                    readyAt = math.min(readyAt, plan.ReadyAt)
                elseif now + plan.Duration + C.SafetyBuffer <= reserveAt then
                    if BreakFits(now, readyAt) then return rest end
                    if reserveAt < math.huge then plan.Deadline = reserveAt end
                    return activity, plan
                end
            end
        end
    end
    if enabled and BreakFits(now, readyAt) then return rest end
    return nil, nil, enabled
end

function N.Start()
    local ordered, err = SessionActivities()
    if not ordered then N.Log(err); return end
    if #ordered == 0 then
        N.Log("No activities selected. Select activities in Handler settings.")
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
    if N.plugins.autoretainer then
        assert(not IPC.AutoRetainer.GetMultiModeEnabled(), "Disable AutoRetainer multi-mode")
    end
    if C.EnableFishing or C.EnableRetainers then N.VerifyInn() end
    N.ResetStats()
    N.SampleQuickExplorations()
    local nextRetainerSample = os.time() + 30
    N.InitializeAchievements()
    if C.EnableFishing then
        N.SetAutoHookOcean(false)
        IPC.AutoHook.SetPluginState(false)
    end
    S.stopping = false
    S.started = true
    N.MuteGame()
    N.Log("Handler v" .. N.VERSION .. " priority: " .. table.concat(names, " > "))
    N.InitBreaks()

    while true do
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
                N.TakeBreak()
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
end
