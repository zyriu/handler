--[=====[
[[SND Metadata]]
author: Handler
version: 0.1.0
description: Modular ocean fishing, GATEs, retainers and HoH scheduler
plugin_dependencies:
- vnavmesh
- AutoRetainer
- AutoHook
- Lifestream
- Saucy
dependencies:
- source: https://github.com/zyriu/handler/blob/main/config.lua
- source: https://github.com/zyriu/handler/blob/main/core.lua
- source: https://github.com/zyriu/handler/blob/main/stats.lua
- source: https://github.com/zyriu/handler/blob/main/breaks.lua
- source: https://github.com/zyriu/handler/blob/main/retainers.lua
- source: https://github.com/zyriu/handler/blob/main/fishing.lua
- source: https://github.com/zyriu/handler/blob/main/gates.lua
- source: https://github.com/HeyKupo/GetItDoneKupo/blob/v1.4.5/HoH/hoh_hoard.lua
- source: https://github.com/zyriu/handler/blob/main/hoh.lua
- source: https://github.com/zyriu/handler/blob/main/scheduler.lua
configs:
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
