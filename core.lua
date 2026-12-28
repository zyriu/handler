-- Shared state, plugin interfaces, sound and travel.
local N = assert(Handler, "Load config.lua first")
local C = N.CFG
N.state = { activity = "Idle", started = false, stopping = false, lastFishing = -1,
    lastGate = -1, retainerRetryAt = 0, previousGatePlan = nil, saucySaved = nil,
    ownsGate = false, ownsAR = false, ownsBellPath = false, ownsCleanup = false, muted = false,
    gmTriggered = false, gmEvent = nil }
local S = N.state
N.RUBY_SEA, N.GOLD_SAUCER, N.CHOCOBO_SQUARE = 613, 144, 388

function N.Sleep(seconds)
    if N.CheckGM then N.CheckGM() end
    yield("/wait " .. tostring(seconds))
    if N.CheckGM then N.CheckGM() end
end
function N.Log(message)
    message = "[Handler] " .. tostring(message)
    Dalamud.Log(message)
    yield("/echo " .. message)
end
function N.LogOnly(message) Dalamud.Log("[Handler] " .. tostring(message)) end
function N.Territory() return Svc.ClientState.TerritoryType end
function N.Free()
    return Player.Available and not Player.IsBusy and not Player.IsInDuty
end
function N.WaitFor(predicate, timeout)
    local deadline = os.time() + timeout
    repeat
        if predicate() then return true end
        N.Sleep(1)
    until os.time() >= deadline
    return predicate() and true or false
end
function N.WaitUntil(predicate, timeout, label)
    if not N.WaitFor(predicate, timeout) then
        error("[Handler] Timeout: " .. label)
    end
end
function N.FormatTime(t)
    return t == math.huge and "Disabled" or os.date("%H:%M:%S", t)
end
function N.FindType(name, optional)
    local AppDomain = luanet.import_type("System.AppDomain")
    local assemblies = AppDomain.CurrentDomain:GetAssemblies()
    for i = assemblies.Length - 1, 0, -1 do
        local t = assemblies[i]:GetType(name)
        if t ~= nil then return t end
    end
    if not optional then error("[Handler] Type not found: " .. name) end
end
function N.MuteGame()
    local sys = Svc.GameConfig.System
    if sys:GetBool("IsSndMaster") == false then
        sys:Set("IsSndMaster", true)
        S.muted = true
        N.LogOnly("Game sound muted")
    end
end
function N.RestoreSound()
    if S.muted then
        Svc.GameConfig.System:Set("IsSndMaster", false)
        S.muted = false
        N.LogOnly("Game sound restored")
    end
end

local function FindStaticMethod(t, name)
    if not t then return nil end
    local ok, direct = pcall(function() return t:GetMethod(name) end)
    if ok and direct ~= nil and direct.IsStatic then return direct end
    local best, bestCount = nil, math.huge
    for m in luanet.each(t:GetMethods()) do
        if tostring(m.Name) == name and m.IsStatic then
            local count = m:GetParameters().Length
            if count < bestCount then
                best, bestCount = m, count
                if count == 0 then break end
            end
        end
    end
    return best
end

-- Also called before each GATE: a plugin update during the session leaves the old handles pointing at
-- the unloaded Saucy, whose runner never ticks.
function N.ResolveSaucy()
    local assemblies = luanet.import_type("System.AppDomain").CurrentDomain:GetAssemblies()
    if N.plugins.saucy then
        local saucyAsm, saucyPluginType = nil, nil
        local bindingOk, staticAllFlags = pcall(function()
            local Enum = luanet.import_type("System.Enum")
            return Enum.Parse(N.FindType("System.Reflection.BindingFlags"), "Public, NonPublic, Static")
        end)
        if not bindingOk then staticAllFlags = nil end
        for i = assemblies.Length - 1, 0, -1 do
            local asm = assemblies[i]
            local pluginType = asm:GetType("Saucy.Saucy")
            if pluginType ~= nil then
                if not saucyAsm then saucyAsm, saucyPluginType = asm, pluginType end
                local ok, active = pcall(function()
                    local pMember = (staticAllFlags and (pluginType:GetField("P", staticAllFlags) or pluginType:GetProperty("P", staticAllFlags)))
                        or pluginType:GetField("P") or pluginType:GetProperty("P")
                    local cMember = (staticAllFlags and (pluginType:GetProperty("C", staticAllFlags) or pluginType:GetField("C", staticAllFlags)))
                        or pluginType:GetProperty("C") or pluginType:GetField("C")
                    local cVal = cMember and cMember:GetValue(nil)
                    if cVal == nil then return false end
                    if pMember ~= nil then
                        return pMember:GetValue(nil) ~= nil
                    end
                    return true
                end)
                if ok and active then
                    saucyAsm, saucyPluginType = asm, pluginType
                    break
                end
            end
        end
        N.SaucyPluginType = saucyPluginType
        N.GateType = saucyAsm and saucyAsm:GetType("Saucy.GoldSaucerGateRunner")
            or N.FindType("Saucy.GoldSaucerGateRunner", not C.EnableGates)
        N.GateRunningProperty = N.GateType and N.GateType:GetProperty("IsRunning")
    end
    if C.EnableGates then
        N.GateStart = assert(FindStaticMethod(N.GateType, "Start"), "Saucy GATE Start method unavailable")
        N.GateStop = assert(FindStaticMethod(N.GateType, "Stop"), "Saucy GATE Stop method unavailable")
        assert(N.GateRunningProperty, "Saucy GATE status unavailable")
        N.GateStatusProperty = assert(N.GateType:GetProperty("Status"))
        -- Optional: track actual runner phases instead of localized status text.
        N.GatePhaseField = nil
        N.GatePhaseNames = nil
        local ok, field = pcall(function()
            local Enum = luanet.import_type("System.Enum")
            local flags = Enum.Parse(N.FindType("System.Reflection.BindingFlags"), "Static, NonPublic")
            return N.GateType:GetField("phase", flags)
        end)
        if ok and field ~= nil then
            N.GatePhaseField = field
            local mapOk, map = pcall(function()
                local enumType = field.FieldType
                if not enumType then return nil end
                local Enum = luanet.import_type("System.Enum")
                local Convert = luanet.import_type("System.Convert")
                local namesList = {}
                for name in luanet.each(Enum.GetNames(enumType)) do
                    namesList[#namesList + 1] = tostring(name)
                end
                local out, idx = {}, 0
                for val in luanet.each(Enum.GetValues(enumType)) do
                    idx = idx + 1
                    local n = tonumber(Convert.ToInt32(val))
                    if n ~= nil and namesList[idx] then out[n] = namesList[idx] end
                end
                return next(out) and out or nil
            end)
            if mapOk and map then N.GatePhaseNames = map end
        end
    end
end

-- Resolve plugin interfaces only after all dependencies have loaded.
function N.InitializeInterfaces()
    luanet.load_assembly("Dalamud")
    N.ConditionFlag = assert(luanet.import_type("Dalamud.Game.ClientState.Conditions.ConditionFlag"))
    local AppDomain = luanet.import_type("System.AppDomain")
    local assemblies = AppDomain.CurrentDomain:GetAssemblies()
    N.ResolveSaucy()
    -- Watch for trips started outside Handler even when scheduled fishing is disabled.
    if not N.plugins.autohook then return end
    local ahAsm, ahCfgType = nil, nil
    for i = assemblies.Length - 1, 0, -1 do
        local asm = assemblies[i]
        local cfgType = asm:GetType("AutoHook.Presets.Config.Configuration")
        if cfgType ~= nil then
            if not ahAsm then ahAsm, ahCfgType = asm, cfgType end
            local ok, cfg = pcall(function()
                local prop = cfgType:GetProperty("C")
                return prop and prop:GetValue(nil)
            end)
            if ok and cfg ~= nil then
                ahAsm, ahCfgType = asm, cfgType
                break
            end
        end
    end
    N.AutoHookConfigType = ahCfgType
    local ocean = ahAsm and ahAsm:GetType("AutoHook.Modules.Ocean.OceanTripService")
        or N.FindType("AutoHook.Modules.Ocean.OceanTripService", not C.EnableFishing)
    N.OceanRunningProperty = ocean and ocean:GetProperty("Running")
    if C.EnableFishing then
        assert(N.OceanRunningProperty, "AutoHook ocean trip status unavailable")
        local task = ahAsm and ahAsm:GetType("AutoHook.Tasks.OceanTripTask")
            or N.FindType("AutoHook.Tasks.OceanTripTask")
        N.OceanInstanceProperty = assert(task:GetProperty("InOceanFishing"))
    end
end
function N.SetAutoHookOcean(enabled)
    if not N.AutoHookConfigType then
        N.LogOnly("AutoHook ocean toggle skipped: configuration type unavailable")
        return false
    end
    local ok, err = pcall(function()
        local prop = N.AutoHookConfigType:GetProperty("C")
        local cfg = prop and prop:GetValue(nil)
        assert(cfg ~= nil, "AutoHook configuration unavailable")
        local trip = assert(cfg.OceanTrip, "AutoHook OceanTrip config unavailable")
        trip.FullAuto = enabled and true or false
        if enabled then
            pcall(function() cfg.AutoOceanFish = true end)
        end
        for m in luanet.each(N.AutoHookConfigType:GetMethods()) do
            if tostring(m.Name) == "Save" and m:GetParameters().Length == 0 then
                local target = nil
                if not m.IsStatic then target = cfg end
                local saved, saveErr = pcall(function() m:Invoke(target, nil) end)
                if not saved then N.LogOnly("AutoHook config save failed: " .. tostring(saveErr)) end
                break
            end
        end
    end)
    if not ok then
        N.LogOnly("AutoHook ocean toggle failed: " .. tostring(err))
        return false
    end
    return true
end
function N.InvokeGateMethod(method)
    assert(method, "Saucy GATE method unavailable")
    local params = method:GetParameters()
    if not params or params.Length == 0 then
        return method:Invoke(nil, nil)
    end
    local Array = luanet.import_type("System.Array")
    local ObjT = N.FindType("System.Object")
    local args = Array.CreateInstance(ObjT, params.Length)
    local idx = 0
    for p in luanet.each(params) do
        local val = nil
        local pt = p.ParameterType
        local paramTypeName = (type(pt) == "string" and pt)
            or (pt and pt.FullName)
            or tostring(pt)
        if tostring(p.Name) == "onlyTournaments" then
            val = false
        elseif p.HasDefaultValue then
            val = p.DefaultValue
        elseif paramTypeName == "System.Boolean" then
            val = false
        end
        if val ~= nil then
            args:SetValue(val, idx)
        end
        idx = idx + 1
    end
    return method:Invoke(nil, args)
end
function N.GateRunning()
    return N.GateRunningProperty ~= nil and N.GateRunningProperty:GetValue(nil) == true
end
function N.GateStatus()
    return N.GateStatusProperty and tostring(N.GateStatusProperty:GetValue(nil)) or "Unavailable"
end
function N.GatePhase()
    if not N.GatePhaseField then return nil end
    local ok, value = pcall(function()
        local v = N.GatePhaseField:GetValue(nil)
        if v == nil then return nil end
        local s
        if (type(v) == "userdata" or type(v) == "table") and v.ToString then
            s = tostring(v:ToString())
        else
            s = tostring(v)
        end
        local n = tonumber(s)
        if n ~= nil then
            if N.GatePhaseNames and N.GatePhaseNames[n] then
                return N.GatePhaseNames[n]
            end
            local fallback = {[0]="Waiting",[1]="Bell",[2]="Preparing",[3]="Travel",[4]="Joining",[5]="Playing",[6]="Tournament",[7]="Resume"}
            return fallback[n]
        end
        return s
    end)
    return ok and value or nil
end
function N.FishingRunning()
    return N.OceanRunningProperty ~= nil and N.OceanRunningProperty:GetValue(nil) ~= nil
end
function N.InOceanFishing()
    return N.OceanInstanceProperty ~= nil and N.OceanInstanceProperty:GetValue(nil) == true
end
function N.RetainersReady()
    return IPC.AutoRetainer.AreAnyRetainersAvailableForCurrentChara()
end
function N.ARBusy()
    return N.plugins and N.plugins.autoretainer and IPC.AutoRetainer.IsBusy() or false
end
function N.TravelBusy()
    return N.plugins and N.plugins.lifestream and IPC.Lifestream.IsBusy() or false
end
function N.BellOpen() return Addons.GetAddon("RetainerList").Ready end
-- Dalamud ConditionFlag numbers. Indexing with the enum itself always gives nil: plugins get an
-- ICondition whose only indexer NLua can see takes a number.
N.CONDITION = { Gathering = 6, Fishing = 43, OccupiedSummoningBell = 50 }
function N.InCondition(number) return Svc.Condition[number] == true end
function N.BellOccupied() return N.InCondition(N.CONDITION.OccupiedSummoningBell) end
function N.BellSessionActive() return N.BellOpen() or N.BellOccupied() or N.ARBusy() end
local INN_TERRITORY_USE = 2
-- Fallback inn room TerritoryType IDs when Excel is unavailable.
local KNOWN_INN_TERRITORIES = {
    [177] = true,  -- Mizzenmast Inn (Limsa Lominsa)
    [178] = true,  -- The Hourglass (Ul'dah)
    [179] = true,  -- The Roost (New Gridania)
    [429] = true,  -- Cloud Nine (Ishgard)
    [629] = true,  -- Bokairo Inn (Kugane)
    [843] = true,  -- The Pendants Personal Suite (Crystarium)
    [990] = true,  -- The Andron (Old Sharlayan)
    [1205] = true, -- The For'ard Cabins (Tuliyollal)
}
local INN_FALLBACK_STABLE_TICKS = 5
local innTerritoryCache = {}
function N.IsInnTerritory(territory)
    territory = territory or N.Territory()
    if not territory or territory == 0 then return false end
    local cached = innTerritoryCache[territory]
    if cached ~= nil then return cached end
    local ok, intended = pcall(function()
        local row = Excel.GetRow("TerritoryType", territory)
        local use = row:GetProperty("TerritoryIntendedUse")
        return tonumber(tostring(use)) or tonumber(tostring(use):match("%((%d+)%)"))
    end)
    if ok and intended ~= nil then
        local isInn = intended == INN_TERRITORY_USE
        innTerritoryCache[territory] = isInn
        return isInn
    end
    if KNOWN_INN_TERRITORIES[territory] then return true end
    return nil
end
function N.AtInn()
    local t = N.Territory()
    if not t or t == 0 then return false end
    local isInn = N.IsInnTerritory(t)
    if isInn ~= nil then
        if isInn then S.innTerritory = t end
        return isInn
    end
    return S.innTerritory ~= nil and t == S.innTerritory
end
function N.AtGoldSaucer()
    local t = N.Territory()
    return t == N.GOLD_SAUCER or t == N.CHOCOBO_SQUARE
end
local function AbortLifestream()
    pcall(function()
        if IPC and IPC.Lifestream and IPC.Lifestream.Abort then
            IPC.Lifestream.Abort()
        end
    end)
    pcall(function()
        if IPC and IPC.vnavmesh and IPC.vnavmesh.Stop then
            IPC.vnavmesh.Stop()
        end
    end)
end

local function CloseStrayInnDialogs()
    pcall(function()
        if not Addons or not Addons.GetAddon then return end
        for _, name in ipairs({ "SelectString", "SelectYesno" }) do
            local a = Addons.GetAddon(name)
            if a and a.Ready then
                yield("/callback " .. name .. " true -1")
            end
        end
    end)
end

function N.ReturnToInn(optional)
    if N.AtInn() then
        if N.WaitFor(N.Free, 60) then return true end
        if optional then return false end
        error("[Handler] Timeout: Inn availability")
    end
    if not N.WaitFor(N.Free, 60) then
        if optional then return false end
        error("[Handler] Timeout: Ready to travel")
    end
    N.Log("Returning to inn")
    local startTerritory = N.Territory()
    local attempts = math.max(1, tonumber(C.InnTravelRetries) or 3)
    local attemptTimeout = math.max(30, tonumber(C.InnTravelAttemptTimeout) or 100)
    local idleRetryTicks = 8
    local arrived = false

    for attempt = 1, attempts do
        if attempt > 1 then
            N.Log("Retrying return to inn (attempt " .. tostring(attempt) .. "/" .. tostring(attempts)
                .. ", territory " .. tostring(N.Territory()) .. ")")
            if IPC.Lifestream.IsBusy() then
                AbortLifestream()
                N.WaitFor(function() return not IPC.Lifestream.IsBusy() end, 10)
            end
            if not N.Free() then
                CloseStrayInnDialogs()
                N.WaitFor(N.Free, 15)
            end
            N.Sleep(2)
        elseif IPC.Lifestream.IsBusy() then
            AbortLifestream()
            N.WaitFor(function() return not IPC.Lifestream.IsBusy() end, 10)
        end

        if N.AtInn() and N.Free() and not IPC.Lifestream.IsBusy() then
            arrived = true
            break
        end

        local fallbackTerritory, stableTicks, idleTicks = nil, 0, 0
        IPC.Lifestream.EnqueueInnShortcut(nil)
        N.Sleep(2)
        local deadline = os.time() + attemptTimeout
        repeat
            if S.stopping or S.gmTriggered then
                AbortLifestream()
                return false
            end
            local busy = IPC.Lifestream.IsBusy()
            if busy or not N.Free() then
                fallbackTerritory, stableTicks, idleTicks = nil, 0, 0
            elseif N.AtInn() then
                arrived = true
                break
            else
                local t = N.Territory()
                if S.innTerritory == nil and N.IsInnTerritory(t) == nil and t and t ~= 0 and t ~= startTerritory then
                    idleTicks = 0
                    if t == fallbackTerritory then
                        stableTicks = stableTicks + 1
                    else
                        fallbackTerritory, stableTicks = t, 1
                    end
                    if stableTicks >= INN_FALLBACK_STABLE_TICKS then
                        S.innTerritory = t
                        arrived = true
                        break
                    end
                else
                    fallbackTerritory, stableTicks = nil, 0
                    idleTicks = idleTicks + 1
                    if idleTicks >= idleRetryTicks then
                        N.LogOnly("Lifestream idle outside inn (territory " .. tostring(t) .. "); retrying")
                        break
                    end
                end
            end
            N.Sleep(1)
        until os.time() >= deadline

        if arrived then break end
        if IPC.Lifestream.IsBusy() then
            N.LogOnly("Lifestream inn travel timed out while busy (territory " .. tostring(N.Territory()) .. "); aborting attempt")
            AbortLifestream()
        end
    end

    if not arrived then
        AbortLifestream()
        N.Log("Return to inn did not complete after " .. tostring(attempts) .. " attempts (territory "
            .. tostring(N.Territory()) .. ", busy=" .. tostring(N.TravelBusy()) .. ", free=" .. tostring(N.Free()) .. ")")
        if optional then return false end
        error("[Handler] Timeout: Return to inn")
    end
    N.Sleep(1)
    return true
end
function N.GoToGoldSaucer(optional)
    if N.AtGoldSaucer() then return true end
    if not N.WaitFor(N.Free, 60) then
        if optional then return false end
        error("[Handler] Timeout: Ready to teleport")
    end
    N.Log("Teleporting to Gold Saucer")
    local arrived = false
    for attempt = 1, 3 do
        if attempt > 1 then
            N.LogOnly("Retrying Gold Saucer teleport (attempt " .. tostring(attempt) .. ")")
            N.Sleep(2)
            N.WaitFor(N.Free, 30)
        end
        if N.AtGoldSaucer() and N.Free() then arrived = true; break end
        Actions.Teleport(62)
        local freeTicks = 0
        local deadline = os.time() + 90
        repeat
            if N.AtGoldSaucer() and N.Free() then arrived = true; break end
            if N.Free() then
                freeTicks = freeTicks + 1
                if freeTicks >= 5 then break end
            else
                freeTicks = 0
            end
            N.Sleep(1)
        until os.time() >= deadline
        if not arrived and N.AtGoldSaucer() and N.Free() then arrived = true end
        if arrived then break end
    end
    if not arrived then
        if optional then return false end
        error("[Handler] Timeout: Gold Saucer teleport")
    end
    N.Sleep(2)
    N.Log("Arrived in Gold Saucer")
    return true
end
