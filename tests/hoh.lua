-- Run with the path to an empty temporary directory for the test tally.
local temp = assert(arg[1], "Expected a temporary directory for simulated SND data")
local file = assert(io.open("Handler.lua"))
local launcher = file:read("*a")
file:close()
local metadata = assert(launcher:match("%[%[SND Metadata%]%](.-)%[%[End Metadata%]%]"), "Missing SND metadata")
assert(metadata:match("\ndependencies:[ \t]*%[%][ \t]*\r?\n"), "Expected self-contained Handler.lua with no remote dependencies")
HANDLER_NO_AUTOSTART = true
assert(load(launcher, "@Handler.lua"))()
HANDLER_NO_AUTOSTART = nil
assert(type(Handler.RunHoH) == "function" and type(Handler.RunInventoryCleanup) == "function")
local H = Handler
local log = {}
H.Log = function(s) log[#log+1] = s end
H.InitializeHoH()
assert(not H.CFG.EnableHoH and #log == 1)
H.InitializeHoH()
assert(#log == 1)
H.CFG.EnableHoH = true
local dd = { IsActive=false, CurrentRoomIndex=0, Pomanders={{ ItemId=14, Count=1, Slot=2 }} }
local pos = {X=0, Y=0, Z=0}
local npc = {BaseId=1025846, Name={TextValue="Kyusei"}, Position=pos}
local playerObject = {CurrentHp=100, Position=pos}
Svc = { Objects = {npc, LocalPlayer=playerObject}, ClientState={TerritoryType=613},
        PluginInterface={ConfigDirectory={FullName=temp..package.config:sub(1,1)}} }
local muted = false
Svc.GameConfig={System={GetBool=function() return muted end, Set=function(_, _, v) muted=v end}}
Player = {Job={Id=19}, Available=true, IsBusy=false, IsInDuty=false}
Entity = {Player={Position=pos}, GetEntityByName=function() return {SetAsTarget=function() end, Interact=function() end} end}
Addons = {GetAddon=function() return {Ready=true} end}
local cfg = {}
Config = { GetInt=function(k,f) return cfg[k] or f end, GetBool=function(k,f) if cfg[k] ~= nil then return cfg[k] end return f end,
           Set=function(k,v) cfg[k]=v end }
luanet = {each=function(t) local i=0; return function() i=i+1; return t[i] end end,
          import_type=function(name) if name == "System.Numerics.Vector3" then return function(x,y,z) return {X=x,Y=y,Z=z} end end end}
local stops, entries, leaves, intuitions = 0,0,0,0
IPC={vnavmesh={Stop=function() stops=stops+1 end, IsRunning=function() return false end, PathfindAndMoveTo=function() end, PathfindInProgress=function() return false end}}
InstancedContent = {DeepDungeon=dd, CanLeaveCurrentContent=function() return true end,
    LeaveCurrentContent=function() leaves=leaves+1; Player.IsInDuty=false; dd.IsActive=false end}
local getHoard = false
function dd:GetPomanderCount(i) return i==14 and 1 or 0 end
function dd:UsePomander(slot)
    assert(slot==2)
    intuitions=intuitions+1
    TriggerData={message=getHoard and "You sense the Accursed Hoard calling you" or "You do not sense the call of the Accursed Hoard"}
    OnChatMessage()
    if getHoard then
        Svc.Objects[2]={BaseId=0x1EA1F6, Name={TextValue="Marker"}, Position=pos}
        TriggerData.message="You discover a piece of the Accursed Hoard"
        OnChatMessage()
    end
end
function yield(cmd)
    if cmd=="/click ContentsFinderConfirm Commence" then
        entries=entries+1; Player.IsInDuty=true; dd.IsActive=true
    else
        assert(cmd == '/ac "Sprint"' or cmd:match("^/wait ") or cmd:match("^/callback DeepDungeon"),cmd)
    end
end
local delays = {}
H.Sleep=function(t) delays[#delays+1]=t end
H.InitializeHoH()
assert(H.CFG.EnableHoH)
H.ResetStats()
local setups, tallyReads = 0, 0
debug.sethook(function()
    local info = debug.getinfo(2, "nS")
    if info.short_src ~= "Handler.lua" and info.short_src ~= "hoh.lua" then return end
    if info.name == "CreateHoHSession" then setups = setups + 1 end
    if info.name == "LoadTally" then tallyReads = tallyReads + 1 end
end, "c")
H.RunHoH()
getHoard = true
H.RunHoH()
getHoard = false
Svc.Objects[2] = nil
H.RunHoH()
debug.sethook()
assert(entries == 3 and leaves == 3 and intuitions == 3 and stops == 3)
assert(setups == 1 and tallyReads == 3, "Repeated setup or reporting reads")
assert(H.stats.hohRuns == 3 and H.stats.hohFound == 1)
assert(H.state.activity == "Idle" and #delays == 12)
for i,key in ipairs({"EntryMenu","SaveSlot","Commence","Intuition"}) do
    local range = H.CFG.HoHActionDelays[key]
    assert(delays[i] >= range[1] and delays[i] <= range[2])
    H.CFG.HoHActionDelays[key] = {0,0}
end

-- Start a separate Sixth Sense session. An empty floor does not reuse a previous find.
H.CFG.SixthSense = true
H.InitializeHoH()
H.RunHoH()
assert(entries == 4 and leaves == 4 and intuitions == 3 and #delays == 12)
assert(H.stats.hohRuns == 4 and H.stats.hohFound == 1)
-- An achievement stop outside the duty prevents another entry.
H.CFG.EnableHoH = false
H.RunHoH()
assert(H.stats.hohRuns == 4 and entries == 4)

-- One confirmed find advances the current character's in-memory tracker exactly once.
H.CFG.EnableHoH, H.CFG.SixthSense, getHoard = true, false, true
H.achievements.hoard = { forTheHoard = { current = 0, nextTarget = 1 } }
H.InitializeHoH()
H.RunHoH()
assert(H.CFG.EnableHoH and entries == 5 and H.GetHoardGoal().forTheHoard.current == 1)

-- Stop after finding a hoard but before completing the exit. The final report runs once.
H.CFG.EnableHoH, H.CFG.SixthSense = true, false
getHoard = true
H.InitializeHoH()
H.state.started, H.state.muted, muted = true, true, true
H.plugins = {vnavmesh = true}
H.CFG.EnableFishing, H.CFG.EnableRetainers = false, false
local reports = 0
H.Report = function() reports = reports + 1 end
H.LogOnly = function() end
InstancedContent.LeaveCurrentContent = function() coroutine.yield("leaving") end
local co = coroutine.create(H.RunHoH)
local ok, stage = coroutine.resume(co)
assert(ok and stage == "leaving", tostring(stage))
assert(H.GetHoardGoal().forTheHoard.current == 2 and H.stats.hohFound == 3 and H.stats.hohRuns == 6)
local before = stops
OnStop()
OnStop()
assert(stops == before + 1 and reports == 1 and not muted and not H.state.started)
assert(coroutine.close(co))
print("HoH session reuse, tally I/O, per-floor outcomes, Sixth Sense, goal retirement and mid-exit stop passed.")
