local testRunner = WowVision.testing.testRunner
local aggro = WowVision.aggro

local SECRET = setmetatable({}, { __tostring = function()
    return "secret"
end })

local function isSecret(value)
    return value == SECRET
end

-- The game's answers for a target change: the target's threat status for
-- you, whether the group fights it, whether it is dead.
local function targetApi(status, fighting, dead)
    return {
        fighting = function()
            return fighting ~= false
        end,
        isDead = function()
            return dead == true
        end,
        threat = function()
            return status
        end,
        isSecret = isSecret,
    }
end

-- A world of plates: token -> { status, reaction, dead, idle }. playerDead:
-- you are dead.
local function plateApi(plates, playerDead)
    return {
        plates = function()
            local units = {}
            for unit in pairs(plates) do
                table.insert(units, unit)
            end
            table.sort(units)
            return units
        end,
        reaction = function(unit)
            return plates[unit].reaction or 2
        end,
        isDead = function(unit)
            if unit == "player" then
                return playerDead == true
            end
            return plates[unit].dead == true
        end,
        inCombat = function(unit)
            return plates[unit].idle ~= true
        end,
        threat = function(member, unit)
            if member ~= "player" then
                return nil
            end
            return plates[unit].status
        end,
        isSecret = isSecret,
    }
end

testRunner:addSuite("Aggro", {
    ["holding aggro is status 2 or 3"] = function(t)
        t:assertEqual(aggro.holds(0, isSecret), false)
        t:assertEqual(aggro.holds(1, isSecret), false)
        t:assertEqual(aggro.holds(2, isSecret), true)
        t:assertEqual(aggro.holds(3, isSecret), true)
    end,

    ["not on the threat list is no aggro, a secret status is unknown"] = function(t)
        t:assertEqual(aggro.holds(nil, isSecret), false)
        t:assertEqual(aggro.holds(SECRET, isSecret), nil)
    end,

    ["a target in the fight without your aggro plays the sound"] = function(t)
        t:assertTrue(aggro.targetWithoutAggro(targetApi(0), "target"))
        t:assertTrue(aggro.targetWithoutAggro(targetApi(1), "target"))
        t:assertTrue(aggro.targetWithoutAggro(targetApi(nil), "target"))
    end,

    ["a target whose aggro you hold is quiet"] = function(t)
        t:assertFalse(aggro.targetWithoutAggro(targetApi(2), "target"))
        t:assertFalse(aggro.targetWithoutAggro(targetApi(3), "target"))
    end,

    ["a target outside the fight, dead or with a secret status is quiet"] = function(t)
        t:assertFalse(aggro.targetWithoutAggro(targetApi(0, false), "target"))
        t:assertFalse(aggro.targetWithoutAggro(targetApi(nil, false), "target"))
        t:assertFalse(aggro.targetWithoutAggro(targetApi(0, true, true), "target"))
        t:assertFalse(aggro.targetWithoutAggro(targetApi(SECRET), "target"))
    end,

    ["an enemy that turns from you is one lost"] = function(t)
        local plates = { nameplate1 = { status = 3 }, nameplate2 = { status = 2 } }
        local watch = aggro.Watch:new()
        t:assertEqual(watch:update(plateApi(plates)), 0)
        plates.nameplate1.status = 1
        t:assertEqual(watch:update(plateApi(plates)), 1)
        -- said once
        t:assertEqual(watch:update(plateApi(plates)), 0)
    end,

    ["two enemies turning together are two lost"] = function(t)
        local plates = { nameplate1 = { status = 3 }, nameplate2 = { status = 2 } }
        local watch = aggro.Watch:new()
        watch:update(plateApi(plates))
        plates.nameplate1.status = 0
        plates.nameplate2.status = nil
        t:assertEqual(watch:update(plateApi(plates)), 2)
    end,

    ["aggro you never had is never lost"] = function(t)
        local plates = { nameplate1 = { status = 0 } }
        local watch = aggro.Watch:new()
        t:assertEqual(watch:update(plateApi(plates)), 0)
        plates.nameplate1.status = 1
        t:assertEqual(watch:update(plateApi(plates)), 0)
    end,

    ["aggro won back and lost again warns again"] = function(t)
        local plates = { nameplate1 = { status = 3 } }
        local watch = aggro.Watch:new()
        watch:update(plateApi(plates))
        plates.nameplate1.status = 1
        t:assertEqual(watch:update(plateApi(plates)), 1)
        plates.nameplate1.status = 2
        t:assertEqual(watch:update(plateApi(plates)), 0)
        plates.nameplate1.status = 0
        t:assertEqual(watch:update(plateApi(plates)), 1)
    end,

    ["an enemy that dies, leaves the fight or loses its plate is not lost"] = function(t)
        local plates = {
            nameplate1 = { status = 3 },
            nameplate2 = { status = 3 },
            nameplate3 = { status = 3 },
        }
        local watch = aggro.Watch:new()
        watch:update(plateApi(plates))
        plates.nameplate1 = { status = nil, dead = true }
        plates.nameplate2 = { status = nil, idle = true }
        plates.nameplate3 = nil
        t:assertEqual(watch:update(plateApi(plates)), 0)
        -- A token the game hands to another enemy starts afresh.
        plates.nameplate3 = { status = 0 }
        t:assertEqual(watch:update(plateApi(plates)), 0)
    end,

    ["a forgotten plate token starts afresh"] = function(t)
        local plates = { nameplate1 = { status = 3 } }
        local watch = aggro.Watch:new()
        watch:update(plateApi(plates))
        watch:forget("nameplate1")
        plates.nameplate1.status = 0
        t:assertEqual(watch:update(plateApi(plates)), 0)
    end,

    ["a secret status keeps what was known"] = function(t)
        local plates = { nameplate1 = { status = 3 } }
        local watch = aggro.Watch:new()
        watch:update(plateApi(plates))
        plates.nameplate1.status = SECRET
        t:assertEqual(watch:update(plateApi(plates)), 0)
        plates.nameplate1.status = 1
        t:assertEqual(watch:update(plateApi(plates)), 1)
    end,

    ["friendly plates and your own death warn of nothing"] = function(t)
        local plates = { nameplate1 = { status = 3, reaction = 5 }, nameplate2 = { status = 3 } }
        local watch = aggro.Watch:new()
        watch:update(plateApi(plates))
        plates.nameplate1.status = 0
        t:assertEqual(watch:update(plateApi(plates)), 0)
        plates.nameplate2.status = nil
        t:assertEqual(watch:update(plateApi(plates, true)), 0)
    end,

    ["the end of the fight forgets every enemy"] = function(t)
        local plates = { nameplate1 = { status = 3 } }
        local watch = aggro.Watch:new()
        watch:update(plateApi(plates))
        watch:reset()
        plates.nameplate1.status = 0
        t:assertEqual(watch:update(plateApi(plates)), 0)
    end,
})
