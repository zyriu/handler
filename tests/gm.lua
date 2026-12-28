-- Run from the repository root with Lua 5.4.
local function makeEnv(settings)
    local env = setmetatable({}, { __index = _G })
    local now, clock = 1000, 10.0
    env.os = setmetatable({
        time = function() return now end,
        clock = function() return clock end,
    }, { __index = os })
    settings = settings or {}
    local function getSetting(key, fallback)
        if settings[key] ~= nil then return settings[key] end
        return fallback
    end
    env.Config = {
        GetBool = getSetting, GetInt = getSetting, GetString = getSetting,
        Exists = function(k) return settings[k] ~= nil end,
    }
    local events = {
        toasts = {}, chats = {}, commands = {}, beeps = {}, flashes = 0,
        vnavStops = 0, autoHookStates = {}, gateStops = 0, hohStops = 0, cleanupStops = 0,
        logs = {},
    }
    local localPlayer = { EntityId = 100, ObjectKind = 1, OnlineStatus = { RowId = 0 }, Name = { TextValue = "Self" } }
    env.Svc = {
        Objects = { LocalPlayer = localPlayer, [1] = localPlayer },
        ClientState = { TerritoryType = 613 },
        PluginInterface = { ConfigDirectory = { FullName = "." }, InstalledPlugins = {
            { IsLoaded = true, InternalName = "vnavmesh" },
            { IsLoaded = true, InternalName = "AutoHook" },
            { IsLoaded = true, InternalName = "AutoRetainer" },
            { IsLoaded = true, InternalName = "Saucy" },
            { IsLoaded = true, InternalName = "MappingTheRealm" },
            { IsLoaded = true, InternalName = "Lifestream" },
        } },
        Toasts = {
            ShowError = function(_, msg) events.toasts[#events.toasts + 1] = "err:" .. msg end,
            ShowNormal = function(_, msg) events.toasts[#events.toasts + 1] = "norm:" .. msg end,
        },
        Chat = {
            PrintError = function(_, msg) events.chats[#events.chats + 1] = "err:" .. msg end,
            Print = function(_, msg) events.chats[#events.chats + 1] = "msg:" .. msg end,
        },
        Commands = {
            ProcessCommand = function(_, cmd) events.commands[#events.commands + 1] = cmd; return true end,
        },
        GameConfig = {
            System = {
                GetBool = function() return false end,
                Set = function() end,
            },
        },
    }
    env.System = {
        FlashIcon = function() events.flashes = events.flashes + 1 end,
    }
    env.Player = { Available = true, IsBusy = false, IsInDuty = false }
    env.IPC = {
        vnavmesh = { Stop = function() events.vnavStops = events.vnavStops + 1 end },
        AutoHook = { SetPluginState = function(v) events.autoHookStates[#events.autoHookStates + 1] = v end },
        AutoRetainer = {
            IsBusy = function() return false end,
            GetMultiModeEnabled = function() return false end,
            AreAnyRetainersAvailableForCurrentChara = function() return false end,
        },
        Lifestream = { IsBusy = function() return false end },
    }
    env.InstancedContent = { DeepDungeon = { IsActive = false } }
    env.luanet = {
        each = function(items)
            local i = 0
            return function() i = i + 1; return items[i] end
        end,
        import_type = function(name)
            if name == "System.Console" then
                return {
                    Beep = function(freq, dur)
                        events.beeps[#events.beeps + 1] = { freq = freq, dur = dur }
                    end,
                }
            end
            error("Unexpected import_type: " .. tostring(name))
        end,
    }
    env.yield = function(cmd)
        if cmd:match("^/wait ") then
            local sec = tonumber(cmd:match("^/wait%s+(%S+)")) or 1
            now = now + sec
            clock = clock + sec
        end
    end

    local function loadModule(file) assert(loadfile(file, "t", env))() end
    for _, file in ipairs({"config", "core", "stats", "gm", "achievements", "breaks", "cleanup", "retainers", "fishing", "bigfish", "gates", "hoh"}) do
        loadModule(file .. ".lua")
    end
    -- The scheduler keeps the run functions it sees while loading, so route HoH through a replaceable one.
    env.Handler.RunHoH = function(...) return env.Handler.TestRunHoH(...) end
    loadModule("scheduler.lua")

    local h = env.Handler
    h.FindType = function() return nil end -- route ExecuteChatCommand through Svc.Commands in tests
    h.Log = function(msg) events.logs[#events.logs + 1] = msg end
    h.LogOnly = h.Log
    h.InitializeInterfaces = function() end
    h.InitializeAchievements = function() end
    h.ResetStats()
    h.plugins = { vnavmesh = true, autohook = true, autoretainer = true, saucy = true }
    return h, env, events, function(dt) clock = clock + dt; now = now + dt end
end

local function boxedEnum(name, num)
    return setmetatable(
        { ToString = function() return name end },
        { __tostring = function() return name .. ": " .. tostring(num) end }
    )
end

-- 1. FindNearbyGM detects OnlineStatus 1..3 on other Pc objects and ignores self, NPCs, and normal players.
do
    local h, env = makeEnv()
    -- LocalPlayer with GM status (sanity check) must be ignored.
    env.Svc.Objects.LocalPlayer.OnlineStatus = { RowId = 1 }
    env.Svc.Objects[2] = { EntityId = 200, ObjectKind = boxedEnum("BattleNpc", 2), OnlineStatus = { RowId = 1 }, Name = { TextValue = "NPC" } }
    env.Svc.Objects[3] = { EntityId = 300, ObjectKind = boxedEnum("Pc", 1), OnlineStatus = { RowId = 17 }, Name = { TextValue = "AFK Player" } }
    assert(h.FindNearbyGM() == nil)

    env.Svc.Objects[4] = { EntityId = 400, ObjectKind = boxedEnum("Pc", 1), OnlineStatus = { RowId = 2 }, Name = { TextValue = "GM Vaelor" } }
    local hit = h.FindNearbyGM()
    assert(hit and hit.kind == "nearby" and hit.name == "GM Vaelor" and hit.statusId == 2)
end

-- 2. Nearby GM triggers emergency plugin stop, toast, red chat, sound/beeps, custom slash commands,
--    ignores non-slash commands, skips /xlkill by default, and cleanly aborts Start().
do
    local h, env, events, advance = makeEnv({
        GatesPriority = 0, FishingPriority = 0, RetainersPriority = 0, HoHPriority = 1,
        EnableBreaks = false, EnableGMAlert = true, GMAlertStopRun = true, GMAlertKillGame = false,
    })
    h.CFG.GMAlertCommands = { "unsafe plain text", "/logout" }
    local gateRunning = false
    h.GateRunning = function() return gateRunning end
    h.GateStop = { tag = "stop" }
    h.InvokeGateMethod = function(m) assert(m == h.GateStop); gateRunning = false; events.gateStops = events.gateStops + 1 end
    h.StopHoH = function() events.hohStops = events.hohStops + 1 end
    h.SetAutoHookOcean = function() end
    h.state.ownsCleanup = true
    h.StopInventoryCleanup = function() events.cleanupStops = events.cleanupStops + 1; h.state.ownsCleanup = false end
    h.MuteGame = function() h.state.muted = true end
    h.RestoreSound = function() h.state.muted = false end

    local hohRuns, bigFishStops = 0, 0
    h.InitializeHoH = function() end
    h.TestRunHoH = function()
        h.StopBigFish = function() bigFishStops = bigFishStops + 1 end
        hohRuns = hohRuns + 1
        gateRunning = true
        advance(1)
        -- GM spawns while inside HoH and triggers during N.Sleep!
        env.Svc.Objects[2] = { EntityId = 999, ObjectKind = 1, OnlineStatus = { RowId = 1 }, Name = { TextValue = "GM Sol" } }
        h.Sleep(1)
        error("Should have aborted immediately on GM detection")
    end

    -- Start() must return cleanly (no unhandled Lua error!).
    h.Start()
    assert(hohRuns == 1)
    assert(bigFishStops >= 1, "GBR and AutoHook settings must be restored on a GM stop")
    assert(h.state.gmTriggered == true and h.state.stopping == true and h.state.started == false)
    assert(h.state.muted == false, "Game sound must be restored")
    assert(events.gateStops == 1 and events.vnavStops >= 1 and events.hohStops >= 1 and events.cleanupStops == 1)
    assert(events.autoHookStates[#events.autoHookStates] == false)
    assert(#events.toasts == 1 and events.toasts[1]:find("GM Sol", 1, true))
    assert(#events.beeps == 1 and events.flashes == 1)

    local cmdText = table.concat(events.commands, "\n")
    assert(cmdText:find("/autoretainer d", 1, true))
    assert(cmdText:find("/echo [Handler] GM Sol is nearby! <se.6>", 1, true))
    assert(cmdText:find("/logout", 1, true))
    assert(not cmdText:find("unsafe plain text", 1, true))
    assert(not cmdText:find("/xlkill", 1, true))

    local chatText = table.concat(events.chats, "\n")
    assert(chatText:find("GM alerts triggered: 1", 1, true))
    assert(chatText:find("err:[Handler] GM ALERT: GM Sol is nearby (OnlineStatus 1)!", 1, true))
end

-- 3. GM chat detection (XivChatType 80..94) stops plugins immediately in OnChatMessage without throwing,
--    then aborts cleanly on the next Sleep tick. Normal chat (Echo, TellIncoming) does not trigger.
do
    local h, env, events = makeEnv()
    h.CFG.EnableGates = false
    h.CFG.EnableFishing = false
    h.CFG.EnableRetainers = false
    h.CFG.EnableBreaks = false
    h.CFG.EnableGMAlert = true
    h.CFG.GMAlertStopRun = true
    h.CFG.GMAlertKillGame = true
    h.CFG.GMAlertBeepCount = 1
    h.state.started = true

    -- Non-GM chat must be ignored.
    env.TriggerData = { type = 56, sender = "", message = "GM test echo" }
    h.OnChatMessage()
    env.TriggerData = { type = 13, sender = "Friend", message = "Hey!" }
    h.OnChatMessage()
    assert(not h.state.gmTriggered and #events.toasts == 0)

    -- Real GM Tell (XivChatType.GmTell = 80). Must not synchronously beep inside OnChatMessage callback.
    env.TriggerData = { type = boxedEnum("GmTell", 80), sender = "GM Aris", message = "Hello, do you have a moment?" }
    h.OnChatMessage()
    env.TriggerData = nil
    assert(h.state.gmTriggered == true and h.state.stopping == true)
    assert(#events.toasts == 1 and events.toasts[1]:find("GM Aris", 1, true))
    assert(#events.beeps == 0 and h.gmState.pendingBeep == true)
    assert(table.concat(events.commands, "\n"):find("/xlkill", 1, true))

    -- Next Sleep emits the deferred single beep on the macro thread and unwinds with N.GM_ABORT cleanly.
    local ok, err = pcall(h.Sleep, 1)
    assert(not ok and err == h.GM_ABORT)
    assert(#events.beeps == 1 and h.gmState.pendingBeep == false)
end

-- 4. Mordion Gaol (TerritoryType 176) triggers GM alert even with no visible GM in ObjectTable.
do
    local h, env, events, advance = makeEnv()
    h.CFG.GMAlertBeepCount = 1
    env.Svc.ClientState.TerritoryType = 176
    advance(1)
    local ok, err = pcall(h.CheckGM, true)
    assert(not ok and err == h.GM_ABORT)
    assert(h.state.gmEvent and h.state.gmEvent.kind == "gaol")
    assert(#events.toasts == 1 and events.toasts[1]:find("Mordion Gaol", 1, true))
end

-- 5. Alert-only mode (GMAlertStopRun = false) fires once per sighting and re-arms after GM leaves.
do
    local h, env, events, advance = makeEnv()
    h.CFG.GMAlertStopRun = false
    h.CFG.GMAlertBeepCount = 1
    env.Svc.Objects[2] = { EntityId = 555, ObjectKind = 1, OnlineStatus = { RowId = 3 }, Name = { TextValue = "GM Nix" } }
    assert(h.CheckGM(true) == true)
    assert(#events.toasts == 1 and not h.state.gmTriggered)
    advance(2)
    -- Still nearby: must not re-fire.
    assert(h.CheckGM(true) == true and #events.toasts == 1)
    -- GM leaves: resets fired flag.
    env.Svc.Objects[2] = nil
    advance(2)
    assert(h.CheckGM(true) == false)
    -- GM returns: fires again!
    env.Svc.Objects[2] = { EntityId = 555, ObjectKind = 1, OnlineStatus = { RowId = 3 }, Name = { TextValue = "GM Nix" } }
    advance(2)
    assert(h.CheckGM(true) == true and #events.toasts == 2)
end

-- 6. Disabling EnableGMAlert suppresses all detection.
do
    local h, env, events = makeEnv()
    h.CFG.EnableGMAlert = false
    env.Svc.ClientState.TerritoryType = 176
    env.Svc.Objects[2] = { EntityId = 777, ObjectKind = 1, OnlineStatus = { RowId = 1 }, Name = { TextValue = "GM Off" } }
    assert(h.CheckGM(true) == false)
    env.TriggerData = { type = 80, sender = "GM Off", message = "Hi" }
    h.OnChatMessage()
    env.TriggerData = nil
    assert(#events.toasts == 0 and not h.state.gmTriggered)
end

-- 7. GM chat arriving during startup (InitializeAchievements) is NOT cleared before entering the loop.
do
    local h, env, events = makeEnv({
        GatesPriority = 0, FishingPriority = 0, RetainersPriority = 0, HoHPriority = 1,
        EnableBreaks = false, EnableGMAlert = true, GMAlertStopRun = true, GMAlertKillGame = false,
    })
    local ranHoH = 0
    h.RunHoH = function() ranHoH = ranHoH + 1 end
    h.MuteGame = function() h.state.muted = true end
    h.InitializeAchievements = function()
        env.TriggerData = { type = 80, sender = "GM Start", message = "Hold on" }
        h.OnChatMessage()
        env.TriggerData = nil
    end
    h.Start()
    assert(ranHoH == 0, "Must not start activities after GM alert during startup")
    assert(h.state.gmTriggered == true and not h.state.muted and not h.state.started)
    assert(#events.toasts == 1 and events.toasts[1]:find("GM Start", 1, true))
end

-- 8. ExecuteChatCommand prefers Svc.Commands, falls back across loaded ECommons assemblies, and sanitizes input.
do
    local h, env = makeEnv()
    local ecommonsReceived = {}
    env.Svc.Commands.ProcessCommand = function(_, cmd)
        return cmd == "/xlkill"
    end
    local staleChat = {
        GetMethod = function(_, name)
            assert(name == "ExecuteCommand")
            return { Invoke = function() error("stale ECommons uninitialized") end }
        end,
    }
    local activeChat = {
        GetMethod = function(_, name)
            assert(name == "ExecuteCommand")
            return { Invoke = function(_, _, args) ecommonsReceived[#ecommonsReceived + 1] = args.values[0] end }
        end,
    }
    local assemblies = {
        Length = 2,
        [0] = { GetType = function(_, name) return name == "ECommons.Automation.Chat" and activeChat or nil end },
        [1] = { GetType = function(_, name) return name == "ECommons.Automation.Chat" and staleChat or nil end },
    }
    h.FindType = function(name) return { FullName = name } end
    env.luanet.import_type = function(name)
        if name == "System.AppDomain" then
            return { CurrentDomain = { GetAssemblies = function() return assemblies end } }
        elseif name == "System.Array" then
            return {
                CreateInstance = function(_, len)
                    local arr = { Length = len, values = {} }
                    function arr:SetValue(v, idx) self.values[idx] = v end
                    return arr
                end,
            }
        end
        error("Unexpected import_type: " .. tostring(name))
    end

    assert(h.ExecuteChatCommand("not a command") == false)
    assert(h.ExecuteChatCommand("/xlkill") == true and #ecommonsReceived == 0)
    assert(h.ExecuteChatCommand("/echo hello\nworld <se.6>") == true)
    assert(#ecommonsReceived == 1 and ecommonsReceived[1] == "/echo hello world <se.6>")
end

print("Anti-GM nearby scan, GM chat, Mordion Gaol, emergency plugin stop, startup safety, and alert-only mode passed.")
