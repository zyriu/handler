-- Handler orchestration. Activity logic lives in the corresponding modules.
local N=Handler
local C=N.CFG
local S=N.state

function N.Stop()
    if not S.started then pcall(N.RestoreSound); return end
    if S.ownsGate then pcall(function() if N.GateRunning() then N.GateStop:Invoke(nil,nil) end end) end
    if C.EnableFishing then
        pcall(function() if not N.FishingRunning() then IPC.AutoHook.SetPluginState(false) end end)
    end
    if S.activity=="HoH" and HoH_OnStop~=nil then pcall(HoH_OnStop) end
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

function N.Start()
    N.InitializeInterfaces()
    assert(N.Free(),"Start Handler while idle inside your inn")
    if C.EnableFishing then assert(not N.FishingRunning(),"AutoHook already running a trip") end
    assert(not N.GateRunning(),"Saucy GATE runner already active")
    assert(not N.ARBusy(),"AutoRetainer already busy")
    assert(not IPC.AutoRetainer.GetMultiModeEnabled(),"Disable AutoRetainer multi-mode")
    N.VerifyInn()
    N.ResetStats()
    N.SampleQuickExplorations()
    local nextRetainerSample=os.time()+30
    N.InitializeHoH()
    if C.EnableFishing then IPC.AutoHook.SetPluginState(false) end
    S.started=true
    N.MuteGame()
    N.Log("Handler v"..N.VERSION.." started")
    N.Log("Inn territory: "..S.innTerritory)
    N.Log("Next fishing: "..N.FormatTime(N.NextFishing(os.time())))
    N.InitBreaks()
    while true do
        local now=os.time()
        if now>=nextRetainerSample then
            N.SampleQuickExplorations()
            nextRetainerSample=now+30
        end
        local fish=N.NextFishing(now)
        local fishBy=fish+C.FishingEnableBy
        local innTravel=N.AtInn() and 0 or C.InnTravelBudget
        local fishDeparture=fishBy-innTravel-C.SafetyBuffer
        local gate=N.NextGate(now,fishBy)
        N.LogGatePlan(gate)
        local gateDeadline=gate and gate.OutsideDeadline or math.huge
        local retainerFinish=now+innTravel+C.RetainerBudget+C.SafetyBuffer
        local hohTravel=N.Territory()==N.RUBY_SEA and 0 or C.HoHTravelBudget
        local hohFinish=now+hohTravel+C.HoHRunBudget+C.SafetyBuffer
        local hohDeadline=math.min(fishBy-C.InnTravelBudget,gateDeadline)
        local breakDeadline=math.min(fishDeparture,gate and gate.Latest or math.huge)-C.SafetyBuffer
        local B=N.breakState
        if not N.Free() or IPC.Lifestream.IsBusy() or N.ARBusy() or N.FishingRunning() or N.GateRunning() then
            N.Sleep(C.PollInterval)
        elseif C.EnableFishing and now>=fishDeparture then
            N.RunTimed(N.RunFishing,fish)
        elseif gate and now>=gate.Latest and now>=gate.ReadyAt then
            N.RunTimed(N.RunGate,gate)
        elseif C.EnableRetainers and now>=S.retainerRetryAt and retainerFinish<=math.min(fishBy,gateDeadline) and N.RetainersReady() then
            N.RunTimed(N.RunRetainers)
        elseif C.EnableFishing and now>=fish and not gate then
            N.RunTimed(N.RunFishing,fish)
        elseif C.EnableBreaks and B.pending and now+B.pending<=breakDeadline then
            N.TakeBreak()
        elseif C.EnableHoH and hohFinish<=hohDeadline then
            N.RunTimed(N.RunHoH)
        elseif gate and now>=gate.ReadyAt then
            N.RunTimed(N.RunGate,gate)
        elseif C.EnableFishing and now>=fish then
            N.RunTimed(N.RunFishing,fish)
        else
            N.Sleep(C.PollInterval)
        end
    end
end
