-- All timing budgets are in seconds.
Handler = Handler or {}
Handler.CFG = {
    BigFishPriority = 0, -- opt-in
    GatesPriority = 1,
    FishingPriority = 2,
    RetainersPriority = 3,
    HoHPriority = 4,
    EnableBigFish = false,
    EnableFishing = true,
    EnableGates = true,
    EnableRetainers = true,
    EnableHoH = true,
    EnableBreaks = true,
    EnableInventoryCleanup = false,
    InventoryCleanupMacro = "Clean Inventory",
    InventoryCleanupTimeout = 600,
    InventoryCleanupIdleGrace = 15,
    InventoryCleanupMinWindow = 30,
    EnableHoardAchievements = true,
    EnableTankAchievements = false,
    HoardTargetTier = "VII",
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
    FishingVoyage = 1620, -- boarding queue, voyage and return
    GateDuration = 300,   -- play time and exit after entry closes
    BigFishTravel = 120,          -- expected trip to the fishing spot
    BigFishTravelTimeout = 360,
    BigFishRetry = 60,
    BigFishRefresh = 60,          -- how often the GBR list is read again
    BigFishMinWindow = 60,        -- skip windows with less time left than this
    BigFishEndGrace = 10,
    BigFishIdleRestart = 45,
    -- Prep before the window is estimated from the preset stages and intuition fish.
    BigFishBasePrep = 60,
    BigFishStagePrep = 240,       -- per AutoHook preset stage before the last
    BigFishPredatorPrep = 45,     -- per intuition fish
    BigFishMoochPrep = 60,
    BigFishMaxPrep = 900,
    -- Exact prep in seconds by fish name or item ID, for example { ["The Ruby Dragon"] = 720 }.
    BigFishPrepOverrides = {},
    RetainerBudget = 70,
    RetainerTimeout = 180,
    RetainerRetry = 300,
    HoHRunBudget = 62,
    HoHTravelBudget = 90,
    -- Minimum and maximum pause in seconds before each action. { 0, 0 } skips the pause.
    HoHActionDelays = {
        EntryMenu = { 0.15, 0.40 },
        SaveSlot = { 0.20, 0.50 },
        Commence = { 0.15, 0.40 },
        Intuition = { 0.15, 0.55 },
    },
    InnTravelBudget = 45,
    InnTravelRetries = 3,
    InnTravelAttemptTimeout = 100,
    SafetyBuffer = 10,
    PollInterval = 1,
    QuietHoH = true,
    -- Human-like break intervals (active seconds before break) and durations (seconds).
    BreakIntervals = {
        { weight = 80, min = 3300, max = 5700 }, -- 55-95 min active
        { weight = 20, min = 5700, max = 8100 }, -- 95-135 min active
    },
    BreakDurations = {
        { weight = 20, min = 360,  max = 600  }, -- 6-10 min shorter break
        { weight = 65, min = 720,  max = 1080 }, -- 12-18 min (~15 min) clean break
        { weight = 15, min = 1080, max = 1440 }, -- 18-24 min longer break
    },
    BreakSkippedGateThreshold = 0.65,
    BreakOverdueClampAfter = 2400,
    BreakMinFitDuration = 600,
    -- Anti-GM detection and emergency alert settings (inspired by AutoFateGrind / AutoHuntGrinder).
    EnableGMAlert = true,
    GMAlertStopRun = true,
    GMAlertToast = true,
    GMAlertChat = true,
    GMAlertSound = true,
    GMAlertBeepCount = 1,
    GMAlertBeepDurationMs = 200,
    GMAlertBeepFrequencyHz = 1000,
    GMAlertCommands = {},
    GMAlertKillGame = false,
    GMScanInterval = 0.5,
}
Handler.VERSION = "0.4.1"

function Handler.ReadSessionToggle(key, fallback)
    local ok, value = pcall(function() return Config.GetBool(key, fallback) end)
    if ok and type(value) == "boolean" then return value end
    return fallback
end

function Handler.ReadPriority(key, fallback)
    local ok, value = pcall(function() return Config.GetInt(key, fallback) end)
    local rank = ok and tonumber(value) or tonumber(fallback)
    if not rank then return 0 end
    return math.max(0, math.min(9, math.floor(rank)))
end
