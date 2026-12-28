-- AutoHook owns navigation, registration, fishing, cleanup and return to inn.
local N=Handler
local C=N.CFG
local S=N.state

function N.NextFishing(now)
    if not C.EnableFishing then return math.huge end
    local slot=math.floor(now/7200)*7200
    if slot<=S.lastFishing or now>=slot+C.FishingLatest then slot=slot+7200 end
    return slot
end
function N.PlanFishing(now)
    local travel = N.AtInn() and 0 or C.InnTravelBudget
    local slot = N.NextFishing(now + travel)
    return { Slot = slot, ReadyAt = slot - travel, ReserveAt = slot - C.InnTravelBudget,
        EndsBy = slot + C.FishingLatest + C.FishingVoyage }
end

function N.RunFishing(slot)
    S.activity="Fishing"
    S.lastFishing=slot
    N.stats.fishingAttempts=N.stats.fishingAttempts+1
    if not N.ReturnToInn(true) then
        N.stats.fishingMissed=N.stats.fishingMissed+1
        N.Log("Could not return to inn for ocean fishing")
        S.activity="Idle"
        return
    end
    if os.time()>=slot+C.FishingLatest then
        N.stats.fishingMissed=N.stats.fishingMissed+1
        N.Log("Missed AutoHook registration window")
        S.activity="Idle"
        return
    end
    N.Log("Enabling AutoHook ocean fishing")
    if not N.SetAutoHookOcean(true) then
        N.Log("Warning: could not enable AutoHook ocean Full Auto; continuing")
    end
    IPC.AutoHook.SetPluginState(true)
    local startDeadline=slot+C.FishingLatest+5
    local started=false
    repeat
        if N.FishingRunning() then started=true; break end
        N.Sleep(1)
    until os.time()>=startDeadline
    if not started then
        N.SetAutoHookOcean(false)
        IPC.AutoHook.SetPluginState(false)
        N.stats.fishingMissed=N.stats.fishingMissed+1
        N.Log("AutoHook did not start this voyage")
        S.activity="Idle"
        return
    end
    N.Log("Ocean fishing trip started")
    local boarded=false
    local deadline=os.time()+C.FishingTimeout
    while N.FishingRunning() do
        if not boarded and N.InOceanFishing() then
            boarded=true
            N.stats.fishingEntered=N.stats.fishingEntered+1
        end
        if os.time()>=deadline then error("[Handler] Timeout: Ocean fishing trip") end
        N.Sleep(1)
    end
    N.SetAutoHookOcean(false)
    IPC.AutoHook.SetPluginState(false)
    local returnedToInn = N.ReturnToInn(true)
    if boarded then
        N.stats.fishingReturned=N.stats.fishingReturned+1
        N.Log(returnedToInn and "Fishing finished; returned to inn" or "Fishing finished; inn return incomplete")
    else
        N.stats.fishingMissed=N.stats.fishingMissed+1
        N.Log("Fishing ended without observed boarding")
    end
    S.activity="Idle"
end
