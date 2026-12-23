-- Local SND macro handoff for post-retainer inventory cleanup.
local N = assert(Handler, "Load core.lua first")
local C = N.CFG
local S = N.state

local DESYNTH_CONDITION = 39
local runDone = false
local runMessage = nil

local function IsCleanupBusy()
    if not N.Free() then return true end
    local ok, cond = pcall(function() return Svc.Condition[DESYNTH_CONDITION] end)
    return ok and cond == true
end

function N.OnCleanupChat(msg)
    if type(msg) ~= "string" then return end
    if msg:find("[Handler]", 1, true) then return end
    local chatType = TriggerData and TriggerData.type
    if chatType ~= nil and tonumber(chatType) ~= 56 then return end
    if not msg:find("[Inventory Cleanup]", 1, true) then return end
    local lower = msg:lower()
    if lower:find("eligible for desynth", 1, true)
        or lower:find("desynthesized", 1, true)
        or lower:find("stopped", 1, true)
        or lower:find("finished", 1, true)
        or lower:find("done", 1, true) then
        runDone = true
        runMessage = msg
    end
end

local function CleanupMacroName()
    local raw = C.InventoryCleanupMacro
    if type(raw) ~= "string" then return "Clean Inventory" end
    return raw:match("^%s*(.-)%s*$")
end

function N.StopInventoryCleanup()
    local macro = CleanupMacroName()
    if S.ownsCleanup then
        if macro ~= "" then
            pcall(function() Svc.Commands:ProcessCommand('/snd stop "' .. macro .. '"') end)
        end
        S.ownsCleanup = false
    end
end

function N.RunInventoryCleanup(deadline)
    if not C.EnableInventoryCleanup or S.stopping then return end

    local macro = CleanupMacroName()
    if macro == "" then return end
    local safety = C.SafetyBuffer or 10
    local minWindow = C.InventoryCleanupMinWindow or 30
    if deadline and deadline < math.huge and os.time() + minWindow + safety > deadline then
        N.LogOnly("Skipping " .. macro .. ": next scheduled activity is too close")
        return
    end

    local previousActivity = S.activity
    S.activity = "Cleanup"
    runDone, runMessage = false, nil

    local ok, err = pcall(function()
        if not N.Free() then
            N.LogOnly("Skipping " .. macro .. ": player unavailable or busy")
            return
        end

        N.Log("Running local macro: " .. macro)
        S.ownsCleanup = true
        if N.stats then N.stats.cleanupRuns = (N.stats.cleanupRuns or 0) + 1 end
        yield('/snd run "' .. macro .. '"')

        local started = os.time()
        local timeout = started + (C.InventoryCleanupTimeout or 600)
        local idleGrace = C.InventoryCleanupIdleGrace or 15
        local lastActiveAt = started
        local stoppedForDeadline = false
        local timedOut = false

        while not S.stopping do
            local now = os.time()
            if runDone then break end

            if IsCleanupBusy() then
                lastActiveAt = now
            elseif now - lastActiveAt >= idleGrace then
                N.LogOnly(macro .. " idle for " .. tostring(idleGrace) .. "s; assuming finished")
                break
            end

            if deadline and deadline < math.huge and now + safety >= deadline then
                stoppedForDeadline = true
                break
            end
            if now >= timeout then
                timedOut = true
                break
            end
            N.Sleep(0.5)
        end

        if S.stopping or stoppedForDeadline or timedOut or not runDone then
            N.StopInventoryCleanup()
        else
            S.ownsCleanup = false
        end

        -- Wait for any in-flight desynthesis animation to clear before moving on.
        if not S.stopping then
            N.WaitFor(function() return not IsCleanupBusy() end, 15)
        end

        if stoppedForDeadline then
            N.Log("Stopped " .. macro .. " before next scheduled activity")
        elseif timedOut then
            N.Log(macro .. " timed out; stopped")
        elseif runMessage then
            N.LogOnly("Cleanup macro completed: " .. runMessage)
        end
    end)

    if S.ownsCleanup then N.StopInventoryCleanup() end
    S.activity = previousActivity
    if not ok then
        if (N.IsGMAbort and N.IsGMAbort(err)) or err == N.GM_ABORT then error(err, 0) end
        N.Log("Inventory cleanup handoff error: " .. tostring(err))
    end
end
