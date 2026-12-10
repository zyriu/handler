-- Run from the repository root with Lua 5.4.
dofile("config.lua")
dofile("core.lua")
dofile("achievements.lua")
local H = Handler
local C = H.CFG
C.HoardTargetTier = "II"
C.AchievementTimeout = 2
local saved = { ForTheHoard = 30000, TroubleWithBuried = 100 }
Config = {
    GetInt = function(key, fallback) return saved[key] or fallback end,
    Set = function(key, value) saved[key] = value end,
}

local hoard, buried = 3816, 1666
local counts = { [hoard] = 0, [buried] = 0 }
local completed = { [1661] = true, [1662] = true }
local ach = { IsLoaded = false }
Player = { Available = true, Achievements = ach }
local now, loadAt, listRequests, completionChecks = 0, nil, 0, 0
local deliverList = true
os.time = function() return math.floor(now) end
H.Sleep = function(seconds)
    now = now + seconds
    if loadAt and now >= loadAt then
        ach.IsLoaded = true
        loadAt = nil
    end
end
H.Log = function() end
H.LogOnly = H.Log
Dalamud = { Log = H.Log }
function ach:RequestProgress(id)
    self.Progress = { Id = id, IsLoaded = counts[id] ~= nil, Current = counts[id], Max = id == hoard and 30000 or 100 }
    return true
end
function ach:RequestCompleted()
    listRequests = listRequests + 1
    if deliverList then loadAt = now + 1 end
end
function ach:IsComplete(id)
    assert(self.IsLoaded, "Completion checked before the list arrived")
    completionChecks = completionChecks + 1
    return completed[id] == true
end

H.InitializeAchievements()
assert(H.achievements.ready and C.EnableHoH and listRequests == 0)
assert(saved.ForTheHoard == 0 and saved.TroubleWithBuried == 0)

-- Only the incomplete chain crossing its next threshold needs verification.
counts[hoard], counts[buried] = 99, 99
assert(H.RefreshAchievements())
H.NoteHoardFound(false)
assert(H.achievements.pendingRefresh.hoard)
counts[hoard] = 100
H.ProcessPendingAchievementRefreshes()
assert(H.GetHoardGoal().forTheHoard.complete and not H.GetHoardGoal().complete)
H.NoteHoardFound(false)
assert(not H.achievements.pendingRefresh.hoard)
H.NoteHoardFound(true)
assert(H.achievements.pendingRefresh.hoard)
counts[hoard], counts[buried] = 102, 100
H.ProcessPendingAchievementRefreshes()
assert(H.GetHoardGoal().complete and not C.EnableHoH)

-- A server count capped at the maximum still permits a higher local tally.
saved.ForTheHoard, counts[hoard] = 31000, 30000
assert(H.RefreshAchievements() and saved.ForTheHoard == 31000)

-- A completed configured tier proves a minimum, while the exact count is unavailable.
C.RequireSixthSense, C.EnableHoH = false, true
counts[hoard], saved.ForTheHoard = nil, 12000
assert(H.RefreshAchievements())
assert(listRequests == 1 and completionChecks == 2)
assert(H.GetHoardGoal().complete and not C.EnableHoH)
assert(H.GetHoardGoal().forTheHoard.current == nil and saved.ForTheHoard == 12000)

-- If both requests time out, preserve the last known state. A later read can recover.
local previous = H.GetHoardGoal()
ach.IsLoaded, deliverList = false, false
assert(not H.RefreshAchievements())
assert(H.GetHoardGoal() == previous and completionChecks == 2 and saved.ForTheHoard == 12000)
deliverList, completed[1662] = true, false
assert(H.RefreshAchievements())
assert(not H.GetHoardGoal().complete and H.GetHoardGoal().forTheHoard.nextTier.id == 1662)
assert(saved.ForTheHoard == 12000)

-- Failing to verify a threshold must still allow the completed goal to retire on recovery.
C.EnableHoH, counts[hoard] = true, 99
assert(H.RefreshAchievements())
H.NoteHoardFound(false)
counts[hoard], ach.IsLoaded, deliverList = nil, false, false
H.ProcessPendingAchievementRefreshes()
assert(C.EnableHoH and not H.achievements.pendingRefresh.hoard)
H.NoteHoardFound(false)
assert(H.achievements.pendingRefresh.hoard)
counts[hoard] = 101
H.ProcessPendingAchievementRefreshes()
assert(H.GetHoardGoal().complete and not C.EnableHoH)
print("Achievement progress, completion-list fallback, saved counts and threshold refreshes passed.")
