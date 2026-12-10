-- Existing v1.6 rest system, kept separate from activity handlers.
local N=Handler
local C=N.CFG
local S=N.state
local B={active=0,pending=nil,target=nil}
N.breakState=B
local function Interval()
    if math.random(1,100)<=85 then return math.random(1200,2400) end
    return math.random(2700,3900)
end
local function Duration()
    local roll=math.random(1,100)
    if roll<=75 then return math.random(15,60) end
    if roll<=95 then return math.random(60,150) end
    return math.random(180,240)
end
function N.InitBreaks()
    B.active,B.pending,B.target=0,nil,Interval()
    if C.EnableBreaks then N.Log("First break after approximately "..math.floor(B.target/60).." minutes of activity") end
end
function N.RunTimed(fn,...)
    local started=os.time()
    fn(...)
    if not C.EnableBreaks then return end
    B.active=B.active+math.max(0,os.time()-started)
    if not B.pending and B.active>=B.target then
        B.pending=Duration()
        N.Log("Break due: "..B.pending.." seconds")
    end
end
function N.TakeBreak()
    if not B.pending then return end
    S.activity="Break"
    N.Log("Taking a "..B.pending.." second break")
    local started=os.time()
    local finish=started+B.pending
    S.breakStarted=started
    while os.time()<finish do
        if not N.Free() or N.ARBusy() or N.BellOccupied() or IPC.Lifestream.IsBusy() or N.FishingRunning() or N.GateRunning() then
            N.stats.breakSeconds=N.stats.breakSeconds+math.max(0,os.time()-started)
            S.breakStarted=nil
            B.pending=math.max(1,finish-os.time())
            S.activity="Idle"
            N.Log("Break interrupted; will resume later")
            return
        end
        N.Sleep(1)
    end
    N.stats.breakSeconds=N.stats.breakSeconds+math.max(0,os.time()-started)
    N.stats.breaks=N.stats.breaks+1
    S.breakStarted=nil
    B.active,B.pending,B.target=0,nil,Interval()
    S.activity="Idle"
    N.Log("Break finished")
    N.Log("Next break after approximately "..math.floor(B.target/60).." minutes of activity")
end
