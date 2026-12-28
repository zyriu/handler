-- Anti-GM detection, emergency plugin stop, and user alert notifications.
-- Modeled after AutoFateGrind / AutoHuntGrinder's GmAlertWatcher (nearby OnlineStatus 1..3),
-- extended with GM chat channel detection (XivChatType 80..94) and Mordion Gaol (territory 176).
local N = assert(Handler, "Load core.lua first")
local C = N.CFG
local S = N.state

local GM_STATUS_MIN = 1
local GM_STATUS_MAX = 3
local GM_CHAT_MIN = 80 -- XivChatType.GmTell
local GM_CHAT_MAX = 94 -- XivChatType.GmNoviceNetwork
local MORDION_GAOL = 176
local CHAT_ALERT_COOLDOWN = 5

N.MORDION_GAOL = MORDION_GAOL
N.GM_ABORT = "__HANDLER_GM_ABORT__"

function N.IsGMAbort(err)
    return err == N.GM_ABORT or (type(err) == "string" and err:find(N.GM_ABORT, 1, true) ~= nil)
end

local G = {
    fired = false,
    pendingBeep = false,
    lastScanAt = -1,
    lastChatAlertAt = -1,
    lastEvent = nil,
}
N.gmState = G

function N.ResetGM()
    G.fired = false
    G.pendingBeep = false
    G.lastScanAt = -1
    G.lastChatAlertAt = -1
    G.lastEvent = nil
    S.gmTriggered = false
    S.gmEvent = nil
end

local function Clock()
    if N.GMClock then return N.GMClock() end
    local ok, t = pcall(os.clock)
    if ok and type(t) == "number" then return t end
    return os.time()
end

local function AnyGMActionEnabled()
    if not C.EnableGMAlert then return false end
    if C.GMAlertStopRun or C.GMAlertToast or C.GMAlertChat or C.GMAlertSound or C.GMAlertKillGame then
        return true
    end
    return type(C.GMAlertCommands) == "table" and #C.GMAlertCommands > 0
end

local function IsPlayerObject(obj)
    local ok, kind = pcall(function() return obj.ObjectKind end)
    if not ok or kind == nil then return false end
    local n = tonumber(kind)
    if n ~= nil then return n == 1 end
    local s = nil
    if (type(kind) == "userdata" or type(kind) == "table") and kind.ToString then
        local sok, str = pcall(function() return tostring(kind:ToString()) end)
        if sok and str then s = str end
    end
    s = s or tostring(kind)
    return s == "Pc" or s:match("^Pc:") ~= nil or s:match(":%s*1%s*$") ~= nil
end

local function ReadOnlineStatusId(obj)
    local ok, status = pcall(function() return obj.OnlineStatus end)
    if not ok or status == nil then return nil end
    local n = tonumber(status)
    if n ~= nil then return n end
    local rok, rowId = pcall(function() return status.RowId end)
    if rok and rowId ~= nil then return tonumber(rowId) end
    local iok, id = pcall(function() return status.Id end)
    if iok and id ~= nil then return tonumber(id) end
    return nil
end

local function ReadEntityKey(obj)
    local ok, id = pcall(function() return obj.EntityId end)
    if ok and id ~= nil then return "e:" .. tostring(id) end
    local gok, gid = pcall(function() return obj.GameObjectId end)
    if gok and gid ~= nil then return "g:" .. tostring(gid) end
    return nil
end

local function ReadObjectName(obj)
    local ok, name = pcall(function()
        local n = obj.Name
        if n == nil then return nil end
        if (type(n) == "userdata" or type(n) == "table") and n.TextValue ~= nil then
            return tostring(n.TextValue)
        end
        return tostring(n)
    end)
    if ok and name and name ~= "" then return name end
    return "Unknown"
end

local function ParseChatType(chatType)
    if chatType == nil then return nil, nil end
    local n = tonumber(chatType)
    local s = nil
    if (type(chatType) == "userdata" or type(chatType) == "table") and chatType.ToString then
        local ok, str = pcall(function() return tostring(chatType:ToString()) end)
        if ok and str then s = str end
    end
    s = s or tostring(chatType)
    if n == nil then
        n = tonumber(s:match(":%s*(%d+)%s*$"))
    end
    return n, s
end

local function IsGMChatType(chatType)
    local n, s = ParseChatType(chatType)
    if n ~= nil and n >= GM_CHAT_MIN and n <= GM_CHAT_MAX then
        return true, s or tostring(n)
    end
    if type(s) == "string" and s:match("^Gm%u") then
        return true, s
    end
    return false, s
end

function N.ExecuteChatCommand(cmd)
    if type(cmd) ~= "string" then return false end
    cmd = cmd:gsub("[%c]+", " "):match("^%s*(.-)%s*$")
    if cmd == "" or cmd:sub(1, 1) ~= "/" or #cmd > 500 then return false end

    -- Try Dalamud's command manager first (handles plugin commands like /autoretainer d, /xlkill).
    if Svc and Svc.Commands and Svc.Commands.ProcessCommand then
        local ok, handled = pcall(function() return Svc.Commands:ProcessCommand(cmd) end)
        if ok and handled == true then return true end
    end

    -- Fall back to ECommons.Automation.Chat.ExecuteCommand for native game commands (/logout, /echo).
    -- Scan all loaded assemblies so a stale/unloaded plugin's ECommons copy cannot block execution.
    if luanet and luanet.import_type then
        local ok, executed = pcall(function()
            local AppDomain = luanet.import_type("System.AppDomain")
            local Array = luanet.import_type("System.Array")
            local objType = N.FindType and N.FindType("System.Object", true)
            if not AppDomain or not Array or not objType then return false end
            local assemblies = AppDomain.CurrentDomain:GetAssemblies()
            for i = assemblies.Length - 1, 0, -1 do
                local chatType = assemblies[i]:GetType("ECommons.Automation.Chat")
                if chatType ~= nil then
                    local method = chatType:GetMethod("ExecuteCommand")
                    if method ~= nil then
                        local args = Array.CreateInstance(objType, 1)
                        args:SetValue(cmd, 0)
                        local invoked = pcall(function() method:Invoke(nil, args) end)
                        if invoked then return true end
                    end
                end
            end
            return false
        end)
        if ok and executed == true then return true end
    end

    return false
end

function N.FindNearbyGM()
    if not Svc or not Svc.Objects then return nil end
    local ok, lp = pcall(function() return Svc.Objects.LocalPlayer end)
    if not ok or lp == nil then
        lp = nil
        return nil
    end
    local lpKey = ReadEntityKey(lp)
    local found = nil
    pcall(function()
        for obj in luanet.each(Svc.Objects) do
            if obj ~= nil and obj ~= lp and IsPlayerObject(obj) then
                local key = ReadEntityKey(obj)
                if not (lpKey and key and key == lpKey) then
                    local statusId = ReadOnlineStatusId(obj)
                    if statusId and statusId >= GM_STATUS_MIN and statusId <= GM_STATUS_MAX then
                        local name = ReadObjectName(obj)
                        local label = name:match("^[Gg][Mm]%s") and name or ("GM " .. name)
                        found = {
                            kind = "nearby",
                            name = name,
                            statusId = statusId,
                            toast = label .. " is nearby!",
                            detail = string.format("%s is nearby (OnlineStatus %d)!", label, statusId),
                        }
                        break
                    end
                end
            end
        end
    end)
    lp = nil
    -- Release Dalamud game-object userdata on the main thread (mirrors hoh.lua).
    collectgarbage("collect")
    collectgarbage("collect")
    return found
end

function N.InMordionGaol()
    local ok, terr = pcall(N.Territory)
    return ok and tonumber(terr) == MORDION_GAOL
end

local function PlayBeeps(count, freqHz, durationMs)
    local n = math.max(1, math.min(3, math.floor(tonumber(count) or 1)))
    local freq = math.max(37, math.min(32767, math.floor(tonumber(freqHz) or 1000)))
    local dur = math.max(1, math.min(300, math.floor(tonumber(durationMs) or 200)))
    local maxBeeps = math.max(1, math.floor(600 / dur))
    if n > maxBeeps then n = maxBeeps end
    if not (luanet and luanet.import_type) then return false end
    local ok, Console = pcall(luanet.import_type, "System.Console")
    if not ok or not Console then return false end
    for _ = 1, n do
        local beepOk = pcall(function() Console.Beep(freq, dur) end)
        if not beepOk then return false end
    end
    return true
end

function N.EmergencyStopPlugins()
    -- Stop every automation plugin unconditionally on GM detection.
    pcall(function()
        if N.GateRunning and N.GateRunning() and N.GateStop and N.InvokeGateMethod then
            N.InvokeGateMethod(N.GateStop)
        end
        S.ownsGate = false
    end)
    if N.RestoreSaucySettings then pcall(N.RestoreSaucySettings) end
    if N.StopBigFish then pcall(N.StopBigFish) end
    pcall(function()
        if (N.plugins and N.plugins.autohook) or C.EnableFishing then
            if N.SetAutoHookOcean then N.SetAutoHookOcean(false) end
            if IPC and IPC.AutoHook and IPC.AutoHook.SetPluginState then
                IPC.AutoHook.SetPluginState(false)
            end
        end
    end)
    pcall(function()
        if IPC and IPC.Lifestream and IPC.Lifestream.IsBusy and IPC.Lifestream.IsBusy() and IPC.Lifestream.Abort then
            IPC.Lifestream.Abort()
        end
    end)
    pcall(function()
        if IPC and IPC.vnavmesh and IPC.vnavmesh.Stop then
            IPC.vnavmesh.Stop()
        end
        S.ownsBellPath = false
    end)
    if N.StopHoH then pcall(N.StopHoH) end
    if S.ownsCleanup and N.StopInventoryCleanup then pcall(N.StopInventoryCleanup) end
    pcall(function()
        if (N.plugins and N.plugins.autoretainer) or S.ownsAR then
            N.ExecuteChatCommand("/autoretainer d")
            S.ownsAR = false
        end
    end)
end

function N.FireGMAlert(event, fromCallback)
    if type(event) ~= "table" then
        event = { kind = "unknown", toast = "GM detected!", detail = tostring(event or "GM detected!") }
    end
    G.lastEvent = event
    S.gmEvent = event
    if N.stats then
        N.stats.gmAlerts = (N.stats.gmAlerts or 0) + 1
    end
    pcall(N.LogOnly, "GM ALERT: " .. tostring(event.detail))

    if C.GMAlertStopRun then
        S.gmTriggered = true
        S.stopping = true
        N.EmergencyStopPlugins()
        if N.Stop then pcall(N.Stop) end
    end

    if C.GMAlertSound and N.RestoreSound then
        pcall(N.RestoreSound)
    end

    if C.GMAlertToast and Svc and Svc.Toasts then
        local toastMsg = tostring(event.toast or event.detail)
        local ok = pcall(function()
            if Svc.Toasts.ShowError then
                Svc.Toasts:ShowError(toastMsg)
            else
                Svc.Toasts:ShowNormal(toastMsg, nil)
            end
        end)
        if not ok then
            pcall(function() Svc.Toasts:ShowNormal(toastMsg, nil) end)
        end
    end

    if C.GMAlertChat and Svc and Svc.Chat then
        local chatMsg = "[Handler] GM ALERT: " .. tostring(event.detail)
        local ok = pcall(function()
            if Svc.Chat.PrintError then
                Svc.Chat:PrintError(chatMsg)
            else
                Svc.Chat:Print(chatMsg)
            end
        end)
        if not ok then
            pcall(function() Svc.Chat:Print(chatMsg) end)
        end
    end

    if C.GMAlertSound then
        pcall(function()
            if System and System.FlashIcon then System.FlashIcon() end
        end)
        N.ExecuteChatCommand("/echo [Handler] " .. tostring(event.toast or "GM detected!") .. " <se.6>")
        if fromCallback then
            -- Never block FFXIV's chat callback thread with synchronous Console.Beep; defer to macro thread.
            G.pendingBeep = true
        else
            PlayBeeps(C.GMAlertBeepCount, C.GMAlertBeepFrequencyHz, C.GMAlertBeepDurationMs)
        end
    end

    if type(C.GMAlertCommands) == "table" then
        for _, cmd in ipairs(C.GMAlertCommands) do
            N.ExecuteChatCommand(cmd)
        end
    end

    if C.GMAlertKillGame then
        pcall(N.LogOnly, "GM alert: executing /xlkill")
        N.ExecuteChatCommand("/xlkill")
    end

    if not fromCallback and C.GMAlertStopRun then
        error(N.GM_ABORT, 0)
    end
end

function N.OnGMChat()
    if not AnyGMActionEnabled() then return false end
    local chatType = TriggerData and TriggerData.type
    local isGM, typeName = IsGMChatType(chatType)
    if not isGM then return false end

    local sender = TriggerData and TriggerData.sender
    if type(sender) ~= "string" then sender = nil end
    if sender then sender = sender:match("^%s*(.-)%s*$") end
    if sender == "" then sender = nil end

    local msg = TriggerData and TriggerData.message
    if type(msg) ~= "string" then msg = nil end
    local snippet = msg and (#msg > 120 and (msg:sub(1, 117) .. "...") or msg) or nil

    local toast = sender and ("GM message from " .. sender .. "!")
        or ("GM chat (" .. tostring(typeName) .. ") received!")
    local detail = "GM chat (" .. tostring(typeName) .. ")"
    if sender then detail = detail .. " from " .. sender end
    if snippet and snippet ~= "" then detail = detail .. ": " .. snippet end

    if S.gmTriggered and C.GMAlertStopRun then
        pcall(N.LogOnly, "Additional " .. detail)
        return true
    end

    local now = Clock()
    if not C.GMAlertStopRun and G.lastChatAlertAt >= 0 and (now - G.lastChatAlertAt) >= 0
        and (now - G.lastChatAlertAt) < CHAT_ALERT_COOLDOWN then
        pcall(N.LogOnly, "Additional " .. detail)
        return true
    end
    G.lastChatAlertAt = now
    G.fired = true

    N.FireGMAlert({
        kind = "chat",
        chatType = typeName,
        sender = sender,
        message = msg,
        toast = toast,
        detail = detail,
    }, true)
    return true
end

function N.CheckGM(force)
    if G.pendingBeep then
        G.pendingBeep = false
        if C.GMAlertSound then
            PlayBeeps(C.GMAlertBeepCount, C.GMAlertBeepFrequencyHz, C.GMAlertBeepDurationMs)
        end
    end
    if S.gmTriggered and C.GMAlertStopRun then
        error(N.GM_ABORT, 0)
    end
    if not AnyGMActionEnabled() then
        G.fired = false
        return false
    end

    local now = Clock()
    local interval = tonumber(C.GMScanInterval) or 0.5
    if not force and interval > 0 and G.lastScanAt >= 0
        and (now - G.lastScanAt) >= 0 and (now - G.lastScanAt) < interval then
        return false
    end
    G.lastScanAt = now

    local event = nil
    if N.InMordionGaol() then
        event = {
            kind = "gaol",
            territory = MORDION_GAOL,
            toast = "Entered Mordion Gaol!",
            detail = "Character entered Mordion Gaol (territory 176)!",
        }
    else
        event = N.FindNearbyGM()
    end

    if not event then
        G.fired = false
        return false
    end
    if G.fired then return true end
    G.fired = true
    N.FireGMAlert(event, false)
    return true
end
