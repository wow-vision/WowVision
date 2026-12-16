local Scan = WowVision.minimapScan
local Engine = Scan.engine
local module = WowVision.base.minimap
local L = module.L
local speak = module._speak
local logNote = module._logNote

-- The minimap scanner's found NPCs for the quest system (Quests > Nearby,
-- the NPC categories), and their real names learned on arrival.

-- ---- real names on arrival ----

-- Some NPCs show their title as the minimap name (see Scan.pickName).
-- When a beacon to a seen NPC arrives, the NPCs around the player are
-- read once: one carrying the dot's name as its title gives its real
-- name, kept on the entry for the session (entry.name stays the dot name,
-- so later scans still match it). An entry known by place (secret names)
-- carries only its kind, so the NPC the player stands at gives the name
-- (Scan.pickArrivalName; friendly nameplates and soft targeting are on
-- screen for everyone). Nothing runs until an arrival.
local ARRIVAL_YARDS = 10

function module:learnName(entryId)
    local entry = nil
    for _, candidate in ipairs(self.store.entries) do
        if candidate.id == entryId then
            entry = candidate
            break
        end
    end
    if entry == nil then
        return
    end
    if entry.realName ~= nil then
        logNote(string.format("arrival at %s: name known already", entry.name))
        WowVision:speak(entry.realName .. ", " .. entry.name)
        return
    end
    local name, reason
    local candidates = Engine.nearbyNpcs()
    if entry.byPlace then
        name, reason = Scan.pickArrivalName(entry.name, candidates, ARRIVAL_YARDS)
    else
        name, reason = Scan.pickName(entry.name, candidates)
    end
    local soft = false
    for _, candidate in ipairs(candidates) do
        soft = soft or candidate.unit == "softinteract"
    end
    logNote(string.format(
        "arrival at %s: %s (%d NPCs around, soft target %s)",
        entry.name,
        WowVision.isSecret(name) and "name (secret)" or name ~= nil and ("name " .. name) or ("no name: " .. tostring(reason)),
        #candidates,
        soft and "yes" or "no"
    ))
    if name ~= nil then
        entry.realName = name
        WowVision:speak(name .. ", " .. entry.name)
    elseif reason == "none" and entry.category ~= "mailboxes" and not self.plateHintGiven and not Engine.friendlyPlatesShown() then
        self.plateHintGiven = true
        speak(L["Turn on friendly NPC nameplates to learn NPC names"])
    end
end

-- A seen entry as the quest system shows it: the real name once learned,
-- the dot's name (a title) then as its title.
local function displayName(entry)
    return entry.realName or entry.name
end

local function displayTitle(entry)
    if entry.realName ~= nil then
        return entry.name
    end
    return entry.subtitle
end

local function arriveAt(entry)
    local id = entry.id
    return function()
        module:learnName(id)
    end
end

-- ---- feeding the quest system ----

-- Yards: a quest giver this close to a finished quest's point hands it in.
local TURN_IN_RADIUS = 15

-- World points of finished quests on the player's map (the game moves a
-- finished quest's point onto its turn-in NPC).
local function turnInPoints()
    local points = {}
    local mapId = C_Map.GetBestMapForUnit("player")
    if mapId == nil or C_QuestLog.GetQuestsOnMap == nil then
        return points
    end
    local ok, list = pcall(C_QuestLog.GetQuestsOnMap, mapId)
    if not ok or type(list) ~= "table" then
        return points
    end
    for _, info in ipairs(list) do
        local done = C_QuestLog.ReadyForTurnIn ~= nil and C_QuestLog.ReadyForTurnIn(info.questID)
        if not done and C_QuestLog.IsComplete ~= nil then
            done = C_QuestLog.IsComplete(info.questID)
        end
        if done then
            local _, position = C_Map.GetWorldPosFromMapPos(mapId, CreateVector2D(info.x, info.y))
            if position ~= nil then
                local wx, wy = position:GetXY()
                tinsert(points, { wx = wx, wy = wy })
            end
        end
    end
    return points
end

-- Seen NPCs of one role, as quest system targets (the NPC categories).
function module:seenTargets(category, radius)
    local px, py, _, continent = UnitPosition("player")
    local out = {}
    if px == nil then
        return out
    end
    for _, near in ipairs(self.store:around(px, py, continent, radius, category)) do
        local entry = near.entry
        if entry.mapId ~= nil then
            local spawn = {
                mapId = entry.mapId,
                x = entry.x,
                y = entry.y,
                wx = entry.wx,
                wy = entry.wy,
                continent = entry.continent,
                distance = near.distance,
            }
            tinsert(out, {
                kind = "seen",
                id = entry.id,
                name = displayName(entry),
                subName = displayTitle(entry),
                onArrive = arriveAt(entry),
                spawns = { spawn },
                nearest = spawn,
                distance = near.distance,
                seen = true,
                indoors = entry.indoors,
                -- Known by place (secret names): named by its kind only.
                byPlace = entry.byPlace == true,
            })
        end
    end
    return out
end

-- Seen quest givers, for the native quest source's Nearby list.
function module:seenGivers()
    local out = {}
    local points = nil
    for _, entry in ipairs(self.store:byCategory("questGiver")) do
        if entry.mapId ~= nil then
            points = points or turnInPoints()
            tinsert(out, {
                guid = "minimap:" .. entry.id,
                name = displayName(entry),
                subName = displayTitle(entry),
                onArrive = arriveAt(entry),
                mapId = entry.mapId,
                x = entry.x,
                y = entry.y,
                wx = entry.wx,
                wy = entry.wy,
                continent = entry.continent,
                status = Scan.giverStatus(entry.wx, entry.wy, points, TURN_IN_RADIUS),
                flag = entry.flag,
                indoors = entry.indoors,
            })
        end
    end
    return out
end

WowVision.quests.seen:register({
    hasGivers = function()
        return #module.store:byCategory("questGiver") > 0
    end,
    givers = function()
        return module:seenGivers()
    end,
    npcs = function(category, radius)
        return module:seenTargets(category, radius)
    end,
})

-- Shared with the scanner's other files (loaded after this one).
module._displayName = displayName
module._displayTitle = displayTitle
module._TURN_IN_RADIUS = TURN_IN_RADIUS
module._turnInPoints = turnInPoints
