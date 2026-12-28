-- Run from the repository root with Lua 5.4.
local function makeEnv()
    local env = setmetatable({}, { __index = _G })
    local now = 1000
    env.os = setmetatable({ time = function() return now end }, { __index = os })
    env.Player = { Available = true, IsBusy = false, IsInDuty = false }
    env.Svc = { ClientState = { TerritoryType = 144 } }
    env.luanet = {
        each = function(items)
            local i = 0
            return function() i = i + 1; return items[i] end
        end,
        import_type = function(name)
            if name == "System.Array" then
                return {
                    CreateInstance = function(_, len)
                        local arr = { Length = len, values = {} }
                        function arr:SetValue(v, idx) self.values[idx] = v end
                        return arr
                    end,
                }
            end
            error("Unexpected import_type: " .. tostring(name))
        end,
    }
    local function loadModule(file) assert(loadfile(file, "t", env))() end
    for _, file in ipairs({"config", "core", "stats", "gates"}) do
        loadModule(file .. ".lua")
    end
    local h = env.Handler
    local logs = {}
    h.Log = function(msg) logs[#logs + 1] = msg end
    h.LogOnly = h.Log
    h.Sleep = function(seconds) now = now + seconds end
    h.FindType = function(name) return { FullName = name } end
    h.ResetStats()
    return h, logs, function(t) now = t end, function() return now end
end

local function makeProp(name, value, propType)
    return {
        Name = name,
        PropertyType = propType,
        GetValue = function(_, obj) return obj[name] end,
        SetValue = function(_, obj, v) obj[name] = v end,
    }
end

-- 1. InvokeGateMethod supports both legacy Start() and current Start(bool onlyTournaments = false).
do
    local h = makeEnv()
    local legacyCalled = 0
    local legacyStart = {
        GetParameters = function() return { Length = 0 } end,
        Invoke = function(_, target, args)
            assert(target == nil and args == nil)
            legacyCalled = legacyCalled + 1
            return true
        end,
    }
    assert(h.InvokeGateMethod(legacyStart) == true and legacyCalled == 1)

    local receivedArg = "unset"
    local newStart = {
        GetParameters = function()
            return {
                Length = 1,
                { Name = "onlyTournaments", HasDefaultValue = true, DefaultValue = false, ParameterType = "System.Boolean" },
            }
        end,
        Invoke = function(_, target, args)
            assert(target == nil and args ~= nil and args.Length == 1)
            receivedArg = args.values[0]
            return true
        end,
    }
    assert(h.InvokeGateMethod(newStart) == true and receivedArg == false)

    local flagArg = "unset"
    local boolTypeObj = setmetatable(
        { FullName = "System.Boolean" },
        { __tostring = function() return "System.Boolean: 12345" end }
    )
    local nonDefaultBoolStart = {
        GetParameters = function()
            return {
                Length = 1,
                { Name = "someFlag", HasDefaultValue = false, ParameterType = boolTypeObj },
            }
        end,
        Invoke = function(_, target, args)
            assert(target == nil and args ~= nil and args.Length == 1)
            flagArg = args.values[0]
            return true
        end,
    }
    assert(h.InvokeGateMethod(nonDefaultBoolStart) == true and flagArg == false)
end

-- 2. ConfigureSaucyIdle clears BetweenGatesGames, disables BellTrips and JoinOpenTournaments, and restores them.
do
    local h = makeEnv()
    local originalGames = { Count = 2, items = {"CuffACur", "OutOnALimb"} }
    local emptyListType = {
        GetConstructor = function(_, types)
            assert(types.Length == 0)
            return {
                Invoke = function(_, args)
                    assert(args.Length == 0)
                    return { Count = 0, items = {} }
                end,
            }
        end,
    }
    local modeEnumType = {
        GetField = function(_, fieldName)
            assert(fieldName == "Idle")
            return { GetValue = function() return "Idle" end }
        end,
    }
    local props = {
        BetweenGatesGames = makeProp("BetweenGatesGames", nil, emptyListType),
        BetweenGates = makeProp("BetweenGates", nil, modeEnumType),
        RetainerBellTrips = makeProp("RetainerBellTrips"),
        JoinOpenTournaments = makeProp("JoinOpenTournaments"),
    }
    local gateSettings = {
        BetweenGatesGames = originalGames,
        BetweenGates = "CuffACur",
        RetainerBellTrips = true,
        JoinOpenTournaments = true,
        GetType = function()
            return { GetProperty = function(_, propName) return props[propName] end }
        end,
    }
    h.SaucyPluginType = {
        GetProperty = function(_, propName)
            assert(propName == "C")
            return { GetValue = function() return { GoldSaucerGates = gateSettings } end }
        end,
    }

    h.ConfigureSaucyIdle()
    assert(gateSettings.BetweenGatesGames ~= originalGames and gateSettings.BetweenGatesGames.Count == 0)
    assert(gateSettings.BetweenGates == "Idle")
    assert(gateSettings.RetainerBellTrips == false)
    assert(gateSettings.JoinOpenTournaments == false)

    h.RestoreSaucySettings()
    assert(gateSettings.BetweenGatesGames == originalGames)
    assert(gateSettings.BetweenGates == "CuffACur")
    assert(gateSettings.RetainerBellTrips == true)
    assert(gateSettings.JoinOpenTournaments == true)

    -- Failure restoring one setting must not skip restoring the remaining settings.
    local logs2 = {}
    h.LogOnly = function(msg) logs2[#logs2 + 1] = msg end
    h.ConfigureSaucyIdle()
    local realGamesSet = props.BetweenGatesGames.SetValue
    props.BetweenGatesGames.SetValue = function() error("games setter failed") end
    h.RestoreSaucySettings()
    props.BetweenGatesGames.SetValue = realGamesSet
    assert(gateSettings.BetweenGates == "CuffACur")
    assert(gateSettings.RetainerBellTrips == true)
    assert(gateSettings.JoinOpenTournaments == true)
    assert(table.concat(logs2, "\n"):find("Saucy setting restore failed", 1, true))
end

-- 3. GatePhase maps Tournament (6) and Resume (7) accurately using enum metadata or fallback.
do
    local h = makeEnv()
    local rawPhase = 7
    h.GatePhaseField = { GetValue = function() return rawPhase end }
    assert(h.GatePhase() == "Resume")
    rawPhase = 6
    assert(h.GatePhase() == "Tournament")

    -- Older Saucy enum where Resume was 6 works when GatePhaseNames is populated.
    h.GatePhaseNames = { [0] = "Waiting", [5] = "Playing", [6] = "Resume" }
    assert(h.GatePhase() == "Resume")

    -- NLua boxed enums whose tostring() appends ": <hashCode>" resolve via :ToString().
    local function boxedEnum(name, num)
        return setmetatable(
            { ToString = function() return name end },
            { __tostring = function() return name .. ": " .. tostring(num) end }
        )
    end
    rawPhase = boxedEnum("Playing", 5)
    assert(h.GatePhase() == "Playing")
    rawPhase = boxedEnum("Tournament", 6)
    assert(h.GatePhase() == "Tournament")
    rawPhase = boxedEnum("Resume", 7)
    assert(h.GatePhase() == "Resume")
end

-- 3b. VIP card errands and changed waiting texts are not GATE participation, and misses are grouped by reason.
do
    local h, logs, setNow, getNow = makeEnv()
    setNow(1150)
    h.ConfigureSaucyIdle, h.RestoreSaucySettings = function() end, function() end
    h.GoToGoldSaucer = function() return true end
    local running, phase = false, "Waiting"
    local seen = {}
    h.GateRunning = function() return running end
    h.GatePhase = function()
        local t = getNow()
        phase = t < 1190 and "Waiting" or t < 1215 and "VipCard" or t < 1220 and "Waiting"
            or t < 1230 and "Travel" or t < 1260 and "Playing" or t < 1262 and "Resume" or "Waiting"
        seen[phase] = true
        return phase
    end
    h.GateStatus = function()
        -- The waiting text differs from the one at the start, as after a trip away.
        return phase == "VipCard" and "Running" or phase == "Waiting" and getNow() >= 1190 and "Going back" or phase
    end
    h.GateStart, h.GateStop = "start", "stop"
    h.InvokeGateMethod = function(m) running = m == "start"; return true end
    h.RunGate({ Slot = 1200, Name = "AirForceOne" })
    assert(seen.VipCard and h.stats.gateFinished == 1 and h.stats.gateMissed == 0, table.concat(logs, "\n"))

    h.InvokeGateMethod = function() return false end
    h.pluginVersions = { saucy = "2.3.0.1" }
    for _ = 1, 2 do setNow(1150); h.RunGate({ Slot = 1200, Name = "AirForceOne" }) end
    h.SaucyPlays = function() return false end
    h.RunGate({ Slot = 1200, Name = "WindBlows" })
    assert(h.stats.gateMissed == 3 and #h.stats.gateMissReasons == 2)
    assert(h.stats.gateMissReasons[1].count == 2)
    assert(table.concat(logs, "\n"):find("Saucy 2.3.0.1", 1, true))
end

-- 4. RunGate invokes Start(onlyTournaments=false), tracks phases through Resume, stops Saucy, and restores settings.
do
    local h, logs, setNow, getNow = makeEnv()
    setNow(1150)
    local originalGames = { Count = 1 }
    local emptyListType = {
        GetConstructor = function() return { Invoke = function() return { Count = 0 } end } end,
    }
    local props = {
        BetweenGatesGames = makeProp("BetweenGatesGames", nil, emptyListType),
        RetainerBellTrips = makeProp("RetainerBellTrips"),
        JoinOpenTournaments = makeProp("JoinOpenTournaments"),
    }
    local gateSettings = {
        BetweenGatesGames = originalGames,
        RetainerBellTrips = true,
        JoinOpenTournaments = true,
        GetType = function() return { GetProperty = function(_, n) return props[n] end } end,
    }
    h.SaucyPluginType = {
        GetProperty = function() return { GetValue = function() return { GoldSaucerGates = gateSettings } end } end,
    }
    local running, stopped, startArg = false, 0, nil
    local timeline = {
        { at = 1150, phase = 0, status = "Between GATEs" },
        { at = 1200, phase = 3, status = "Travelling to GATE" },
        { at = 1205, phase = 5, status = "Playing GATE" },
        { at = 1210, phase = 7, status = "Returning to between-GATE activity" },
        { at = 1215, phase = 0, status = "Between GATEs" },
    }
    local function sample()
        local t = getNow()
        local cur = timeline[1]
        for _, step in ipairs(timeline) do
            if t >= step.at then cur = step end
        end
        return cur
    end
    h.GateRunningProperty = { GetValue = function() return running end }
    h.GateStatusProperty = { GetValue = function() return sample().status end }
    h.GatePhaseField = { GetValue = function() return sample().phase end }
    h.GateStart = {
        GetParameters = function()
            return {
                Length = 1,
                { Name = "onlyTournaments", HasDefaultValue = true, DefaultValue = false, ParameterType = "System.Boolean" },
            }
        end,
        Invoke = function(_, _, args)
            startArg = args.values[0]
            running = true
            return true
        end,
    }
    h.GateStop = {
        GetParameters = function() return { Length = 0 } end,
        Invoke = function()
            running = false
            stopped = stopped + 1
        end,
    }
    h.RunGate({ Slot = 1200, Name = "AirForceOne" })
    assert(startArg == false and stopped == 1 and not h.state.ownsGate)
    assert(h.stats.gateEntered == 1 and h.stats.gateFinished == 1 and h.stats.airForce == 1 and h.stats.gateMissed == 0)
    assert(gateSettings.BetweenGatesGames == originalGames and gateSettings.RetainerBellTrips == true and gateSettings.JoinOpenTournaments == true)
    assert(table.concat(logs, "\n"):find("GATE participation finished: AirForceOne", 1, true))
end

-- 5. RunGate logs GateStop failure and does not restore settings or clear ownsGate while Saucy is still running.
do
    local h, logs, setNow, getNow = makeEnv()
    setNow(1150)
    local originalGames = { Count = 1 }
    local emptyListType = {
        GetConstructor = function() return { Invoke = function() return { Count = 0 } end } end,
    }
    local props = {
        BetweenGatesGames = makeProp("BetweenGatesGames", nil, emptyListType),
        RetainerBellTrips = makeProp("RetainerBellTrips"),
        JoinOpenTournaments = makeProp("JoinOpenTournaments"),
    }
    local gateSettings = {
        BetweenGatesGames = originalGames,
        RetainerBellTrips = true,
        JoinOpenTournaments = true,
        GetType = function() return { GetProperty = function(_, n) return props[n] end } end,
    }
    h.SaucyPluginType = {
        GetProperty = function() return { GetValue = function() return { GoldSaucerGates = gateSettings } end } end,
    }
    local running = false
    h.GateRunningProperty = { GetValue = function() return running end }
    h.GateStatusProperty = { GetValue = function() return getNow() >= 1205 and "Between GATEs" or "Travelling to GATE" end }
    h.GatePhaseField = { GetValue = function() return getNow() >= 1205 and 0 or 3 end }
    h.GateStart = {
        GetParameters = function() return { Length = 0 } end,
        Invoke = function() running = true; return true end,
    }
    h.GateStop = {
        GetParameters = function() return { Length = 0 } end,
        Invoke = function() error("stop boom") end,
    }
    h.RunGate({ Slot = 1200, Name = "AirForceOne" })
    assert(table.concat(logs, "\n"):find("Saucy stop call failed: ", 1, true))
    assert(h.state.ownsGate == true)
    assert(gateSettings.BetweenGatesGames ~= originalGames)
    assert(gateSettings.RetainerBellTrips == false and gateSettings.JoinOpenTournaments == false)
end

-- 6. InitializeInterfaces selects active Saucy assembly when P is a non-public property and ignores non-static Start.
do
    local env = setmetatable({}, { __index = _G })
    local activePluginType = {
        tag = "active",
        GetField = function() return nil end,
        GetProperty = function(_, name, flags)
            if name == "P" and flags == "Public, NonPublic, Static" then
                return { GetValue = function() return {} end }
            end
            if name == "C" then return { GetValue = function() return {} end } end
            return nil
        end,
    }
    local stalePluginType = {
        tag = "stale",
        GetField = function() return nil end,
        GetProperty = function(_, name, flags)
            if name == "P" and flags == "Public, NonPublic, Static" then
                return { GetValue = function() return nil end }
            end
            if name == "C" then return { GetValue = function() return {} end } end
            return nil
        end,
    }
    local instanceStart = { Name = "Start", IsStatic = false, GetParameters = function() return { Length = 0 } end }
    local staticStart = { Name = "Start", IsStatic = true, GetParameters = function() return { Length = 1 } end }
    local staticStop = { Name = "Stop", IsStatic = true, GetParameters = function() return { Length = 0 } end }
    local gateRunnerType = {
        GetProperty = function(_, name) return { Name = name } end,
        GetMethod = function(_, name)
            if name == "Start" then return instanceStart end
            if name == "Stop" then return staticStop end
        end,
        GetMethods = function() return { instanceStart, staticStart, staticStop } end,
        GetField = function() return nil end,
    }
    local assemblies = {
        Length = 2,
        [0] = {
            GetType = function(_, name)
                if name == "Saucy.Saucy" then return activePluginType end
                if name == "Saucy.GoldSaucerGateRunner" then return gateRunnerType end
            end,
        },
        [1] = {
            GetType = function(_, name)
                if name == "Saucy.Saucy" then return stalePluginType end
                if name == "Saucy.GoldSaucerGateRunner" then error("stale assembly used") end
            end,
        },
    }
    env.luanet = {
        load_assembly = function() end,
        each = function(items)
            local i = 0
            return function() i = i + 1; return items[i] end
        end,
        import_type = function(name)
            if name == "Dalamud.Game.ClientState.Conditions.ConditionFlag" then return {} end
            if name == "System.AppDomain" then
                return { CurrentDomain = { GetAssemblies = function() return assemblies end } }
            end
            if name == "System.Enum" then
                return { Parse = function(_, spec) return spec end }
            end
            error("Unexpected import_type: " .. tostring(name))
        end,
    }
    assert(loadfile("config.lua", "t", env))()
    assert(loadfile("core.lua", "t", env))()
    local h = env.Handler
    h.FindType = function(name) return { FullName = name } end
    h.plugins = { saucy = true, autohook = false }
    h.CFG.EnableGates = true
    h.InitializeInterfaces()
    assert(h.SaucyPluginType == activePluginType)
    assert(h.GateStart == staticStart)
    assert(h.GateStop == staticStop)
end

print("Saucy GATE runner invocation, idle settings save/restore, and phase tracking passed.")
