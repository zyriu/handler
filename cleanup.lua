-- Post-retainer inventory cleanup (equipment desynthesis in bags 1-4).
local N = assert(Handler, "Load core.lua first")
local C = N.CFG
local S = N.state

-- Only these containers may be inspected or modified (never Armory Chest).
local BAGS = {
    "Inventory1",
    "Inventory2",
    "Inventory3",
    "Inventory4",
}

local ARMOIRE_TYPE = 2500
local DESYNTH_QUEST_ID = 65688
local DESYNTH_CONDITION = 39

local state = {
    initialized = false,
    disabled = false,
    itemSheet = nil,
    classJobSheet = nil,
    armoireEligible = nil,
    cabinetManagerField = nil,
}

function N.ResetInventoryCleanup()
    state.initialized = false
    state.disabled = false
    state.itemSheet = nil
    state.classJobSheet = nil
    state.armoireEligible = nil
    state.cabinetManagerField = nil
end

local function GetSheet(name)
    local TypeT = N.FindType("System.Type")
    local ObjT = N.FindType("System.Object")
    local Array = luanet.import_type("System.Array")
    local rowType = N.FindType("Lumina.Excel.Sheets." .. name, true)
        or N.FindType("Lumina.Excel.GeneratedSheets." .. name, true)
    assert(rowType, "Excel row type not found: " .. name)

    local dataTypes = { Svc.Data:GetType() }
    local iface = N.FindType("Dalamud.Plugin.Services.IDataManager", true)
    if iface then dataTypes[#dataTypes + 1] = iface end

    for _, dt in ipairs(dataTypes) do
        for method in luanet.each(dt:GetMethods()) do
            if method.Name == "GetExcelSheet"
                and method.IsGenericMethodDefinition
                and method:GetGenericArguments().Length == 1 then
                local ok, sheet = pcall(function()
                    local typeArgs = Array.CreateInstance(TypeT, 1)
                    typeArgs:SetValue(rowType, 0)
                    local generic = method:MakeGenericMethod(typeArgs)
                    local paramCount = generic:GetParameters().Length
                    local args = Array.CreateInstance(ObjT, paramCount)
                    return generic:Invoke(Svc.Data, args)
                end)
                if ok and sheet ~= nil then return sheet end
            end
        end
    end

    error("Unable to load sheet: " .. name)
end

-- Exposed so tests can stub Excel sheet loading without a live Dalamud runtime.
N.GetCleanupSheet = GetSheet

local function LoadArmoireItems()
    local cabinetSheet = N.GetCleanupSheet("Cabinet")
    local eligible = {}
    local count = 0

    for row in luanet.each(cabinetSheet) do
        local item = row and row.Item
        local itemId = item and tonumber(item.RowId) or 0
        if itemId > 0 then
            eligible[itemId] = true
            count = count + 1
        end
    end

    assert(count > 0, "Armoire data unavailable")
    N.LogOnly("Inventory cleanup loaded " .. count .. " Armoire entries.")
    return eligible
end

local function EnsureLoaded()
    if state.initialized then return end
    state.itemSheet = N.GetCleanupSheet("Item")
    state.classJobSheet = N.GetCleanupSheet("ClassJob")
    state.armoireEligible = LoadArmoireItems()
    state.initialized = true
end

local function IsInArmoire(itemId)
    local ok, result = pcall(function()
        if not IPC or not IPC.IsInstalled or not IPC.IsInstalled("InventoryTools") then
            return nil
        end
        if not IPC.InventoryTools or not IPC.InventoryTools.IsInitialized() then
            return nil
        end
        local count = tonumber(IPC.InventoryTools.ItemCount(itemId, Svc.PlayerState.ContentId, ARMOIRE_TYPE))
        if not count or count <= 0 then return false end

        -- Allagan Tools can retain a count across logins. AutoRetainer marks
        -- its answer as cached whenever the character's cabinet is unavailable.
        if not state.cabinetManagerField then
            local services = N.FindType("AutoRetainer.Services.AutoRetainerServiceManager", true)
            state.cabinetManagerField = services and services:GetField("CabinetManager")
        end
        local manager = state.cabinetManagerField and state.cabinetManagerField:GetValue(nil)
        if not manager then return false end
        local found, cached, items = manager:TryGetStoredCabinetItems()
        return found == true and cached == false and items ~= nil and items:Contains(itemId)
    end)
    return ok and result == true
end

local function IsEquipment(row)
    local slot = row and row.EquipSlotCategory
    return slot ~= nil and (tonumber(slot.RowId) or 0) > 0
end

local function GetDesynthSkill(row)
    local repair = row and row.ClassJobRepair
    local jobId = repair and tonumber(repair.RowId) or 0
    if jobId < 8 or jobId > 15 then return 0 end

    local job = state.classJobSheet:GetRow(jobId)
    if job == nil then return 0 end
    return tonumber(Svc.PlayerState:GetDesynthesisLevel(job))
end

local function GivesDesynthXP(row, skill)
    local levelItem = row and row.LevelItem
    local itemLevel = levelItem and tonumber(levelItem.RowId) or 0
    local cap = C.DesynthCap or 780
    return skill > 0 and skill < cap and skill < itemLevel + 50
end

local function EvaluateItem(itemId, row)
    if not IsEquipment(row) then
        return false, "Not equipment"
    end

    local protected = C.InventoryCleanupProtectedItems
    if protected and protected[itemId] then
        return false, "Protected item"
    end

    -- Rule 1: Preserve Armoire-eligible items unless a copy is confirmed in the Armoire.
    if state.armoireEligible and state.armoireEligible[itemId] then
        local stored = IsInArmoire(itemId)
        if stored ~= true then
            return false, "Armoire copy not confirmed"
        end
    end

    -- Rule 2: Desynthesize level 100 equipment or equipment that still grants desynthesis XP.
    if (tonumber(row.Desynth) or 0) <= 0 then
        return false, "Cannot desynthesize"
    end

    local skill = GetDesynthSkill(row)
    if skill == nil or skill <= 0 then
        return false, "Desynthesis unavailable"
    end

    if (tonumber(row.LevelEquip) or 0) == 100 then
        return true, "Level 100"
    end

    if GivesDesynthXP(row, skill) then
        return true, "Grants desynthesis XP"
    end

    return false, "No desynthesis XP"
end

local function Desynthesize(bag, slot, expectedId, expectedHQ)
    if S.stopping then return false, "stopped" end
    if not N.WaitFor(N.Free, 3) then
        N.LogOnly("Inventory cleanup: player unavailable or busy.")
        return false, "busy"
    end

    local minSlots = C.InventoryCleanupMinFreeSlots or 3
    if Inventory.GetFreeInventorySlots() < minSlots then
        N.Log("Inventory cleanup paused: fewer than " .. tostring(minSlots) .. " free inventory slots.")
        return false, "low_slots"
    end

    -- Waiting for the player may have yielded since the eligibility check.
    if state.armoireEligible[expectedId] and not IsInArmoire(expectedId) then
        return false, "armoire_copy_unconfirmed"
    end
    -- Re-read the exact slot immediately before performing any destructive action.
    local bagObj = Inventory[bag]
    local item = bagObj and bagObj[slot]
    if not item
        or tonumber(item.BaseItemId) ~= expectedId
        or item.IsHighQuality ~= expectedHQ then
        N.Log("Inventory cleanup stopped: slot changed (" .. bag .. ":" .. tostring(slot) .. ").")
        return false, "slot_changed"
    end

    item:Desynth()
    N.Sleep(3)

    for _ = 1, 40 do
        if S.stopping then return false, "stopped" end
        local liveBag = Inventory[bag]
        local current = liveBag and liveBag[slot]
        local removed = (current == nil) or (tonumber(current.BaseItemId) ~= expectedId)
        if removed and not Svc.Condition[DESYNTH_CONDITION] and N.Free() then
            return true
        end
        N.Sleep(0.25)
    end

    N.Log("Inventory cleanup stopped: desynthesis could not be confirmed.")
    return false, "unconfirmed"
end

function N.RunInventoryCleanup(deadline)
    if not C.EnableInventoryCleanup or state.disabled or S.stopping then return end

    local previousActivity = S.activity
    S.activity = "Cleanup"

    local ok, err = pcall(function()
        local dryRun = C.InventoryCleanupDryRun ~= false
        local maxActions = math.floor(C.InventoryCleanupMaxActions or 140)
        if not dryRun and maxActions < 1 then return end
        if not Svc.PlayerState.IsLoaded then
            N.LogOnly("Inventory cleanup skipped: player data not loaded.")
            return
        end
        if not N.Free() then
            N.LogOnly("Inventory cleanup skipped: player unavailable or busy.")
            return
        end
        if not Quests.IsQuestComplete(DESYNTH_QUEST_ID) then
            state.disabled = true
            N.Log("Inventory cleanup disabled for this session: desynthesis quest not completed.")
            return
        end

        EnsureLoaded()

        local itemBudget = C.InventoryCleanupItemBudget or 6
        local safety = C.SafetyBuffer or 10
        local candidates = 0
        local processed = 0
        local pausedForDeadline = false
        local stoppedEarly = false

        for _, bag in ipairs(BAGS) do
            local container = Inventory[bag]
            if container then
                for slot = 0, container.Count - 1 do
                    if S.stopping then
                        stoppedEarly = true
                        break
                    end

                    local liveBag = Inventory[bag]
                    local item = liveBag and liveBag[slot]
                    local itemId = item and tonumber(item.BaseItemId) or 0
                    if itemId > 0 then
                        local row = state.itemSheet:GetRow(itemId)
                        if row ~= nil then
                            local shouldDesynth, reason = EvaluateItem(itemId, row)
                            if shouldDesynth then
                                candidates = candidates + 1

                                if not dryRun and deadline and deadline < math.huge
                                    and os.time() + itemBudget + safety > deadline then
                                    pausedForDeadline = true
                                    N.LogOnly("Inventory cleanup paused before next scheduled activity.")
                                    break
                                end

                                N.LogOnly(string.format(
                                    "[Inventory Cleanup] %s | %s:%d | %s | %s",
                                    dryRun and "WOULD DESYNTH" or "DESYNTH",
                                    bag,
                                    slot,
                                    tostring(row.Name),
                                    reason
                                ))

                                if not dryRun then
                                    local success, stopReason = Desynthesize(
                                        bag,
                                        slot,
                                        itemId,
                                        item.IsHighQuality
                                    )
                                    if not success then
                                        stoppedEarly = true
                                        N.LogOnly("[Inventory Cleanup] Pass ended (" .. tostring(stopReason) .. ").")
                                        break
                                    end

                                    processed = processed + 1
                                    if N.stats then
                                        N.stats.cleanupDesynthed = (N.stats.cleanupDesynthed or 0) + 1
                                    end
                                    if processed >= maxActions then
                                        stoppedEarly = true
                                        break
                                    end
                                end
                            elseif IsEquipment(row) then
                                N.LogOnly(string.format(
                                    "[Inventory Cleanup] KEEP | %s | %s",
                                    tostring(row.Name),
                                    reason
                                ))
                            end
                        end
                    end
                end
            end
            if pausedForDeadline or stoppedEarly then break end
        end

        if N.stats then
            N.stats.cleanupPasses = (N.stats.cleanupPasses or 0) + 1
            if dryRun then N.stats.cleanupDryCandidates = candidates end
        end

        if dryRun then
            N.Log(string.format("Inventory cleanup (dry run): %d eligible items (details in /xllog)", candidates))
        elseif processed > 0 or pausedForDeadline then
            local suffix = pausedForDeadline and " (paused for next activity)" or ""
            N.Log(string.format("Inventory cleanup: desynthesized %d items%s", processed, suffix))
        else
            N.LogOnly("Inventory cleanup: 0 eligible items")
        end
    end)

    S.activity = previousActivity
    if not ok then
        N.Log("Inventory cleanup error: " .. tostring(err))
    end
end
