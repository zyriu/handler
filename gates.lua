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
function N.MakeGatePlan(now, slot, name, travel)
    local latest = slot + N.GateEntryDuration(name) - 30 - travel - C.GateApproach - C.SafetyBuffer
    if now > latest then return nil end
    local approach = C.GateApproach + (name == "WindBlows" and C.WindLead or 0)
    return {
        Slot = slot, Name = name, Latest = latest,
        ReadyAt = slot - travel - approach,
        ReserveAt = slot - C.SaucerTravel - approach,
        EndsBy = slot + N.GateEntryDuration(name) + C.GateDuration,
    }
end

function N.NextGate(now)
    if not C.EnableGates then return nil end
    local slot = math.floor(now / 1200) * 1200
    local travel = N.AtGoldSaucer() and 0 or C.SaucerTravel
    for i = 0, 12 do
        local candidate = slot + i * 1200
        local name = N.PredictGate(candidate)
        if candidate > S.lastGate and N.SupportedGate(name) then
            local plan = N.MakeGatePlan(now, candidate, name, travel)
            if plan then return plan end
        end
    end
end

-- True when GATEs are enabled and an upcoming (or just-started) unsupported GATE
-- (e.g. SliceIsRight, Cliffhanger, LeapOfFaith) precedes the next supported GATE.
function N.HasSkippedGateWindow(now)
    if not C.EnableGates then return false end
    local slot = math.floor(now / 1200) * 1200
    local travel = N.AtGoldSaucer() and 0 or C.SaucerTravel
    for i = 0, 12 do
        local candidate = slot + i * 1200
        if candidate > S.lastGate then
            local name = N.PredictGate(candidate)
            if N.SupportedGate(name) then
                local plan = N.MakeGatePlan(now, candidate, name, travel)
                if plan then return false end
            elseif candidate >= now - 60 then
                return true
            end
        end
    end
    return false
end

function N.LogGatePlan(plan)
    local key=plan and (plan.Name..":"..plan.Slot) or "None"
    if key==S.previousGatePlan then return end
    S.previousGatePlan=key
    if plan then
        N.Log("Next GATE: "..plan.Name.." at "..N.FormatTime(plan.Slot).." | Departure by "..N.FormatTime(plan.Latest))
    elseif C.EnableGates then N.Log("No upcoming supported GATE") end
end

function N.PlanGate(now)
    local plan = N.NextGate(now)
    N.LogGatePlan(plan)
    return plan
end
local function CreateEmptyList(listType)
    local Array = luanet.import_type("System.Array")
    local emptyTypes = Array.CreateInstance(N.FindType("System.Type"), 0)
    local ctor = assert(listType:GetConstructor(emptyTypes), "BetweenGatesGames list constructor unavailable")
    local emptyArgs = Array.CreateInstance(N.FindType("System.Object"), 0)
    return assert(ctor:Invoke(emptyArgs), "Failed to instantiate empty BetweenGatesGames list")
end

function N.RestoreSaucySettings()
    local saved = S.saucySaved
    if not saved then return end
    S.saucySaved = nil
    local settings = saved.settings
    if not settings then return end
    local function restore(prop, value)
        if not prop then return end
        local ok, err = pcall(function() prop:SetValue(settings, value) end)
        if not ok then
            N.LogOnly("Saucy setting restore failed: " .. tostring(err))
        end
    end
    restore(saved.gamesProp, saved.games)
    restore(saved.modeProp, saved.mode)
    restore(saved.bellProp, saved.bell)
    restore(saved.tourneyProp, saved.tourney)
end

function N.ConfigureSaucyIdle()
    local plugin = N.SaucyPluginType or N.FindType("Saucy.Saucy")
    local cfg = assert(plugin:GetProperty("C"):GetValue(nil), "Saucy configuration unavailable")
    local settings = assert(cfg.GoldSaucerGates, "Saucy GATE settings unavailable")
    local settingsType = settings:GetType()
    local saved = S.saucySaved or { settings = settings }
    S.saucySaved = saved

    local gamesProp = settingsType:GetProperty("BetweenGatesGames")
    if gamesProp then
        local currentGames = gamesProp:GetValue(settings)
        if currentGames ~= nil and currentGames.Count > 0 then
            local emptyList = CreateEmptyList(gamesProp.PropertyType)
            gamesProp:SetValue(settings, emptyList)
            if not saved.gamesProp then
                saved.gamesProp = gamesProp
                saved.games = currentGames
            end
        end
    end

    local modeProp = settingsType:GetProperty("BetweenGates")
    if modeProp then
        local idleField = modeProp.PropertyType:GetField("Idle")
        if not gamesProp then
            assert(idleField, "Installed Saucy version does not support Idle")
        end
        if idleField then
            local idleVal = idleField:GetValue(nil)
            local currentMode = modeProp:GetValue(settings)
            if tostring(currentMode) ~= tostring(idleVal) then
                modeProp:SetValue(settings, idleVal)
                if not saved.modeProp then
                    saved.modeProp = modeProp
                    saved.mode = currentMode
                end
            end
        end
    elseif not gamesProp then
        error("Installed Saucy version does not support Idle mode")
    end

    local bellProp = settingsType:GetProperty("RetainerBellTrips")
    if bellProp and bellProp:GetValue(settings) == true then
        bellProp:SetValue(settings, false)
        if not saved.bellProp then
            saved.bellProp = bellProp
            saved.bell = true
        end
    end

    local tourneyProp = settingsType:GetProperty("JoinOpenTournaments")
    if tourneyProp and tourneyProp:GetValue(settings) == true then
        tourneyProp:SetValue(settings, false)
        if not saved.tourneyProp then
            saved.tourneyProp = tourneyProp
            saved.tourney = true
        end
    end
end
local SAUCY_GATE_NAMES={AirForceOne="AirForceOne",WindBlows="AnyWayTheWindBlows"}
-- Whether Saucy's own settings allow this GATE; nil when the installed version does not say.
function N.SaucyPlays(name)
    local ok,chosen=pcall(function()
        local method=N.GateType:GetMethod("IsChosen")
        local Array=luanet.import_type("System.Array")
        local args=Array.CreateInstance(N.FindType("System.Object"),1)
        local gateType=nil
        for parameter in luanet.each(method:GetParameters()) do gateType=parameter.ParameterType end
        args:SetValue(luanet.import_type("System.Enum").Parse(gateType,SAUCY_GATE_NAMES[name]),0)
        return method:Invoke(nil,args)
    end)
    if ok and type(chosen)=="boolean" then return chosen end
    return nil
end
local function VersionOf(plugin) return plugin.." "..((N.pluginVersions or {})[plugin:lower()] or "?") end
local function PhaseOrStatus(status)
    local phase=N.GatePhase()
    -- Retainer, VIP card and spare card trips happen between GATEs and end in Waiting too.
    if phase=="Bell" or phase=="Cards" or phase=="VipCard" then return "Errand" end
    if phase=="Waiting" or phase=="Preparing" or phase=="Travel" or phase=="Joining" or phase=="Playing" or phase=="Tournament" or phase=="Resume" then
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
    local ok,err=pcall(function()
        if N.plugins and N.plugins.saucy then N.ResolveSaucy() end
        N.ConfigureSaucyIdle()
    end)
    if not ok then
        N.RestoreSaucySettings()
        N.RecordGateMiss("Saucy configuration failed")
        N.Log("Saucy Idle configuration failed: "..tostring(err))
        S.activity="Idle"
        return
    end
    if N.SaucyPlays(name)==false then
        N.RestoreSaucySettings()
        N.RecordGateMiss(name.." is off in Saucy")
        N.Log(name.." is turned off in Saucy, or its automatic movement is; skipping this GATE")
        S.activity="Idle"
        return
    end
    N.Log("Saucy between-GATE mode set to Idle")
    N.Log("GATE: "..name.." at "..N.FormatTime(slot))
    if not N.GoToGoldSaucer(true) then
        N.RestoreSaucySettings()
        N.RecordGateMiss("Gold Saucer not reached")
        N.Log("Could not reach Gold Saucer for GATE")
        S.activity="Idle"
        return
    end
    local entryDeadline=slot+N.GateEntryDuration(name)-30
    if os.time()>=entryDeadline then
        N.RestoreSaucySettings()
        N.RecordGateMiss("arrived too late")
        N.Log("GATE entry missed")
        S.activity="Idle"
        return
    end
    while os.time()<slot-100 do N.Sleep(1) end
    N.Log("Starting Saucy GATE runner")
    local started,result=pcall(N.InvokeGateMethod, N.GateStart)
    if not started or result~=true then
        N.RestoreSaucySettings()
        N.RecordGateMiss(started and "Saucy refused to start" or "Saucy start call failed")
        if not started then
            N.Log("Saucy start call failed: "..tostring(result))
        else
            N.Log("Saucy refused to start ("..VersionOf("Saucy")..", "..VersionOf("MappingTheRealm")
                .."). Saucy's chat message gives the reason; Saucy 2.3 needs MappingTheRealm 2.0 or newer")
        end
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
            -- Saucy has several texts for Waiting, so the text only counts when the phase is unknown.
            if phase then
                if phase~="Waiting" and phase~="Errand" then attempted=true end
            elseif status~=waitingStatus then
                attempted=true
            end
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
    if N.GateRunning() then
        local stopped, stopErr = pcall(N.InvokeGateMethod, N.GateStop)
        if not stopped then
            N.Log("Saucy stop call failed: " .. tostring(stopErr))
        end
    end
    if not N.GateRunning() then
        S.ownsGate = false
        N.RestoreSaucySettings()
    end
    N.WaitUntil(N.Free,120,"GATE exit")
    if entered and finished then
        s.gateFinished=s.gateFinished+1
        if name=="AirForceOne" then s.airForce=s.airForce+1 else s.windBlows=s.windBlows+1 end
        N.Log("GATE participation finished: "..name)
    else
        N.RecordGateMiss(entered and "completion not confirmed" or attempted and "Saucy could not enter" or "Saucy never left for the GATE")
        N.Log("GATE completion not confirmed: "..name)
    end
    S.activity="Idle"
end
