-- The scanner's In Progress list, one level per quest log zone (the
-- headers of the quest log: Elwynn Forest, Westfall, a class or a
-- profession), each zone's quests nearest first.
--
--   WowVision.quests.zoneGroups(entries, makeNode, distanceOf, zoneDistanceOf?)
--     -> { { key, label, detail, children = { node, ... } }, ... }
--
-- entries: the quest log (each with .zone, the header above it, or nil);
-- makeNode(entry) -> the quest's scanner node; distanceOf(node) -> yards to
-- the place the node points at, or nil. Within a zone the nearest quest
-- comes first, quests without a place follow in log order. Zones keep the
-- quest log's order, unless zoneDistanceOf is given (Sort Scanner by
-- Proximity): then the zone with the nearest quest by zoneDistanceOf comes
-- first, zones without any place follow in log order. Plain Lua (tests call
-- it directly).
WowVision.quests = WowVision.quests or {}

local L = WowVision:getLocale()

-- A node's distance, nil when it has none or fails to read.
local function readDistance(distanceOf, node)
    local ok, distance = pcall(distanceOf, node)
    if not ok or type(distance) ~= "number" then
        return nil
    end
    return distance
end

-- Nearest first, those without a distance after them, ties in their old order.
local function nearestFirst(a, b)
    if a.distance ~= nil and b.distance ~= nil and a.distance ~= b.distance then
        return a.distance < b.distance
    end
    if (a.distance == nil) ~= (b.distance == nil) then
        return a.distance ~= nil
    end
    return a.index < b.index
end

function WowVision.quests.zoneKey(zone)
    return "zone:" .. tostring(zone or "")
end

function WowVision.quests.zoneGroups(entries, makeNode, distanceOf, zoneDistanceOf)
    local zones, byKey = {}, {}
    for _, entry in ipairs(entries or {}) do
        local key = WowVision.quests.zoneKey(entry.zone)
        local zone = byKey[key]
        if zone == nil then
            local label = entry.zone
            if type(label) ~= "string" or label == "" then
                label = L["Unknown"]
            end
            zone = { key = key, label = label, children = {} }
            byKey[key] = zone
            tinsert(zones, zone)
        end
        tinsert(zone.children, makeNode(entry))
    end
    for _, zone in ipairs(zones) do
        local ranked = {}
        for index, node in ipairs(zone.children) do
            local distance = readDistance(distanceOf, node)
            ranked[index] = { node = node, index = index, distance = distance }
            if zoneDistanceOf ~= nil then
                local own = distance
                if zoneDistanceOf ~= distanceOf then
                    own = readDistance(zoneDistanceOf, node)
                end
                if own ~= nil and (zone.distance == nil or own < zone.distance) then
                    zone.distance = own
                end
            end
        end
        table.sort(ranked, nearestFirst)
        for index, item in ipairs(ranked) do
            zone.children[index] = item.node
        end
        zone.detail = tostring(#zone.children) .. " " .. L["quests"]
    end
    if zoneDistanceOf ~= nil then
        local ranked = {}
        for index, zone in ipairs(zones) do
            ranked[index] = { zone = zone, index = index, distance = zone.distance }
        end
        table.sort(ranked, nearestFirst)
        for index, item in ipairs(ranked) do
            zones[index] = item.zone
        end
    end
    return zones
end
