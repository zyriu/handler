-- Run from the repository root with Lua 5.4.
dofile("config.lua")
dofile("core.lua")
dofile("stats.lua")
dofile("cleanup.lua")

local H = Handler
local C = H.CFG
local S = H.state

local logs = {}
local now = 1000
os.time = function() return now end
H.Log = function(msg) logs[#logs + 1] = msg end
H.LogOnly = function(msg) logs[#logs + 1] = msg end
H.Sleep = function(seconds) now = now + math.floor(seconds) end

luanet = {
    each = function(t)
        local i = 0
        return function() i = i + 1; return t[i] end
    end,
}

local items = {
    [1] = { Name = "Potion", EquipSlotCategory = { RowId = 0 }, Desynth = 0, LevelEquip = 1, LevelItem = { RowId = 1 }, ClassJobRepair = { RowId = 14 } },
    [2] = { Name = "Protected Ring", EquipSlotCategory = { RowId = 12 }, Desynth = 1, LevelEquip = 100, LevelItem = { RowId = 700 }, ClassJobRepair = { RowId = 11 } },
    [3] = { Name = "Armoire Hat", EquipSlotCategory = { RowId = 3 }, Desynth = 1, LevelEquip = 100, LevelItem = { RowId = 700 }, ClassJobRepair = { RowId = 13 } },
    [4] = { Name = "Lvl100 Sword", EquipSlotCategory = { RowId = 1 }, Desynth = 1, LevelEquip = 100, LevelItem = { RowId = 700 }, ClassJobRepair = { RowId = 9 } },
    [5] = { Name = "XP Gloves", EquipSlotCategory = { RowId = 5 }, Desynth = 1, LevelEquip = 90, LevelItem = { RowId = 660 }, ClassJobRepair = { RowId = 12 } },
    [6] = { Name = "Old Boots", EquipSlotCategory = { RowId = 8 }, Desynth = 1, LevelEquip = 50, LevelItem = { RowId = 100 }, ClassJobRepair = { RowId = 12 } },
    [7] = { Name = "No Desynth Coat", EquipSlotCategory = { RowId = 4 }, Desynth = 0, LevelEquip = 100, LevelItem = { RowId = 700 }, ClassJobRepair = { RowId = 13 } },
}

local jobs = {
    [9] = { RowId = 9, Skill = 780 },
    [11] = { RowId = 11, Skill = 700 },
    [12] = { RowId = 12, Skill = 650 },
    [13] = { RowId = 13, Skill = 600 },
}

local cabinet = {
    { Item = { RowId = 3 } },
}

H.GetCleanupSheet = function(name)
    if name == "Cabinet" then return cabinet end
    if name == "Item" then return { GetRow = function(_, id) return items[id] end } end
    if name == "ClassJob" then return { GetRow = function(_, id) return jobs[id] end } end
    error("Unexpected sheet: " .. tostring(name))
end

local armoireCounts = { [3] = 0 }
local itInstalled = true
local cabinetItems = {}
local cabinetCached = false
local cabinetManager = {
    TryGetStoredCabinetItems = function()
        return true, cabinetCached, { Contains = function(_, id) return cabinetItems[id] == true end }
    end,
}
H.FindType = function(name)
    assert(name == "AutoRetainer.Services.AutoRetainerServiceManager")
    return { GetField = function(_, field)
        assert(field == "CabinetManager")
        return { GetValue = function() return cabinetManager end }
    end }
end
local freeSlots = 10
local questComplete = true
local desynthedIds = {}

Svc = {
    PlayerState = {
        IsLoaded = true,
        ContentId = 12345,
        GetDesynthesisLevel = function(_, job) return job.Skill end,
    },
    Condition = { [39] = false },
}
Player = { Available = true, IsBusy = false, IsInDuty = false }
Quests = { IsQuestComplete = function(id) assert(id == 65688); return questComplete end }
IPC = {
    IsInstalled = function(name) return name == "InventoryTools" and itInstalled end,
    InventoryTools = {
        IsInitialized = function() return true end,
        ItemCount = function(itemId, cid, containerType)
            assert(cid == 12345 and containerType == 2500)
            return armoireCounts[itemId] or 0
        end,
    },
}

local function makeBag(entries)
    local bag = { Count = #entries }
    for idx, entry in ipairs(entries) do
        local slot = idx - 1
        bag[slot] = {
            BaseItemId = entry.id,
            IsHighQuality = entry.hq or false,
            Desynth = function(self)
                desynthedIds[#desynthedIds + 1] = self.BaseItemId
                bag[slot] = { BaseItemId = 0, IsHighQuality = false }
            end,
        }
    end
    return bag
end

local function resetBags()
    Inventory = {
        GetFreeInventorySlots = function() return freeSlots end,
        Inventory1 = makeBag({ { id = 1 }, { id = 2 }, { id = 3 }, { id = 4 }, { id = 5 }, { id = 6 }, { id = 7 } }),
        Inventory2 = makeBag({}),
        Inventory3 = makeBag({}),
        Inventory4 = makeBag({}),
    }
end

C.EnableInventoryCleanup = true
C.InventoryCleanupDryRun = true
C.InventoryCleanupProtectedItems = { [2] = true }

-- 1. Dry-run finds Lvl100 Sword (#4) and XP Gloves (#5); preserves Armoire (#3, count=0), protected (#2), old (#6), non-desynth (#7).
H.ResetStats()
H.ResetInventoryCleanup()
resetBags()
H.RunInventoryCleanup()
assert(#desynthedIds == 0)
assert(H.stats.cleanupPasses == 1 and H.stats.cleanupDryCandidates == 2 and H.stats.cleanupDesynthed == 0)

-- 2. Live run with confirmed Armoire copy (#3, count=1) desynths #3, #4, #5.
C.InventoryCleanupDryRun = false
armoireCounts[3] = 1
cabinetItems[3] = true
H.ResetStats()
resetBags()
H.RunInventoryCleanup()
assert(#desynthedIds == 3 and desynthedIds[1] == 3 and desynthedIds[2] == 4 and desynthedIds[3] == 5)
assert(H.stats.cleanupDesynthed == 3)

-- 3. Missing InventoryTools preserves Armoire-eligible item (#3) safely.
desynthedIds = {}
itInstalled = false
resetBags()
H.RunInventoryCleanup()
assert(#desynthedIds == 2 and desynthedIds[1] == 4 and desynthedIds[2] == 5)
itInstalled = true

-- A positive plugin count alone cannot authorize destroying the remaining copy.
local function checkArmoireKept()
    desynthedIds = {}
    resetBags()
    H.RunInventoryCleanup()
    assert(table.concat(desynthedIds, ",") == "4,5" and Inventory.Inventory1[2].BaseItemId == 3)
end
cabinetItems[3] = false
checkArmoireKept()
cabinetItems[3], cabinetCached = true, true
checkArmoireKept()
cabinetCached = false
local savedManager = cabinetManager
cabinetManager = nil
checkArmoireKept()
cabinetManager = savedManager

-- The live confirmation can change while waiting to act on the selected slot.
desynthedIds = {}
resetBags()
local waitFor = H.WaitFor
H.WaitFor = function(...) cabinetItems[3] = false; return waitFor(...) end
H.RunInventoryCleanup()
assert(#desynthedIds == 0 and Inventory.Inventory1[2].BaseItemId == 3)
H.WaitFor = waitFor
cabinetItems[3] = true

-- Enforce the configured maximum for live actions across bag boundaries.
for _, limit in ipairs({ 0, 1, 2 }) do
    desynthedIds = {}
    resetBags()
    Inventory.Inventory1 = makeBag({ { id = 4 } })
    Inventory.Inventory2 = makeBag({ { id = 5 }, { id = 4 } })
    C.InventoryCleanupMaxActions = limit
    H.RunInventoryCleanup()
    assert(#desynthedIds == limit)
end
C.InventoryCleanupMaxActions = 0
C.InventoryCleanupDryRun = true
desynthedIds = {}
resetBags()
H.RunInventoryCleanup()
assert(#desynthedIds == 0 and H.stats.cleanupDryCandidates == 3)
C.InventoryCleanupDryRun = false
C.InventoryCleanupMaxActions = 140

-- 4. Deadline pauses cleanup before the next scheduled activity.
desynthedIds = {}
now = 1000
resetBags()
-- Allow only 1 item (each takes 3s in our stub Sleep; deadline 1018 lets first start at 1000+6+10=1016<=1018, second at 1003+6+10=1019>1018).
H.RunInventoryCleanup(1018)
assert(#desynthedIds == 1 and desynthedIds[1] == 3)

-- 5. Low free slots pauses cleanly without desynthing.
desynthedIds = {}
freeSlots = 2
resetBags()
H.RunInventoryCleanup()
assert(#desynthedIds == 0)
freeSlots = 10

-- 6. Incomplete desynthesis quest disables cleanup cleanly for the session.
questComplete = false
H.ResetInventoryCleanup()
resetBags()
H.RunInventoryCleanup()
assert(#desynthedIds == 0)
questComplete = true
resetBags()
H.RunInventoryCleanup()
assert(#desynthedIds == 0)

print("Inventory cleanup dry-run, Armoire guard, desynth rules, deadline pause, low slots and quest check passed.")
