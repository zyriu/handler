-- Session counters and end-of-run report.
local N = Handler
local QUICK_EXPLORATION = 395 -- RetainerTask row used by AutoRetainer
function N.ResetStats()
    N.stats = { start = os.time(), hohRuns=0, hohFound=0, hohDeaths=0,
        gateAttempts=0, gateEntered=0, gateFinished=0, gateMissed=0,
        airForce=0, windBlows=0, fishingAttempts=0, fishingEntered=0,
        fishingReturned=0, fishingMissed=0, quickExplorations=0,
        previousRetainerTasks=nil, retainerCountPartial=false,
        cleanupRuns=0, gmAlerts=0,
        bigFishAttempts=0, bigFishCaught=0, bigFishNames={}, gateMissReasons={},
        breaks=0, breakSeconds=0, reported=false }
end
function N.RecordGateMiss(reason)
    local s=N.stats
    s.gateMissed=s.gateMissed+1
    for _,entry in ipairs(s.gateMissReasons) do
        if entry.reason==reason then entry.count=entry.count+1; return end
    end
    s.gateMissReasons[#s.gateMissReasons+1]={reason=reason,count=1}
end
function N.RecordHoHResult(result, died)
    local s=N.stats
    s.hohRuns=s.hohRuns+1
    if result=="taken" then
        s.hohFound=s.hohFound+1
        if N.NoteHoardFound then N.NoteHoardFound() end
    end
    if died then s.hohDeaths=s.hohDeaths+1 end
end
local function ReadRetainerTasks()
    local cid=Svc.PlayerState.ContentId
    assert(cid and cid~=0,"Character ID unavailable")
    local data=IPC.AutoRetainer.GetOfflineCharacterData(cid)
    local tasks={}
    for retainer in luanet.each(data.RetainerData) do
        local task=assert(tonumber(retainer.VentureID),"Venture ID unavailable")
        local ends=assert(tonumber(retainer.VentureEndsAt),"Venture end time unavailable")
        tasks[tostring(retainer.RetainerID)]={id=task, ends=ends}
    end
    assert(next(tasks),"Retainer data unavailable")
    return tasks
end

function N.SampleQuickExplorations()
    if not N.CFG.EnableRetainers then return end
    local s=N.stats
    local ok,tasks=pcall(ReadRetainerTasks)
    if not ok then
        if not s.retainerCountPartial then N.LogOnly("Retainer count unavailable: "..tostring(tasks)) end
        s.retainerCountPartial=true
        return
    end
    local now=os.time()
    for id,previous in pairs(s.previousRetainerTasks or {}) do
        local current=tasks[id]
        if not current then
            s.retainerCountPartial=true
        elseif previous.id==QUICK_EXPLORATION and previous.ends>0 and previous.ends<=now
            and (current.id~=previous.id or current.ends>previous.ends) then
            s.quickExplorations=s.quickExplorations+1
        end
    end
    s.previousRetainerTasks=tasks
end
local function Duration(seconds)
    return string.format("%02d:%02d:%02d", math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60)
end
function N.Report()
    local s=N.stats
    if not s or s.reported then return end
    s.reported=true
    local elapsed=math.max(0,os.time()-s.start)
    N.SampleQuickExplorations()
    local quickCount=N.CFG.EnableRetainers and "unavailable" or "tracking disabled"
    if s.previousRetainerTasks then
        quickCount=tostring(s.quickExplorations)
        if s.retainerCountPartial then quickCount=quickCount.." (partial count)" end
    end
    local rate=s.hohRuns>0 and 100*s.hohFound/s.hohRuns or 0
    local perHour=elapsed>0 and s.hohFound*3600/elapsed or 0
    local lines={
        "===== SESSION REPORT =====",
        "Elapsed: "..Duration(elapsed),
        string.format("GATEs finished: %d (Air Force %d, Wind Blows %d); entered %d / %d attempts; missed %d",s.gateFinished,s.airForce,s.windBlows,s.gateEntered,s.gateAttempts,s.gateMissed),
        string.format("Fishing returned: %d; boarded %d / %d attempts; missed %d",s.fishingReturned,s.fishingEntered,s.fishingAttempts,s.fishingMissed),
        "Quick Explorations completed: "..quickCount,
        string.format("HoH: %d hoards / %d resolved runs (%.1f%%), %.1f hoards/h overall",s.hohFound,s.hohRuns,rate,perHour),
        string.format("Breaks: %d, time %s",s.breaks,Duration(s.breakSeconds))
    }
    if #s.gateMissReasons > 0 then
        local reasons={}
        for _,entry in ipairs(s.gateMissReasons) do reasons[#reasons+1]=entry.reason.." x"..entry.count end
        table.insert(lines,4,"GATE misses: "..table.concat(reasons,"; "))
    end
    if s.bigFishAttempts > 0 then
        local names=#s.bigFishNames>0 and " ("..table.concat(s.bigFishNames,", ")..")" or ""
        lines[#lines+1]=string.format("Big fish caught: %d in %d windows%s",s.bigFishCaught,s.bigFishAttempts,names)
    end
    if s.cleanupRuns > 0 then
        lines[#lines+1]=string.format("Inventory cleanup runs: %d",s.cleanupRuns)
    end
    if (s.gmAlerts or 0) > 0 then
        local reason = N.state and N.state.gmEvent and N.state.gmEvent.detail or nil
        if reason then
            lines[#lines+1]=string.format("GM alerts triggered: %d (%s)",s.gmAlerts,reason)
        else
            lines[#lines+1]=string.format("GM alerts triggered: %d",s.gmAlerts)
        end
    end
    if N.AchievementReportLines then
        for _,line in ipairs(N.AchievementReportLines()) do lines[#lines+1]=line end
    end
    lines[#lines+1]="GATE/fishing completion counts measure observed participation and return, not guaranteed rewards."
    for _,line in ipairs(lines) do pcall(N.LogOnly,line) end
    -- Direct chat printing avoids reliance on yields during OnStop.
    for _,line in ipairs(lines) do pcall(function() Svc.Chat:Print("[Handler] "..line) end) end
end
