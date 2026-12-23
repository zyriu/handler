-- Exercise the real bell handoff and record when it authorizes cleanup.
dofile("config.lua")
dofile("core.lua")
dofile("retainers.lua")

local H = Handler
local now = 1000
os.time = function() return now end
H.Sleep = function(seconds) now = now + seconds end
H.Log = function() end
H.SampleQuickExplorations = function() end
H.AtInn = function() return true end
H.ARBusy = function() return false end
H.Free = function() return true end

local function visit(readyOnArrival, readyAfterCollection)
    local ready, bellOpen = readyOnArrival, true
    H.RetainersReady = function() return ready end
    H.BellOpen = function() return bellOpen end
    H.BellOccupied = H.BellOpen
    yield = function(command)
        if command == "/autoretainer e" then
            ready, bellOpen = readyAfterCollection, false
        elseif command == "/callback RetainerList true -1" then
            bellOpen = false
        end
    end

    local calls = 0
    local plan = { Deadline = now + 120 }
    H.RunInventoryCleanup = function(deadline)
        assert(deadline == plan.Deadline)
        calls = calls + 1
    end
    H.RunRetainers(plan)
    assert(H.state.activity == "Idle" and not H.state.ownsAR)
    return calls
end

H.CFG.EnableInventoryCleanup = true
assert(visit(true, true) == 0, "Failed bell visit ran cleanup")
assert(H.state.retainerRetryAt == now + H.CFG.RetainerRetry)
assert(visit(true, nil) == 0, "Unknown retainer status ran cleanup")
assert(visit(false, false) == 0, "Empty bell visit ran cleanup")
assert(visit(true, false) == 1, "Cleared ventures should run one cleanup pass")
H.CFG.EnableInventoryCleanup = false
assert(visit(true, false) == 0, "Disabled inventory cleanup should not run")

-- Failed inn travel schedules a retry instead of crashing the session.
H.AtInn = function() return false end
H.ReturnToInn = function(optional) assert(optional == true); return false end
H.state.retainerRetryAt = 0
H.RunRetainers({ Deadline = now + 120 })
assert(H.state.activity == "Idle" and H.state.retainerRetryAt == now + H.CFG.RetainerRetry)
print("Retainer collection and cleanup handoff passed.")
