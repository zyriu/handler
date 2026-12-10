--[=====[
[[SND Metadata]]
author: Handler
version: 0.2.0
description: Modular ocean fishing, GATEs, retainers and HoH scheduler
plugin_dependencies: []
dependencies:
- source: https://github.com/zyriu/handler/blob/main/config.lua
- source: https://github.com/zyriu/handler/blob/main/core.lua
- source: https://github.com/zyriu/handler/blob/main/stats.lua
- source: https://github.com/zyriu/handler/blob/main/achievements.lua
- source: https://github.com/zyriu/handler/blob/main/breaks.lua
- source: https://github.com/zyriu/handler/blob/main/retainers.lua
- source: https://github.com/zyriu/handler/blob/main/fishing.lua
- source: https://github.com/zyriu/handler/blob/main/gates.lua
- source: https://github.com/zyriu/handler/blob/main/hoh.lua
- source: https://github.com/zyriu/handler/blob/main/scheduler.lua
configs:
  EnableGates:
    section: Activities
    description: Run GATEs this session.
    type: bool
    default: true
  GatesPriority:
    section: Activities
    description: Priority for GATEs (1 is highest).
    type: int
    default: 1
    min: 1
    max: 9
  EnableFishing:
    section: Activities
    description: Run ocean fishing this session.
    type: bool
    default: true
  FishingPriority:
    section: Activities
    description: Priority for ocean fishing (1 is highest).
    type: int
    default: 2
    min: 1
    max: 9
  EnableRetainers:
    section: Activities
    description: Run retainer ventures this session.
    type: bool
    default: true
  RetainersPriority:
    section: Activities
    description: Priority for retainer ventures (1 is highest).
    type: int
    default: 3
    min: 1
    max: 9
  EnableHoH:
    section: Activities
    description: Run Heaven-on-High this session.
    type: bool
    default: true
  HoHPriority:
    section: Activities
    description: Priority for Heaven-on-High (1 is highest).
    type: int
    default: 4
    min: 1
    max: 9
  EnableBreaks:
    section: Session
    description: Take breaks between activities.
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
    default: 1
    min: 1
    max: 2
  SixthSense:
    default: false
  ForTheHoard:
    default: 0
  TroubleWithBuried:
    default: 0
  StopOnAchievement:
    default: false
  RecordSpots:
    default: false
[[End Metadata]]
--]=====]

-- All callbacks must be defined in the main macro for SND to register them.
function OnChatMessage()
    if Handler and Handler.OnChatMessage then Handler.OnChatMessage() end
end

function OnStop()
    if Handler and Handler.Stop then Handler.Stop() end
end

assert(Handler and Handler.Start,"Handler modules missing; check dependencies")
Handler.Start()
