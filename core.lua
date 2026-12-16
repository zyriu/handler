-- Shared state, plugin interfaces, sound and travel.
local N = assert(Handler, "Load config.lua first")
local C = N.CFG
N.state = { activity = "Idle", started = false, stopping = false, lastFishing = -1,
    lastGate = -1, retainerRetryAt = 0, previousGatePlan = nil,
    ownsGate = false, ownsAR = false, ownsBellPath = false, ownsCleanup = false, muted = false }
local S = N.state
N.RUBY_SEA, N.GOLD_SAUCER, N.CHOCOBO_SQUARE = 613, 144, 388

function N.Sleep(seconds) yield("/wait " .. tostring(seconds)) end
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

-- Resolve plugin interfaces only after all dependencies have loaded.
function N.InitializeInterfaces()
    luanet.load_assembly("Dalamud")
    N.ConditionFlag = assert(luanet.import_type("Dalamud.Game.ClientState.Conditions.ConditionFlag"))
    if N.plugins.saucy then
        N.GateType = N.FindType("Saucy.GoldSaucerGateRunner", not C.EnableGates)
        N.GateRunningProperty = N.GateType and N.GateType:GetProperty("IsRunning")
    end
    if C.EnableGates then
        N.GateStart = assert(N.GateType:GetMethod("Start"))
        N.GateStop = assert(N.GateType:GetMethod("Stop"))
        assert(N.GateRunningProperty, "Saucy GATE status unavailable")
        N.GateStatusProperty = assert(N.GateType:GetProperty("Status"))
        -- Optional: track actual runner phases instead of localized status text.
        local ok, field = pcall(function()
            local Enum = luanet.import_type("System.Enum")
            local flags = Enum.Parse(N.FindType("System.Reflection.BindingFlags"), "Static, NonPublic")
            return N.GateType:GetField("phase", flags)
        end)
        if ok then N.GatePhaseField = field end
    end
    -- Watch for trips started outside Handler even when scheduled fishing is disabled.
    if not N.plugins.autohook then return end
    local AppDomain = luanet.import_type("System.AppDomain")
    local assemblies = AppDomain.CurrentDomain:GetAssemblies()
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
        local names = {[0]="Waiting",[1]="Bell",[2]="Preparing",[3]="Travel",[4]="Joining",[5]="Playing",[6]="Resume"}
        local n = tonumber(tostring(v))
        if n ~= nil then return names[n] end
        return tostring(v)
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
    return N.plugins.autoretainer and IPC.AutoRetainer.IsBusy()
end
function N.TravelBusy()
    return N.plugins.lifestream and IPC.Lifestream.IsBusy()
end
function N.BellOpen() return Addons.GetAddon("RetainerList").Ready end
function N.BellOccupied() return Svc.Condition[N.ConditionFlag.OccupiedSummoningBell] end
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
function N.ReturnToInn()
    if N.AtInn() then N.WaitUntil(N.Free,60,"Inn availability"); return end
    N.WaitUntil(N.Free,60,"Ready to travel")
    N.Log("Returning to inn")
    local startTerritory = N.Territory()
    local fallbackTerritory, stableTicks = nil, 0
    IPC.Lifestream.EnqueueInnShortcut(nil)
    N.Sleep(2)
    N.WaitUntil(function()
        if IPC.Lifestream.IsBusy() or not N.Free() then
            fallbackTerritory, stableTicks = nil, 0
            return false
        end
        if N.AtInn() then return true end
        local t = N.Territory()
        if S.innTerritory == nil and N.IsInnTerritory(t) == nil and t and t ~= 0 and t ~= startTerritory then
            if t == fallbackTerritory then
                stableTicks = stableTicks + 1
            else
                fallbackTerritory, stableTicks = t, 1
            end
            if stableTicks >= INN_FALLBACK_STABLE_TICKS then
                S.innTerritory = t
                return true
            end
        else
            fallbackTerritory, stableTicks = nil, 0
        end
        return false
    end,300,"Return to inn")
    N.Sleep(1)
end
function N.GoToGoldSaucer()
    if N.AtGoldSaucer() then return end
    N.WaitUntil(N.Free,60,"Ready to teleport")
    N.Log("Teleporting to Gold Saucer")
    local arrived = false
    for attempt = 1, 3 do
        if attempt > 1 then
            N.LogOnly("Retrying Gold Saucer teleport (attempt " .. tostring(attempt) .. ")")
            N.Sleep(2)
            N.WaitUntil(N.Free,30,"Ready to retry teleport")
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
    assert(arrived, "[Handler] Timeout: Gold Saucer teleport")
    N.Sleep(2)
    N.Log("Arrived in Gold Saucer")
end
