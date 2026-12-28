-- Run from the repository root with Lua 5.4.
local function session(settings, plugins, now, afterRun, territory, territoryUses)
    local env = setmetatable({}, { __index = _G })
    env.os = setmetatable({ time = function() return now end }, { __index = os })
    local function setting(key, fallback)
        if settings[key] ~= nil then return settings[key] end
        return fallback
    end
    env.Config = {
        GetBool = setting, GetInt = setting, GetString = setting,
        Exists = function(key) return settings[key] ~= nil end,
    }
    env.Player = { Available = true }
    env.Svc = {
        PluginInterface = { InstalledPlugins = {} },
        ClientState = { TerritoryType = territory or 144 },
    }
    if territoryUses then
        env.Excel = {
            GetRow = function(sheet, id)
                assert(sheet == "TerritoryType")
                local use = territoryUses[id]
                if use == nil then return nil end
                return { GetProperty = function(_, prop) assert(prop == "TerritoryIntendedUse"); return use end }
            end,
        }
    end
    for _, name in ipairs(plugins) do
        table.insert(env.Svc.PluginInterface.InstalledPlugins, { IsLoaded = true, InternalName = name })
    end
    env.luanet = { each = function(items)
        local i = 0
        return function() i = i + 1; return items[i] end
    end }
    env.IPC = { AutoHook = { SetPluginState = function() end }, Lifestream = { IsBusy = function() return false end } }
    local function loadModule(file) assert(loadfile(file, "t", env))() end
    for _, file in ipairs({"config", "core", "stats", "gm", "achievements", "breaks", "cleanup", "retainers", "fishing", "bigfish", "gates", "hoh"}) do
        loadModule(file .. ".lua")
    end
    local h = env.Handler
    local ran, logs = {}, {}
    h.Log = function(msg) logs[#logs + 1] = msg end
    h.LogOnly = h.Log
    h.InitializeInterfaces = function() end
    h.MuteGame = function() h.state.muted = true end
    h.RestoreSound = function() h.state.muted = false end
    h.Report = function() ran.reports = (ran.reports or 0) + 1 end
    h.InitializeAchievements = function() end
    h.PredictGate = function() return "AirForceOne" end
    local function finish(key)
        ran[#ran + 1] = key
        if afterRun then
            local resumeAt = afterRun(key, now)
            if resumeAt then now = resumeAt; return end
        end
        for _, id in ipairs({"Fishing", "Gates", "Retainers", "HoH"}) do h.CFG["Enable" .. id] = false end
    end
    h.RunGate = function(plan)
        assert(plan.Name == "AirForceOne")
        h.state.lastGate = plan.Slot
        finish("Gates")
    end
    h.RunFishing = function(slot)
        assert(slot == 7200)
        h.state.lastFishing = slot
        finish("Fishing")
    end
    h.RunHoH = function() finish("HoH") end
    env.InstancedContent = { DeepDungeon = { IsActive = false } }
    loadModule("scheduler.lua")
    return h, ran, logs, env.IPC, env.Config, env
end

local function choices(gateRank, fishingRank, retainersRank, hohRank)
    return {
        GatesPriority = gateRank or 0,
        FishingPriority = fishingRank or 0,
        RetainersPriority = retainersRank or 0,
        HoHPriority = hohRank or 0,
        EnableBreaks = false,
    }
end
local both = {"Saucy", "MappingTheRealm", "vnavmesh", "Lifestream", "AutoHook"}

for _, case in ipairs({{1, 2, "Gates"}, {2, 1, "Fishing"}, {1, 1, "Gates"}, {0, 1, "Fishing"}, {2, 0, "Gates"}}) do
    local h, ran = session(choices(case[1], case[2]), both, 7390)
    h.Start()
    assert(ran[1] == case[3] and #ran == 1 and ran.reports == 1)
end

-- Priority 0 disables an activity; 1 is highest.
do
    local settings = { RetainersPriority = 0, FishingPriority = 1, HoHPriority = 2, GatesPriority = 0, EnableBreaks = false }
    local h, ran, logs
    h, ran, logs = session(settings, both, 7390, function(key)
        if key == "Fishing" then
            assert(not h.CFG.EnableRetainers and not h.CFG.EnableGates and h.CFG.EnableFishing and h.CFG.EnableHoH)
            return 7400
        end
    end)
    h.Start()
    assert(h.CFG.RetainersPriority == 0 and h.CFG.GatesPriority == 0 and h.CFG.FishingPriority == 1 and h.CFG.HoHPriority == 2)
    assert(table.concat(logs, "\n"):find("priority: Ocean Fishing > HoH", 1, true))
    assert(table.concat(ran, ",") == "Fishing,HoH" and ran.reports == 1)
end

-- Stale legacy toggles or PriorityOrder keys are ignored in favor of numeric priorities.
do
    local settings = choices(2, 1)
    settings.EnableGates = false
    settings.EnableFishing = false
    settings.PriorityOrder = "GATEs, Fishing"
    local h, ran, logs = session(settings, both, 7390)
    h.Start()
    assert(h.CFG.GatesPriority == 2 and h.CFG.FishingPriority == 1 and ran[1] == "Fishing")
    assert(table.concat(logs, "\n"):find("priority: Ocean Fishing > GATEs", 1, true))
end

-- Out-of-range priorities clamp to 0..9 (negative disables).
do
    local settings = choices(-2, 15, 0, 5)
    local h, ran = session(settings, both, 7390)
    h.Start()
    assert(h.CFG.GatesPriority == 0 and not h.CFG.EnableGates)
    assert(h.CFG.FishingPriority == 9 and h.CFG.HoHPriority == 5)
    assert(ran[1] == "HoH")
end

-- The current GATE has expired. Fish even though the next GATE is within the voyage.
local h, ran = session(choices(1, 2), both, 7700)
h.Start()
assert(ran[1] == "Fishing")

-- One continuous session across a filler attempt, an overlapping GATE, and a still-open voyage.
local three = choices(1, 2, 0, 3)
h, ran = session(three, both, 6900, function(key, now)
    if key == "HoH" then assert(now == 6900); return 7180 end
    if key == "Gates" then assert(now == 7180); return 7400 end
    assert(key == "Fishing" and now == 7400)
end)
h.Start()
assert(table.concat(ran, ",") == "HoH,Gates,Fishing" and ran.reports == 1)

-- An unavailable selected plugin only retires its own activity.
h, ran = session(choices(1, 2), {"Saucy", "MappingTheRealm", "vnavmesh"}, 7390)
h.Start()
assert(ran[1] == "Gates" and not h.CFG.EnableFishing)

local fishingOnly = choices(0, 2)
local logs, ipc
h, ran, logs = session(fishingOnly, {"AutoHook", "Lifestream"}, 7390)
h.Start()
assert(not h.CFG.EnableFishing and #ran == 0)
assert(table.concat(logs, "\n"):find("Missing plugin: vnavmesh", 1, true))

h, ran, logs, ipc = session(fishingOnly, {"AutoHook", "Lifestream", "vnavmesh", "AutoRetainer"}, 7390)
ipc.AutoRetainer = { IsBusy = function() return false end, GetMultiModeEnabled = function() return true end }
local ok, err = pcall(h.Start)
assert(not ok and err:find("Disable AutoRetainer multi-mode", 1, true) and #ran == 0)
ipc.AutoRetainer.GetMultiModeEnabled = function() return false end
h.Start()
assert(ran[1] == "Fishing")

local off = choices(0, 0, 0, 0)
h, ran, logs = session(off, {}, 7390)
h.Start()
assert(#ran == 0 and not h.state.muted and not ran.reports)
assert(logs[1]:find("above 0", 1, true))
off.HoHPriority = 1
h, ran = session(off, {"vnavmesh"}, 7390)
h.Start()
assert(ran[1] == "HoH")

-- Initializing from outside an inn works and detects any inn territory dynamically.
do
    local territoryUses = { [613] = 1, [129] = 0, [177] = "TerritoryIntendedUse(2)", [629] = 2 }
    local allPlugins = {"AutoHook", "Lifestream", "vnavmesh", "AutoRetainer"}
    local now = 7390
    local hInn, ranInn, _, ipcInn, _, envInn = session(choices(0, 1, 2, 0), allPlugins, now, nil, 613, territoryUses)
    ipcInn.AutoRetainer = {
        IsBusy = function() return false end,
        GetMultiModeEnabled = function() return false end,
        AreAnyRetainersAvailableForCurrentChara = function() return false end,
    }
    hInn.Start()
    assert(ranInn[1] == "Fishing" and not hInn.AtInn())

    hInn.state.stopping = false -- the finished session above stopped the scheduler
    hInn.CFG.EnableFishing, hInn.CFG.EnableRetainers = true, true
    hInn.state.lastFishing = -1
    ipcInn.AutoRetainer.AreAnyRetainersAvailableForCurrentChara = function() return true end
    assert(hInn.PlanFishing(7000).ReadyAt == 7200 - hInn.CFG.InnTravelBudget)
    assert(hInn.PlanRetainers(7000).Duration == hInn.CFG.InnTravelBudget + hInn.CFG.RetainerBudget)

    local enqueued, busy, step = 0, false, 0
    ipcInn.Lifestream = {
        IsBusy = function() return busy end,
        EnqueueInnShortcut = function() enqueued = enqueued + 1; busy = true end,
    }
    hInn.Sleep = function(seconds)
        now = now + seconds
        envInn.os.time = function() return now end
        step = step + 1
        if step == 1 then
            -- Intermediate city zone is not an inn, even if Lifestream briefly reports idle.
            envInn.Svc.ClientState.TerritoryType = 129
            busy = false
        elseif step == 2 then
            -- Arriving in an inn while Lifestream is still busy keeps waiting.
            envInn.Svc.ClientState.TerritoryType = 177
            busy = true
        elseif step == 3 then
            busy = false
        end
    end
    hInn.ReturnToInn()
    assert(enqueued == 1 and step == 4 and hInn.AtInn() and hInn.state.innTerritory == 177)
    assert(hInn.PlanFishing(7000).ReadyAt == 7200)
    assert(hInn.PlanRetainers(7000).Duration == hInn.CFG.RetainerBudget)

    -- Already in an inn skips Lifestream travel; other inn rooms also count as an inn.
    hInn.ReturnToInn()
    assert(enqueued == 1)
    envInn.Svc.ClientState.TerritoryType = 629
    assert(hInn.AtInn() and hInn.state.innTerritory == 629)
    envInn.Svc.ClientState.TerritoryType = 0
    assert(not hInn.AtInn())
end

-- Fallback when Excel is unavailable recognizes known inns immediately and avoids locking on intermediate zones.
do
    -- Starting already inside a known inn does not invoke Lifestream or time out.
    local hKnown, _, _, ipcKnown = session(choices(0, 1), both, 7000, nil, 177)
    local knownEnqueued = 0
    ipcKnown.Lifestream = {
        IsBusy = function() return false end,
        EnqueueInnShortcut = function() knownEnqueued = knownEnqueued + 1 end,
    }
    assert(hKnown.AtInn() and hKnown.state.innTerritory == 177)
    hKnown.ReturnToInn()
    assert(knownEnqueued == 0)

    -- Unlisted future inn requires stable idle ticks so brief intermediate-city idle gaps do not poison innTerritory.
    local now = 7000
    local hFallback, _, _, ipcFallback, _, envFallback = session(choices(0, 1), both, now, nil, 144)
    assert(not hFallback.AtInn())
    local busy, step = false, 0
    ipcFallback.Lifestream = {
        IsBusy = function() return busy end,
        EnqueueInnShortcut = function() busy = true end,
    }
    hFallback.Sleep = function(seconds)
        now = now + seconds
        envFallback.os.time = function() return now end
        step = step + 1
        if step == 1 then
            -- Brief idle blip in intermediate city zone must not lock innTerritory.
            envFallback.Svc.ClientState.TerritoryType = 129
            busy = false
        elseif step == 2 then
            busy = true
        elseif step == 3 then
            envFallback.Svc.ClientState.TerritoryType = 9999
            busy = false
        end
    end
    hFallback.ReturnToInn()
    assert(step == 8 and hFallback.state.innTerritory == 9999 and hFallback.AtInn())
end

-- ReturnToInn retries dropped/stuck Lifestream tasks and returns false cleanly in optional mode.
do
    local territoryUses = { [613] = 1, [129] = 0, [177] = 2 }
    local now = 1000
    local hRetry, _, _, ipcRetry, _, envRetry = session(choices(0, 1), both, now, nil, 613, territoryUses)
    hRetry.CFG.InnTravelRetries = 3
    hRetry.CFG.InnTravelAttemptTimeout = 30
    local enqueued, aborts, busy = 0, 0, false
    ipcRetry.Lifestream = {
        IsBusy = function() return busy end,
        Abort = function() aborts = aborts + 1; busy = false end,
        EnqueueInnShortcut = function()
            enqueued = enqueued + 1
            if enqueued == 1 then
                -- Attempt 1 drops immediately in city (not inn), becoming idle.
                envRetry.Svc.ClientState.TerritoryType = 129
                busy = false
            elseif enqueued == 2 then
                -- Attempt 2 hangs busy until attemptTimeout, forcing Abort + retry.
                busy = true
            else
                -- Attempt 3 succeeds and enters Mizzenmast Inn.
                envRetry.Svc.ClientState.TerritoryType = 177
                busy = false
            end
        end,
    }
    hRetry.Sleep = function(seconds)
        now = now + seconds
        envRetry.os.time = function() return now end
    end
    assert(hRetry.ReturnToInn(true) == true)
    assert(enqueued == 3 and aborts >= 1 and hRetry.AtInn() and hRetry.state.innTerritory == 177)

    -- Exhausted retries return false in optional mode instead of crashing Handler.
    envRetry.Svc.ClientState.TerritoryType = 613
    enqueued, aborts, busy = 0, 0, false
    ipcRetry.Lifestream.EnqueueInnShortcut = function()
        enqueued = enqueued + 1
        busy = false
    end
    assert(hRetry.ReturnToInn(true) == false and enqueued == 3)
    local ok, err = pcall(hRetry.ReturnToInn)
    assert(not ok and tostring(err):find("Timeout: Return to inn", 1, true))
end

-- A protected big fish window passes over lower-ranked timed events that would run into it.
do
    local hFish = session(choices(1, 2), both, 1000)
    hFish.CFG.EnableBigFish, hFish.CFG.EnableGates, hFish.CFG.EnableBreaks = true, true, false
    local fish = { key = "BigFish", plan = function() return { ReadyAt = 1400, ReserveAt = 1400, Protect = true } end }
    local gateEnds = 1500
    local gate = { key = "Gates", plan = function() return { ReadyAt = 1000, ReserveAt = 970, EndsBy = gateEnds } end }
    assert(hFish.ChooseActivity({ fish, gate }, 1000) == nil)
    assert(hFish.ChooseActivity({ gate, fish }, 1000) == gate)
    gateEnds = 1390
    assert(hFish.ChooseActivity({ fish, gate }, 1000) == gate)
    assert(hFish.ChooseActivity({ fish, gate }, 1400) == fish)
end

-- Exercise filling a timed gap, using a conservative departure when HoH changes territory.
h.CFG.EnableHoH, h.CFG.EnableGates, h.CFG.EnableBreaks = true, true, true
h.NextGate = function() return { ReadyAt = 1000, ReserveAt = 970 } end
h.LogGatePlan = function() end
local ordered = { {key = "Gates", plan = h.NextGate}, {key = "HoH", plan = h.PlanHoH} }
local chosen, chosenPlan = h.ChooseActivity(ordered, 800)
assert(chosen == ordered[2] and chosenPlan.Deadline == 970)
assert(h.ChooseActivity(ordered, 840) == nil)
-- A filler ranked above all timed events has no higher-priority deadline.
local fillerFirst = { {key = "HoH", plan = h.PlanHoH}, {key = "Gates", plan = h.NextGate} }
local firstChoice, firstPlan = h.ChooseActivity(fillerFirst, 800)
assert(firstChoice == fillerFirst[1] and firstPlan.Deadline == nil)
assert(h.ChooseActivity(ordered, 1000) == ordered[1])
h.breakState.pending = 25
assert(h.ChooseActivity(ordered, 920).run == h.TakeBreak)
assert(h.ChooseActivity(ordered, 980) == nil)
assert(h.ChooseActivity(ordered, 1000) == ordered[1])

-- AutoHook ocean toggle enables FullAuto + AutoOceanFish and disables FullAuto afterward.
local ahCfg = { OceanTrip = { FullAuto = false }, AutoOceanFish = false }
local ahSaves = 0
h.AutoHookConfigType = {
    GetProperty = function(_, name)
        assert(name == "C")
        return { GetValue = function() return ahCfg end }
    end,
    GetMethods = function()
        return {
            { Name = "Save", GetParameters = function() return { Length = 1 } end, Invoke = function() error("wrong overload") end },
            { Name = "Save", IsStatic = true, GetParameters = function() return { Length = 0 } end, Invoke = function(_, target) assert(target == nil); ahSaves = ahSaves + 1 end },
        }
    end,
}
assert(h.SetAutoHookOcean(true) and ahCfg.OceanTrip.FullAuto and ahCfg.AutoOceanFish and ahSaves == 1)
assert(h.SetAutoHookOcean(false) and not ahCfg.OceanTrip.FullAuto and ahCfg.AutoOceanFish and ahSaves == 2)
print("Priority, ties, voyage overlaps, disabled modules, any-zone init, gaps, breaks and AutoHook ocean toggle passed.")
