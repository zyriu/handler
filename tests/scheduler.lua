-- Run from the repository root with Lua 5.4.
local function session(settings, plugins, now, afterRun)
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
    env.Svc = { PluginInterface = { InstalledPlugins = {} }, ClientState = { TerritoryType = 144 } }
    for _, name in ipairs(plugins) do
        table.insert(env.Svc.PluginInterface.InstalledPlugins, { IsLoaded = true, InternalName = name })
    end
    env.luanet = { each = function(items)
        local i = 0
        return function() i = i + 1; return items[i] end
    end }
    env.IPC = { AutoHook = { SetPluginState = function() end }, Lifestream = { IsBusy = function() return false end } }
    local function loadModule(file) assert(loadfile(file, "t", env))() end
    for _, file in ipairs({"config", "core", "stats", "achievements", "breaks", "cleanup", "retainers", "fishing", "gates", "hoh"}) do
        loadModule(file .. ".lua")
    end
    local h = env.Handler
    local ran, logs = {}, {}
    h.Log = function(msg) logs[#logs + 1] = msg end
    h.LogOnly = h.Log
    h.InitializeInterfaces = function() end
    h.VerifyInn = function() h.state.innTerritory = 144 end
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
    return h, ran, logs, env.IPC, env.Config
end

local function choices(gateRank, fishingRank)
    return { EnableGates = true, GatesPriority = gateRank, EnableFishing = true, FishingPriority = fishingRank,
        EnableHoH = false, EnableRetainers = false, EnableBreaks = false }
end
local both = {"Saucy", "MappingTheRealm", "vnavmesh", "Lifestream", "AutoHook"}

for _, case in ipairs({{1, 2, "Gates"}, {2, 1, "Fishing"}, {1, 1, "Gates"}}) do
    local h, ran = session(choices(case[1], case[2]), both, 7390)
    h.Start()
    assert(ran[1] == case[3] and #ran == 1 and ran.reports == 1)
end

-- Settings APIs without the new field lookup still honor the saved numeric priorities.
do
    local h, ran, _, _, config = session(choices(2, 1), both, 7390)
    config.Exists = nil
    h.Start()
    assert(ran[1] == "Fishing")
end

-- The compact order wins over older ranks. Checked activities omitted from it go last.
for _, case in ipairs({{"Ocean Fishing > GATEs", "Fishing"}, {"  hOh , FISHING  ", "Fishing"},
                        {"gates, fishing", "Gates"}, {"", "Gates"}}) do
    local settings = choices(1, 2)
    settings.PriorityOrder = case[1]
    local h, ran = session(settings, both, 7390)
    h.Start()
    assert(ran[1] == case[2])
end
for _, invalid in ipairs({"GATEs, GATES", "Fshing"}) do
    local settings = choices(1, 2)
    settings.PriorityOrder = invalid
    local h, ran, logs = session(settings, both, 7390)
    h.Start()
    assert(#ran == 0 and not h.state.muted and logs[1]:find("PriorityOrder", 1, true))
end

-- The current GATE has expired. Fish even though the next GATE is within the voyage.
local h, ran = session(choices(1, 2), both, 7700)
h.Start()
assert(ran[1] == "Fishing")

-- One continuous session across a filler attempt, an overlapping GATE, and a still-open voyage.
local three = choices(1, 2)
three.EnableHoH = true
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

local fishingOnly = choices(1, 2)
fishingOnly.EnableGates = false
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

local off = { EnableFishing = false, EnableGates = false, EnableRetainers = false, EnableHoH = false }
h, ran = session(off, {}, 7390)
h.Start()
assert(#ran == 0 and not h.state.muted and not ran.reports)
off.EnableHoH = true
h, ran = session(off, {"vnavmesh"}, 7390)
h.Start()
assert(ran[1] == "HoH")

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
print("Priority, ties, voyage overlaps, disabled modules, gaps, breaks and AutoHook ocean toggle passed.")
