-- Run from the repository root with Lua 5.4.
local function makeEnv(startNow, territory)
    local env = setmetatable({}, { __index = _G })
    local now = startNow or 7200
    env.os = setmetatable({ time = function() return now end }, { __index = os })
    env.Player = { Available = true, IsBusy = false, IsInDuty = false }
    env.Svc = {
        PluginInterface = { InstalledPlugins = {} },
        ClientState = { TerritoryType = territory or 613 },
        Condition = {},
    }
    env.Config = {
        GetBool = function(_, fallback) return fallback end,
        GetInt = function(_, fallback) return fallback end,
    }
    env.luanet = {
        each = function(items)
            local i = 0
            return function() i = i + 1; return items[i] end
        end,
    }
    env.IPC = {
        AutoHook = { SetPluginState = function() end },
        Lifestream = { IsBusy = function() return false end },
        AutoRetainer = {
            IsBusy = function() return false end,
            AreAnyRetainersAvailableForCurrentChara = function() return false end,
        },
    }
    env.InstancedContent = { DeepDungeon = { IsActive = false } }
    local function loadModule(file) assert(loadfile(file, "t", env))() end
    for _, file in ipairs({"config", "core", "stats", "gm", "achievements", "breaks", "cleanup", "retainers", "fishing", "bigfish", "gates", "hoh", "scheduler"}) do
        loadModule(file .. ".lua")
    end
    local h = env.Handler
    local logs = {}
    h.ConditionFlag = { OccupiedSummoningBell = 50 }
    h.plugins = { autoretainer = false, lifestream = false, saucy = false, autohook = false, vnavmesh = true }
    h.Log = function(msg) logs[#logs + 1] = msg end
    h.LogOnly = h.Log
    h.Sleep = function(seconds) now = now + seconds end
    h.ResetStats()
    return h, logs, function(t) now = t end, function() return now end
end

-- 1. Default break intervals and durations are human-like (55-135 min active, 6-24 min break).
do
    local h = makeEnv(1000)
    math.randomseed(42)
    local minTarget, maxTarget = math.huge, 0
    local minDur, maxDur, longCount = math.huge, 0, 0
    for _ = 1, 200 do
        h.InitBreaks()
        local t = h.breakState.target
        if t < minTarget then minTarget = t end
        if t > maxTarget then maxTarget = t end
        h.breakState.active = t
        h.RunTimed(function() end)
        local d = h.breakState.pending
        assert(d ~= nil)
        if d < minDur then minDur = d end
        if d > maxDur then maxDur = d end
        if d >= 720 then longCount = longCount + 1 end
    end
    assert(minTarget >= 3300 and maxTarget <= 8100, "Unexpected interval bounds")
    assert(minDur >= 360 and maxDur <= 1440, "Unexpected duration bounds")
    assert(longCount >= 120, "Most breaks should be 12+ minutes")
end

-- 2. Pending 15-min break does NOT cause a missed GATE or fishing trip; it waits for a wide gap.
do
    local h, _, setNow = makeEnv(7200, 613)
    h.CFG.EnableBreaks = true
    h.CFG.EnableGates = true
    h.CFG.EnableFishing = true
    h.CFG.EnableHoH = true
    h.state.lastGate = 7200
    h.state.lastFishing = 7200
    -- Next slot 8400 is supported (AirForceOne), slot 9600 is SliceIsRight (unsupported), 10800 is AirForceOne.
    h.PredictGate = function(slot)
        if slot == 8400 then return "AirForceOne" end
        if slot == 9600 then return "SliceIsRight" end
        return "AirForceOne"
    end
    local ordered = {
        { key = "Gates", plan = h.PlanGate },
        { key = "Fishing", plan = h.PlanFishing },
        { key = "HoH", plan = h.PlanHoH },
    }
    -- At 7600 (13m 20s before 8400 GATE; ReadyAt = 8330, gap = 730s), a 900s (15m) break must NOT start.
    setNow(7600)
    h.breakState.pending = 900
    h.breakState.target = 4000
    h.breakState.active = 4000
    local act = h.ChooseActivity(ordered, 7600)
    assert(act == ordered[3], "Should run HoH instead of taking a break that misses the GATE")

    -- After 8400 GATE finishes at 8600, 9600 is SliceIsRight so next supported GATE is 10800 (ReadyAt = 10730).
    h.state.lastGate = 8400
    setNow(8600)
    assert(h.HasSkippedGateWindow(8600) == true)
    local restAct, restPlan = h.ChooseActivity(ordered, 8600)
    assert(restAct and restAct.run == h.TakeBreak, "Should take 15-min break during SliceIsRight gap")
    assert(restPlan and restPlan.Deadline == 10730)
end

-- 3. Opportunistic break during a skipped GATE (e.g. Slice Is Right) once 65%+ into active interval,
--    but never immediately at session start (active == 0).
do
    local h, logs, setNow = makeEnv(8600, 613)
    h.CFG.EnableBreaks = true
    h.CFG.EnableGates = true
    h.CFG.EnableFishing = false
    h.CFG.EnableHoH = true
    h.state.lastGate = 8400
    h.PredictGate = function(slot)
        if slot == 9600 then return "SliceIsRight" end
        return "AirForceOne"
    end
    local ordered = {
        { key = "Gates", plan = h.PlanGate },
        { key = "HoH", plan = h.PlanHoH },
    }
    h.breakState.target = 4000
    h.breakState.pending = nil
    -- Fresh session (active = 0): do NOT immediately take a break.
    h.breakState.active = 0
    assert(h.ChooseActivity(ordered, 8600) == ordered[2])
    assert(h.breakState.pending == nil)

    -- Active at 70% of target (2800 / 4000): skipped GATE window triggers a clean break!
    h.breakState.active = 2800
    local act, plan = h.ChooseActivity(ordered, 8600)
    assert(act and act.run == h.TakeBreak, "Expected opportunistic break during SliceIsRight window")
    assert(h.breakState.pending >= 360 and h.breakState.pending <= 1440)
    assert(plan and plan.Deadline == 10730)
    assert(table.concat(logs, "\n"):find("Skipped GATE window open", 1, true))
end

-- 4. Breaks respect ALL enabled timed events even when a filler (Retainers) is ranked higher than GATEs.
do
    local h, _, setNow = makeEnv(8000, 177)
    h.CFG.EnableBreaks = true
    h.CFG.EnableRetainers = true
    h.CFG.EnableGates = true
    h.state.lastGate = 7200
    h.PredictGate = function() return "AirForceOne" end
    h.RetainersReady = function() return true end
    h.AtInn = function() return true end
    local ordered = {
        { key = "Retainers", plan = h.PlanRetainers },
        { key = "Gates", plan = h.PlanGate },
    }
    -- Next GATE at 8400 (ReadyAt = 8330, only 330s away). Pending 900s break MUST NOT run before Retainers.
    h.breakState.pending = 900
    local act = h.ChooseActivity(ordered, 8000)
    assert(act == ordered[1], "Break must not override Retainers and miss a lower-ranked GATE")
end

-- 5. Overdue break trims cleanly to fit an available >= 10m window without missing the GATE.
do
    local h = makeEnv(7400, 613)
    h.CFG.EnableBreaks = true
    h.CFG.EnableGates = true
    h.CFG.EnableHoH = true
    h.state.lastGate = 7200
    h.PredictGate = function() return "AirForceOne" end
    local ordered = {
        { key = "Gates", plan = h.PlanGate },
        { key = "HoH", plan = h.PlanHoH },
    }
    -- Next GATE ReadyAt = 8330 -> available = 8330 - 7400 - 10 = 920s (15m 20s).
    -- Pending break is 1300s (21m 40s), active is well past target + BreakOverdueClampAfter.
    h.breakState.target = 4000
    h.breakState.active = 7000
    h.breakState.pending = 1300
    local act = h.ChooseActivity(ordered, 7400)
    assert(act and act.run == h.TakeBreak)
    assert(h.breakState.pending == 920)
end

-- 6. TakeBreak wraps up cleanly before a deadline and stops immediately if GM alert fires.
do
    local h, _, setNow, getNow = makeEnv(1000, 613)
    h.CFG.EnableBreaks = true
    h.breakState.pending = 900
    h.breakState.target = 4000
    h.breakState.active = 4000
    -- Deadline at 1700 (safety 10 => wraps at 1690 after 690s >= BreakMinFitDuration => counts as completed break).
    h.TakeBreak(1700)
    assert(getNow() == 1690)
    assert(h.stats.breaks == 1 and h.stats.breakSeconds == 690)
    assert(h.breakState.pending == nil and h.breakState.active == 0)

    -- Short rolled break (420s) wrapped up within 60s of finish counts as completed (no tiny remnant).
    setNow(1800)
    h.breakState.pending = 420
    h.TakeBreak(2225) -- wraps at 2215 (415s elapsed, 5s remaining <= 60s)
    assert(getNow() == 2215 and h.stats.breaks == 2 and h.breakState.pending == nil)

    -- Stopping via gmTriggered interrupts immediately and preserves remaining pending time.
    setNow(3000)
    h.breakState.pending = 900
    local origSleep = h.Sleep
    h.Sleep = function(sec)
        origSleep(sec)
        if getNow() >= 3005 then h.state.gmTriggered = true end
    end
    h.TakeBreak(5000)
    assert(getNow() == 3005 and h.breakState.pending == 895 and h.state.activity == "Idle")
end

-- 7. Pure HoH (no GATEs or Fishing) takes full clean breaks on schedule.
do
    local h, _, setNow, getNow = makeEnv(1000, 613)
    h.CFG.EnableBreaks = true
    h.CFG.EnableGates = false
    h.CFG.EnableFishing = false
    h.CFG.EnableHoH = true
    local ordered = { { key = "HoH", plan = h.PlanHoH } }
    h.breakState.target = 3600
    h.breakState.active = 3600
    h.breakState.pending = 900
    local act, plan = h.ChooseActivity(ordered, 1000)
    assert(act and act.run == h.TakeBreak and plan.Deadline == math.huge)
    h.TakeBreak(plan.Deadline)
    assert(getNow() == 1900 and h.stats.breaks == 1 and h.stats.breakSeconds == 900)
    assert(h.breakState.pending == nil and h.breakState.active == 0)
end

print("Human-like breaks, skipped-GATE windows, timed-event protection, and overdue trimming passed.")
