local testRunner = WowVision.testing.testRunner
local autopilot = WowVision.autopilot

local PATH = {}

-- One frame of an autorun along PATH; overrides replace single inputs.
local function frame(state, now, relative, overrides)
    local input = { running = true, manual = false, turning = false, path = PATH, index = 1, relative = relative }
    for key, value in pairs(overrides or {}) do
        input[key] = value
    end
    return autopilot.step(state, now, input)
end

testRunner:addSuite("Autopilot", {
    ["autorun starting turns to the waypoint once"] = function(t)
        local state = autopilot.new()
        t:assertTrue(frame(state, 10, 90))
        t:assertFalse(frame(state, 10.02, 90, { turning = true }))
        t:assertFalse(frame(state, 10.2, 1))
    end,

    ["a waypoint reached turns at once, also right after a correction"] = function(t)
        local state = autopilot.new()
        frame(state, 10, 0)
        t:assertTrue(frame(state, 11, 9))
        t:assertTrue(frame(state, 11.1, -5, { index = 2 }))
    end,

    ["a waypoint reached during a turn is turned to after it"] = function(t)
        local state = autopilot.new()
        frame(state, 10, 0)
        t:assertFalse(frame(state, 11, 60, { index = 2, turning = true }))
        t:assertTrue(frame(state, 11.1, 60, { index = 2 }))
    end,

    ["a new waypoint straight ahead turns nothing"] = function(t)
        local state = autopilot.new()
        t:assertFalse(frame(state, 10, 2))
        t:assertFalse(frame(state, 10.1, -3, { index = 2 }))
    end,

    ["coming off course is corrected, either side, at most every interval"] = function(t)
        local state = autopilot.new()
        frame(state, 10, 0)
        t:assertFalse(frame(state, 11, autopilot.COURSE))
        t:assertTrue(frame(state, 12, -autopilot.COURSE - 1))
        t:assertFalse(frame(state, 12.1, 20))
        t:assertTrue(frame(state, 12 + autopilot.INTERVAL, 20))
    end,

    ["nothing turns without autorun or a route"] = function(t)
        local state = autopilot.new()
        t:assertFalse(frame(state, 10, 90, { running = false }))
        t:assertTrue(frame(state, 11, 90))
    end,

    ["the player's own steering comes first, then the course is taken up again"] = function(t)
        local state = autopilot.new()
        frame(state, 10, 0)
        t:assertFalse(frame(state, 11, 40, { manual = true }))
        t:assertFalse(frame(state, 11.5, 40))
        t:assertTrue(frame(state, 11 + autopilot.MANUAL_PAUSE, 40))
    end,

    ["a hidden position turns nothing"] = function(t)
        local state = autopilot.new()
        t:assertFalse(autopilot.step(state, 10, { running = true, path = PATH, index = 1 }))
    end,
})
