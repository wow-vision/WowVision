-- When the autopilot turns the character, kept free of game calls so it
-- runs in the headless tests. autopilot.lua asks it once per frame.
local autopilot = {}

-- Degrees off the waypoint before the course is corrected: less than the 10
-- of the beacon's off course sound (Beacon.lua), so a walk the autopilot
-- holds does not click.
autopilot.COURSE = 8
-- A new leg is turned to from here on; the turn itself does nothing within
-- 3 degrees (turnTo.lua).
autopilot.TOLERANCE = 3
-- Seconds between two corrections on the same leg.
autopilot.INTERVAL = 0.5
-- Seconds without steering after the player steered: long enough to walk
-- round an obstacle before the autopilot turns back to the waypoint.
autopilot.MANUAL_PAUSE = 1

function autopilot.new()
    return {
        path = nil,
        index = nil,
        nextCorrection = 0,
        resumeAt = 0,
    }
end

-- Whether to turn to the waypoint now. input:
--   running       autorun carries the player along a route
--   manual        the player steers (a turn, strafe, forward or back key)
--   turning       a turn still has the camera
--   path, index   the leg: the running path and its current waypoint
--   relative      degrees to the waypoint, nil where the game hides them
function autopilot.step(state, now, input)
    if not input.running then
        -- the next autorun starts with a turn to its waypoint
        state.path = nil
        return false
    end
    if input.manual then
        state.path = nil
        state.resumeAt = now + autopilot.MANUAL_PAUSE
        return false
    end
    if input.turning or input.relative == nil or now < state.resumeAt then
        return false
    end
    local off = math.abs(input.relative)
    local newLeg = input.path ~= state.path or input.index ~= state.index
    state.path, state.index = input.path, input.index
    if newLeg then
        if off <= autopilot.TOLERANCE then
            return false
        end
    elseif off <= autopilot.COURSE or now < state.nextCorrection then
        return false
    end
    state.nextCorrection = now + autopilot.INTERVAL
    return true
end

WowVision.autopilot = autopilot
