-- Run from the repository root with Lua 5.4.
local function each(items)
    local i = 0
    return function() i = i + 1; return items[i] end
end

-- Like NLua: tostring() on a .NET object appends its hash code, only ToString() is clean.
local function net(text, fields)
    local object = fields or {}
    object.ToString = function() return text end
    return setmetatable(object, { __tostring = function() return text .. ": 12345" end })
end

local function makeEnv()
    local env = setmetatable({}, { __index = _G })
    local now = 10000
    env.os = setmetatable({ time = function() return now end }, { __index = os })
    env.Player = { Available = true, IsBusy = false, IsInDuty = false, Job = { Id = 18 } }
    env.Svc = { ClientState = { TerritoryType = 177 }, Condition = setmetatable({}, { __index = function(_, key)
        assert(math.type(key) == "integer", "conditions can only be read by number")
    end }) }
    env.luanet = {
        each = each,
        import_type = function(name)
            assert(name == "System.Array")
            return { CreateInstance = function(_, n)
                local a = { Length = n }
                function a:SetValue(v, i) self[i + 1] = v end
                return a
            end }
        end,
    }
    env.IPC, env.Actions = {}, {}
    for _, file in ipairs({"config", "core", "stats", "fishing", "bigfish"}) do
        assert(loadfile(file .. ".lua", "t", env))()
    end
    local h, logs = env.Handler, {}
    h.Log = function(m) logs[#logs + 1] = m end
    h.LogOnly = h.Log
    h.ResetStats()
    return h, env, logs, function(t) now = t end, function() return now end
end

local h = makeEnv()

-- Presets: exact name, item ID, folder, staged names, and no lookalikes.
do
    local dragon = {
        { name = "The Ruby Dragon - 3 - Catch Dragon" }, { name = "The Ruby Dragon - 1 - Angler Stacks" },
        { name = "The Ruby Dragon - 2 - Prep Ku'er" },
    }
    local folder = { name = "The Ruby Dragon", presets = { dragon[1].name, dragon[2].name, dragon[3].name } }
    local name, stages = h.MatchFishPreset({ "The Ruby Dragon" }, 24994, dragon, { folder })
    assert(name == "The Ruby Dragon - 1 - Angler Stacks" and stages == 3)
    name, stages = h.MatchFishPreset({ "the ruby dragon" }, 24994, dragon, {})
    assert(name == "The Ruby Dragon - 1 - Angler Stacks" and stages == 3)
    name, stages = h.MatchFishPreset({ "Bobgoblin Bass" }, 5, { { name = "bobgoblin bass " } }, {})
    assert(name == "bobgoblin bass " and stages == 1)
    assert(h.MatchFishPreset({ "Bobgoblin Bass" }, 5, { { name = "5" } }, {}) == "5")
    assert(h.MatchFishPreset({ "Helicoprion" }, 5, { { name = "Helicoprionid" }, { name = "Other" } }, {}) == nil)

    -- The name anywhere in a preset or folder name, as whole words.
    local saucer = { "Moonmarking Saucer" }
    local shared = "Skyfrond + Moonmarking Saucer"
    name, stages = h.MatchFishPreset(saucer, 52002, { { name = "Other" }, { name = shared } }, {})
    assert(name == shared and stages == 1)
    assert(h.MatchFishPreset({ "Skyfrond" }, 1, { { name = shared } }, {}) == shared)
    name = h.MatchFishPreset(saucer, 52002, { { name = shared }, { name = "Moonmarking Saucer" } }, {})
    assert(name == "Moonmarking Saucer", "an exact name wins")
    name, stages = h.MatchFishPreset(saucer, 52002, { { name = shared }, { name = "Old Moonmarking Saucer" } }, {})
    assert(name == shared and stages == 1)
    name, stages = h.MatchFishPreset(saucer, 52002, { { name = shared .. " - 2 - Catch" }, { name = shared .. " - 1 - Prep" } }, {})
    assert(name == shared .. " - 1 - Prep" and stages == 2)
    name, stages = h.MatchFishPreset({ "Skyfrond" }, 1, { { name = shared .. " - 2 - Catch" }, { name = shared .. " - 1 - Prep" } }, {})
    assert(name == shared .. " - 1 - Prep" and stages == 2)
    name, stages = h.MatchFishPreset(saucer, 52002, {}, { { name = shared, presets = { "2 - Catch", "1 - Prep" } } })
    assert(name == "1 - Prep" and stages == 2)
    assert(h.MatchFishPreset({ "Saucer" }, 9, { { name = "Moonmarking Saucers" }, { name = "XSaucer" } }, {}) == nil)
end

-- Prep estimate, cap and override.
do
    local C = h.CFG
    assert(h.FishPrepTime({ "A" }, 1, 1, 0, 0) == C.BigFishBasePrep)
    assert(h.FishPrepTime({ "A" }, 1, 3, 0, 0) == C.BigFishBasePrep + 2 * C.BigFishStagePrep)
    assert(h.FishPrepTime({ "A" }, 1, 9, 9, 1) == C.BigFishMaxPrep)
    C.BigFishPrepOverrides = { ["the ruby dragon"] = 720, [7] = 30 }
    assert(h.FishPrepTime({ "The Ruby Dragon" }, 1, 1, 0, 0) == 720 and h.FishPrepTime({ "X" }, 7, 1, 0, 0) == 30)
    C.BigFishPrepOverrides = {}
end

-- Windows.
do
    local MAX, MIN = math.maxinteger, math.mininteger
    local function uptimes(table_)
        return function(who, after)
            for _, w in ipairs(table_[who]) do if w[2] > after then return w[1], w[2] end end
            return MAX, MIN -- GBR's Invalid
        end
    end
    local always = { { MIN, MAX } }
    local function window(t, helpers, nowMs, notBefore)
        return h.NextFishWindow(uptimes(t), "fish", helpers or {}, nowMs or 0, notBefore)
    end
    local w = window({ fish = { { 100000, 400000 } } })
    assert(w.start == 100 and w.finish == 400)
    -- Nearly over: use the next one.
    w = window({ fish = { { 100000, 400000 }, { 900000, 1200000 } } }, {}, 380000)
    assert(w.start == 900)
    w = window({ fish = { { 100000, 400000 }, { 900000, 1200000 } } }, {}, 0, 401)
    assert(w.start == 900)
    -- A window already open keeps its real start.
    w = window({ fish = { { 100000, 400000 } } }, {}, 200000)
    assert(w.start == 100 and w.finish == 400)
    local none, reason = window({ fish = always })
    assert(none == nil and reason == "always")
    assert(window({ fish = {} }) == nil)
    -- A mooch that opens later delays the start; an always-up mooch does not.
    w = window({ fish = { { 100000, 400000 } }, mooch = { { 200000, 500000 } }, other = always }, { "mooch", "other" })
    assert(w.start == 200 and w.finish == 400)
    w = window({ fish = always, mooch = { { 200000, 500000 } } }, { "mooch" })
    assert(w.start == 200 and w.finish == 500)
end

-- Choosing between fish.
do
    local C = h.CFG
    local function fish(id, start, finish, prep) return { ItemId = id, Start = start, End = finish, Prep = prep or 0 } end
    local a, b = fish(1, 5000, 9000), fish(2, 5100, 5800)
    local best, readyAt = h.ChooseFish({ a, b }, 1000)
    assert(best == a and readyAt == 5000 - C.BigFishTravel)
    assert(h.ChooseFish({ a, b }, 5200) == b, "the shorter window goes first once both are open")
    assert(h.ChooseFish({ fish(1, 5000, 5800, 600), fish(2, 4800, 5800) }, 1000).ItemId == 1, "prep moves departure earlier")
    assert(h.ChooseFish({ b }, 5700) == nil, "no time left after travel")
end

-- A complete run against fake plugins. Returns what happened for the assertions.
local function run(options)
    local h, env, logs, setNow, getNow = makeEnv()
    local calls = {}
    local function note(s) calls[#calls + 1] = s end
    local autoGather = { TimedNodePrecog = 20, UseAutoHook = true }
    local maxPrecog, bags, fishing, startedAt = 0, 0, false, nil
    local fish = {
        ItemId = 42, IsSpearFish = false, OceanFish = false, Predators = {}, Mooches = {},
        Name = net("Test Whale", { en = "Test Whale" }),
        FishingSpots = { { Territory = "zone", Spearfishing = false } },
        GetType = function() return { Name = "Fish" } end,
    }
    local function static(value) return { GetValue = function() return value end } end
    local serverTime = { Time = 10000000 }
    function serverTime:AddSeconds(s) return { Time = self.Time + s * 1000 } end
    local statics = {
        GatherListsManager = static({ ActiveItems = { { Item1 = fish, Item2 = 1 } } }),
        Config = static({ AutoGatherConfig = autoGather }),
        Time = { GetValue = function() serverTime.Time = getNow() * 1000; return { ServerTime = serverTime } end },
        Language = static("en"),
    }
    local windowStart, windowEnd = 11000, 11600
    h.FindType = function(name)
        if name == "GatherBuddy.GatherBuddy" then return { GetProperty = function(_, n) return statics[n] end } end
        if name:find("UptimeManager") then
            return { GetMethods = function() return {
                { Name = "NextUptime", IsStatic = false },
                { Name = "NextUptime", IsStatic = true, Invoke = function(_, _, args)
                    if args[3].Time >= windowEnd * 1000 then return { Start = { Time = math.maxinteger }, End = { Time = math.mininteger } } end
                    return { Start = { Time = windowStart * 1000 }, End = { Time = windowEnd * 1000 } }
                end },
            } end }
        end
        if name:find("GatherableExtensions") then
            return { GetMethods = function() return { { Name = "GetTotalCount",
                GetParameters = function() return { Length = 2 } end, Invoke = function() return bags end } } end }
        end
        return name
    end
    local hook = { SelectedGuid = "old", Folders = {}, CustomPresets = {
        { UniqueId = net("old"), PresetName = "Everyday" }, { UniqueId = net("w"), PresetName = "Test Whale" } } }
    if options.noPreset then hook.CustomPresets[2] = nil end
    h.AutoHookConfigType = { GetProperty = function() return static({ HookPresets = hook }) end }
    env.IPC.AutoHook = {
        SetPluginState = function(v) note("plugin:" .. tostring(v)) end,
        SetPreset = function(name)
            note("preset:" .. name); hook.SelectedGuid = ""
            if options.selectFails and name ~= "Everyday" then return end
            for _, p in ipairs(hook.CustomPresets) do if p.PresetName == name then hook.SelectedGuid = p.UniqueId:ToString() end end
        end,
    }
    local gbrOn = false
    h.CallIpc = function(name, _, _, a, b, c)
        name = name:gsub("GatherBuddyReborn%.", "")
        if name == "Config.SetTemporary" or name == "Config.Set" then
            local path, value = b, c
            if name == "Config.Set" then path, value = a, b; note("set:" .. path) end
            if path:find("Precog") then autoGather.TimedNodePrecog = tonumber(value); assert(tonumber(value) <= 600)
            else autoGather.UseAutoHook = value == "true" end
            return true
        elseif name == "Config.ClearTemporary" then
            note("clear")
            if options.overrideDropped then return 0 end
            autoGather.TimedNodePrecog, autoGather.UseAutoHook = 20, true
            return 2
        elseif name == "AutoGather.StartList" then
            assert(a:find('"itemId":42,"quantity":1', 1, true) and autoGather.UseAutoHook == false)
            if options.refuse then return '{"ok":false,"error":"None of the items can be gathered."}' end
            maxPrecog = autoGather.TimedNodePrecog
            gbrOn, startedAt = true, getNow(); note("travel"); return '{"ok":true,"runId":"x"}'
        elseif name == "AutoGather.Stop" then gbrOn = false; note("gbrstop"); return true
        elseif name == "IsAutoGatherEnabled" then return gbrOn
        elseif name == "GetAutoGatherStatusText" then return getNow() - startedAt >= 30 and "Fishing..." or "Moving"
        elseif name == "AutoHook.GetAutoStartFishing" then return false
        elseif name == "AutoHook.SetAutoStartFishing" then note("auto:" .. tostring(a))
        elseif name == "AutoHook.StartFishing" then
            assert(not gbrOn and autoGather.UseAutoHook, "GBR must be stopped and restored before AutoHook casts")
            fishing = true; env.Svc.Condition[6] = true; note("cast")
        else error("unexpected IPC " .. name) end
    end
    env.Inventory = { GetItemCount = function() return bags end, GetCollectableItemCount = function() return 0 end }
    env.Actions.ExecuteAction = function(id) if id == 299 then fishing = false; env.Svc.Condition[6] = false; note("quit") end end
    h.Sleep = function(s)
        setNow(getNow() + s)
        if options.catchAt and fishing and getNow() >= options.catchAt then bags = 1 end
        if options.idleFrom and fishing and getNow() >= options.idleFrom and getNow() < options.idleFrom + 5 then
            fishing = false; env.Svc.Condition[6] = false; note("rodin")
        end
        if options.gmAt and getNow() >= options.gmAt then error("gm") end
    end
    h.ReturnToInn = function() note("inn"); return true end
    h.CFG.EnableBigFish = true
    h.InitializeBigFish()
    assert(h.CFG.EnableBigFish, table.concat(logs, "\n"))
    local plan = h.PlanBigFish(10000)
    if not plan then return { h = h, logs = logs, calls = calls } end
    setNow(options.at or plan.ReadyAt)
    local ok = pcall(h.RunBigFish, plan)
    return { h = h, ok = ok, plan = plan, logs = logs, calls = table.concat(calls, " "), now = getNow(),
        config = autoGather, hook = hook, maxPrecog = maxPrecog }
end

-- Caught.
do
    local r = run({ catchAt = 11100 })
    assert(r.plan.ReadyAt == 11000 - 60 - 120 and r.plan.Protect)
    assert(r.calls == "travel gbrstop clear preset:Test Whale plugin:true auto:true cast plugin:false auto:false preset:Everyday quit inn", r.calls)
    assert(r.h.stats.bigFishCaught == 1 and r.h.stats.bigFishAttempts == 1 and r.now < 11200)
    assert(r.config.TimedNodePrecog == 20 and r.config.UseAutoHook == true and r.hook.SelectedGuid == "old")
    assert(r.h.PlanBigFish(r.now) == nil, "a finished target is not planned again")
end
-- Window over without a catch.
do
    local r = run({})
    assert(r.h.stats.bigFishCaught == 0 and r.now >= 11600 and r.now < 11700 and r.calls:find("quit inn", 1, true))
end
-- A preset that puts the rod away after prep is left alone until the window opens, then cast again if needed.
do
    local r = run({ at = 10300, idleFrom = 10500, catchAt = 11100 })
    local _, casts = r.calls:gsub("cast", "")
    assert(casts == 2 and r.h.stats.bigFishCaught == 1, r.calls)
    assert(not table.concat(r.logs, "\n"):find("stopped fishing", 1, true))
end
-- Leaving more than ten minutes early still works, and every setting is restored even if GBR dropped the override.
do
    local r = run({ at = 10100, catchAt = 11100, overrideDropped = true })
    assert(r.maxPrecog > 900 and r.config.TimedNodePrecog == 20 and r.config.UseAutoHook == true)
    assert(r.calls:find("set:autogather.TimedNodePrecog", 1, true))
end
-- GBR refuses: AutoHook is never touched, one retry, then the window is left alone.
do
    local r = run({ refuse = true })
    assert(not r.calls:find("cast", 1, true) and r.config.TimedNodePrecog == 20)
    assert(table.concat(r.logs, "\n"):find("None of the items can be gathered", 1, true))
    assert(r.h.PlanBigFish(r.now) == nil or r.h.PlanBigFish(r.now).ReadyAt)
    local again = r.h.PlanBigFish(r.now + 61)
    assert(again, "one retry is allowed")
    r.h.RunBigFish(again)
    assert(r.h.PlanBigFish(r.now + 200) == nil and r.h.stats.bigFishAttempts == 1)
end
-- AutoHook failing to start is not a missed catch: settings are restored and the window gets one retry.
do
    local r = run({ selectFails = true })
    local log = table.concat(r.logs, "\n")
    assert(log:find("AutoHook did not select Test Whale", 1, true) and not log:find("Did not catch", 1, true))
    assert(r.hook.SelectedGuid == "old" and not r.calls:find("cast", 1, true))
    assert(r.h.PlanBigFish(r.now + 61), "one retry is allowed")
end
-- An abort mid-travel or mid-fishing leaves cleanup to StopBigFish, which must not yield.
for _, at in ipairs({ 10830, 11050 }) do
    local r = run({ gmAt = at })
    assert(not r.ok)
    r.h.Sleep = function() error("StopBigFish must not wait") end
    r.h.StopBigFish()
    assert(r.config.TimedNodePrecog == 20 and r.config.UseAutoHook == true and r.hook.SelectedGuid == "old")
end
-- No matching preset: skipped with a reason.
do
    local r = run({ noPreset = true })
    assert(not r.plan and table.concat(r.logs, "\n"):find("No AutoHook preset name contains Test Whale", 1, true))
end
print("Big fish presets, prep, windows, selection, handoff, restore and aborts passed.")
