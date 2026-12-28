--[=====[
[[SND Metadata]]
author: Handler
version: 0.4.0
description: Modular big fish, ocean fishing, GATEs, retainers, inventory cleanup and HoH scheduler
plugin_dependencies: []
dependencies: []
configs:
  BigFishPriority:
    section: Activities
    description: Priority for timed fish on your GatherBuddy Reborn auto-gather list, caught with your own AutoHook presets (1 is highest, 0 disables).
    type: int
    default: 0
    min: 0
    max: 9
  GatesPriority:
    section: Activities
    description: Priority for GATEs (1 is highest, 0 disables).
    type: int
    default: 1
    min: 0
    max: 9
  FishingPriority:
    section: Activities
    description: Priority for ocean fishing (1 is highest, 0 disables).
    type: int
    default: 2
    min: 0
    max: 9
  RetainersPriority:
    section: Activities
    description: Priority for retainer ventures (1 is highest, 0 disables).
    type: int
    default: 3
    min: 0
    max: 9
  HoHPriority:
    section: Activities
    description: Priority for Heaven-on-High (1 is highest, 0 disables).
    type: int
    default: 4
    min: 0
    max: 9
  EnableBreaks:
    section: Session
    description: Take human-like breaks between activities (~15 min, timed around GATEs and fishing).
    type: bool
    default: true
  EnableInventoryCleanup:
    section: Session
    description: Run the local "Clean Inventory" SND macro after collecting retainers.
    type: bool
    default: false
  EnableGMAlert:
    section: Safety
    description: Monitor for nearby GMs, GM chat messages, and Mordion Gaol.
    type: bool
    default: true
  GMAlertStopRun:
    section: Safety
    description: Stop Handler and active automation plugins immediately on GM detection.
    type: bool
    default: true
  GMAlertKillGame:
    section: Safety
    description: Hard-close FFXIV via /xlkill on GM detection (last resort).
    type: bool
    default: false
  EnableHoardAchievements:
    section: Achievements
    description: Track hoard goals and retire HoH when complete.
    type: bool
    default: true
  EnableTankAchievements:
    section: Achievements
    description: Track tank goals and the next tank job.
    type: bool
    default: false
  SaveSlot:
    section: Heaven-on-High
    default: 1
    min: 1
    max: 2
  StopOnAchievement:
    section: Heaven-on-High
    description: Stop HoH when For the Hoard VII is earned.
    default: false
  RecordSpots:
    section: Heaven-on-High
    default: false
[[End Metadata]]
--]=====]

-- [[HANDLER_MODULES]]

-- All callbacks must be defined in the main macro for SND to register them.
function OnChatMessage()
    if Handler and Handler.OnChatMessage then Handler.OnChatMessage() end
end

function OnStop()
    if Handler and Handler.Stop then Handler.Stop() end
end

assert(Handler and Handler.Start, "Handler modules missing; rebuild Handler.lua")
if not _G.HANDLER_NO_AUTOSTART then Handler.Start() end
