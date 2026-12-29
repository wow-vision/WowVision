local module = WowVision.base.navigation.maps
local L = module.L
local autopilot = WowVision.autopilot
local turnMath = WowVision.turnMath

-- The autopilot: while it is on, a route runs and the game's autorun carries
-- the player, the character turns to the waypoint by itself (the turn of the
-- turn key, turnTo.lua): when autorun starts, at every waypoint reached and
-- whenever the player comes off course. autopilotLogic.lua decides when.
--
-- It only steers. Addons can neither start nor stop autorun, so after the
-- last waypoint the character runs on until the player stops it.

-- Only the key switches it (no setting), and every login or reload starts
-- with it off.
local enabled = false
local state = autopilot.new()

local function isRunning(path)
    if path == nil or path.complete or path.currentWaypoint == nil then
        return false
    end
    -- the game's moving state too: the autorun flag can go stale (movement.lua)
    if not WowVision.movement.flags.autorun or not IsPlayerMoving() then
        return false
    end
    -- on a flight path, stunned or feared the character does not turn
    return not UnitOnTaxi("player") and HasFullControl()
end

local function isManual()
    local flags = WowVision.movement.flags
    return flags.turnLeft
        or flags.turnRight
        or flags.strafeLeft
        or flags.strafeRight
        -- these end autorun, which the flag learns only once the player stands
        or flags.moveForward
        or flags.moveBackward
        -- the mouse steers; a turn's pulse would end that
        or IsMouseButtonDown("RightButton")
end

local function relativeTo(waypoint)
    local px, py = UnitPosition("player")
    local facing = GetPlayerFacing()
    if px == nil or facing == nil or WowVision.isSecret(px) or WowVision.isSecret(facing) then
        return nil
    end
    return turnMath.relativeBearing(px, py, facing, waypoint.x, waypoint.y)
end

-- Every frame, after the path moved on (module.lua).
function module:updateAutopilot()
    if not enabled then
        return
    end
    local path = self.path
    local running = isRunning(path)
    local turn = autopilot.step(state, GetTime(), {
        running = running,
        manual = running and isManual(),
        turning = self:isTurning(),
        path = path,
        index = running and path.currentIndex or nil,
        relative = running and relativeTo(path.currentWaypoint) or nil,
    })
    if turn then
        self:turnToWaypoint(true)
    end
end

function module:toggleAutopilot()
    enabled = not enabled
    -- switched on during autorun: turn at once
    state = autopilot.new()
    WowVision:speak(enabled and L["Autopilot on"] or L["Autopilot off"])
end

module:registerBinding({
    type = "Script",
    key = "maps/toggleAutopilot",
    label = L["Toggle Autopilot"],
    inputs = { "ALT-CTRL-SHIFT-A" },
    script = "/run WowVision.base.navigation.maps:toggleAutopilot()",
})
