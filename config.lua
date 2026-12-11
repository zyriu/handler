-- All timing budgets are in seconds.
Handler = Handler or {}
Handler.CFG = {
    EnableFishing = true,
    EnableGates = true,
    EnableRetainers = true,
    EnableHoH = true,
    EnableBreaks = true,
    EnableInventoryCleanup = true,
    InventoryCleanupDryRun = true,
    DesynthCap = 780,
    InventoryCleanupMaxActions = 140,
    InventoryCleanupMinFreeSlots = 3,
    InventoryCleanupItemBudget = 6,
    -- Optional item IDs that must never be desynthesized, e.g. { [12345] = true }.
    InventoryCleanupProtectedItems = {},
    EnableHoardAchievements = true,
    EnableTankAchievements = false,
    HoardTargetTier = "VII",
    RequireSixthSense = true,
    TankTargetTier = "VI",
    IncludeLegacyTankMounts = true,
    TankJobPriority = { "PLD", "WAR", "DRK", "GNB" },
    TankGearsets = { PLD = nil, WAR = nil, DRK = nil, GNB = nil },
    AchievementQueryDelay = 0.5,
    AchievementTimeout = 10,
    SaucerTravel = 30,
    GateApproach = 40,
    GateTimeout = 900,
    AirForceEntry = 480,
    WindEntry = 120,
    WindLead = 20,
    FishingLatest = 780,
    FishingTimeout = 3600,
    RetainerBudget = 70,
    RetainerTimeout = 180,
    RetainerRetry = 300,
    HoHRunBudget = 62,
    HoHSixthSenseBudget = 700, -- includes a 600-second search, entry and exit
    HoHTravelBudget = 90,
    -- Minimum and maximum pause in seconds before each action. { 0, 0 } skips the pause.
    HoHActionDelays = {
        EntryMenu = { 0.15, 0.40 },
        SaveSlot = { 0.20, 0.50 },
        Commence = { 0.15, 0.40 },
        Intuition = { 0.15, 0.55 },
    },
    InnTravelBudget = 45,
    SafetyBuffer = 10,
    PollInterval = 1,
    QuietHoH = true
}
Handler.VERSION = "0.3.0"

function Handler.ReadSessionToggle(key, fallback)
    local ok, value = pcall(function() return Config.GetBool(key, fallback) end)
    if ok and type(value) == "boolean" then return value end
    return fallback
end

function Handler.ReadPriority(key, fallback)
    local ok, value = pcall(function() return Config.GetInt(key, fallback) end)
    local rank = ok and tonumber(value)
    if not rank then return fallback end
    return math.max(1, math.min(9, math.floor(rank)))
end
