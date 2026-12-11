--[=====[
[[SND Metadata]]
author: Handler
version: 0.3.0
description: Modular ocean fishing, GATEs, retainers, inventory cleanup and HoH scheduler
plugin_dependencies: []
dependencies: []
configs:
  EnableGates:
    section: Activities
    description: Run GATEs this session.
    type: bool
    default: true
  EnableFishing:
    section: Activities
    description: Run ocean fishing this session.
    type: bool
    default: true
  EnableRetainers:
    section: Activities
    description: Run retainer ventures this session.
    type: bool
    default: true
  EnableHoH:
    section: Activities
    description: Run Heaven-on-High this session.
    type: bool
    default: true
  PriorityOrder:
    section: Activities
    description: Highest first. Checked activities omitted here run last.
    type: string
    default: "GATEs, Fishing, Retainers, HoH"
  EnableBreaks:
    section: Session
    description: Take breaks between activities.
    type: bool
    default: true
  EnableInventoryCleanup:
    section: Inventory Cleanup
    description: Desynthesize eligible equipment in bags 1-4 after collecting retainers.
    type: bool
    default: true
  InventoryCleanupDryRun:
    section: Inventory Cleanup
    description: Log eligible items to /xllog without desynthesizing them.
    type: bool
    default: true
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
  SixthSense:
    section: Heaven-on-High
    default: false
  StopOnAchievement:
    section: Heaven-on-High
    description: Stop HoH when the final achievement for the selected mode is earned.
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
