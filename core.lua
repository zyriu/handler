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
    for i = 0, assemblies.Length - 1 do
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
    local ocean = N.FindType("AutoHook.Modules.Ocean.OceanTripService", not C.EnableFishing)
    N.OceanRunningProperty = ocean and ocean:GetProperty("Running")
    if C.EnableFishing then
        assert(N.OceanRunningProperty, "AutoHook ocean trip status unavailable")
        local task = N.FindType("AutoHook.Tasks.OceanTripTask")
        N.OceanInstanceProperty = assert(task:GetProperty("InOceanFishing"))
    end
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
function N.AtInn() return N.Territory() == S.innTerritory end
function N.AtGoldSaucer()
    local t = N.Territory()
    return t == N.GOLD_SAUCER or t == N.CHOCOBO_SQUARE
end
function N.ReturnToInn()
    if N.AtInn() then N.WaitUntil(N.Free,60,"Inn availability"); return end
    N.WaitUntil(N.Free,60,"Ready to travel")
    N.Log("Returning to inn")
    IPC.Lifestream.EnqueueInnShortcut(nil)
    N.Sleep(2)
    N.WaitUntil(function()
        return N.AtInn() and N.Free() and not IPC.Lifestream.IsBusy()
    end,300,"Return to inn")
    N.Sleep(1)
end
function N.GoToGoldSaucer()
    if N.AtGoldSaucer() then return end
    N.WaitUntil(N.Free,60,"Ready to teleport")
    N.Log("Teleporting to Gold Saucer")
    Actions.Teleport(62)
    N.Sleep(2)
    N.WaitUntil(function() return N.AtGoldSaucer() and N.Free() end,90,"Gold Saucer teleport")
    N.Sleep(2)
    N.Log("Arrived in Gold Saucer")
end
function N.VerifyInn()
    S.innTerritory = N.Territory()
    local ok, intended = pcall(function()
        local row = Excel.GetRow("TerritoryType",S.innTerritory)
        local use = row:GetProperty("TerritoryIntendedUse")
        return tonumber(tostring(use)) or tonumber(tostring(use):match("%((%d+)%)"))
    end)
    if ok and intended ~= nil then assert(intended==2,"Start Handler inside an inn") end
end
