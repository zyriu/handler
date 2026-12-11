-- Run from the repository root with Lua 5.4.
dofile("config.lua")
dofile("core.lua")
dofile("stats.lua")
dofile("cleanup.lua")

local H = Handler
local C = H.CFG
local S = H.state

local logs = {}
local commands = {}
local yielded = {}
local now = 1000
os.time = function() return now end
H.Log = function(msg) logs[#logs + 1] = msg end
H.LogOnly = function(msg) logs[#logs + 1] = msg end
H.Sleep = function(seconds) now = now + seconds end

Svc = {
    Condition = { [39] = false },
    Commands = {
        ProcessCommand = function(_, cmd) commands[#commands + 1] = cmd end,
    },
}
Player = { Available = true, IsBusy = false, IsInDuty = false }

local onRun
yield = function(cmd)
    yielded[#yielded + 1] = cmd
    if onRun then onRun(cmd) end
end

local function reset()
    logs, commands, yielded = {}, {}, {}
    now = 1000
    S.activity, S.stopping, S.ownsCleanup = "Idle", false, false
    Player.Available, Player.IsBusy, Player.IsInDuty = true, false, false
    Svc.Condition[39] = false
    onRun = nil
    H.ResetStats()
end

-- 1. Disabled by default: nothing runs.
reset()
assert(C.EnableInventoryCleanup == false)
H.RunInventoryCleanup()
assert(#yielded == 0 and #commands == 0 and H.stats.cleanupRuns == 0)

C.EnableInventoryCleanup = true

-- 2. Echo completion (dry run or live) exits immediately without sending /snd stop.
reset()
onRun = function(cmd)
    assert(cmd == '/snd run "Clean Inventory"')
    TriggerData = { type = 10 } -- Say chat must not spoof Echo completion
    H.OnCleanupChat("[Inventory Cleanup] Desynthesized: 99 items")
    TriggerData = { type = 56 }
    H.OnCleanupChat("[Inventory Cleanup] Starting...") -- ignored
    H.OnCleanupChat("[Inventory Cleanup] Eligible for desynth: 4 items")
    TriggerData = nil
end
H.RunInventoryCleanup()
assert(#yielded == 1 and #commands == 0 and H.stats.cleanupRuns == 1)
assert(S.activity == "Idle" and not S.ownsCleanup)

-- 3. Active desynthesis keeps extending idle grace until completion echo arrives.
reset()
local ticks = 0
local origSleep = H.Sleep
H.Sleep = function(seconds)
    origSleep(seconds)
    ticks = ticks + 1
    if ticks <= 40 then
        Svc.Condition[39] = (ticks % 2 == 1)
    elseif ticks == 41 then
        Svc.Condition[39] = false
        H.OnCleanupChat("[Inventory Cleanup] Desynthesized: 5 items")
    end
end
H.RunInventoryCleanup()
H.Sleep = origSleep
assert(#yielded == 1 and #commands == 0 and ticks == 41 and S.activity == "Idle")

-- 4. Idle grace fallback stops the local macro if no completion echo arrives.
reset()
H.RunInventoryCleanup()
assert(#yielded == 1 and commands[1] == '/snd stop "Clean Inventory"')
assert(now >= 1000 + C.InventoryCleanupIdleGrace and not S.ownsCleanup)

-- 5. Approaching deadline skips launching when window is too short.
reset()
H.RunInventoryCleanup(1000 + C.InventoryCleanupMinWindow + C.SafetyBuffer - 1)
assert(#yielded == 0 and #commands == 0 and H.stats.cleanupRuns == 0)

-- 6. Approaching deadline mid-run stops Clean Inventory cleanly.
reset()
H.Sleep = function(seconds)
    origSleep(seconds)
    Svc.Condition[39] = true -- keep it active so idle grace doesn't trigger first
    if #commands > 0 then Svc.Condition[39] = false end
end
H.RunInventoryCleanup(1060)
H.Sleep = origSleep
assert(#yielded == 1 and commands[1] == '/snd stop "Clean Inventory"')
assert(now <= 1060 and S.activity == "Idle" and not S.ownsCleanup)

print("Local Clean Inventory macro handoff tests passed.")
