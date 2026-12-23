-- AutoRetainer handoff: the bell list can disappear while a venture is being collected.
local N=Handler
local C=N.CFG
local S=N.state

local function TryOpenBell()
    for attempt=1,3 do
        if N.BellSessionActive() or not N.RetainersReady() then return true end
        local bell=Entity.GetEntityByName("Summoning Bell")
        if not bell then return false end
        bell:SetAsTarget()
        N.Sleep(0.3)
        if N.BellSessionActive() or not N.RetainersReady() then return true end
        bell:Interact()
        for i=1,15 do
            if N.BellSessionActive() or not N.RetainersReady() then return true end
            N.Sleep(0.2)
        end
    end
    return N.BellSessionActive() or not N.RetainersReady()
end

local function ApproachBell()
    N.Log("Moving closer to summoning bell")
    N.WaitUntil(function() return IPC.vnavmesh.IsReady() or N.BellSessionActive() end,60,"Navmesh loading")
    if N.BellSessionActive() or not N.RetainersReady() then return end
    local bell=Entity.GetEntityByName("Summoning Bell")
    if not bell then return end
    local V3=luanet.import_type("System.Numerics.Vector3")
    local p,b=Entity.Player.Position,bell.Position
    local dx,dz=p.X-b.X,p.Z-b.Z
    local dist=math.sqrt(dx*dx+dz*dz)
    if dist<=0.1 then return end
    local destination=V3(b.X+dx/dist*1.5,b.Y,b.Z+dz/dist*1.5)
    local point=IPC.vnavmesh.NearestPoint(destination,3,3)
    if not IPC.vnavmesh.PathfindAndMoveTo(point or destination,false) then return end
    S.ownsBellPath=true
    N.Sleep(1)
    local deadline=os.time()+20
    while os.time()<deadline do
        if N.BellSessionActive() then break end
        if not IPC.vnavmesh.IsRunning() and not IPC.vnavmesh.PathfindInProgress() then break end
        N.Sleep(0.5)
    end
    IPC.vnavmesh.Stop()
    S.ownsBellPath=false
    N.Sleep(0.5)
end

function N.PlanRetainers(now)
    if now < S.retainerRetryAt or not N.RetainersReady() then return nil end
    local travel = N.AtInn() and 0 or C.InnTravelBudget
    return { Duration = travel + C.RetainerBudget }
end

function N.RunRetainers(plan)
    S.activity="Retainers"
    N.SampleQuickExplorations()
    if not N.AtInn() and not N.ReturnToInn(true) then
        N.Log("Could not return to inn for retainers; retry in 5 min")
        S.retainerRetryAt=os.time()+C.RetainerRetry
        S.activity="Idle"
        return
    end
    local sawReady = N.RetainersReady() == true
    if not sawReady and not N.BellSessionActive() then
        S.activity="Idle"
        return
    end
    S.ownsAR=true
    N.Log("Collecting retainers")
    if not TryOpenBell() then
        ApproachBell()
        TryOpenBell()
    end
    if not N.BellSessionActive() and N.RetainersReady() then
        N.Log("Could not access bell; retry in 5 min")
        S.retainerRetryAt=os.time()+C.RetainerRetry
        S.ownsAR=false
        S.activity="Idle"
        return
    end
    N.Log("Retainer session detected")
    local enableSent,busySeen,stable=false,false,0
    local deadline=os.time()+C.RetainerTimeout
    while os.time()<deadline do
        local busy,ready=N.ARBusy(),N.RetainersReady()
        if ready then sawReady=true end
        if busy then
            if not busySeen then busySeen=true; N.Log("AutoRetainer processing") end
            stable=0
        elseif not ready then
            stable=stable+1
            if stable>=3 then break end
        else
            stable=0
            if N.BellOpen() and not enableSent and not busySeen then
                yield("/autoretainer e")
                enableSent=true
                N.Log("AutoRetainer manually enabled")
            end
            if not N.BellSessionActive() then N.Log("Retainer session ended"); break end
        end
        N.Sleep(1)
    end
    if N.ARBusy() then
        N.Log("AutoRetainer still busy; waiting")
        N.WaitUntil(function() return not N.ARBusy() end,180,"AutoRetainer finishing")
    end
    yield("/autoretainer d")
    N.Sleep(1)
    if N.BellOpen() and not N.ARBusy() then
        yield("/callback RetainerList true -1")
        N.Sleep(1)
    end
    N.WaitUntil(function() return N.Free() and not N.BellOccupied() and not N.ARBusy() end,30,"Retainer session exit")
    N.Sleep(1)
    S.ownsAR=false
    local cleared=N.RetainersReady() == false
    N.SampleQuickExplorations()
    if cleared then
        N.Log("All retainers collected")
        S.retainerRetryAt=os.time()+15
        if sawReady and C.EnableInventoryCleanup and N.RunInventoryCleanup then
            N.RunInventoryCleanup(plan and plan.Deadline)
        end
    else
        N.Log("Retainers still ready; retry in 5 min")
        S.retainerRetryAt=os.time()+C.RetainerRetry
    end
    S.activity="Idle"
end
