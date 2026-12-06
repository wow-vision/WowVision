-- Aggro rules, kept free of frames so they run in the headless tests.
--
-- Two warnings for whoever has to hold enemies (a tank), both only for
-- enemies you or your group are fighting, both under Combat > Aggro
-- (ui modules/combat.lua):
--   * Target Without Aggro: a target change in a fight plays it when you
--     do not hold the new target's aggro, before anything else about the
--     target is said (fired by targeting/module.lua);
--   * Aggro Lost: an enemy whose aggro you held turns to someone else,
--     target or not.
--
-- The game cannot pick the enemy for you: addon code may not change the
-- target in combat, and the secure code that may cannot read threat
-- (RestrictedEnvironment.lua offers UnitExists, UnitIsDead and attack or
-- assist checks, no threat). So you choose the target, and these say what
-- you have.
--
-- Aggro is the player's threat status on the enemy (UnitThreatSituation):
-- 0 and 1 it attacks someone else (1: you are above the one it attacks),
-- 2 and 3 it attacks you (2: someone else is above you). The status between
-- you and an enemy's plate stayed readable on WoW: Forever in combat (500
-- answers, none secret, see enemyCount.lua); a secret one decides nothing.
local aggro = {}
WowVision.aggro = aggro

aggro.HOLDS_AT = 2

-- Whether a threat status means you hold the aggro: true, false, or nil
-- when it cannot be told (secret). No status at all means you are not on
-- the enemy's threat list, so someone else has it.
function aggro.holds(status, isSecret)
    if status == nil then
        return false
    end
    if isSecret(status) then
        return nil
    end
    return status >= aggro.HOLDS_AT
end

local function plainTrue(value, isSecret)
    if value == nil or isSecret(value) then
        return false
    end
    return value == true or value == 1
end

-- Whether a target change plays the No Aggro sound. api:
--   fighting(unit)   you or your group fight it (utils.groupFighting)
--   isDead(unit)     UnitIsDead
--   threat(unit)     your threat status on it (UnitThreatSituation("player", unit))
--   isSecret(value)
function aggro.targetWithoutAggro(api, unit)
    if not api.fighting(unit) or plainTrue(api.isDead(unit), api.isSecret) then
        return false
    end
    return aggro.holds(api.threat(unit), api.isSecret) == false
end

-- Aggro Lost ----------------------------------------------------------------
-- Keyed by plate token: an enemy's GUID and name are secret on Forever and
-- Retail in combat, its plate is not, and one enemy has at most one plate.
-- A token the game removes may come back on another enemy (forget). An
-- enemy you stop fighting (dead, evaded, no longer hostile) leaves without a
-- warning; only one still in the fight that turns to someone else warns.
local Watch = WowVision.Class("AggroWatch")
aggro.Watch = Watch

function Watch:initialize()
    -- plate token -> true while you hold its aggro
    self.held = {}
end

function Watch:forget(unit)
    self.held[unit] = nil
end

function Watch:reset()
    self.held = {}
end

-- An enemy in the fight: hostile (reaction 4 or lower, as the enemy
-- count), alive and in combat.
local function inFight(api, unit)
    local reaction = api.reaction(unit)
    if reaction == nil or api.isSecret(reaction) or reaction > 4 then
        return false
    end
    if plainTrue(api.isDead(unit), api.isSecret) then
        return false
    end
    return plainTrue(api.inCombat(unit), api.isSecret)
end

-- One look at every plate. api is the enemy count's (enemyCount.lua):
-- plates(), exists, reaction, isDead, inCombat, threat(member, unit),
-- isSecret. Returns how many enemies turned from you since the last look.
function Watch:update(api)
    -- Dead, you lose every enemy at once, and saying so helps nobody.
    if plainTrue(api.isDead("player"), api.isSecret) then
        self:reset()
        return 0
    end
    local held = self.held
    local now = {}
    local lost = 0
    for _, unit in ipairs(api.plates()) do
        if inFight(api, unit) then
            local holds = aggro.holds(api.threat("player", unit), api.isSecret)
            if holds == true then
                now[unit] = true
            elseif holds == false then
                if held[unit] then
                    lost = lost + 1
                end
            else
                -- Secret: what was known stands.
                now[unit] = held[unit]
            end
        end
    end
    self.held = now
    return lost
end
