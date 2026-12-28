-- Big fish: GatherBuddy Reborn supplies the list, windows and travel; the user's own AutoHook presets catch.
local N = Handler
local C = N.CFG
local S = N.state

local GBR = "GatherBuddyReborn."
local OWNER = "Handler"
local PRECOG, USE_AUTOHOOK = "autogather.TimedNodePrecog", "autogather.UseAutoHook"
local PRECOG_IPC_MAX = 600 -- GBR clamps the setting to this through its IPC
local QUIT, REST = 299, 37047
local BOOL, STRING, INT, VOID = "System.Boolean", "System.String", "System.Int32", "System.Object"

local F = {}          -- reflection handles, resolved by InitializeBigFish
local cache = { at = -math.huge, entries = {} }
local caught, skipUntil, failures, warned = {}, {}, {}, {}

local function WarnOnce(key, message)
    if warned[key] then return end
    warned[key] = true
    N.Log(message)
end

-- NLua's tostring() appends ": <hash code>" to .NET objects such as Guid, so ask the object itself.
local function Text(value)
    if type(value) == "userdata" or type(value) == "table" then return tostring(value:ToString()) end
    return tostring(value)
end

-- Plugin access ------------------------------------------------------------------------------------------

local function MethodNamed(t, name, accept)
    for m in luanet.each(t:GetMethods()) do
        if tostring(m.Name) == name and accept(m) then return m end
    end
end

local function ObjectArray(...)
    local values = table.pack(...)
    local args = luanet.import_type("System.Array").CreateInstance(N.FindType("System.Object"), values.n)
    for i = 1, values.n do args:SetValue(values[i], i - 1) end
    return args
end

-- SND has no module for GBR and lacks some AutoHook calls, so use Dalamud's IPC directly.
function N.CallIpc(name, returnType, argTypes, ...)
    local count = #argTypes + 1
    local types = luanet.import_type("System.Array").CreateInstance(N.FindType("System.Type"), count)
    for i, typeName in ipairs(argTypes) do types:SetValue(N.FindType(typeName), i - 1) end
    types:SetValue(N.FindType(returnType), count - 1)
    local pluginInterface = Svc.PluginInterface
    local factory = assert(MethodNamed(pluginInterface:GetType(), "GetIpcSubscriber", function(m)
        return m.IsGenericMethodDefinition and m:GetGenericArguments().Length == count and m:GetParameters().Length == 1
    end), "Dalamud IPC unavailable")
    local gate = factory:MakeGenericMethod(types):Invoke(pluginInterface, ObjectArray(name))
    local invoke = gate:GetType():GetMethod(returnType == VOID and "InvokeAction" or "InvokeFunc")
    return invoke:Invoke(gate, ObjectArray(...))
end

local function SetGbrTemporary(path, value)
    return N.CallIpc(GBR .. "Config.SetTemporary", BOOL, { STRING, STRING, STRING }, OWNER, path, tostring(value)) == true
end

local function SetGbr(path, value)
    return N.CallIpc(GBR .. "Config.Set", BOOL, { STRING, STRING }, path, tostring(value)) == true
end

local function GbrStatic(name)
    return assert(F.gbr:GetProperty(name), "GatherBuddy." .. name .. " unavailable"):GetValue(nil)
end

local function ResolveGbr()
    F.gbr = N.FindType("GatherBuddy.GatherBuddy")
    assert(GbrStatic("GatherListsManager"), "GatherBuddy Reborn is still loading")
    F.nextUptime = assert(MethodNamed(N.FindType("GatherBuddy.Plugin.UptimeManager"), "NextUptime",
        function(m) return m.IsStatic end), "GBR NextUptime unavailable")
    F.totalCount = MethodNamed(N.FindType("GatherBuddy.AutoGather.Extensions.GatherableExtensions"), "GetTotalCount",
        function(m) return m:GetParameters().Length == 2 end)
end

function N.InitializeBigFish()
    cache = { at = -math.huge, entries = {} }
    caught, skipUntil, failures, warned = {}, {}, {}, {}
    if not C.EnableBigFish then return end
    local ok, err = pcall(function()
        assert(N.AutoHookConfigType, "AutoHook configuration unavailable")
        ResolveGbr()
        assert(N.CallIpc(GBR .. "IsAutoGatherEnabled", BOOL, {}) == false, "GBR auto-gather is already running")
    end)
    if not ok then
        C.EnableBigFish = false
        N.Log("Big Fish disabled for this session: " .. tostring(err))
    end
end

local function BagCount(itemId)
    local count = Inventory.GetItemCount(itemId)
    local ok, collectables = pcall(function() return Inventory.GetCollectableItemCount(itemId, 1) end)
    return count + (ok and tonumber(collectables) or 0)
end

-- Presets ------------------------------------------------------------------------------------------------

local function HookPresets()
    return N.AutoHookConfigType:GetProperty("C"):GetValue(nil).HookPresets
end

local function Lower(text) return (tostring(text or ""):lower():match("^%s*(.-)%s*$")) end

-- Position just after the fish name when it appears in `text` as whole words, otherwise nil.
-- Non-ASCII bytes next to it belong to a longer localized name.
local function NameEnd(text, fishName)
    local from = 1
    while fishName ~= "" do
        local first, last = text:find(fishName, from, true)
        if not first then return nil end
        if not text:sub(first - 1, first - 1):match("[%w'\128-\255]") or first == 1 then
            if not text:sub(last + 1, last + 1):match("[%w'\128-\255]") then return last + 1, first end
        end
        from = first + 1
    end
end

-- "Fish - 2 - Prep", "Fish + Other - 2 - Prep" or, inside a folder, "2 - Prep".
local function StageNumber(text, after)
    local rest = text:sub(after or 1)
    return tonumber(rest:match("^%W*(%d+)") or rest:match("%-%s*(%d+)"))
end

-- Finds the presets for a fish, best match first: a preset with exactly its name (or item ID), a folder with
-- exactly its name, presets starting with it, then a folder or preset with the name anywhere in it, such as
-- "Skyfrond + Moonmarking Saucer". Returns the first stage's preset name and the number of stages.
function N.MatchFishPreset(names, itemId, presets, folders)
    local wanted, fishNames = { [tostring(itemId)] = true }, {}
    for _, name in ipairs(names) do
        local fishName = Lower(name)
        if fishName ~= "" then wanted[fishName] = true; fishNames[#fishNames + 1] = fishName end
    end
    local function Find(name)
        for _, fishName in ipairs(fishNames) do
            local after, first = NameEnd(Lower(name), fishName)
            if after then return after, first end
        end
    end

    for _, preset in ipairs(presets) do
        if wanted[Lower(preset.name)] then return preset.name, 1 end
    end

    local stages = {}
    local function Add(name) stages[#stages + 1] = { name = name, index = #stages, number = StageNumber(Lower(name), (Find(name))) } end
    local function AddFolder(accept)
        for _, folder in ipairs(folders) do
            if #stages == 0 and accept(folder.name) then
                for _, name in ipairs(folder.presets) do Add(name) end
            end
        end
    end
    AddFolder(function(name) return wanted[Lower(name)] end)
    if #stages == 0 then
        for _, preset in ipairs(presets) do
            local _, first = Find(preset.name)
            if first == 1 then Add(preset.name) end
        end
    end
    if #stages == 0 then AddFolder(Find) end
    if #stages == 0 then
        for _, preset in ipairs(presets) do if Find(preset.name) then Add(preset.name) end end
        -- Without stage numbers these are separate presets that mention the fish, not stages: use the first.
        local numbered = {}
        for _, stage in ipairs(stages) do if stage.number then numbered[#numbered + 1] = stage end end
        stages = #numbered > 0 and numbered or { stages[1] }
    end
    if #stages == 0 then return nil end
    table.sort(stages, function(a, b)
        local x, y = a.number or math.huge, b.number or math.huge
        if x == y then return a.index < b.index end
        return x < y
    end)
    return stages[1].name, #stages
end

local function ReadPresets()
    local presets, folders, byId = {}, {}, {}
    local config = HookPresets()
    for preset in luanet.each(config.CustomPresets) do
        local entry = { name = tostring(preset.PresetName) }
        presets[#presets + 1] = entry
        byId[Text(preset.UniqueId)] = entry.name
    end
    for folder in luanet.each(config.Folders) do
        local entry = { name = tostring(folder.FolderName), presets = {} }
        for id in luanet.each(folder.PresetIds) do
            local name = byId[Text(id)]
            if name then entry.presets[#entry.presets + 1] = name end
        end
        folders[#folders + 1] = entry
    end
    return presets, folders
end

-- Prep time in seconds: a configured value, or an estimate from the preset stages and intuition fish.
function N.FishPrepTime(names, itemId, stages, predators, mooches)
    local overrides = C.BigFishPrepOverrides or {}
    local override = overrides[itemId]
    for key, seconds in pairs(overrides) do
        for _, name in ipairs(names) do
            if override == nil and Lower(key) == Lower(name) then override = seconds end
        end
    end
    if tonumber(override) then return math.max(0, math.floor(override)) end
    local estimate = math.max((stages - 1) * C.BigFishStagePrep, predators * C.BigFishPredatorPrep)
    if mooches > 0 then estimate = estimate + C.BigFishMoochPrep end
    return math.min(C.BigFishBasePrep + estimate, C.BigFishMaxPrep)
end

-- Windows ------------------------------------------------------------------------------------------------

-- First usable window as { start, finish } in Unix seconds. `uptime(who, afterMs)` returns raw milliseconds.
-- Like GBR, the start also waits for intuition and mooch fish, because GBR will not travel before that.
function N.NextFishWindow(uptime, fish, helpers, nowMs, notBefore)
    local after = math.max(nowMs, (notBefore or 0) * 1000)
    for _ = 1, 12 do
        local first, last = uptime(fish, after)
        if last <= first then return nil end
        local start, helperEnd = first, last
        for _, helper in ipairs(helpers) do
            local from, to = uptime(helper, math.max(after, first))
            start, helperEnd = math.max(start, from), math.min(helperEnd, to)
        end
        if start <= 0 and helperEnd >= math.maxinteger then return nil, "always" end
        -- A fish that is always up is limited only by its intuition or mooch fish.
        local finish = last < math.maxinteger and last or helperEnd
        if helperEnd > start and finish - math.max(start, after) >= C.BigFishMinWindow * 1000 then
            return { start = math.ceil(start / 1000), finish = math.floor(finish / 1000) }
        end
        if finish <= after then return nil end
        after = finish + 1000
    end
end

local function UptimeReader(territory)
    local serverTime = GbrStatic("Time").ServerTime
    local base = serverTime.Time
    return function(fish, afterMs)
        local stamp = serverTime:AddSeconds(math.max(0, math.ceil((afterMs - base) / 1000)))
        local interval = F.nextUptime:Invoke(nil, ObjectArray(fish, territory, stamp))
        return interval.Start.Time, interval.End.Time
    end, base
end

local function ReadFish(item, quantity, presets, folders, now)
    local itemId = math.floor(tonumber(item.ItemId))
    if item.IsSpearFish or item.OceanFish then return nil end
    local name = Text(item.Name)
    local names = { name }
    pcall(function()
        local localized = tostring(item.Name[GbrStatic("Language")])
        if localized ~= name then names[2] = localized end
    end)

    local ok, have = pcall(function() return F.totalCount:Invoke(nil, ObjectArray(item, true)) end)
    have = ok and tonumber(have) or BagCount(itemId)
    -- Fish desynthesized or handed in after the catch still count for this session.
    local missing = quantity - math.max(have, caught[itemId] or 0)
    if missing <= 0 then return nil end

    local preset, stages = N.MatchFishPreset(names, itemId, presets, folders)
    if not preset then
        WarnOnce("preset:" .. itemId, "No AutoHook preset name contains " .. names[#names] .. "; skipping it")
        return nil
    end

    local helpers, predators, mooches = {}, 0, 0
    for predator in luanet.each(item.Predators) do
        helpers[#helpers + 1] = predator.Item1
        predators = predators + (tonumber(predator.Item2) or 1)
    end
    for mooch in luanet.each(item.Mooches) do
        helpers[#helpers + 1] = mooch
        mooches = mooches + 1
    end

    local best, always
    for spot in luanet.each(item.FishingSpots) do
        if not spot.Spearfishing then
            local uptime, nowMs = UptimeReader(spot.Territory)
            local window, reason = N.NextFishWindow(uptime, item, helpers, nowMs,
                math.max(now, skipUntil[itemId] or 0))
            always = always or reason == "always"
            if window and (not best or window.start < best.start) then best = window end
        end
    end
    if not best then
        WarnOnce("window:" .. itemId, names[#names] .. (always and " is always available, so it has no window to schedule; skipping it"
            or " has no upcoming window known to GBR; skipping it"))
        return nil
    end
    return {
        ItemId = itemId, Name = names[#names], Preset = preset, Missing = missing,
        Prep = N.FishPrepTime(names, itemId, stages, predators, mooches),
        Start = best.start, End = best.finish,
    }
end

local function ReadEntries(now)
    local presets, folders = ReadPresets()
    local entries = {}
    for active in luanet.each(GbrStatic("GatherListsManager").ActiveItems) do
        local item, quantity = active.Item1, tonumber(active.Item2)
        if tostring(item:GetType().Name) == "Fish" then
            local ok, entry = pcall(ReadFish, item, quantity, presets, folders, now)
            if ok then
                entries[#entries + 1] = entry
            else
                local id = tostring(item.ItemId)
                WarnOnce("read:" .. id, "Could not read fish " .. id .. " from GBR: " .. tostring(entry))
            end
        end
    end
    return entries
end

-- Scheduling ---------------------------------------------------------------------------------------------

-- Among fish that are ready, the one whose window closes first; otherwise the next departure.
function N.ChooseFish(entries, now)
    local best, bestReady
    for _, fish in ipairs(entries) do
        local remaining = fish.End - math.max(fish.Start, now + C.BigFishTravel)
        if now >= (skipUntil[fish.ItemId] or 0) and remaining >= C.BigFishMinWindow then
            local readyAt = fish.Start - fish.Prep - C.BigFishTravel
            local ready, bestIsReady = now >= readyAt, best and now >= bestReady
            local better = not best
            if best and ready ~= bestIsReady then better = ready
            elseif best and ready then better = fish.End < best.End
            elseif best then better = readyAt < bestReady end
            if better then best, bestReady = fish, readyAt end
        end
    end
    return best, bestReady
end

function N.PlanBigFish(now)
    if now - cache.at >= C.BigFishRefresh then
        cache.at = now
        local ok, result = pcall(ReadEntries, now)
        if not ok then
            -- The handles go stale when GBR reloads.
            ok, result = pcall(function() ResolveGbr(); return ReadEntries(now) end)
        end
        cache.entries = ok and result or {}
        if ok then
            warned.list = nil
        else
            WarnOnce("list", "Could not read the GBR auto-gather list: " .. tostring(result))
        end
    end
    local fish, readyAt = N.ChooseFish(cache.entries, now)
    local key = fish and (fish.ItemId .. ":" .. fish.Start) or "None"
    if key ~= S.previousFishPlan then
        S.previousFishPlan = key
        if fish then
            N.Log(string.format("Next big fish: %s, window %s-%s | Departure by %s (prep %d min) | Preset: %s", fish.Name,
                N.FormatTime(fish.Start), N.FormatTime(fish.End), N.FormatTime(readyAt), math.ceil(fish.Prep / 60), fish.Preset))
        end
    end
    if not fish then return nil end
    return { Fish = fish, ReadyAt = readyAt, ReserveAt = readyAt, Protect = true }
end

-- Travel -------------------------------------------------------------------------------------------------

local function AutoGatherConfig() return GbrStatic("Config").AutoGatherConfig end

-- GBR treats a timed fish as available this many seconds early, which makes it travel before the window.
local function SetPrecog(seconds)
    seconds = math.max(0, math.ceil(seconds))
    assert(SetGbrTemporary(PRECOG, math.min(seconds, PRECOG_IPC_MAX)), "GBR rejected the early-arrival setting")
    if seconds > PRECOG_IPC_MAX then AutoGatherConfig().TimedNodePrecog = seconds end
end

local function RestoreGbr()
    if S.ownsGbr then
        pcall(function() N.CallIpc(GBR .. "AutoGather.Stop", BOOL, {}) end)
        S.ownsGbr = false
    end
    local saved = S.gbrSaved
    if not saved then return end
    S.gbrSaved = nil
    local ok, err = pcall(function()
        -- GBR only restores an override whose current value is the one it applied.
        local config = AutoGatherConfig()
        if config.TimedNodePrecog > PRECOG_IPC_MAX then config.TimedNodePrecog = PRECOG_IPC_MAX end
        pcall(function() N.CallIpc(GBR .. "Config.ClearTemporary", INT, { STRING }, OWNER) end)
        -- If GBR saved its settings meanwhile it dropped the override and stored the value; Set stores the right one.
        if config.TimedNodePrecog ~= saved.precog then SetGbr(PRECOG, saved.precog) end
        if config.UseAutoHook ~= saved.useAutoHook then SetGbr(USE_AUTOHOOK, saved.useAutoHook) end
    end)
    if not ok then N.LogOnly("Could not restore GBR settings: " .. tostring(err)) end
end

local function StartTravel(fish)
    local config = AutoGatherConfig()
    S.gbrSaved = { precog = config.TimedNodePrecog, useAutoHook = config.UseAutoHook }
    -- Without AutoHook, GBR walks to the spot and waits there instead of casting with its own preset.
    assert(SetGbrTemporary(USE_AUTOHOOK, "false"), "GBR rejected the AutoHook setting")
    SetPrecog(fish.Start - os.time() + 10)
    local request = string.format('{"name":"Handler","items":[{"itemId":%d,"quantity":%d}],"exclusive":true,"countRetainers":false}',
        fish.ItemId, BagCount(fish.ItemId) + 1)
    local reply = tostring(N.CallIpc(GBR .. "AutoGather.StartList", STRING, { STRING }, request))
    if not reply:find('"ok":true', 1, true) then
        error(reply:match('"error":"(.-)"') or reply, 0)
    end
    S.ownsGbr = true
end

-- Returns true once GBR stands at the spot with Cast available.
local function TravelToFish(fish)
    local ok, err = pcall(StartTravel, fish)
    if not ok then
        RestoreGbr()
        N.Log("GBR could not start: " .. tostring(err))
        return false
    end
    local deadline = math.min(os.time() + C.BigFishTravelTimeout, fish.End)
    local arrivedFor, previous, precogAt = 0, nil, os.time()
    local arrived = false
    while os.time() < deadline and not S.stopping do
        local statusOk, status, running = pcall(function()
            return tostring(N.CallIpc(GBR .. "GetAutoGatherStatusText", STRING, {})),
                N.CallIpc(GBR .. "IsAutoGatherEnabled", BOOL, {}) == true
        end)
        if not statusOk or not running then
            N.Log("GBR stopped before reaching the spot: " .. tostring(previous or status))
            break
        end
        if status ~= previous then N.LogOnly("GBR: " .. status); previous = status end
        -- GBR may still eat or repair after arriving, so wait for a settled status.
        arrivedFor = status:find("^Fishing%.%.%.") and N.Free() and arrivedFor + 1 or 0
        if arrivedFor >= 3 then arrived = true; break end
        if os.time() - precogAt >= 15 then
            precogAt = os.time()
            pcall(SetPrecog, fish.Start - os.time() + 10)
        end
        N.Sleep(1)
    end
    if not arrived and os.time() >= deadline then N.Log("GBR did not reach the spot in time: " .. tostring(previous)) end
    RestoreGbr()
    N.Sleep(1)
    return arrived
end

-- Fishing ------------------------------------------------------------------------------------------------

-- Gathering stays set while the rod is out, also between casts.
local function RodOut() return N.InCondition(N.CONDITION.Fishing) or N.InCondition(N.CONDITION.Gathering) end

local function SelectedPreset()
    local config = HookPresets()
    local selected = Text(config.SelectedGuid)
    for preset in luanet.each(config.CustomPresets) do
        if Text(preset.UniqueId) == selected then return tostring(preset.PresetName) end
    end
    return ""
end

local function SetAutoStart(enabled)
    N.CallIpc("AutoHook.SetAutoStartFishing", VOID, { BOOL }, enabled)
end

local function CastLine() N.CallIpc("AutoHook.StartFishing", VOID, {}) end

local function RestoreAutoHook()
    local saved = S.autoHookSaved
    if not saved then return end
    S.autoHookSaved = nil
    pcall(function() IPC.AutoHook.SetPluginState(false) end)
    pcall(SetAutoStart, saved.autoStart)
    pcall(function() IPC.AutoHook.SetPreset(saved.preset) end)
end

local function StartAutoHook(preset)
    S.autoHookSaved = {
        preset = SelectedPreset(),
        autoStart = N.CallIpc("AutoHook.GetAutoStartFishing", BOOL, {}) == true,
    }
    IPC.AutoHook.SetPreset(preset)
    local selected = SelectedPreset()
    assert(selected == preset, "AutoHook did not select " .. preset .. " (selected: " .. selected .. ")")
    IPC.AutoHook.SetPluginState(true)
    SetAutoStart(true)
    CastLine()
end

local function QuitFishing()
    local started = os.time()
    while (RodOut() or not N.Free()) and os.time() - started < 90 do
        -- Quit is refused while the line is out; Rest reels it in first.
        if os.time() - started >= 4 then pcall(function() Actions.ExecuteAction(REST) end); N.Sleep(1) end
        pcall(function() Actions.ExecuteAction(QUIT) end)
        N.Sleep(2)
    end
    return N.WaitFor(N.Free, 15)
end

-- Safe to call at any time, including from OnStop, where yielding is not possible.
function N.StopBigFish()
    RestoreGbr()
    RestoreAutoHook()
end

-- Returns the number caught, or nil if AutoHook never started.
local function FishUntilDone(fish)
    local ok, err = pcall(StartAutoHook, fish.Preset)
    if not ok then
        N.Log("AutoHook could not start: " .. tostring(err))
        return nil
    end
    N.Log("AutoHook fishing with preset: " .. fish.Preset)
    local before, count = BagCount(fish.ItemId), 0
    local activeAt, restarts, previous = os.time(), 0, fish.Preset
    local fished = false
    while not S.stopping do
        count = math.max(count, BagCount(fish.ItemId) - before)
        if count >= fish.Missing then break end
        local now = os.time()
        if now >= fish.End + C.BigFishEndGrace then N.Log("Window over: " .. fish.Name); break end
        local presetOk, preset = pcall(SelectedPreset)
        if presetOk and preset ~= previous then N.LogOnly("AutoHook preset: " .. preset); previous = preset end
        if RodOut() then
            activeAt, fished = now, true
        elseif fished and now < fish.Start then
            -- Prep is done and the preset is waiting for the window; leave it alone.
        elseif now - activeAt >= C.BigFishIdleRestart then
            if restarts >= 3 then N.Log("AutoHook stopped fishing for " .. fish.Name); break end
            restarts, activeAt = restarts + 1, now
            N.Log("AutoHook is idle; casting again")
            pcall(CastLine)
        end
        N.Sleep(1)
    end
    return count
end

function N.RunBigFish(plan)
    local fish = plan.Fish
    S.activity = "BigFish"
    cache.at = -math.huge
    local window = fish.ItemId .. ":" .. fish.End
    if not failures[window] then N.stats.bigFishAttempts = N.stats.bigFishAttempts + 1 end
    local gearset = nil
    pcall(function() gearset = Player.Gearset end)
    N.Log("Big fish: " .. fish.Name .. ", window " .. N.FormatTime(fish.Start) .. "-" .. N.FormatTime(fish.End))

    local count = nil
    if TravelToFish(fish) then
        count = FishUntilDone(fish)
        RestoreAutoHook()
        if not QuitFishing() then N.Log("Could not confirm that fishing ended") end
    end
    if count then
        skipUntil[fish.ItemId] = fish.End + 1
        if count > 0 then
            caught[fish.ItemId] = (caught[fish.ItemId] or 0) + count
            N.stats.bigFishCaught = N.stats.bigFishCaught + count
            N.stats.bigFishNames[#N.stats.bigFishNames + 1] = fish.Name
            N.Log("Caught " .. fish.Name)
        else
            N.Log("Did not catch " .. fish.Name .. " this window")
        end
    else
        -- One more try while the window lasts, then leave this window alone.
        failures[window] = (failures[window] or 0) + 1
        skipUntil[fish.ItemId] = failures[window] >= 2 and fish.End + 1 or os.time() + C.BigFishRetry
    end

    if S.stopping then return end
    if gearset then
        pcall(function() if gearset.IsValid and gearset.ClassJob ~= Player.Job.Id then gearset:Equip() end end)
        N.Sleep(2)
    end
    N.ReturnToInn(true)
    S.activity = "Idle"
end
