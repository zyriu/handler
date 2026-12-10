-- In-memory integration of HeyKupo HoH v1.4.5. The upstream file remains unmodified.
-- https://github.com/HeyKupo/GetItDoneKupo/blob/v1.4.5/HoH/hoh_hoard.lua
local N=Handler
local C=N.CFG
local S=N.state

local function ReadSource(path)
    local file=io.open(path,"rb")
    if not file then return nil end
    local head=file:read(4096) or ""
    if not head:find("version: 1.4.5",1,true) or not head:find("function HoH_Main()",1,true) then
        file:close(); return nil
    end
    file:seek("set",0)
    local source=file:read("*a")
    file:close()
    return source
end
local function LocateSource()
    local root=Svc.PluginInterface.ConfigDirectory.FullName
    -- Optional explicit local source, useful if SND's cache layout changes.
    local manual=ReadSource(root.."\\Handler-hoh-v1.4.5.lua")
        or ReadSource(root.."\\NightFarm-hoh-v1.4.5.lua")
    if manual then return manual end
    local Directory=luanet.import_type("System.IO.Directory")
    if not Directory then
        luanet.load_assembly("System.IO.FileSystem")
        Directory=luanet.import_type("System.IO.Directory")
    end
    assert(Directory,"Directory API unavailable")
    local files=Directory.GetFiles(root.."\\cache\\dependencies","*.cache")
    for i=0,files.Length-1 do
        local source=ReadSource(files[i])
        if source then return source end
    end
    error("Pinned HoH v1.4.5 not found in SND dependency cache")
end

-- Exact-once replacement: do not silently apply against an incompatible upstream version.
function N.PatchHoHSource(source)
    source=source:gsub("\r\n","\n"):gsub("^\239\187\191","")
    local function Replace(anchor,replacement)
        local first,last=source:find(anchor,1,true)
        assert(first,"HoH patch anchor missing: "..anchor)
        assert(not source:find(anchor,last+1,true),"Duplicate HoH patch anchor: "..anchor)
        source=source:sub(1,first-1)..replacement..source:sub(last+1)
    end
    local function InsertDelay(anchor,min,max)
        Replace(anchor,string.format('    yield("/wait " .. tostring(math.random(%d, %d) / 100))\n',min,max)..anchor)
    end
    Replace('local MAX_RUNS         = CfgInt("Runs", 100)', 'local MAX_RUNS         = 1')
    -- The scheduler, not the upstream session, controls the outer loop.
    Replace('local function LogI(msg) Dalamud.Log("[HoH] " .. msg) end', [[local function LogI(msg)
    local text=tostring(msg):lower()
    if not Handler.CFG.QuietHoH or text:find("warning",1,true) or text:find("error",1,true) or text:find("failed",1,true) or text:find("timeout",1,true) then
        Dalamud.Log("[HoH] " .. tostring(msg))
    end
end]])
    Replace('local function LogD(msg) Dalamud.LogDebug("[HoH] " .. msg) end', 'local function LogD(msg) if not Handler.CFG.QuietHoH then Dalamud.LogDebug("[HoH] " .. msg) end end')
    Replace('local function Say(text)\n', 'local function Say(text)\n    if Handler.CFG.QuietHoH then return end\n')
    -- Retain the v1.7 action waits; leave combat/retry timing unchanged.
    InsertDelay('    yield(MENU_ENTER_CMD)',15,40)
    InsertDelay('    yield(SAVE_SLOT_CMD)',20,50)
    InsertDelay('    yield("/click ContentsFinderConfirm Commence")',15,40)
    InsertDelay('    local intuitionBefore = DDX.PomCount(POM.intuition)\n    UseIntuition()',15,55)
    -- A successful find is counted as soon as the upstream attempt resolves,
    -- even if Handler is stopped while leaving the floor.
    Replace('    HC.runs = i\n','    HC.runs = i\n    Handler.RecordHoHResult(result, diedInRun)\n')
    Replace('        if not diedInRun then CountDeath(tallyTerr) end','        if not diedInRun then CountDeath(tallyTerr); Handler.stats.hohDeaths = Handler.stats.hohDeaths + 1 end')
    return source
end
function N.InitializeHoH()
    if not C.EnableHoH then return end
    local ok,err=pcall(function()
        local source=N.PatchHoHSource(LocateSource())
        local chunk,message=load(source,"@Handler-HoH")
        assert(chunk,message)
        chunk()
        assert(type(HoH_Main)=="function","HoH_Main unavailable")
    end)
    if not ok then
        -- An unpatched HoH library defaults to 100 runs. Never fall back to it.
        C.EnableHoH=false
        N.Log("HoH disabled for this session: "..tostring(err))
        N.Log("Other activities remain available; see README for HoH source fallback")
        return
    end
    N.Log("HoH v1.4.5 integration loaded (one attempt, quiet logging, session tracking)")
end
function N.OnChatMessage()
    local msg=TriggerData and TriggerData.message
    if S.activity=="HoH" and HoH_OnChat~=nil then HoH_OnChat(msg) end
end
function N.RunHoH()
    S.activity="HoH"
    HOH_SENSE=nil
    HOH_DISCOVERED=false
    local runs=N.stats.hohRuns
    HoH_Main()
    N.WaitUntil(N.Free,60,"HoH exit")
    if N.stats.hohRuns==runs then
        -- E.g. the upstream macro declined entry or stopped on an achievement.
        C.EnableHoH=false
        N.Log("HoH returned without an attempt; disabling HoH for this session")
    end
    S.activity="Idle"
end
