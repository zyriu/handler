-- Saucy GATE prediction, scheduling and runner handoff.
local N=Handler
local C=N.CFG
local S=N.state

function N.PredictGate(slot)
    local x=slot & 0xffffffff
    local t=(x ~ (x << 11)) & 0xffffffff
    local roll=(t ~ (t >> 8)) % 100
    local minute=math.floor(slot/1200)%3
    if minute==0 then
        if roll<32 then return "AirForceOne" end
        if roll<65 then return "Cliffhanger" end
        return "LeapOfFaith"
    elseif minute==1 then
        if roll<45 then return "WindBlows" end
        if roll<78 then return "SliceIsRight" end
        return "AirForceOne"
    else
        if roll<12 then return "SliceIsRight" end
        if roll<25 then return "LeapOfFaith" end
        return "AirForceOne"
    end
end
function N.SupportedGate(name)
    return name=="AirForceOne" or name=="WindBlows"
end
function N.GateEntryDuration(name)
    return name=="AirForceOne" and C.AirForceEntry or C.WindEntry
end
function N.MakeGatePlan(now,slot,name,fishBy,travel)
    local approach=C.GateApproach
    local entryDeadline=slot+N.GateEntryDuration(name)-30
    local hardLatest=entryDeadline-travel-approach-C.SafetyBuffer
    if now>hardLatest then return nil end
    local readyAt=slot-travel-approach
    local latest=hardLatest
    local fishFinishBy=fishBy-C.InnTravelBudget-C.SafetyBuffer
    if name=="WindBlows" then
        readyAt=slot-travel-approach-C.WindLead
        latest=math.min(hardLatest,readyAt)
        if slot+C.WindEntry+C.WindDuration>fishFinishBy then return nil end
    else
        latest=math.min(hardLatest,fishFinishBy-C.AirForceDuration-travel-approach)
        if math.max(slot,now+travel+approach)+C.AirForceDuration>fishFinishBy then return nil end
        if now>latest then return nil end
    end
    if latest<readyAt then return nil end
    return {Slot=slot,Name=name,ReadyAt=readyAt,Latest=latest,HardLatest=hardLatest}
end
function N.NextGate(now,fishBy)
    if not C.EnableGates then return nil end
    local slot=math.floor(now/1200)*1200
    local travel=N.AtGoldSaucer() and 0 or C.SaucerTravel
    for i=0,12 do
        local candidate=slot+i*1200
        local name=N.PredictGate(candidate)
        if candidate>S.lastGate and N.SupportedGate(name) then
            local plan=N.MakeGatePlan(now,candidate,name,fishBy,travel)
            if plan then
                local outside=N.MakeGatePlan(now,candidate,name,fishBy,C.SaucerTravel)
                plan.OutsideDeadline=outside and outside.Latest or -math.huge
                return plan
            end
        end
    end
    return nil
end
function N.LogGatePlan(plan)
    local key=plan and (plan.Name..":"..plan.Slot) or "None"
    if key==S.previousGatePlan then return end
    S.previousGatePlan=key
    if plan then
        N.Log("Next GATE: "..plan.Name.." at "..N.FormatTime(plan.Slot).." | Departure by "..N.FormatTime(plan.Latest))
    elseif C.EnableGates then N.Log("No eligible GATE before fishing deadline") end
end
function N.ConfigureSaucyIdle()
    local plugin=N.FindType("Saucy.Saucy")
    local settings=plugin:GetProperty("C"):GetValue(nil).GoldSaucerGates
    local mode=settings:GetType():GetProperty("BetweenGates")
    local idleField=assert(mode.PropertyType:GetField("Idle"),"Installed Saucy version does not support Idle")
    mode:SetValue(settings,idleField:GetValue(nil))
    settings.RetainerBellTrips=false
end
local function PhaseOrStatus(status)
    local phase=N.GatePhase()
    if phase=="Waiting" or phase=="Bell" or phase=="Preparing" or phase=="Travel" or phase=="Joining" or phase=="Playing" or phase=="Resume" then
        return phase
    end
    -- Fallback for an English client if the private field has changed.
    local text=status:lower()
    if text:find("between gates",1,true) and not text:find("return",1,true) then return "Waiting" end
    if text:find("playing",1,true) then return "Playing" end
    if text:find("return",1,true) and text:find("gate",1,true) then return "Resume" end
    return nil
end
function N.RunGate(plan)
    S.activity="GATE"
    S.lastGate=plan.Slot
    local slot,name=plan.Slot,plan.Name
    local s=N.stats
    s.gateAttempts=s.gateAttempts+1
    local ok,err=pcall(N.ConfigureSaucyIdle)
    if not ok then
        s.gateMissed=s.gateMissed+1
        N.Log("Saucy Idle configuration failed: "..tostring(err))
        S.activity="Idle"
        return
    end
    N.Log("Saucy between-GATE mode set to Idle")
    N.Log("GATE: "..name.." at "..N.FormatTime(slot))
    N.GoToGoldSaucer()
    local entryDeadline=slot+N.GateEntryDuration(name)-30
    if os.time()>=entryDeadline then
        s.gateMissed=s.gateMissed+1
        N.Log("GATE entry missed")
        S.activity="Idle"
        return
    end
    while os.time()<slot-100 do N.Sleep(1) end
    N.Log("Starting Saucy GATE runner")
    local started,result=pcall(function() return N.GateStart:Invoke(nil,nil) end)
    if not started or result~=true then
        s.gateMissed=s.gateMissed+1
        N.Log("Saucy refused to start: "..tostring(result))
        S.activity="Idle"
        return
    end
    S.ownsGate=true
    local waitingStatus=N.GateStatus()
    local attempted,entered,finished=false,false,false
    local previousStatus=nil
    local timeout=math.max(slot,os.time())+C.GateTimeout
    while N.GateRunning() do
        local status=N.GateStatus()
        local phase=PhaseOrStatus(status)
        if status~=previousStatus then N.Log("Saucy status: "..status); previousStatus=status end
        if os.time()>=slot then
            if status~=waitingStatus or (phase and phase~="Waiting") then attempted=true end
            if not entered and (phase=="Playing" or phase=="Resume" or (name=="AirForceOne" and Player.IsInDuty)) then
                entered=true
                s.gateEntered=s.gateEntered+1
            end
            if entered and phase=="Resume" then finished=true end
            local waiting=(phase=="Waiting") or (not phase and status==waitingStatus)
            if attempted and waiting and N.Free() then
                if entered then finished=true end
                break
            end
            if not attempted and os.time()>=entryDeadline then
                N.Log("GATE entry window expired")
                break
            end
        end
        if os.time()>=timeout then
            N.Log("GATE runner timed out")
            break
        end
        N.Sleep(1)
    end
    if N.GateRunning() then N.GateStop:Invoke(nil,nil) end
    S.ownsGate=false
    N.WaitUntil(N.Free,120,"GATE exit")
    if entered and finished then
        s.gateFinished=s.gateFinished+1
        if name=="AirForceOne" then s.airForce=s.airForce+1 else s.windBlows=s.windBlows+1 end
        N.Log("GATE participation finished: "..name)
    else
        s.gateMissed=s.gateMissed+1
        N.Log("GATE completion not confirmed: "..name)
    end
    S.activity="Idle"
end
