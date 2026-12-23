-- Human-like rest system with timed-event and skipped-GATE awareness.
local N = Handler
local C = N.CFG
local S = N.state
local B = { active = 0, pending = nil, target = nil }
N.breakState = B

local DEFAULT_INTERVALS = {
    { weight = 80, min = 3300, max = 5700 },
    { weight = 20, min = 5700, max = 8100 },
}
local DEFAULT_DURATIONS = {
    { weight = 20, min = 360,  max = 600  },
    { weight = 65, min = 720,  max = 1080 },
    { weight = 15, min = 1080, max = 1440 },
}

local function RollWeighted(bands, defaults)
    local list = (type(bands) == "table" and #bands > 0) and bands or defaults
    local total = 0
    for _, b in ipairs(list) do
        local w = tonumber(b.weight) or 0
        if w > 0 then total = total + w end
    end
    if total <= 0 then
        local first = list[1] or defaults[1]
        return math.random(first.min, first.max)
    end
    local roll, acc = math.random(1, total), 0
    for _, b in ipairs(list) do
        local w = tonumber(b.weight) or 0
        if w > 0 then
            acc = acc + w
            if roll <= acc then
                local lo = math.max(1, math.floor(b.min))
                local hi = math.max(lo, math.floor(b.max))
                return math.random(lo, hi)
            end
        end
    end
    local last = list[#list]
    return math.random(math.max(1, math.floor(last.min)), math.max(1, math.floor(last.max)))
end

local function Interval()
    return RollWeighted(C.BreakIntervals, DEFAULT_INTERVALS)
end

local function Duration()
    return RollWeighted(C.BreakDurations, DEFAULT_DURATIONS)
end

local function FormatBreak(seconds)
    seconds = math.max(0, math.floor(seconds))
    if seconds < 60 then return tostring(seconds) .. "s" end
    local mins = math.floor(seconds / 60)
    local rem = seconds % 60
    if rem == 0 then return string.format("%dm", mins) end
    return string.format("%dm %02ds", mins, rem)
end

function N.InitBreaks()
    B.active, B.pending, B.target = 0, nil, Interval()
    if C.EnableBreaks then
        N.Log("First break after approximately " .. math.floor(B.target / 60) .. " minutes of activity")
    end
end

function N.RunTimed(fn, ...)
    local started = os.time()
    fn(...)
    if not C.EnableBreaks or S.stopping or S.gmTriggered then return end
    B.active = B.active + math.max(0, os.time() - started)
    if not B.pending and B.target and B.active >= B.target then
        B.pending = Duration()
        N.Log("Break due: " .. FormatBreak(B.pending))
    end
end

-- Decides whether a break can start now without overlapping `deadline`.
-- Also schedules a clean break early when a skipped-GATE window opens and a break is approaching.
function N.PrepareBreak(now, deadline)
    if not C.EnableBreaks then return false end
    deadline = deadline or math.huge
    local safety = C.SafetyBuffer or 10
    local available = deadline < math.huge and (deadline - now - safety) or math.huge
    local minFit = C.BreakMinFitDuration or 600

    if not B.pending then
        local threshold = C.BreakSkippedGateThreshold or 0.65
        if B.target and B.active >= B.target * threshold
            and N.HasSkippedGateWindow and N.HasSkippedGateWindow(now) then
            local candidate = Duration()
            if candidate <= available then
                B.pending = candidate
                N.Log("Skipped GATE window open; scheduling break (" .. FormatBreak(B.pending) .. ")")
                return true
            elseif available >= minFit then
                B.pending = math.floor(available)
                N.Log("Skipped GATE window open; scheduling break (" .. FormatBreak(B.pending) .. ")")
                return true
            end
        end
        return false
    end

    if B.pending <= available then return true end

    local overdueAfter = C.BreakOverdueClampAfter or 2400
    if B.target and B.active >= B.target + overdueAfter and available >= minFit then
        B.pending = math.floor(available)
        N.Log("Adjusting overdue break to fit window: " .. FormatBreak(B.pending))
        return true
    end
    return false
end

function N.TakeBreak(deadline)
    if not B.pending then return end
    S.activity = "Break"
    N.Log("Taking a " .. FormatBreak(B.pending) .. " break")
    local started = os.time()
    local finish = started + B.pending
    local safety = C.SafetyBuffer or 10
    S.breakStarted = started
    while os.time() < finish do
        if S.stopping or S.gmTriggered then
            N.stats.breakSeconds = N.stats.breakSeconds + math.max(0, os.time() - started)
            S.breakStarted = nil
            B.pending = math.max(1, finish - os.time())
            S.activity = "Idle"
            return
        end
        if deadline and deadline < math.huge and os.time() + safety >= deadline then
            local elapsed = math.max(0, os.time() - started)
            local remaining = math.max(0, finish - os.time())
            N.stats.breakSeconds = N.stats.breakSeconds + elapsed
            S.breakStarted = nil
            S.activity = "Idle"
            if elapsed >= (C.BreakMinFitDuration or 600) or remaining <= 60 then
                N.stats.breaks = N.stats.breaks + 1
                B.active, B.pending, B.target = 0, nil, Interval()
                N.Log("Break wrapped up early for scheduled activity")
            else
                B.pending = math.max(1, remaining)
                N.Log("Break paused for scheduled activity; will resume later")
            end
            return
        end
        if not N.Free() or N.ARBusy() or N.BellOccupied() or N.TravelBusy() or N.FishingRunning() or N.GateRunning() then
            N.stats.breakSeconds = N.stats.breakSeconds + math.max(0, os.time() - started)
            S.breakStarted = nil
            B.pending = math.max(1, finish - os.time())
            S.activity = "Idle"
            N.Log("Break interrupted; will resume later")
            return
        end
        N.Sleep(1)
    end
    N.stats.breakSeconds = N.stats.breakSeconds + math.max(0, os.time() - started)
    N.stats.breaks = N.stats.breaks + 1
    S.breakStarted = nil
    B.active, B.pending, B.target = 0, nil, Interval()
    S.activity = "Idle"
    N.Log("Break finished")
    N.Log("Next break after approximately " .. math.floor(B.target / 60) .. " minutes of activity")
end
