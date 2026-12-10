-- The route to the target (a key of its own, unbound by default): where the current target stands (targetFind.lua),
-- then a route there from the nearest point of the network. With a route engine (WowNav) the route starts at the
-- player's position when the floor there is clear, as Ctrl-Shift-N does; when it is not, that is said and the
-- navigation window (F10) opens with the target preselected, as for the scanner's Enter, to pick the start. The route
-- data start at the entry point F10 would preselect. No position, or no route: that is said and nothing starts (no
-- straight beacon).
local navigation = WowVision.base.navigation
local maps = navigation.maps
local targetFind = WowVision.targetFind
local L = navigation.L

local function usable(value)
    return value ~= nil and not WowVision.isSecret(value)
end

-- core/navigation/unitPosition.lua: nil as well for a member on another map than the player.
local function unitPosition(unit)
    return WowVision.unitPosition(unit)
end

-- The party or raid unit that is the target, nil when the target is in no group of the player's.
local function groupUnit()
    local raid = IsInRaid ~= nil and IsInRaid()
    local count = GetNumGroupMembers ~= nil and GetNumGroupMembers() or 0
    for i = 1, raid and count or math.min(count, 4) do
        local unit = raid and ("raid" .. i) or ("party" .. i)
        if UnitExists(unit) and UnitIsUnit(unit, "target") and not UnitIsUnit(unit, "player") then
            return unit
        end
    end
    return nil
end

local function gameApi()
    local engine = maps:activeRouteEngine()
    return {
        exists = function()
            return UnitExists("target") == true
        end,
        isPlayer = function()
            return UnitIsUnit("target", "player") == true
        end,
        name = function()
            local name = UnitName("target")
            return usable(name) and name or L["Target"]
        end,
        player = function()
            local px, py, _, map = UnitPosition("player")
            if px == nil then
                return nil
            end
            return px, py, map
        end,
        groupUnit = groupUnit,
        unitPosition = unitPosition,
        guid = function()
            local guid = UnitGUID("target")
            return usable(guid) and guid or nil
        end,
        engine = engine,
        waypointNamed = function(name, px, py)
            local fold = WowVision.utils.foldCase
            local wanted = fold(name)
            local found = WowVision.Router.nearest(maps:currentWaypoints(), px, py, 1, function(wp)
                return wp.n ~= nil and fold(wp.n) == wanted
            end)[1]
            if found == nil or found.distance > targetFind.UNIT_RADIUS then
                return nil
            end
            return found.waypoint
        end,
        hasRouteData = function()
            return next(maps:currentWaypoints()) ~= nil
        end,
    }
end

local TARGET_ID = "routeToTarget"

-- The plan carried out: said, the window opened, or the route started.
function maps:routeToTarget()
    local api = gameApi()
    local plan = targetFind.plan(api)
    if plan.say ~= nil then
        WowVision:notify(plan.say)
    end
    local target = plan.window or plan.route
    if target == nil then
        return false
    end
    if plan.window ~= nil then
        maps:openNavigationTo(target.x, target.y, target.n, nil, target.data)
        return false
    end
    -- the destination of Ctrl-Shift-N and the visited waypoints, as if picked in F10
    local wp = target.waypoint
        or { id = TARGET_ID, n = target.n, x = target.x, y = target.y, z = target.z, virtual = true, routeData = target.data }
    maps.lastDestination = wp
    local onArrive = maps:arrivalFor(wp)
    WowVision:notify(target.n)
    if api.engine ~= nil then
        if maps:routeTo(target.x, target.y, target.n, onArrive, target.z, target.data, plan.start) then
            return true
        end
        WowVision:notify(L["No route to your target"])
        return false
    end
    local px, py, map = api.player()
    local waypoints = maps:currentWaypoints()
    if wp.virtual then
        waypoints[wp.id] = wp
    end
    local entry = maps:preselectedEntry(maps:entryPoints(waypoints, px, py, map, nil))
    return maps:navigateTo(wp.id, waypoints, { entryId = entry and entry.waypoint.id, onArrive = onArrive })
end

maps:registerBinding({
    type = "Script",
    key = "maps/routeToTarget",
    label = L["Route to Your Target"],
    inputs = {},
    script = "/run WowVision.base.navigation.maps:routeToTarget()",
})

-- The route to the nearest quest objective (a key of its own, unbound by default): of the quests in the log, the
-- place the scanner's Enter on each would take you to (the next open objective, the turn-in once complete), the
-- nearest one (quests:nearestNavigationTarget). The route starts at the player's position as for the target above:
-- with a route engine from the start it finds here, when the floor is not clear the navigation window opens with the
-- objective preselected; with the route data from the entry point F10 would preselect. Without any network a straight
-- beacon leads there, as the scanner's Enter does.
local QUEST_TARGET_ID = "routeToQuestObjective"

local QUEST_REASONS = {
    noSource = "No quest data source",
    loading = "Loading",
    noQuests = "No quests in progress",
    noTarget = "No quest objective to walk to",
}

function maps:routeToNearestQuestObjective()
    local quests = WowVision.base.quests
    if quests == nil or quests.nearestNavigationTarget == nil then
        WowVision:notify(L["No quest data source"])
        return false
    end
    local ok, target, reason = pcall(quests.nearestNavigationTarget, quests)
    if not ok then
        geterrorhandler()(target)
        target, reason = nil, "noTarget"
    end
    if target == nil then
        WowVision:notify(L[QUEST_REASONS[reason] or QUEST_REASONS.noTarget])
        return false
    end
    local px, py, _, map = UnitPosition("player")
    if px == nil then
        WowVision:notify(L["Position unavailable"])
        return false
    end
    if target.title ~= nil and target.title ~= target.label then
        WowVision:notify(target.title)
    end
    local engine = maps:activeRouteEngine()
    if engine == nil and next(maps:currentWaypoints()) == nil then
        -- no network to route through: the straight beacon, as the scanner's Enter
        maps:beaconTo(target.x, target.y, target.label, target.onArrive)
        return true
    end
    local wp = { id = QUEST_TARGET_ID, n = target.label, x = target.x, y = target.y, virtual = true,
        onArrive = target.onArrive }
    local start = nil
    if engine ~= nil then
        -- the engine's own row for the objective brings the height the position alone lacks
        local row = maps:engineMatch(engine, target, map)
        if row ~= nil then
            wp.x, wp.y, wp.z, wp.routeData = row.x, row.y, row.z, row
        end
        local why
        start, why = engine:startAt(px, py, map)
        if start == nil then
            if why == "ambiguous" then
                WowVision:notify(L["Your floor is not clear here. Choose your start."])
                maps:openNavigationTo(target.x, target.y, target.label, target.onArrive, nil, target.match)
            else
                WowVision:notify(L["No route found"])
            end
            return false
        end
        start = { waypoint = start }
    end
    return maps:goToDestination(wp, false, start)
end

maps:registerBinding({
    type = "Script",
    key = "maps/routeToNearestQuestObjective",
    label = L["Start Route to the Nearest Quest Objective"],
    inputs = {},
    script = "/run WowVision.base.navigation.maps:routeToNearestQuestObjective()",
})
