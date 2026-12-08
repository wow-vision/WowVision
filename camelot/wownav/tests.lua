local testRunner = WowVision.testing.testRunner
local Route = WowVision.wownavRoute
local catalog = WowVision.wownavCatalog
local text = WowVision.wownavText
local dock = WowVision.wownavDock
local fishing = WowVision.wownavFishing

-- WowNav routes on Broesel's real data: tools/headless-tests.lua loads the engine (camelot/wownav/engine) and the
-- packed data of mapdata/WowNavPacked (run tools/wownav-pack.lua first). Without the data only the parts that need
-- no network run.
local N = _G.WowVisionNavigationNavNetwork
local G = _G.WowVisionNavigationGuidance
local R = _G.WowVisionNavigationTargetResolver
local C = _G.WowVisionNavigationTargetCatalog
local haveNetwork = N ~= nil and N.Job ~= nil and type(_G.WVN7Index) == "table" and next(_G.WVN7Index) ~= nil

local STORMWIND, ELWYNN, UNDERCITY = 84, 37, 1458

-- A game stand-in: the player's position, clock and movement, changed by the test.
local function newGame()
    local game = { x = nil, y = nil, map = 0, t = 0, swimming = false, facing = 0, moving = false, speed = 7 }
    game.env = {
        N = N, G = G, R = R, C = C,
        position = function()
            return game.x, game.y, game.map
        end,
        swimming = function()
            return game.swimming
        end,
        now = function()
            return game.t
        end,
        facing = function()
            return game.facing
        end,
        moving = function()
            return game.moving
        end,
        speed = function()
            return game.speed
        end,
    }
    return game
end

local function setup()
    N.LoadIndex()
    N.ActionAllowed = function(action)
        local c = type(action) == "table" and action.conditions or nil
        return type(c) == "table" and c.status == "unconditional" and c.proof ~= nil
    end
    N.SetComfort(50)
    G.arrivalMin = 3
    N.activeMapId = 0
end

-- Runs a job to its end in slices, as the module does per frame; returns its results and the number of slices.
local function runJob(job)
    local clock = 0
    local slices = 0
    while true do
        slices = slices + 1
        local done, a, b = job:Step(2, function()
            clock = clock + 1
            return clock
        end)
        if done then
            return a, b, slices
        end
        if slices > 100000 then
            error("job does not end")
        end
    end
end

-- the first waypoint of a zone whose position binds to the network without a floor question
local function bindablePosition(zoneId, game, route)
    N.LoadZone(zoneId)
    for i = 0, 2000 do
        local x, y, z = N.Position(zoneId * N.ZONE_BASE + i)
        route.anchor.last = z
        if route:startBinding(x, y) then
            game.x, game.y = x, y
            return x, y, z
        end
    end
end

-- The list rows of one zone: his search with an empty text from a waypoint of that zone (the nearest 1000 targets).
-- text: a search word (the empty search lists the nearest 1000 of the continent only)
local function zoneRows(zoneId, text)
    N.LoadZone(zoneId)
    local x, y = N.Position(zoneId * N.ZONE_BASE + 1)
    local rows = catalog.search(N, C, 0, text or "", x, y, { german = false })
    local out = {}
    for _, r in ipairs(rows) do
        if r.zoneId == zoneId then
            out[#out + 1] = r
        end
    end
    return out
end

local function rowsWith(rows, category)
    for _, r in ipairs(rows) do
        if r.detail ~= nil and r.detail:find(category, 1, true) then
            return r
        end
    end
end

local suite = {
    -- 2026-11-27: the player's blocked passages (env.penalties, blocked.lua) come back with every new route; a manual
    -- new route keeps what it has.
    ["every new route starts with the table env.penalties hands"] = function(t)
        local calls = 0
        local game = newGame()
        game.env.penalties = function()
            calls = calls + 1
            return { [11] = { [12] = 1000 }, [12] = { [11] = 1000 } }
        end
        local route = Route.new(game.env)
        t:assertEqual(route.penalties[11][12], 1000, "a new route has them")
        route.penalties[11][12] = 2000
        route:reset(true)
        t:assertEqual(route.penalties[11][12], 2000, "the manual new route keeps its own")
        route:reset()
        t:assertEqual(route.penalties[11][12], 1000, "the next route starts afresh with the saved ones")
        t:assertTrue(calls >= 2)
        t:assertNil(next(Route.new(newGame().env).penalties), "without env.penalties: none")
    end,

    ["the current link: the steering targets before and at the index, real waypoints only"] = function(t)
        local route = Route.new(newGame().env)
        t:assertNil(route:currentLink(), "no route")
        route.active, route.path, route.pathIndex = true, { 11, 12, N.VIRT_BASE + 1 }, 2
        local a, b = route:currentLink()
        t:assertEqual(a, 11)
        t:assertEqual(b, 12)
        route.pathIndex = 1
        t:assertNil(route:currentLink(), "at the first waypoint there is no link")
        route.pathIndex = 3
        t:assertNil(route:currentLink(), "a virtual point is no link of the network")
    end,

    ["a transit is proven in the plane: left the source, then in the arrival volume"] = function(t)
        local game = newGame()
        local route = Route.new(game.env)
        local action = {
            kind = "lift", fromNativeMap = 0, toNativeMap = 0, timing = { timeout_seconds = 16.667 },
            arrival = { mode = "transport_stop_volume" },
            sourceVolume = { radius = 2, x = 1596.0, y = 282.4, z = 55.4 },
            arrivalVolume = { radius = 2, x = 1602.0, y = 287.0, z = -41.2 },
        }
        route:startAction(action, {})
        -- standing at the top: never an arrival, even with a wide arrival distance
        t:assertNil(route:observeAction(1596.0, 282.4, 0, 5))
        -- the ride goes down: the source is left, the arrival circle (widened to 5) holds the player
        t:assertNil(route:observeAction(1599.0, 285.0, 0, 5), "nearer the source than the arrival: not yet")
        t:assertEqual(route:observeAction(1601.5, 286.5, 0, 5), "arrived")
    end,

    ["a transit into another map needs the map change"] = function(t)
        local game = newGame()
        local route = Route.new(game.env)
        local action = {
            kind = "tram", fromNativeMap = 0, toNativeMap = 369, timing = { timeout_seconds = 30 },
            arrival = { mode = "native_map_volume" },
            sourceVolume = { radius = 10, x = -8346.5, y = 514.0, z = 96.6 },
            arrivalVolume = { radius = 10, x = 68.3, y = 2490.9, z = -4.3 },
        }
        route:startAction(action, {})
        t:assertNil(route:observeAction(68.3, 2490.9, 0, 3), "the same point on the old map")
        t:assertEqual(route:observeAction(70, 2492, 369, 3), "arrived")
    end,

    ["a transit that takes longer than its three phases ends"] = function(t)
        local game = newGame()
        local route = Route.new(game.env)
        route:startAction({ timing = { timeout_seconds = 10 }, fromNativeMap = 0, toNativeMap = 0,
            sourceVolume = { radius = 2, x = 0, y = 0 }, arrivalVolume = { radius = 2, x = 50, y = 0 } }, {})
        game.t = 29
        t:assertNil(route:observeAction(0, 0, 0, 3))
        game.t = 31
        t:assertEqual(route:observeAction(0, 0, 0, 3), "timeout")
    end,

    ["a portal is walked into before the route's end, or proven by its teleport alone"] = function(t)
        local game = newGame()
        local route = Route.new(game.env)
        local portal = {
            kind = "portal", fromNativeMap = 1, toNativeMap = 1, timing = { timeout_seconds = 30 },
            activation = { mode = "walk_into_volume" }, arrival = { mode = "same_map_distinct_volume" },
            sourceVolume = { radius = 10, x = 9947.5, y = 2630.0 },
            arrivalVolume = { radius = 10, x = 8786.4, y = 967.4 },
        }
        route.pendingAction = portal
        t:assertNil(route:walkInTransit(9974.0, 2664.0, 9990.0, 2680.0), "43 yd from its centre: not yet")
        t:assertNil(route:walkInTransit(9960.3, 2653.5, 9974.0, 2664.0), "16.7 yd from its edge: not yet")
        local ahead = route:walkInTransit(9955.0, 2648.0, 9960.3, 2653.5)
        t:assertEqual(ahead and ahead.kind, "transitAhead", "within 15 yd of the portal: said before it")
        t:assertNil(route:walkInTransit(9951.3, 2640.3, 9960.3, 2653.5), "said once")
        local entered = route:walkInTransit(9951.6, 2636.8, 9951.3, 2640.3)
        t:assertEqual(entered and entered.kind, "transit", "in the portal, not at the route's last waypoint")
        t:assertTrue(entered.sourceEntered == true)
        t:assertTrue(entered.announced == true, "not said again in the portal")
        local jumped = route:walkInTransit(8787.0, 968.0, 9951.3, 2640.3)
        t:assertTrue(jumped ~= nil and jumped.teleported == true, "out at its far end between two updates")
        t:assertNil(route:walkInTransit(8787.0, 968.0, 8790.0, 970.0), "in the arrival volume without a jump")
        route.pendingAction = { kind = "lift", activation = { mode = "board" }, sourceVolume = portal.sourceVolume,
            arrivalVolume = portal.arrivalVolume }
        t:assertNil(route:walkInTransit(9951.6, 2636.8, 9951.3, 2640.3), "a lift is boarded, not walked into")
        route.pendingAction = nil

        -- the continuation from the teleport event goes on at the next observation
        route:startAction(portal, {}, nil, nil, jumped)
        t:assertEqual(route:observeAction(8787.0, 968.0, 1, 3), "arrived")
        -- the route ended at its last waypoint, outside the portal, and no observation saw the player inside it
        route:startAction(portal, {})
        t:assertNil(route:observeAction(9958.2, 2631.0, 1, 3), "at the route's end, 10.8 yd from the centre")
        t:assertEqual(route:observeAction(8787.0, 968.0, 1, 3), "arrived", "the jump to the far end proves it")
        -- a lift's far end needs the source left: no jump rule there
        route:startAction({ kind = "lift", fromNativeMap = 0, toNativeMap = 0, timing = { timeout_seconds = 30 },
            arrival = { mode = "transport_stop_volume" },
            sourceVolume = { radius = 2, x = 0, y = 0 }, arrivalVolume = { radius = 2, x = 100, y = 0 } }, {})
        t:assertNil(route:observeAction(10, 0, 0, 3))
        t:assertNil(route:observeAction(100, 0, 0, 3), "a lift is not proven by a jump")
    end,

    ["turning on the spot is no travel for the stagnation window"] = function(t)
        local game = newGame()
        local route = Route.new(game.env)
        game.speed = 0
        route:checkApproach(0, 0, 50, 0)
        route:checkApproach(3, 0, 50, 1)
        t:assertEqual(route.stagnationTravel, 0, "speed 0: the position noise is not counted")
        game.speed = nil
        route:checkApproach(6, 0, 50, 2)
        t:assertEqual(route.stagnationTravel, 3, "unknown speed (secret): counted, his fallback")
    end,

    ["a list row says how its target resolved (his Describe)"] = function(t)
        t:assertEqual(text.describe({ quality = "exact" }), "")
        t:assertEqual(text.describe({ quality = "approximate", deltaXY = 0.5 }), "", "under a yard says nothing")
        local inexact = text.describe({ quality = "approximate", deltaXY = 4.2, zUnknown = true })
        t:assertNotNil(inexact:find("inexact +4.2 yards", 1, true), inexact)
        t:assertNotNil(inexact:find("height unknown", 1, true), inexact)
        t:assertNotNil(text.describe({ quality = "ambiguous" }):find("choose the floor", 1, true))
        t:assertNotNil(text.describe({ quality = "unroutable" }):find("no network point", 1, true))
        t:assertNotNil(text.describe({ quality = "approximate", deltaXY = 0, normalizedWater = true, divingDepth = 3 })
            :find("diving depth 3.0", 1, true))
    end,

    ["a target without a height on its network point is reached, no unchecked last stretch"] = function(t)
        t:assertTrue(Route.reachesTarget(nil, 1.5))
        t:assertTrue(Route.reachesTarget({ quality = "exact" }, 1.5))
        t:assertTrue(Route.reachesTarget({ quality = "approximate", deltaXY = 0, zUnknown = true }, 1.5),
            "a quest marker or the current target on Forever: no height, on the network")
        t:assertFalse(Route.reachesTarget({ quality = "approximate", deltaXY = 4.2, zUnknown = true }, 1.5),
            "the network ends before the target")
        t:assertFalse(Route.reachesTarget({ quality = "approximate", deltaXY = 0, normalizedWater = true }, 1.5),
            "under water the diving stays unchecked")
    end,

    ["his choke fallback switch is read from WowVisionNavigationDB"] = function(t)
        local saved = _G.WowVisionNavigationDB
        _G.WowVisionNavigationDB = nil
        t:assertTrue(Route.chokeFallback(), "on without settings")
        _G.WowVisionNavigationDB = { chokeFallback = false }
        t:assertFalse(Route.chokeFallback())
        _G.WowVisionNavigationDB = { chokeFallback = true }
        t:assertTrue(Route.chokeFallback())
        _G.WowVisionNavigationDB = saved
    end,

    ["a transit that waits for a signal has no time limit; the others end after theirs"] = function(t)
        local clock = 0
        local route = Route.new({ now = function()
            return clock
        end })
        local far = { x = 1e6, y = 1e6, radius = 1 }
        local timed = { kind = "portal", timing = { timeout_seconds = 30 }, sourceVolume = far, arrivalVolume = far }
        local bridge = { kind = "wind_bridge", timing = { no_time_limit = true }, sourceVolume = far, arrivalVolume = far }
        route:startAction(timed)
        clock = 30 * Route.ACTION_PHASES + 1
        t:assertEqual(route:observeAction(0, 0, 0, 0), "timeout")
        clock = 0
        route:startAction(bridge)
        clock = 3600
        t:assertNil(route:observeAction(0, 0, 0, 0), "the Wind Bridge comes when it comes")
        t:assertNotNil(route.action)
    end,

    ["an action bound to a faction is only for that faction's players"] = function(t)
        local saved = N.playerFaction
        N.SetPlayerFaction("Horde")
        t:assertTrue(N.FactionAction({}), "an action without a faction is for everybody")
        t:assertTrue(N.FactionAction({ faction = "horde" }))
        t:assertFalse(N.FactionAction({ faction = "alliance" }))
        N.playerFaction = saved
    end,

    ["a dyn target is named from its key and place, with its suffix"] = function(t)
        t:assertEqual(text.targetName({ nameKey = "portal", nameParam = "Darnassus" }), "Portal to Darnassus")
        t:assertEqual(text.targetName({ nameKey = "elevator", nameParam = "Undercity",
            nameSuffix = { key = "upper" } }), "Elevator: Undercity (upper)")
        t:assertEqual(text.targetName({ nameKey = "tram_entrance" }), "Deeprun Tram entrance")
        t:assertEqual(text.targetName({ nameKey = "fishing_spot_shore", nameParam = "Crystal Lake",
            nameSuffix = { key = "number", value = 2 } }), "Fishing spot on the shore: Crystal Lake (2)")
        t:assertEqual(text.targetName({ nameKey = "fishing_spot_structure", nameParam = "Goldshire" }),
            "Fishing spot on pier or quay: Goldshire")
        -- a dungeon with several entrances names the wing (German: nameWingDe); the transitions of Zephras Isle
        local wing = { nameKey = "dungeon_entrance", nameParam = "Scarlet Monastery", nameWing = "Graveyard",
            nameWingDe = "Friedhof" }
        t:assertEqual(text.targetName(wing, false), "Dungeon entrance: Scarlet Monastery, Graveyard")
        t:assertEqual(text.targetName(wing, true), "Dungeon entrance: Scarlet Monastery, Friedhof")
        t:assertEqual(text.targetName({ nameKey = "dungeon_entrance", nameParam = "Zul'Farrak" }),
            "Dungeon entrance: Zul'Farrak")
        t:assertEqual(text.targetName({ nameKey = "wind_bridge_wait", nameEn = "x" }), "Wind Bridge waiting point")
        t:assertEqual(text.targetName({ nameKey = "valanaar_arrival_horde" }), "Horde arrival in Valanaar Sanctuary")
        t:assertEqual(text.targetName({ nameEn = "Guard", nameDe = "Wache" }, true), "Wache")
        t:assertEqual(text.targetName({ nameEn = "Guard", nameDe = "Wache" }, false), "Guard")
        t:assertEqual(text.categories({ category = { "quest_giver", "trainer" } }), "quest giver, trainer")
        t:assertEqual(text.categories({ category = "object_type_5" }), "object type 5")
        -- automatic waypoints: named by their height only
        t:assertEqual(text.autoName(33.6), "Auto, height 34")
    end,
}

if haveNetwork then
    suite["the packed data decodes and a route is searched in time slices"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local x, y = bindablePosition(STORMWIND, game, route)
        t:assertNotNil(x, "a bindable Stormwind waypoint")
        local start = route:startBinding(x, y)
        local farId = STORMWIND * N.ZONE_BASE + 3000
        local result, _, slices = runJob(N.Job(function()
            return N.RouteIds(start, farId)
        end))
        t:assertNotNil(result, "a route across Stormwind")
        t:assertTrue(slices > 1, "the search yielded at least once")
    end

    suite["a start beside the network binds to the nearest cell within 30 yd (his 3 yd said no network)"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local zone = N.LoadZone(STORMWIND)
        -- a point 10 or 20 yd from a waypoint that his radius does not bind
        local x, y
        for i = 0, zone.n - 1, 7 do
            local nx, ny, nz = N.Position(zone.base + i)
            for _, d in ipairs({ 10, 20 }) do
                for a = 0, 7 do
                    local cx, cy = nx + d * math.cos(a * math.pi / 4), ny + d * math.sin(a * math.pi / 4)
                    route.anchor.last = nz
                    local opts = route:startOptions()
                    opts.radius = nil
                    if x == nil and N.Bind(cx, cy, nil, opts) == nil then
                        x, y = cx, cy
                    end
                end
            end
            if x ~= nil then
                break
            end
        end
        t:assertNotNil(x, "a Stormwind point beside the network")
        local id, binding = route:startBinding(x, y)
        t:assertNotNil(id, "the start binds")
        t:assertTrue(binding.cellDistance <= Route.START_RADIUS, "to a cell within the start radius")
    end

    suite["his outposts (Z2): a route into the enemy capital warns, the own capital does not"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local x, y = bindablePosition(STORMWIND, game, route)
        local start = route:startBinding(x, y)
        local farId = STORMWIND * N.ZONE_BASE + 3000
        local function routeAs(faction)
            N.SetPlayerFaction(faction)
            local result = runJob(N.Job(function()
                return N.RouteIds(start, farId)
            end))
            N.SetPlayerFaction(nil)
            return result
        end
        local horde = routeAs("Horde")
        t:assertNotNil(horde, "an outpost never makes a route fail")
        t:assertEqual(horde.outpost, "target", "Stormwind is an Alliance capital: the target lies in it")
        t:assertNil(routeAs("Alliance").outpost, "no warning in the own capital")
        t:assertTrue(WowVisionNavigationText("outpost_target") ~= "outpost_target", "the warning has a text")
    end

    suite["a whole search that missed its target answers later targets from inside it (same answers)"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local x, y = bindablePosition(STORMWIND, game, route)
        local start = route:startBinding(x, y)
        local zone = N.LoadZone(STORMWIND)
        local targets = {}
        for i = 0, zone.n - 1, 50 do
            targets[#targets + 1] = zone.base + i
        end
        -- each target alone, outside a job: no cache
        local plain, missed = {}, 0
        for i, id in ipairs(targets) do
            plain[i] = N.RouteIds(start, id) ~= nil
            if not plain[i] then
                missed = missed + 1
            end
        end
        t:assertTrue(missed > 1, "some waypoints cannot be reached from here")
        -- all of them in one job: after the first miss the others come from the reached set
        local cached = runJob(N.Job(function()
            local out = {}
            for i, id in ipairs(targets) do
                out[i] = N.RouteIds(start, id) ~= nil
            end
            return out
        end))
        for i = 1, #targets do
            t:assertEqual(cached[i], plain[i], "waypoint " .. targets[i])
        end
    end

    local WETLANDS = 1437

    suite["a goal in closed water (noExit, no link at all) is no route at once, without a whole search"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local x, y = bindablePosition(WETLANDS, game, route)
        local start = route:startBinding(x, y)
        t:assertNotNil(start, "a bindable Wetlands waypoint")
        local zone = N.LoadZone(WETLANDS)
        local closed, open
        for i = 0, zone.n - 1 do
            local id = zone.base + i
            if closed == nil and N.ClosedWater(id) then
                closed = id
            end
            -- a noExit node that keeps a link is not closed water
            if open == nil and N.NoExit(id) and #N.Neighbors(id) > 0 then
                open = id
            end
        end
        t:assertNotNil(closed, "the Wetlands have closed water")
        t:assertEqual(#N.Neighbors(closed), 0, "no link out")
        if open ~= nil then
            t:assertFalse(N.ClosedWater(open), "a linked noExit node stays a goal")
        end
        local misses, dropped = N.wholeMisses, N.closedWaterGoals
        local result, why, slices = runJob(N.Job(function()
            return N.RouteIds(start, closed)
        end))
        t:assertNil(result)
        t:assertEqual(why, "no_route")
        t:assertEqual(slices, 1, "answered in the first slice")
        t:assertEqual(N.wholeMisses, misses, "no whole search")
        t:assertEqual(N.closedWaterGoals, dropped + 1, "counted for the trail")
        t:assertNotNil(N.RouteIds(start, zone.base + zone.n - 1) or N.RouteIds(start, zone.base),
            "other goals still route")
    end

    suite["the corpse run in the Wetlands marsh routes without a whole search (water cell under the corpse)"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        N.LoadZone(WETLANDS)
        -- 2026-11-14: the spirit healer of Menethil to a corpse in the marsh, no height; the cell of a puddle under the
        -- corpse offered a closed water node first, and that one miss searched the whole continent (72 s in the game)
        local gx, gy = -3289.1, -2436.0
        local startId, best
        for _, id in ipairs(N.NodesWithin(WETLANDS, gx, gy, 20)) do
            local x, y = N.Position(id)
            local d = Route.distance(x, y, gx, gy)
            if best == nil or d < best then
                startId, best = id, d
            end
        end
        t:assertNotNil(startId, "a waypoint at the graveyard")
        game.x, game.y = gx, gy
        local _, _, z = N.Position(startId)
        route.anchor.last = z
        local contract = { id = "wowvision:corpse", kind = "live", nameEn = "Corpse", nativeMapId = 0,
            coordinateSpace = "world", x = -3356.7, y = -1639.7, zStatus = "unknown" }
        local misses = N.wholeMisses
        local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, startId))
        if outcome.kind == "choose" then
            contract.heightBand = 1
            outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, startId))
        end
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        t:assertEqual(N.wholeMisses, misses, "no whole search")
    end

    suite["the continent catalogue lists both layers with categories and zone"] = function(t)
        setup()
        local rows = zoneRows(STORMWIND)
        t:assertTrue(#rows > 100)
        local innkeeper = rowsWith(rows, "innkeeper")
        t:assertNotNil(innkeeper, "Stormwind has an innkeeper")
        local dyn = 0
        for _, r in ipairs(rows) do
            if r.layer == "dyn" then
                dyn = dyn + 1
            end
        end
        t:assertTrue(dyn > 0, "Stormwind has dyn targets (portals, tram entrance, crossings)")
        local contract = catalog.contract(innkeeper, 0)
        t:assertTrue(C.Validate(contract), "a row makes a valid target")
    end

    suite["the search reads the compact catalogue in place: nearest 1000, cut list said, text per class"] = function(t)
        setup()
        local x, y = N.Position(STORMWIND * N.ZONE_BASE + 1)
        local all, info = catalog.search(N, C, 0, "", x, y, { german = false })
        t:assertEqual(#all, C.SEARCH_LIMIT, "an empty search lists the nearest targets, at most the limit")
        t:assertTrue(info.capped, "the continent has more targets than the limit")
        t:assertTrue(info.total > C.SEARCH_LIMIT)
        for i = 2, #all do
            -- his C.Nearest sorts by the squared distance in steps of 1/16 yd2: entries of one step keep
            -- catalogue order
            t:assertTrue(all[i].distance >= all[i - 1].distance - 0.01, "nearest first")
        end
        local provider = C.providers["package_logical_" .. STORMWIND]
        t:assertNotNil(provider and provider.compact, "the logical catalogue is kept compact")
        t:assertNil(provider.compact.expanded, "no table per target was built")
        -- the category, a name and the zone are searched
        local inns, innInfo = catalog.search(N, C, 0, "innkeeper", x, y, { german = false })
        t:assertTrue(#inns > 0)
        t:assertFalse(innInfo.capped)
        t:assertNotNil(inns[1].detail:find("innkeeper", 1, true), inns[1].detail)
        local zoneName = N.index[STORMWIND].name
        local inZone = catalog.search(N, C, 0, zoneName, x, y, { german = false })
        t:assertTrue(#inZone > 0, "the zone name finds the zone's targets")
        local again = catalog.search(N, C, 0, "  INNKEEPER ", x, y, { german = false })
        t:assertEqual(#again, #inns, "case and spaces around the text do not matter")
        -- automatic waypoints only with showauto, and only near the player
        local plain = catalog.search(N, C, 0, "automatic", x, y, { german = false })
        t:assertEqual(#plain, 0)
        local auto = catalog.search(N, C, 0, "automatic", x, y, { german = false, showAuto = true })
        t:assertTrue(#auto > 0)
        t:assertNotNil(auto[1].nodeId)
    end

    suite["a target is resolved, routed and walked to with his arrival rules"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local x, y = bindablePosition(STORMWIND, game, route)
        local rows = zoneRows(STORMWIND)
        local target = rowsWith(rows, "innkeeper")
        local outcome = runJob(N.Job(route.prepare, route, catalog.contract(target, 0), { nativeMapId = 0 }))
        if outcome.kind == "choose" then
            target.levels = nil
            outcome = runJob(N.Job(route.prepare, route,
                (function()
                    local c = catalog.contract(target, 0)
                    c.heightBand = 1
                    return c
                end)(), { nativeMapId = 0 }))
        end
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        route:begin(outcome.plan, catalog.contract(target, 0), outcome.result, target.n)
        t:assertTrue(route.active)
        -- walk: stand on each waypoint in turn
        local arrived
        for step = 1, 2000 do
            game.t = game.t + 0.3
            local id = route.path[route.pathIndex]
            game.x, game.y = N.Position(id)
            game.moving, game.facing = true, 0
            local event = route:update(game.x, game.y)
            if event and event.kind == "arrived" then
                arrived = event
                break
            end
        end
        t:assertNotNil(arrived, "the route ends at the target")
    end

    suite["automatic waypoints nearby: nearest first, named by height, routed to straight"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local x, y = bindablePosition(STORMWIND, game, route)
        local points = catalog.autoPoints(N, x, y, nil, 40)
        t:assertTrue(#points > 0)
        t:assertTrue(#points <= 40)
        for i, p in ipairs(points) do
            t:assertTrue(p.distance <= catalog.NODE_SELECTION_RADIUS)
            t:assertNotNil(p.nodeId)
            t:assertTrue(p.n:find("Auto, height ", 1, true) == 1, p.n)
            if i > 1 then
                t:assertTrue(p.distance >= points[i - 1].distance)
            end
        end
        local far = points[#points]
        local outcome = runJob(N.Job(route.prepareNode, route, far.nodeId))
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        t:assertEqual(outcome.plan.path[#outcome.plan.path], far.nodeId)
        -- his start-point mode: a nearby waypoint as the start
        local fixed = runJob(N.Job(route.prepareNode, route, far.nodeId, points[1].nodeId))
        t:assertEqual(fixed.kind, "start")
        t:assertEqual(fixed.plan.path[1], points[1].nodeId)
    end

    suite["F10's Direct lists the targets without the reachability check (his /vn direct list)"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local x, y = bindablePosition(STORMWIND, game, route)
        local routed, info = catalog.search(N, C, 0, "", x, y, { german = false })
        local direct, directInfo = catalog.search(N, C, 0, "", x, y, { german = false, direct = true })
        t:assertEqual(#direct, C.SEARCH_LIMIT, "the nearest 1000, none dropped")
        t:assertEqual(directInfo.total, info.total, "the same matches")
        for _, row in ipairs(direct) do
            t:assertNil(row.resolution, "nothing resolved: no route leads to a direct point")
        end
        -- every routed hit is a direct hit too, the direct list reaches no farther
        t:assertTrue(direct[#direct].distance <= routed[#routed].distance)
    end

    suite["a scanner target is found in the catalogue: by creature, else by name, near its position"] = function(t)
        setup()
        local rows = zoneRows(STORMWIND)
        local innkeeper = rowsWith(rows, "innkeeper")
        t:assertNotNil(innkeeper, "Stormwind has an innkeeper")
        t:assertNotNil(innkeeper.creatureEntry, "a creature's row carries its creature ID")
        -- the quest database's spawn lies a few yards off the catalogue's point
        local x, y = innkeeper.x + 12, innkeeper.y - 9
        local byId = catalog.matchRow(N, C, 0, { kind = "npc", id = innkeeper.creatureEntry, name = "someone else" }, x, y)
        t:assertNotNil(byId, "the same creature near the position")
        t:assertEqual(byId.id, innkeeper.id)
        t:assertNotNil(byId.z, "the catalogue's row brings the height")
        local byName = catalog.matchRow(N, C, 0, { kind = "object", name = "  " .. innkeeper.n:upper() .. " " }, x, y)
        t:assertNotNil(byName, "the same name near the position, case and spaces aside")
        t:assertEqual(byName.id, innkeeper.id)
        local english = catalog.matchRow(N, C, 0, { name = innkeeper.nameEn }, x, y)
        t:assertEqual(english and english.id, innkeeper.id, "the English name finds it too")
        t:assertNil(catalog.matchRow(N, C, 0, { name = "No Such Target Anywhere" }, x, y), "an unknown name")
        t:assertNil(catalog.matchRow(N, C, 0, { name = innkeeper.n }, innkeeper.x + 500, innkeeper.y),
            "too far from the position: another place")
        t:assertNil(catalog.matchRow(N, C, 0, nil, x, y))
        t:assertNil(catalog.matchRow(N, C, 0, { name = "" }, x, y))
    end

    suite["F10's entry points: the nearest 50, waypoints beside the player always, farther ones with the setting"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local x, y = bindablePosition(STORMWIND, game, route)
        local function sorted(list)
            for i = 2, #list do
                if list[i].distance < list[i - 1].distance then
                    return false
                end
            end
            return true
        end
        local near = catalog.autoPoints(N, x, y, catalog.ENTRY_NEAR)
        t:assertTrue(#near > 0, "the player stands on a waypoint")
        t:assertTrue(#near < catalog.ENTRY_COUNT, "the waypoints beside him leave room for targets")
        local entries = catalog.entryPoints(N, C, 0, x, y, catalog.ENTRY_COUNT, { german = false })
        t:assertEqual(#entries, catalog.ENTRY_COUNT)
        t:assertTrue(sorted(entries), "nearest first")
        local auto, beyond, floors = 0, false, {}
        for _, e in ipairs(entries) do
            if e.nodeId ~= nil and e.distance > catalog.ENTRY_NEAR then
                -- beyond the waypoints beside him only one of each other floor (catalog.ENTRY_FLOORS)
                t:assertTrue(e.distance <= catalog.ENTRY_FLOOR_RADIUS, "another floor nearby")
                floors[#floors + 1] = e
            elseif e.nodeId ~= nil then
                auto = auto + 1
                t:assertNotNil(e.n:find("^Auto, height %-?%d+$"), "an automatic waypoint says its height: " .. e.n)
            else
                t:assertNotNil(e.tid, "a target of the catalogue")
                t:assertNotNil(e.resolution and e.resolution.endNodeId, "a start needs its network point")
                t:assertNil(e.n:find("%d%d%d"), "a target's name has no coordinates: " .. e.n)
                beyond = beyond or e.distance > catalog.ENTRY_NEAR
            end
        end
        t:assertEqual(auto, #near, "every waypoint within the radius is listed")
        t:assertTrue(#floors <= catalog.ENTRY_FLOORS, "at most ENTRY_FLOORS other floors")
        for i, e in ipairs(floors) do
            for _, p in ipairs(near) do
                t:assertTrue(math.abs(e.z - p.z) > catalog.FLOOR_GAP, "another floor than the waypoints beside him")
            end
            for j = 1, i - 1 do
                t:assertTrue(math.abs(e.z - floors[j].z) > catalog.FLOOR_GAP, "one waypoint per floor")
            end
        end
        t:assertTrue(beyond, "the rest of the list is targets farther away")
        local withAuto = catalog.entryPoints(N, C, 0, x, y, catalog.ENTRY_COUNT, { showAuto = true, german = false })
        t:assertEqual(#withAuto, catalog.ENTRY_COUNT)
        t:assertTrue(sorted(withAuto), "nearest first, both kinds")
        local far = 0
        for _, e in ipairs(withAuto) do
            if e.nodeId ~= nil then
                t:assertNotNil(e.n:find("^Auto, height %-?%d+$"), e.n)
                far = far + (e.distance > catalog.ENTRY_NEAR and 1 or 0)
            end
        end
        t:assertTrue(far > 0, "the setting mixes in the waypoints farther away")
        t:assertEqual(text.autoName(nil), "Auto, height unknown", "a missing height is never said as 0")
        t:assertEqual(text.autoName(-12.6), "Auto, height -13")
    end

    suite["standing at a flight master, it heads the entry points; the route starts at its network point"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        bindablePosition(STORMWIND, game, route)
        local master = rowsWith(zoneRows(STORMWIND), "flight master")
        t:assertNotNil(master, "Stormwind has a flight master")
        local x, y = master.x + 1, master.y
        for _, showAuto in ipairs({ false, true }) do
            local entries = catalog.entryPoints(N, C, 0, x, y, 20, { showAuto = showAuto, german = false })
            local found
            for i, e in ipairs(entries) do
                if e.tid == master.tid then
                    found = i
                end
            end
            t:assertNotNil(found, "the flight master is an entry point (showAuto " .. tostring(showAuto) .. ")")
            for i = 1, found - 1 do
                t:assertTrue(entries[i].distance <= entries[found].distance, "only nearer points before it")
            end
        end
        -- the start is the flight master's network point, resolved when the route is asked for
        local entries = catalog.entryPoints(N, C, 0, x, y, 20, { german = false })
        local picked
        for _, e in ipairs(entries) do
            if e.tid == master.tid then
                picked = e
            end
        end
        local startId = catalog.startNode(N, R, catalog.activeNav(), picked, 0)
        t:assertNotNil(startId)
        local target = rowsWith(zoneRows(STORMWIND), "innkeeper")
        local contract = catalog.contract(target, 0)
        local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, startId))
        if outcome.kind == "choose" then
            contract.heightBand = 1
            outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, startId))
        end
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        t:assertEqual(outcome.plan.path[1], startId, "the route starts at the picked entry point")
        -- an automatic waypoint starts at itself
        local node = catalog.autoPoints(N, x, y, nil, 1)[1]
        t:assertEqual(catalog.startNode(N, R, catalog.activeNav(), node, 0), node.nodeId)
    end

    suite["a route from a picked target begins at the target itself, then at its network point"] = function(t)
        setup()
        local LOCH_MODAN = 1432
        local game = newGame()
        local route = Route.new(game.env)
        N.LoadZone(LOCH_MODAN)
        -- Thorgrum Borrelson, the gryphon master of Thelsamar. Since the fixed target nodes his network point is his own
        -- node, so a spot picked 8 yd beside him (a scanner hit, a place of the list) is what lies away from the network
        local master = zoneRows(LOCH_MODAN, "thorgrum")[1]
        t:assertNotNil(master, "Loch Modan's gryphon master")
        local picked
        for _, e in ipairs(catalog.entryPoints(N, C, 0, master.x + 1, master.y, 20, { german = false })) do
            if e.tid == master.tid then
                picked = e
            end
        end
        t:assertNotNil(picked, "he is an entry point")
        local startId, startZ = catalog.startNode(N, R, catalog.activeNav(), picked, 0)
        t:assertNotNil(startId)
        picked = { x = picked.x + 8, y = picked.y, z = picked.z }
        game.x, game.y = picked.x, picked.y
        route.anchor.last = startZ
        -- a quest giver farther away (not the gryphon master, who gives quests too)
        local target
        for _, r in ipairs(zoneRows(LOCH_MODAN)) do
            if target == nil and r.tid ~= master.tid and r.detail ~= nil and r.detail:find("quest giver", 1, true)
                and Route.distance(r.x, r.y, master.x, master.y) > 200 then
                target = r
            end
        end
        t:assertNotNil(target, "a quest giver away from him")
        local contract = catalog.contract(target, 0)
        local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, startId))
        if outcome.kind == "choose" then
            contract.heightBand = 1
            outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, startId))
        end
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        route:begin(outcome.plan, contract, outcome.result, target.n)
        route:prependStart(picked.x, picked.y, picked.z)
        local fx, fy = N.Position(route.path[1])
        t:assertEqual(route.pathIndex, 1)
        t:assertTrue(Route.distance(fx, fy, picked.x, picked.y) < 0.01, "the first waypoint is the picked spot")
        t:assertEqual(route.path[2], startId, "then his network point")
        -- standing at him: the first waypoint is reached, the route goes on to his network point
        local event
        for _ = 1, 3 do
            game.t = game.t + 0.5
            event = route:update(game.x, game.y) or event
        end
        t:assertEqual(event and event.kind, "advance")
        t:assertEqual(route.pathIndex, 2)
    end

    suite["swimming: water entry points are marked, the nearest in reach joins a list without one"] = function(t)
        setup()
        -- a water waypoint with a checked exit, and a land waypoint less than 90 yd from it
        local water, land
        for _, zoneId in ipairs({ STORMWIND, ELWYNN }) do
            N.LoadZone(zoneId)
            for i = 0, 20000 do
                local id = zoneId * N.ZONE_BASE + i
                if not N.Exists(id) then
                    break
                end
                if water == nil and N.Area(id) == "WATER" and not N.NoExit(id) then
                    water = id
                end
            end
            if water ~= nil then
                local wx, wy = N.Position(water)
                for i = 0, 20000 do
                    local id = zoneId * N.ZONE_BASE + i
                    if not N.Exists(id) then
                        break
                    end
                    local lx, ly = N.Position(id)
                    if N.Area(id) ~= "WATER" and (lx - wx) ^ 2 + (ly - wy) ^ 2 < 90 * 90 then
                        land = id
                        break
                    end
                end
                break
            end
        end
        t:assertNotNil(water, "the data has a water waypoint")
        t:assertNotNil(land, "with land near it")
        local wx, wy = N.Position(water)
        for _, showAuto in ipairs({ true, false }) do
            local inWater = catalog.entryPoints(N, C, 0, wx, wy, 20, { showAuto = showAuto, swimming = true,
                german = false })
            local marked
            for _, e in ipairs(inWater) do
                if e.nodeId == water then
                    marked = e
                end
                if e.water then
                    t:assertNotNil(e.nodeId, "only the network's waypoints are water points")
                end
            end
            t:assertNotNil(marked, "swimming on it, the water waypoint is listed (showAuto " .. tostring(showAuto) .. ")")
            t:assertTrue(marked.water, "and marked water")
        end
        -- one entry asked for, without the setting: swimming adds the nearest water point, whatever the setting
        local lx, ly = N.Position(land)
        local dry = catalog.entryPoints(N, C, 0, lx, ly, 1, { german = false })
        t:assertEqual(#dry, 1)
        if not dry[1].water then
            local wet = catalog.entryPoints(N, C, 0, lx, ly, 1, { swimming = true, german = false })
            t:assertEqual(#wet, 2)
            local waterRows = 0
            for _, e in ipairs(wet) do
                if e.water then
                    waterRows = waterRows + 1
                    t:assertNotNil(e.nodeId)
                    t:assertTrue(e.distance <= N.WATER_EXIT_RADIUS)
                end
            end
            t:assertEqual(waterRows, 1)
            t:assertTrue(wet[2].distance >= wet[1].distance, "at its place by distance")
        end
    end

    suite["a scanner target (a position without height) is resolved and routed like a list target"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        bindablePosition(STORMWIND, game, route)
        local rows = zoneRows(STORMWIND)
        local npc = rowsWith(rows, "innkeeper")
        local contract = { id = "wowvision:scanner", kind = "live", nameEn = "Scanner target", nativeMapId = 0,
            coordinateSpace = "world", x = npc.x, y = npc.y, zStatus = "unknown" }
        local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }))
        t:assertTrue(outcome.kind == "start" or outcome.kind == "choose", tostring(outcome.reason))
    end

    suite["Stormwind to an Ironforge innkeeper ends at the tram entrance, walking only"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        bindablePosition(STORMWIND, game, route)
        local rows = zoneRows(87, "innkeeper")
        local target = rowsWith(rows, "innkeeper")
        t:assertNotNil(target, "Ironforge has an innkeeper")
        local contract = catalog.contract(target, 0)
        local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }))
        if outcome.kind == "choose" then
            contract.heightBand = 1
            outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }))
        end
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        local action = outcome.plan.pendingAction
        t:assertNotNil(action, "the route uses a transit")
        t:assertEqual(action.kind, "tram")
        t:assertEqual(action.activation and action.activation.mode, "walk_into_volume", "walked into, never ridden")
    end

    suite["a target over several certified floors asks the floor and marks the reachable ones"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        bindablePosition(STORMWIND, game, route)
        local rows = zoneRows(STORMWIND)
        local stacked
        for _, r in ipairs(rows) do
            if r.levels ~= nil and #r.levels > 1 then
                stacked = r
                break
            end
        end
        t:assertNotNil(stacked, "Stormwind has a target over several floors")
        local outcome = runJob(N.Job(route.prepare, route, catalog.contract(stacked, 0), { nativeMapId = 0 }))
        t:assertEqual(outcome.kind, "choose")
        t:assertEqual(#outcome.result.bands, #stacked.levels, "exactly the certified floors")
        local any = false
        for i = 1, #stacked.levels do
            any = any or outcome.reachable[i] == true
        end
        t:assertTrue(any, "at least one floor has a path from here")
        local chosen = catalog.contract(stacked, 0)
        for i = 1, #stacked.levels do
            if outcome.reachable[i] then
                chosen.heightBand = i
                break
            end
        end
        local second = runJob(N.Job(route.prepare, route, chosen, { nativeMapId = 0 }))
        t:assertEqual(second.kind, "start", tostring(second.reason))
    end

    suite["the choke fallback steps back once at a gate when the player drifted sideways"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local zone = N.LoadZone(STORMWIND)
        -- a GATE waypoint and a neighbour of it
        local gateId, fromId
        for i = 0, zone.n - 1 do
            local id = zone.base + i
            if G.Choke(id) then
                local adj = zone.adj[i + 1]
                if adj and #adj >= 2 then
                    gateId, fromId = id, zone.base + adj[1]
                    break
                end
            end
        end
        t:assertNotNil(gateId, "Stormwind has gates")
        route.active = true
        route.path = { fromId, gateId }
        route.pathIndex = 2
        local ax, ay = N.Position(fromId)
        local bx, by = N.Position(gateId)
        local dx, dy = bx - ax, by - ay
        local l = math.sqrt(dx * dx + dy * dy)
        -- 20 yd beside the middle of the run-up segment
        local px, py = (ax + bx) / 2 - dy / l * 20, (ay + by) / 2 + dx / l * 20
        game.t = 100
        t:assertEqual(route:handleBlockage(px, py), "fallback")
        t:assertEqual(route.pathIndex, 1)
        route.pathIndex = 2
        game.t = 110
        t:assertNil(route:handleBlockage(px, py), "the same waypoint is locked for 20 s")
    end

    suite["a reversed route runs from the old target to the old start and goes on at the old active waypoint"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        N.LoadZone(STORMWIND)
        local nodes = {}
        for i = 0, 20000 do
            local id = STORMWIND * N.ZONE_BASE + i
            if not N.Exists(id) then
                break
            end
            nodes[#nodes + 1] = id
        end
        local there
        for _, startIndex in ipairs({ 1, 50, 100, 200 }) do
            local a, b = nodes[startIndex], nodes[#nodes - startIndex]
            there = runJob(N.Job(route.prepareNode, route, b, a))
            if there.kind == "start" and #there.plan.path >= 5 and there.plan.pendingAction == nil then
                break
            end
            there = nil
        end
        t:assertNotNil(there, "a walkable route through Stormwind")
        route:begin(there.plan, nil, there.result, "there")
        local oldStart, oldEnd = route.path[1], route.path[#route.path]
        local activeIndex = math.floor(#route.path / 2) + 1
        local active = route.path[activeIndex]
        local ax, ay, az = N.Position(active)

        local back = runJob(N.Job(route.prepareNode, route, oldStart, oldEnd))
        t:assertEqual(back.kind, "start", tostring(back.reason))
        route:begin(back.plan, nil, back.result, "back")
        t:assertEqual(route.path[1], oldEnd, "starts at the old target")
        t:assertEqual(route.path[#route.path], oldStart, "ends at the old start")

        local index = route:resumeAt({ id = active, x = ax, y = ay, z = az })
        t:assertEqual(route.pathIndex, index)
        local hasIt = false
        for _, id in ipairs(route.path) do
            hasIt = hasIt or id == active
        end
        if hasIt then
            t:assertEqual(route.path[route.pathIndex], active, "the same waypoint stays active")
        end
        local rx, ry = N.Position(route.path[route.pathIndex])
        t:assertTrue(Route.distance(rx, ry, ax, ay) < 150, "the active waypoint stays near the old one")
        t:assertTrue(route.pathIndex > 1, "not back at the old target")

        -- a virtual waypoint's id is not looked for: its position decides
        route:resumeAt({ x = rx + 0.5, y = ry, z = az })
        t:assertEqual(N.Position(route.path[route.pathIndex]), rx)
    end

    suite["a route over an Undercity lift ends at the lift and continues from its far end"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local zone = N.LoadZone(UNDERCITY)
        local lift
        for _, action in ipairs(zone.actions) do
            if action.kind == "lift" then
                lift = action
                break
            end
        end
        t:assertNotNil(lift)
        -- from the lift's start to a point next to its far end: the route takes the lift
        local plan = runJob(N.Job(route.planToNode, route, lift.toNode, { id = lift.fromNode }))
        t:assertNotNil(plan)
        t:assertNotNil(plan.pendingAction, "the route uses the lift")
        t:assertEqual(plan.path[#plan.path], lift.fromNode, "cut at the lift")
        route:startAction(plan.pendingAction, { contract = {} }, lift.toNode, nil)
        local tx, ty = N.Position(lift.toNode)
        local fx, fy = N.Position(lift.fromNode)
        t:assertNil(route:observeAction(fx, fy, 0, 3))
        route:observeAction(tx, ty, 0, 3)
        local request, toNode, targetNodeId = route:actionArrival()
        t:assertNotNil(request)
        t:assertEqual(toNode, lift.toNode)
        t:assertEqual(targetNodeId, lift.toNode, "the target binding travels with the transit")
        local _, _, tz = N.Position(lift.toNode)
        t:assertEqual(route.anchor.last, tz, "the height of the far end anchors the next start")
        -- the continuation routes from the far end to the kept binding, without resolving the target again
        local outcome = runJob(N.Job(route.continueTo, route, toNode, targetNodeId, nil))
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
    end

    -- The boat line of Feralas (map 1): a dock at Feathermoon (y about 3280) and one on the coast (y about 2429). The
    -- Deeprun Tram has no docks since data e781479: its stations are plain waypoints.
    local DOCK_MAP = 1
    local FERALAS = 1444
    local BOAT = "the ship"
    local function lineDocks()
        N.LoadZone(FERALAS)  -- in the game the player's zone is decoded ahead (module.lua, his PreloadNeighbours)
        local found = {}
        local rows = catalog.search(N, C, DOCK_MAP, "", -4280, 2850, { german = false })
        for _, r in ipairs(rows) do
            if dock.isDockRow(r) and r.tid:find("TaxiPath%3A303:", 1, true) then
                found[r.y > 2850 and "feathermoon" or "coast"] = r
            end
        end
        return found
    end

    -- his dock module asks the client for the player's map (UnitPosition); the test stands on the docks' map
    local function onDockMap(fn)
        local saved = _G.UnitPosition
        _G.UnitPosition = function()
            return 0, 0, 0, DOCK_MAP
        end
        local ok, err = pcall(fn)
        _G.UnitPosition = saved
        _G.WowVisionNavigationDockNavigation:Reset(false)
        text.say = nil
        if not ok then
            error(err, 0)
        end
    end

    suite["at a dock the other dock of the line is noted, not walked to (his passive mode)"] = function(t)
        setup()
        N.activeMapId = DOCK_MAP
        onDockMap(function()
            local docks = lineDocks()
            local from, to = docks.feathermoon, docks.coast
            t:assertNotNil(from, "the dock at Feathermoon")
            t:assertNotNil(to, "the dock on the coast")
            local said = {}
            text.say = function(message)
                said[#said + 1] = message
            end
            -- standing at the Feathermoon dock counts as having reached it
            local outcome, target = dock.choose(N, to, from.x, from.y)
            t:assertEqual(outcome, "passive")
            t:assertEqual(target.id, to.tid)
            t:assertNil(said[1], "his text is replaced by the module's (dock.passiveText)")
            local Dock = _G.WowVisionNavigationDockNavigation
            t:assertEqual(Dock.passive.id, to.tid)
            -- near the noted dock the turn key faces it; far from it there is nothing to face
            t:assertNil(dock.alignment(N, from.x, from.y))
            local px, py, id = dock.alignment(N, to.x + 10, to.y)
            t:assertNotNil(px, "the turn key has a point")
            t:assertTrue(math.abs(px - to.x) < 0.01 and math.abs(py - to.y) < 0.01)
            t:assertTrue(id:find("^dock%-passive:") ~= nil)
            -- choosing the dock the player is near walks to it, no ride is noted
            Dock:Reset(false)
            local outcome3, target3 = dock.choose(N, from, from.x + 20, from.y)
            t:assertEqual(outcome3, "route")
            t:assertEqual(target3.id, from.tid)
            t:assertNil(Dock.passive, "nothing noted")
            -- the ride text names where the noted dock's line goes
            Dock:Reset(false)
            local _, noted, _, at = dock.choose(N, to, from.x, from.y)
            local ride = dock.passiveText(at, noted)
            t:assertNotNil(ride:find(BOAT, 1, true), ride)
            -- anywhere on the platform (within 30 yd) counts as standing at the dock; far away it does not
            Dock:Reset(false)
            t:assertEqual(dock.choose(N, to, from.x + 20, from.y), "passive")
            Dock:Reset(false)
            t:assertEqual(dock.choose(N, to, from.x, from.y - 300), "route")
            -- a dock chosen by its position (scanner, places list) is that dock
            local byPosition = dock.rowAt(N, to.x + 1, to.y)
            t:assertNotNil(byPosition, "the dock by its position")
            t:assertEqual(byPosition.tid, to.tid)
            t:assertNil(dock.rowAt(N, to.x + 50, to.y))
            -- a target beside the far dock, chosen at this one: a ride
            Dock:Reset(false)
            local ride = dock.rideFor(N, from.x, from.y, to.x + 15, to.y)
            t:assertNotNil(ride, "a target at the far end is a ride")
            t:assertEqual(dock.choose(N, ride, from.x, from.y), "passive")
            t:assertNil(dock.rideFor(N, from.x, from.y - 300, to.x + 15, to.y), "not from outside a station")
            t:assertNil(dock.rideFor(N, from.x, from.y, from.x + 20, from.y),
                "not for a target in the player's station")
        end)
    end

    suite["a dock is walked to; at its waiting node the dock is reached, then the other dock is noted"] = function(t)
        setup()
        N.activeMapId = DOCK_MAP
        onDockMap(function()
            local docks = lineDocks()
            local to, far = docks.feathermoon, docks.coast
            t:assertNotNil(to, "the dock at Feathermoon")
            local game = newGame()
            game.map = DOCK_MAP
            local route = Route.new(game.env)
            -- from a waypoint near the pier, away from the dock
            local x, y
            for i = 0, 60000 do
                local nx, ny, nz = N.Position(FERALAS * N.ZONE_BASE + i)
                if nx then
                    local d2 = (nx - to.x) ^ 2 + (ny - to.y) ^ 2
                    if d2 > 400 and d2 < 8100 then
                        route.anchor.last = nz
                        if route:startBinding(nx, ny) then
                            x, y = nx, ny
                            break
                        end
                    end
                end
            end
            t:assertNotNil(x, "a waypoint away from the dock")
            game.x, game.y = x, y
            -- (inside the station a dock choice rides; the route to the dock is what the scanner or a far start gets)
            local target = dock.target(N, to)
            t:assertNotNil(target, "the dock's full target")
            local contract = catalog.contract(to, DOCK_MAP)
            local result = runJob(N.Job(route.prepare, route, contract, { nativeMapId = DOCK_MAP }))
            t:assertEqual(result.kind, "start", tostring(result.reason))
            t:assertTrue(dock.isVesselTarget(target), "a dock of the dock model: an ordinary point on its own node")
            t:assertEqual(result.plan.path[#result.plan.path], result.result.endNodeId,
                "the route ends at the dock's own node")
            route:begin(result.plan, contract, result.result, to.n)
            t:assertNil(route.logicalTarget, "no logical end point behind a dock's node")
            t:assertNil(dock.waitAreaCheck(N, target), "no waiting circle")
            local nx, ny = N.Position(result.result.endNodeId)
            local arrived
            route.pathIndex = #route.path
            for _ = 1, 20 do
                game.t = game.t + 0.3
                local event = route:update(nx, ny)
                if event and event.kind == "arrived" then
                    arrived = event
                    break
                end
            end
            t:assertNotNil(arrived, "the route ends at the dock's node")
            local said = {}
            text.say = function(message)
                said[#said + 1] = message
            end
            local boarding, ship = dock.arrived(N, target, nx, ny)
            t:assertNil(boarding, "no boarding beacon in the dock model")
            t:assertNotNil(ship, "the point on board is the next point")
            t:assertNotNil(said[1] and said[1]:find(BOAT, 1, true), tostring(said[1]))
            local Dock = _G.WowVisionNavigationDockNavigation
            t:assertNotNil(Dock.reached, "the dock stays reached")
            -- from the waiting node the dock on the coast is noted, not walked to
            local next = dock.choose(N, far, nx, ny)
            t:assertEqual(next, "passive")
            -- and standing at the waiting node without the route counts as well
            Dock:Reset(false)
            t:assertEqual(dock.choose(N, far, nx, ny), "passive")
        end)
    end

    suite["Auberdine: standing at one ship dock, another dock of the harbour is walked to"] = function(t)
        -- 2026-11-17: at the dock to Stormwind, the dock to Menethil (162 yd away, another line) said "The dock has no
        -- valid waiting point proof": the same-line rule took the point on board of the ship to Stormwind for its
        -- counterpart, since every ship's stop id ("TaxiPathNode:<node>") has the same stop key
        setup()
        N.activeMapId = 1
        local Dock = _G.WowVisionNavigationDockNavigation
        local x, y = 6420, 500
        local docks = {}
        for _, r in ipairs(catalog.search(N, C, 1, "", x, y, { german = false })) do
            if dock.isVesselRow(r) and Route.distance(r.x, r.y, x, y) < 700 then
                docks[#docks + 1] = r
            end
        end
        t:assertTrue(#docks >= 2, "Auberdine has ship docks of several lines: " .. #docks)
        local pairsTried = 0
        for _, from in ipairs(docks) do
            for _, to in ipairs(docks) do
                if from.tid ~= to.tid then
                    Dock:Reset(false)
                    local outcome, target, why = dock.choose(N, to, from.x, from.y)
                    t:assertEqual(outcome, "route", string.format("%s -> %s: %s", from.n, to.n, tostring(why)))
                    t:assertEqual(type(target) == "table" and target.id, to.tid, "the chosen dock itself")
                    pairsTried = pairsTried + 1
                end
            end
        end
        Dock:Reset(false)
        N.activeMapId = 0
        t:assertTrue(pairsTried >= 2)
    end

    suite["Menethil: a dock of the player's own station is walked to, never noted"] = function(t)
        setup()
        -- where the walk test of 2026-11-02 stood: 32 yd from the Southshore ferry dock. Until data 5126a81 a second
        -- line shared that pier, the dock to Auberdine, and the game noted it instead of walking there; that line is
        -- gone from the data (Auberdine is a stop of the ferry), so the rule is tried on the ferry's own dock. Two
        -- docks in one harbour: the Auberdine tests below.
        local x, y = -3695.9, -575.9
        local saved = _G.UnitPosition
        _G.UnitPosition = function()
            return x, y, 0, 0
        end
        local Dock = _G.WowVisionNavigationDockNavigation
        local choosePassive = Dock.ChoosePassive
        local ok, err = pcall(function()
            local auberdine
            for _, r in ipairs(catalog.search(N, C, 0, "southshore ferry", x, y, { german = false })) do
                if auberdine == nil and dock.isDockRow(r) and Route.distance(r.x, r.y, x, y) < 100 then
                    auberdine = r
                end
            end
            t:assertNotNil(auberdine, "the Menethil dock of the Southshore ferry")
            local outcome, target, why = dock.choose(N, auberdine, x, y)
            t:assertEqual(outcome, "route", tostring(why))
            t:assertEqual(target.id, auberdine.tid)
            -- a dock of the own station is never noted, whatever his ride rule would say (the game's case)
            Dock:Reset(false)
            Dock.ChoosePassive = function()
                return true
            end
            local outcome2, target2, why2 = dock.choose(N, auberdine, x, y)
            t:assertEqual(outcome2, "route", tostring(why2))
            t:assertEqual(target2.id, auberdine.tid)
            -- a dock far away still is (the ride rule is asked)
            Dock:Reset(false)
            t:assertEqual(dock.choose(N, auberdine, x, y - 300), "route", "away from every dock: walked to")
        end)
        Dock.ChoosePassive = choosePassive
        _G.UnitPosition = saved
        Dock:Reset(false)
        if not ok then
            error(err, 0)
        end
    end

    suite["Menethil: the route to a ship dock ends at the dock, where the boarding beacon has its point"] = function(t)
        setup()
        -- the walk test's start of 2026-11-02; the pier slopes down to the dock (the Southshore ferry's since data
        -- 5126a81, which has no dock to Auberdine there any more)
        local x, y = -3707.1, -712.0
        local saved = _G.UnitPosition
        _G.UnitPosition = function()
            return x, y, 0, 0
        end
        local ok, err = pcall(function()
            local game = newGame()
            game.x, game.y = x, y
            local route = Route.new(game.env)
            local auberdine
            for _, r in ipairs(catalog.search(N, C, 0, "southshore ferry", x, y, { german = false })) do
                if auberdine == nil and dock.isDockRow(r) and Route.distance(r.x, r.y, x, y) < 200 then
                    auberdine = r
                end
            end
            t:assertNotNil(auberdine, "the Menethil dock of the Southshore ferry")
            local target, nav = dock.target(N, auberdine)
            t:assertEqual(target.facilityKind, "boat")
            local start = catalog.autoPoints(N, x, y, nil, 1)[1]
            local outcome = runJob(N.Job(route.prepare, route, catalog.contract(auberdine, 0), { nativeMapId = 0 },
                start.nodeId))
            t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
            -- the route is not cut on the pier (the tram's drop rule): its end lies at the dock
            local ex, ey = N.Position(outcome.plan.path[#outcome.plan.path])
            t:assertTrue(dock.isVesselTarget(target), "a dock of the dock model")
            -- the route ends on the dock's own node, no unchecked end behind it
            t:assertEqual(outcome.plan.path[#outcome.plan.path], outcome.result.endNodeId)
            route:begin(outcome.plan, catalog.contract(auberdine, 0), outcome.result, auberdine.n)
            t:assertNil(route.logicalTarget)
            local arrived
            for _ = 1, 2000 do
                game.t = game.t + 0.3
                game.x, game.y = N.Position(route.path[route.pathIndex])
                x, y = game.x, game.y
                game.moving = true
                local event = route:update(game.x, game.y)
                if event and event.kind == "arrived" then
                    arrived = event
                    break
                end
            end
            t:assertNotNil(arrived, "the route to the dock ends")
            -- arrived there, the point on board is the next point (no beacon)
            local Dock = _G.WowVisionNavigationDockNavigation
            Dock:Reset(false)
            local beacon, ship = dock.arrived(N, target, game.x, game.y)
            t:assertNil(beacon)
            t:assertNotNil(ship, "the point on board is the next point")
        end)
        _G.UnitPosition = saved
        _G.WowVisionNavigationDockNavigation:Reset(false)
        if not ok then
            error(err, 0)
        end
    end

    suite["the boarding points of the docks are list entries"] = function(t)
        setup()
        N.activeMapId = DOCK_MAP
        onDockMap(function()
            local docks = lineDocks()
            local from = docks.feathermoon
            t:assertNotNil(from, "the dock at Feathermoon")
            -- the coast dock lies where Feralas and the Barrens overlap: its boarding point needs both decoded, which
            -- earlier tests may or may not have done (the game decodes the zones around the player)
            for _, d in pairs(docks) do
                for _, zoneId in ipairs(N.ZonesForPoint(d.x, d.y)) do
                    N.LoadZone(zoneId)
                end
            end
            -- the dock model: the points on board are rows of the data, in the list like any other place
            local hits = catalog.search(N, C, DOCK_MAP, "on the ship", from.x, from.y, { german = false })
            local boardRows = {}
            for _, r in ipairs(hits) do
                if dock.isBoardingRow(r) then
                    boardRows[#boardRows + 1] = r
                    t:assertEqual(r.n:find("On the ship", 1, true), 1, r.n)
                end
            end
            t:assertTrue(#boardRows >= 2, "one per dock of the line")
            hits = boardRows
            t:assertTrue(hits[1].distance <= hits[2].distance)
            -- picked as a route's destination, a boarding point is routed to like any place (from a waypoint nearby)
            local game = newGame()
            game.map = DOCK_MAP
            local route = Route.new(game.env)
            local point = hits[1]
            local start = catalog.autoPoints(N, from.x, from.y, nil, 1)[1]
            t:assertNotNil(start, "a waypoint at the dock")
            local contract = { id = "wowvision:boarding", kind = "live", nameEn = point.n, nativeMapId = DOCK_MAP,
                coordinateSpace = "world", x = point.x, y = point.y, z = point.z,
                zStatus = point.z == nil and "unknown" or "known" }
            local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = DOCK_MAP }, start.nodeId))
            t:assertTrue(outcome.kind == "start" or outcome.kind == "choose", tostring(outcome.reason))
        end)
    end

    suite["a compact class names a dungeon entrance from its key; a dyn entrance names its wing"] = function(t)
        setup()
        local catalogue = N.LogicalTargets(1446)
        t:assertNotNil(catalogue, "Tanaris")
        local classes = C.ValidateCatalog(catalogue)
        local found
        for _, class in ipairs(classes) do
            if class.nameKey == "dungeon_entrance" then
                found = class
            end
        end
        t:assertNotNil(found, "Tanaris has a dungeon entrance in its logical catalogue")
        t:assertEqual(found.nameParam, "Zul'Farrak")
        t:assertEqual(found.nameMapId, 209)
        local rows = zoneRows(18, "graveyard")
        local graveyard
        for _, r in ipairs(rows) do
            if r.n == "Dungeon entrance: Scarlet Monastery, Graveyard" then
                graveyard = r
            end
        end
        t:assertNotNil(graveyard, "Tirisfal lists the Scarlet Monastery graveyard wing")
    end

    suite["a fishing spot: listed by name, the arrival on its place says where the water is, I faces it"] = function(t)
        setup()
        local rows = zoneRows(ELWYNN, "fishing spot")
        local row
        for _, r in ipairs(rows) do
            if r.kind == "fishing_spot" then
                row = row or r
                t:assertNotNil(r.n:find("^Fishing spot on "), r.n)
                t:assertEqual(r.layer, "dyn")
            end
        end
        t:assertNotNil(row, "Elwynn has fishing spots")
        local german = catalog.search(N, C, 0, "angelplatz", row.x, row.y, { german = false })
        t:assertTrue(#german > 0, "the German search word finds them too")
        local contract = catalog.contract(row, 0)
        t:assertTrue(C.Validate(contract), "a fishing spot makes a valid target")
        local spot = fishing.spot(N, contract)
        t:assertNotNil(spot, "the full row with the direction to the water")
        local said
        local savedSay, savedFacing = text.say, _G.GetPlayerFacing
        text.say = function(message)
            said = message
        end
        -- facing east (angle 0): the water's sector follows from the row's direction
        _G.GetPlayerFacing = function()
            return 0
        end
        t:assertFalse(fishing.arrived(N, contract, row.x + 30, row.y, 3), "not on the place: no arrival")
        t:assertFalse(fishing.reached())
        t:assertTrue(fishing.arrived(N, contract, row.x, row.y, 3))
        t:assertTrue(fishing.reached())
        t:assertNotNil(said and said:find("^" .. row.n:gsub("%p", "%%%0") .. " reached%. The water is "), said)
        t:assertNotNil(said:find("Cast range about 10 to 20 yards. Press I to turn to the water.", 1, true), said)
        local px, py, id = fishing.alignment(N, row.x + 1, row.y)
        t:assertEqual(id, "fishing-water:" .. row.tid)
        t:assertTrue(math.abs(px - (spot.x + spot.fishingDirX * 15)) < 0.01, "I faces the water point")
        t:assertTrue(math.abs(py - (spot.y + spot.fishingDirY * 15)) < 0.01)
        t:assertNil(fishing.alignment(N, row.x + 25, row.y), "off the place, I has no water to face")
        fishing.reset()
        t:assertFalse(fishing.reached())
        text.say, _G.GetPlayerFacing = savedSay, savedFacing
    end

    suite["a walk-in target: on foot, the prepoint said, no arrival before the capture circle"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        bindablePosition(STORMWIND, game, route)
        local rows = zoneRows(STORMWIND)
        local entrance
        for _, r in ipairs(rows) do
            if r.activationMode == "walk_into_trigger" then
                local outcome, target = dock.activation(N, r)
                if outcome == "route" then
                    entrance = { row = r, target = target }
                    break
                end
            end
        end
        t:assertNotNil(entrance, "Stormwind has a proven walk-in entrance (portal or tram entrance)")
        local target = entrance.target
        local contract = catalog.contract(entrance.row, 0)
        t:assertEqual(contract.activationMode, "walk_into_trigger")
        local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }))
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        t:assertNil(outcome.plan.pendingAction, "on foot: no transit on the way")
        route:begin(outcome.plan, contract, outcome.result, entrance.row.n)
        route.activation = target
        t:assertNil(route.logicalTarget, "no logical end point behind a walk-in target")
        local seen = {}
        for _ = 1, 3000 do
            game.t = game.t + 0.3
            local x, y
            if route.pathIndex >= #route.path then
                if not seen.prepoint then
                    x, y = target.activationPreX, target.activationPreY
                elseif not seen.waited then
                    -- at the last waypoint but outside the capture circle: no arrival
                    x, y = N.Position(route.path[#route.path])
                    if (x - target.x) ^ 2 + (y - target.y) ^ 2 <= target.activationCaptureRadius ^ 2 then
                        x = x + target.activationCaptureRadius + 1
                    end
                    seen.waited = true
                else
                    x, y = target.x, target.y
                end
            else
                x, y = N.Position(route.path[route.pathIndex])
            end
            game.x, game.y, game.moving = x, y, true
            local event = route:update(x, y)
            if event then
                seen[event.kind] = true
                if event.kind == "activation" then
                    break
                end
            end
        end
        t:assertTrue(seen.prepoint == true, "the prepoint is said")
        t:assertNil(seen.arrived, "no arrival at a walk-in target")
        t:assertTrue(seen.activation == true, "the capture circle is said")
        t:assertTrue(route.activationInside == true)
    end

    suite["the route to the target: a creature is found by its ID near the player, only there"] = function(t)
        setup()
        -- Innkeeper Allison of Stormwind, creature 6740
        local inn = zoneRows(STORMWIND, "allison")[1]
        t:assertNotNil(inn, "the innkeeper is listed")
        local row = catalog.creatureRow(N, C, 0, 6740, inn.x + 10, inn.y + 10, 120)
        t:assertNotNil(row)
        t:assertEqual(row.tid, inn.tid, "the same target as the list's")
        t:assertTrue(row.distance < 15)
        t:assertNil(catalog.creatureRow(N, C, 0, 6740, inn.x + 300, inn.y, 120), "too far: another spawn")
        t:assertNil(catalog.creatureRow(N, C, 0, 999999, inn.x, inn.y, 120), "no such creature")
    end

    -- A portal of map: a route from a waypoint of the source zone to the portal's far end, walked waypoint by
    -- waypoint; the game teleports the player once he is in the portal's source volume, at its height. unseen: the
    -- teleport comes before any update sees him in it. Returns the transit event, the continuation's state after the
    -- landing, the walked route, the index of the waypoint the player walked to at the transit and at the portal ahead.
    local function throughPortal(t, map, zoneId, portalId, unseen, radius)
        setup()
        N.activeMapId = map
        local game = newGame()
        game.map = map
        local route = Route.new(game.env)
        local zone = N.LoadZone(zoneId)
        local portal
        for _, action in ipairs(zone.actions) do
            if action.id == portalId then
                portal = action
            end
        end
        t:assertNotNil(portal, portalId)
        local sv, av = portal.sourceVolume, portal.arrivalVolume
        -- the data's radius again after the test (the decoded zone stays for the other tests)
        portal.dataRadius = portal.dataRadius or sv.radius
        sv.radius = radius or portal.dataRadius
        local startId
        for i = 0, 5000 do
            local id = zoneId * N.ZONE_BASE + i
            local x, y = N.Position(id)
            if startId == nil and x ~= nil and Route.distance(x, y, sv.x, sv.y) > 80 then
                startId = id
            end
        end
        local plan = runJob(N.Job(route.planToNode, route, portal.toNode, { id = startId }))
        t:assertNotNil(plan, "a route to the far end")
        t:assertEqual(plan.pendingAction and plan.pendingAction.id, portalId, "the route takes the portal")
        route:begin(plan, {}, { quality = "exact" }, "far end")
        local transit, teleported, ahead, transitAt, aheadAt
        for _ = 1, 400 do
            game.t = game.t + 0.3
            local x, y, z
            if teleported then
                x, y = av.x, av.y
            else
                x, y, z = N.Position(route.path[route.pathIndex])
                teleported = Route.inVolume2D(sv, x, y) and math.abs(z - sv.z) <= (sv.half_z or sv.radius or 0)
                if teleported and unseen then
                    x, y = av.x, av.y
                end
            end
            game.x, game.y, game.moving = x, y, true
            local at = route.pathIndex
            local event = route:update(x, y)
            if event and event.kind == "transitAhead" then
                t:assertNil(ahead, "the portal ahead is said once")
                ahead, aheadAt = event, at
            elseif event and event.kind == "transit" then
                transit, transitAt = event, at
                break
            end
        end
        t:assertNotNil(transit, "the route waits for the portal")
        t:assertNotNil(ahead, "the portal is said before it")
        route:startAction(transit.action, {}, portal.toNode, nil, transit)
        -- at the route's end the player walks on into the portal, which teleports him (no observation inside it)
        local state = route:observeAction(game.x, game.y, map, 3)
        if state == nil then
            state = route:observeAction(av.x + 1, av.y + 1, map, 3)
        end
        sv.radius = portal.dataRadius
        return transit, state, route, transitAt, aheadAt
    end

    suite["a portal crossed before the route's end: the route waits for it as the player walks in"] = function(t)
        -- Darnassus to Rut'theran: the route's last three waypoints lie 39.9, 14.7 and 10.05 yd from the centre of the
        -- 10 yd portal (data 51460d3), so the volume is widened: the second of them is in it, before the route's end, and
        -- the first within Route.TRANSIT_AHEAD of it, where the portal is said
        local radius = 25
        local transit, state = throughPortal(t, 1, 1457, "portal:areatrigger:527", false, radius)
        t:assertTrue(transit.sourceEntered == true, "in the portal, before the route's last waypoint")
        t:assertTrue(transit.announced == true, "said before the portal, not again in it")
        t:assertEqual(state, "arrived", "the route goes on in Rut'theran")
        transit, state = throughPortal(t, 1, 1457, "portal:areatrigger:527", true, radius)
        t:assertTrue(transit.teleported == true, "only the landing was seen")
        t:assertTrue(transit.announced == true, "said before the teleport")
        t:assertEqual(state, "arrived")
    end

    suite["a portal at the route's last waypoint: the route waits for it, seen in it or not"] = function(t)
        -- Rut'theran to Darnassus with the data's own 10 yd trigger: the portal's start node (its pre-point) lies 11.0 yd
        -- from the centre, outside it; his walk-in portal as a link (5a1290b) goes on from there to the activation point
        -- of the entrance capture inside the trigger, the leg's last waypoint
        local transit, state, route, at = throughPortal(t, 1, 57, "portal:areatrigger:542", false)
        local action = transit.action
        local sv = action.sourceVolume
        t:assertEqual(sv.radius, 10, "the data's trigger")
        local px, py = N.Position(action.fromNode)
        t:assertTrue(Route.distance(px, py, sv.x, sv.y) > sv.radius, "the pre-point lies outside the trigger")
        t:assertEqual(route.path[#route.path], route.triggerPoint, "the leg ends at the activation point")
        local tx, ty = N.Position(route.triggerPoint)
        t:assertTrue(Route.distance(tx, ty, sv.x, sv.y) < sv.radius, "the activation point lies inside the trigger")
        t:assertEqual(at, #route.path, "in the portal at the route's last waypoint")
        t:assertTrue(transit.sourceEntered == true)
        t:assertTrue(transit.announced == true, "said before the portal, not again in it")
        t:assertEqual(state, "arrived", "the route goes on in Darnassus")
        transit, state = throughPortal(t, 1, 57, "portal:areatrigger:542", true)
        t:assertTrue(transit.teleported == true, "only the landing was seen")
        t:assertTrue(transit.announced == true, "said before the teleport")
        t:assertEqual(state, "arrived")
    end

    suite["a walk-in portal into a neighbouring zone: through it, the route goes on in that zone"] = function(t)
        -- Darnassus to Rut'theran (zone 1457 to zone 57 of map 1) with the data's own trigger: the leg ends in the
        -- trigger, and after the landing the continuation is planned in Teldrassil
        local transit, state, route = throughPortal(t, 1, 1457, "portal:areatrigger:527", false)
        t:assertEqual(route.path[#route.path], route.triggerPoint, "the leg goes on into the trigger")
        t:assertTrue(transit.sourceEntered == true, "in the portal")
        t:assertEqual(state, "arrived")
        local _, toNode, targetNodeId = route:actionArrival()
        t:assertEqual(math.floor(toNode / N.ZONE_BASE), 57, "the far end lies in Teldrassil")
        local next = runJob(N.Job(route.continueTo, route, toNode, targetNodeId, nil))
        t:assertEqual(next.kind, "start", tostring(next.reason))
    end

    suite["a portal without an entrance capture keeps its leg ending at the pre-point"] = function(t)
        setup()
        local zone = N.LoadZone(57)
        local portal
        for _, action in ipairs(zone.actions) do
            if action.id == "portal:areatrigger:542" then
                portal = action
            end
        end
        t:assertNotNil(Route.triggerPoint(N, portal), "the data's capture")
        local moved = {}
        for k, v in pairs(portal) do
            moved[k] = v
        end
        moved.fromNode = 57 * N.ZONE_BASE + 1
        t:assertNil(Route.triggerPoint(N, moved), "no capture for another pre-point")
        moved.fromNode = portal.fromNode
        moved.activation = { mode = "click" }
        t:assertNil(Route.triggerPoint(N, moved), "only a walk-in portal")
    end

    suite["a portal walked into after the route's end: its teleport alone proves it"] = function(t)
        -- The route ends at the portal without seeing the player in it (his transit at the last waypoint); the next
        -- observation is already at the far end, a jump of more than Route.TELEPORT_JUMP
        local transit, _, route = throughPortal(t, 1, 57, "portal:areatrigger:542", false)
        local action = transit.action
        local sv, av = action.sourceVolume, action.arrivalVolume
        route:reset()
        route:startAction(action, {}, action.toNode, nil, { kind = "transit", action = action, announced = true })
        t:assertNil(route:observeAction(sv.x + sv.radius + 2, sv.y, 1, 3), "outside the portal: nothing yet")
        t:assertEqual(route:observeAction(av.x, av.y, 1, 3), "arrived", "the jump to the far end proves the portal")
    end

    suite["a portal above the route: walking beneath it does not end the route"] = function(t)
        -- Stormwind's Wizard's Sanctum: the ramp up the tower passes 4.1 yd beside the centre of the portal at its top,
        -- 39 yd below it; the route ends 11.7 yd from the centre of the 7 yd portal, at its height
        local transit, state, route, at, aheadAt = throughPortal(t, 0, STORMWIND, "portal:areatrigger:704", false)
        t:assertEqual(at, #route.path, "the transit at the route's last waypoint, not on the ramp below the portal")
        t:assertEqual(route.path[#route.path], route.triggerPoint, "the leg goes on into the portal (his 5a1290b)")
        t:assertTrue(transit.sourceEntered == true, "the route ends in the portal")
        t:assertTrue(transit.announced == true, "said before the portal, not again at the route's end")
        local _, _, z = N.Position(route.path[aheadAt])
        local sv = transit.action.sourceVolume
        t:assertTrue(math.abs(z - sv.z) <= sv.radius + Route.TRANSIT_HEIGHT, "said at the portal's height, not below it")
        t:assertEqual(state, "arrived", "the landing below proves the portal")
    end

    suite["a portal that drops straight down is a link like any other: the route goes on to the portal trainer"] = function(t)
        -- The Wizard's Sanctum again: its portal's source and far end lie 6.4 yd apart in the plane, so leaving the
        -- one cannot be told from arriving at the other there; its two waypoints (the ramp's end above, the room
        -- below) lie 14.3 yd apart, and the player is through once he is nearer to the one below
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local trainer = zoneRows(STORMWIND, "Larimaine")[1]
        t:assertNotNil(trainer, "Larimaine Purdue, the portal trainer")
        local startId = STORMWIND * N.ZONE_BASE + 1
        game.x, game.y = N.Position(startId)
        local outcome = runJob(N.Job(route.prepare, route, catalog.contract(trainer, 0), { nativeMapId = 0 }, startId))
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        t:assertEqual(outcome.plan.pendingAction and outcome.plan.pendingAction.id, "portal:areatrigger:704",
            "up the ramp and through the portal at the top")
        route:begin(outcome.plan, catalog.contract(trainer, 0), outcome.result, trainer.n)
        local transit
        for _ = 1, 3000 do
            game.t = game.t + 0.3
            game.x, game.y = N.Position(route.path[route.pathIndex])
            game.moving = true
            local event = route:update(game.x, game.y)
            if event and event.kind == "transit" then
                transit = event
                break
            end
        end
        t:assertNotNil(transit, "the route reaches the portal")
        local action = transit.action
        route:startAction(action, {}, route.targetBindingId, route.result, transit)
        local fx, fy = N.Position(action.fromNode)
        t:assertNil(route:observeAction(fx, fy, 0, 3), "at the ramp's end: not through yet")
        local sv, av = action.sourceVolume, action.arrivalVolume
        t:assertNil(route:observeAction(sv.x, sv.y - 2, 0, 3), "on the portal's near side above: not through yet")
        t:assertEqual(route:observeAction(av.x, av.y, 0, 3), "arrived", "landed in the room below")
        local _, toNode, targetNodeId, result = route:actionArrival()
        t:assertEqual(toNode, action.toNode)
        local next = runJob(N.Job(route.continueTo, route, toNode, targetNodeId, result))
        t:assertEqual(next.kind, "start", tostring(next.reason))
        local lx, ly = N.Position(next.plan.path[#next.plan.path])
        t:assertEqual(next.plan.path[#next.plan.path], targetNodeId, "the route goes on to the trainer's binding")
        local _, _, lz = N.Position(targetNodeId)
        t:assertTrue(Route.distance(lx, ly, trainer.x, trainer.y) < 20 and math.abs(lz - trainer.z) < 3, "in the room below, by the trainer")
    end
end

if haveNetwork then
    local function northshire(name)
        setup()
        N.LoadZone(ELWYNN)
        return zoneRows(ELWYNN, name)[1]
    end

    -- a route from a row to itself as the module starts it: bound like F10's entry point
    local function startAt(row, game)
        local route = Route.new(game.env)
        local id, z = catalog.startNode(N, R, { nativeMapId = 0 }, row, 0)
        route.anchor.last = z
        local contract = catalog.contract(row, 0)
        local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, id))
        route:begin(outcome.plan, contract, outcome.result, row.n)
        return route, outcome, contract
    end

    suite["a point on a link routes to itself without leaving it"] = function(t)
        setup()
        -- (since his Weg B every target of a rebuilt zone is bound to its own node, none to a link: a point on a link is
        -- made here)
        local zone = N.LoadZone(ELWYNN)
        local link
        for k = 1, #zone.lu do
            if zone.ldir[k] == 0 then
                link = k
                break
            end
        end
        t:assertTrue(link ~= nil, "a link")
        local id = N.LinkpointNode(zone, link, 100)
        t:assertTrue(id ~= nil, "a point on a link")
        local route = N.RouteIds(id, id)
        t:assertEqual(#route.path, 1)
        t:assertEqual(route.path[1], id)
        t:assertEqual(route.length, 0)
    end

    suite["two points on a link are joined by it, a one way link only forwards"] = function(t)
        setup()
        local zone = N.LoadZone(ELWYNN)
        local both, forward
        for k = 1, #zone.lu do
            both = both or (zone.ldir[k] == 0 and k or nil)
            forward = forward or (zone.ldir[k] == 1 and k or nil)
        end
        local a, b = N.LinkpointNode(zone, both, 50), N.LinkpointNode(zone, both, 200)
        local across = N.RouteIds(b, a)
        t:assertEqual(#across.path, 2)
        t:assertEqual(across.path[1], b)
        t:assertEqual(across.path[2], a)
        t:assertTrue(math.abs(across.length - zone.llen[both] * 150 / 256) < 0.001)
        -- a penalty on the link leaves it to the search
        local u, v = zone.base + zone.lu[both], zone.base + zone.lv[both]
        local avoided = N.RouteIds(b, a, { [u] = { [v] = 1000 }, [v] = { [u] = 1000 } })
        t:assertTrue(avoided == nil or #avoided.path > 2, "the search decides")
        local c, d = N.LinkpointNode(zone, forward, 50), N.LinkpointNode(zone, forward, 200)
        t:assertEqual(#N.RouteIds(c, d).path, 2, "along its direction")
        local back = N.RouteIds(d, c)
        t:assertTrue(back == nil or #back.path > 2, "against it, only over other links")
    end

    -- the first cells of a zone whose point in the middle has several checked attachments
    local function poolsOf(zone, wanted)
        local out = {}
        for cell = 1, #zone.cellSize do
            local half = zone.cellSize[cell] / 2
            local x, y = zone.cellX[cell] + half + 0.5, zone.cellY[cell] + half + 0.5
            local pool = N.CertifiedBindings(zone, cell, x, y, 0)
            if #pool >= 2 then
                out[#out + 1] = pool
                if #out == wanted then
                    break
                end
            end
        end
        return out
    end

    local function holds(pool, binding)
        for _, member in ipairs(pool) do
            if member.id == binding.id then
                return true
            end
        end
        return false
    end

    suite["the cheapest pair of checked attachments wins, on the target side and on the start side"] = function(t)
        setup()
        N.SetComfort(0) -- one pass: the costs of the routes compare directly
        local zone = N.LoadZone(ELWYNN)
        local origin = zone.base + 1
        local pools = poolsOf(zone, 8)
        t:assertTrue(#pools > 0, "Elwynn has cells with several checked attachments")
        local compared = 0
        for _, pool in ipairs(pools) do
            local toward = N.RouteIds(origin, pool[1].id, nil, nil, nil, pool)
            if toward ~= nil then
                compared = compared + 1
                t:assertTrue(holds(pool, toward.targetBinding), "the target attachment comes from the pool")
                t:assertTrue(math.abs(toward.total - toward.cost - toward.targetBinding.airDistance) < 0.001,
                    "the walk from the attachment counts")
                for _, member in ipairs(pool) do
                    local single = N.RouteIds(origin, member.id)
                    if single ~= nil then
                        t:assertTrue(toward.total <= single.cost + member.airDistance + 0.001, "no attachment is cheaper")
                    end
                end
            end
            local from = N.RouteIds(pool[1].id, origin, nil, nil, pool, nil)
            if from ~= nil then
                t:assertTrue(holds(pool, from.startBinding), "the start attachment comes from the pool")
                t:assertEqual(from.targetBinding.id, origin)
            end
        end
        t:assertTrue(compared > 0, "a pool was reached")
    end

    suite["a start with several checked attachments: the search reports the one it used"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local zone = N.LoadZone(ELWYNN)
        local x, y = bindablePosition(ELWYNN, game, route)
        t:assertNotNil(x, "a position that binds")
        local startId = route:startBinding(x, y)
        local path, _, result, used = route:routeFromStart(startId, zone.base + 1, false, x, y)
        t:assertNotNil(path, "a route")
        t:assertEqual(used, result.startBinding.id)
    end

    suite["a known miss never answers for a pair on one link, and still answers for others"] = function(t)
        setup()
        local zone = N.LoadZone(ELWYNN)
        local forward, other
        for k = 1, #zone.lu do
            if zone.ldir[k] == 1 then
                if forward == nil then
                    forward = k
                elseif other == nil and zone.lu[k] ~= zone.lu[forward] and zone.lv[k] ~= zone.lv[forward]
                    and zone.lu[k] ~= zone.lv[forward] and zone.lv[k] ~= zone.lu[forward] then
                    other = k
                end
            end
        end
        t:assertNotNil(other, "two one-way links apart")
        local c, d = N.LinkpointNode(zone, forward, 50), N.LinkpointNode(zone, forward, 200)
        local reached = { [zone.base + zone.lv[forward]] = true } -- only the far end of the link: the near end is out of reach

        local job = N.Job(N.RouteIds, c, d)
        job.reach.all = { reached }
        local joined = runJob(job)
        t:assertNotNil(joined, "the piece of the link is the route")
        t:assertEqual(#joined.path, 2)

        local before = N.knownMissAnswers
        local apart = N.Job(N.RouteIds, c, N.LinkpointNode(zone, other, 200))
        apart.reach.all = { reached }
        t:assertEqual(runJob(apart), nil)
        t:assertEqual(N.knownMissAnswers, before + 1, "answered from the set")
    end

    suite["the central point of a cave: a valid target with its name and category; quest exploration"] = function(t)
        local row = { availability = "static", category = { "cave" }, coordinateSpace = "world", id = "cave_center:34",
            kind = "cave_center", nameAreaId = 34, nameEn = "Central point: Echo Ridge Mine", nameKey = "cave_center",
            nameParam = "Echo Ridge Mine", nativeMapId = 0, type = "cave_center", x = -8583.5, y = -161.3, z = 91.8,
            zStatus = "known" }
        t:assertTrue(C.Validate(row), "the catalogue takes the kind")
        t:assertEqual(text.targetName({ nameKey = "cave_center", nameParam = "Echo Ridge Mine" }, false),
            "Central point: Echo Ridge Mine")
        t:assertEqual(text.categories(row), "cave")
        t:assertEqual(text.categories({ category = "quest_explore" }), "quest exploration")
    end

    suite["the same spot: floors apart is not, a missing height does not count"] = function(t)
        t:assertTrue(Route.sameSpot({ x = 1, y = 1, z = 5 }, { x = 1, y = 2, z = 6 }))
        t:assertEqual(Route.sameSpot({ x = 1, y = 1 }, { x = 1, y = 4 }), false, "too far in the plane")
        t:assertEqual(Route.sameSpot({ x = 1, y = 1, z = 5 }, { x = 1, y = 1, z = 15 }), false, "another floor")
        t:assertTrue(Route.sameSpot({ x = 1, y = 1, z = 5 }, { x = 1, y = 1 }))
        t:assertEqual(Route.sameSpot({ x = 1, y = 1 }, nil), false)
    end

    suite["start and target on one spot: arrived at once, from afar straight to it"] = function(t)
        local deputy = northshire("deputy willem")
        local game = newGame()
        game.x, game.y = deputy.x, deputy.y
        local route, outcome, contract = startAt(deputy, game)
        t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
        t:assertEqual(#route.path, 2, "his network point and the logical end")
        t:assertTrue(Route.sameSpot(deputy, contract))
        t:assertTrue(route:dropToEnd())
        t:assertEqual(#route.path, 1)
        t:assertEqual(route:update(game.x, game.y).kind, "arrived")

        game.x = deputy.x + 20
        route = startAt(deputy, game)
        route:dropToEnd()
        t:assertNil(route:update(game.x, game.y), "not there yet")
        game.x, game.t = deputy.x, game.t + 1
        t:assertEqual(route:update(game.x, game.y).kind, "arrived")
    end

    -- ---- his DemoAddon of 11/2026 (data 52c6c83): Weg B, the dock model, the height hint

    suite["Weg B: a target of a rebuilt zone is bound to its fixed node"] = function(t)
        setup()
        local zone = N.LoadZone(ELWYNN)
        local checked = 0
        for _, row in ipairs(zoneRows(ELWYNN)) do
            if type(row.targetNode) == "number" and row.navFingerprint == zone.fingerprint then
                local result = R:Resolve({ nativeMapId = 0 }, catalog.contract(row, 0), {})
                t:assertEqual(result.targetNode, "target_node_id", tostring(row.n))
                t:assertEqual(result.quality, "exact")
                t:assertEqual(result.endNodeId, zone.base + row.targetNode, tostring(row.n))
                checked = checked + 1
                if checked >= 20 then
                    break
                end
            end
        end
        t:assertTrue(checked > 0, "rows that carry their node")
    end

    suite["Weg B: a row without the fingerprint of the loaded zone is bound over the cells, as before"] = function(t)
        setup()
        local zone = N.LoadZone(ELWYNN)
        for _, row in ipairs(zoneRows(ELWYNN)) do
            if type(row.targetNode) == "number" and row.navFingerprint == zone.fingerprint then
                local contract = catalog.contract(row, 0)
                contract.navFingerprint = nil
                local result = R:Resolve({ nativeMapId = 0 }, contract, {})
                t:assertNil(result.targetNode, "the cells decide")
                t:assertNotNil(result.endNodeId)
                return
            end
        end
        error("no row with a node")
    end

    suite["his height hint: the target lies above or below where the route ends"] = function(t)
        setup()
        local tolerance = select(2, R:Settings())
        t:assertNil(G.HeightHint(5 + tolerance, 5), "up to the tolerance there is no hint")
        t:assertNil(G.HeightHint(nil, 5))
        t:assertNil(G.HeightHint(5, nil))
        local above = G.HeightHint(20, 5)
        t:assertEqual(above.direction, "above")
        t:assertEqual(above.yards, 15)
        local below = G.HeightHint(1.4, 5 + tolerance + 10)
        t:assertEqual(below.direction, "below")
        t:assertEqual(WowVisionNavigationText("height_hint_above", 15), "Target is above, about 15 yards.")
        t:assertEqual(WowVisionNavigationText("height_hint_below", 4), "Target is below, about 4 yards.")
    end

    suite["a transit record without an arrival volume is proven by the position of its exit node"] = function(t)
        setup()
        local game = newGame()
        local route = Route.new(game.env)
        local zone = N.LoadZone(UNDERCITY)
        local lift
        for _, action in ipairs(zone.actions) do
            if action.kind == "lift" then
                lift = action
                break
            end
        end
        t:assertNotNil(lift)
        local bare = {}
        for key, value in pairs(lift) do
            bare[key] = value
        end
        bare.arrivalVolume = nil
        local volume = route:arrivalVolumeOf(bare)
        local tx, ty = N.Position(lift.toNode)
        t:assertNotNil(volume, "the exit node stands in for the volume")
        t:assertEqual(volume.x, tx)
        t:assertEqual(volume.y, ty)
        route:startAction(bare, { contract = {} }, lift.toNode, nil)
        local fx, fy = N.Position(lift.fromNode)
        t:assertNil(route:observeAction(fx, fy, 0, 3))
        t:assertEqual(route:observeAction(tx, ty, 0, 3), "arrived")
    end

    suite["a chest of the data is said as an object"] = function(t)
        t:assertEqual(text.categories({ category = { "chest" } }), "object")
    end

    -- the dock model: a landing is an ordinary point on its own node, the point on board a place of its own
    local function stormwindHarbor()
        N.LoadZone(STORMWIND)
        local dockRow, boardRow
        for _, r in ipairs(catalog.search(N, C, 0, "auberdine", -8650, 1337, { german = false })) do
            if r.distance ~= nil and r.distance < 300 then
                dockRow = dockRow or (dock.isVesselRow(r) and r or nil)
                boardRow = boardRow or (dock.isBoardingRow(r) and r or nil)
            end
        end
        return dockRow, boardRow
    end

    suite["the dock model: a landing is routed to on its node, no circle, no logical end"] = function(t)
        setup()
        local saved = _G.UnitPosition
        _G.UnitPosition = function()
            return -8650, 1337, 0, 0
        end
        local ok, err = pcall(function()
            local dockRow, boardRow = stormwindHarbor()
            t:assertNotNil(dockRow, "the Stormwind landing of the ship to Auberdine")
            t:assertNotNil(boardRow, "the point on board")
            t:assertTrue(dock.isDockRow(dockRow))
            t:assertFalse(dock.isDockRow(boardRow), "the point on board is no dock")
            local target = dock.target(N, dockRow)
            t:assertNotNil(target)
            t:assertTrue(dock.isVesselTarget(target))
            t:assertNil(dock.waitAreaCheck(N, target), "no waiting circle")
            local game = newGame()
            local route = Route.new(game.env)
            local start = catalog.autoPoints(N, target.x, target.y - 60, nil, 1)[1]
            t:assertNotNil(start, "a waypoint near the landing")
            game.x, game.y = start.x, start.y
            local contract = catalog.contract(dockRow, 0)
            local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, start.nodeId))
            t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
            t:assertTrue(outcome.result.targetNode == "target_node" or outcome.result.targetNode == "target_node_id",
                "bound to its fixed node: " .. tostring(outcome.result.targetNode))
            route:begin(outcome.plan, contract, outcome.result, dockRow.n)
            t:assertNil(route.logicalTarget, "the route ends on the node, no unchecked end point behind it")
            t:assertEqual(route.path[#route.path], outcome.result.endNodeId)
        end)
        _G.UnitPosition = saved
        _G.WowVisionNavigationDockNavigation:Reset(false)
        text.say = nil
        if not ok then
            error(err, 0)
        end
    end

    suite["the dock model: the arrival names the point on board, the route to it is on foot, its arrival sets the dock"] = function(t)
        setup()
        local saved = _G.UnitPosition
        _G.UnitPosition = function()
            return -8650, 1337, 0, 0
        end
        local ok, err = pcall(function()
            local dockRow, boardRow = stormwindHarbor()
            t:assertNotNil(dockRow)
            t:assertNotNil(boardRow)
            local Dock = _G.WowVisionNavigationDockNavigation
            Dock:Reset(false)
            local target = dock.target(N, dockRow)
            local said = {}
            text.say = function(message)
                said[#said + 1] = message
            end
            -- the normal arrival: the text of the dock and the next point, no beacon
            local landing = R:Resolve({ nativeMapId = 0 }, catalog.contract(dockRow, 0), {})
            t:assertNotNil(landing.endNodeId, "the landing's node")
            local nodeX, nodeY = N.Position(landing.endNodeId)
            local beacon, ship = dock.arrived(N, target, nodeX, nodeY)
            t:assertNil(beacon, "no boarding beacon in the dock model")
            t:assertNotNil(ship, "the point on board is next")
            t:assertEqual(ship.id, boardRow.tid)
            t:assertNotNil(said[1] and said[1]:find("Next point", 1, true), tostring(said[1]))
            t:assertNotNil(Dock.reached, "the dock is reached")
            t:assertTrue(Dock.reached.vessel == true)
            -- the route to the point on board is on foot
            local shipTarget = dock.boardingTarget(N, boardRow)
            t:assertNotNil(shipTarget)
            local contract = catalog.contract(boardRow, 0)
            contract.boardingPoint = true
            local game = newGame()
            local route = Route.new(game.env)
            local startNode = landing.endNodeId
            game.x, game.y = nodeX, nodeY
            local outcome = runJob(N.Job(route.prepare, route, contract, { nativeMapId = 0 }, startNode))
            t:assertEqual(outcome.kind, "start", tostring(outcome.reason))
            -- its arrival: the context of its dock is reached again, so the other dock of the line can be noted
            Dock:Reset(false)
            t:assertTrue(dock.boardingArrival(N, shipTarget, shipTarget.x, shipTarget.y))
            t:assertNotNil(Dock.reached)
            t:assertEqual(Dock.reached.id, dockRow.tid)
            -- standing at the landing counts as reached without a route
            Dock:Reset(false)
            local _, standing = dock.choose(N, dockRow, nodeX, nodeY)
            t:assertNotNil(standing)
        end)
        _G.UnitPosition = saved
        _G.WowVisionNavigationDockNavigation:Reset(false)
        text.say = nil
        if not ok then
            error(err, 0)
        end
    end

    suite["a dock route searched again is still a dock route: its arrival starts the route to the point on board"] = function(t)
        setup()
        local saved = _G.UnitPosition
        _G.UnitPosition = function()
            return -8650, 1337, 0, 0
        end
        local ok, err = pcall(function()
            local dockRow, boardRow = stormwindHarbor()
            t:assertNotNil(dockRow)
            t:assertNotNil(boardRow)
            local Dock = _G.WowVisionNavigationDockNavigation
            local target = dock.target(N, dockRow)
            local shipTarget = dock.boardingTarget(N, boardRow)
            t:assertNotNil(shipTarget)
            -- what the module's request to the dock carries (targetRequest), then searched again from another start
            -- (the stuck key's new route, a changed road preference, safety or zone setting)
            local contract = catalog.contract(dockRow, 0)
            local onArrive = function() end
            local request = { contract = contract, label = dockRow.n, onArrive = onArrive, dockTarget = target,
                start = { nodeId = 1 }, approx = true, lowestFloor = true, chainLeg = 2, windowsClosed = true }
            local start = { nodeId = 2, z = 0 }
            local again = Route.searchAgain(request, contract, start)
            t:assertTrue(again.dockTarget == target, "the dock comes along")
            t:assertTrue(again.contract == contract)
            t:assertEqual(again.label, dockRow.n)
            t:assertTrue(again.onArrive == onArrive)
            t:assertTrue(again.start == start, "the new start, not the old one")
            t:assertTrue(again.approx == true and again.lowestFloor == true)
            t:assertEqual(again.chainLeg, 2)
            t:assertTrue(again.windowsClosed == true, "the windows are not closed a second time")
            t:assertNil(again.reversed, "a turned route is said once, at its first start")
            -- its arrival: the dock is reached and the point on board is next, as on the first search
            Dock:Reset(false)
            text.say = function() end
            local landing = R:Resolve({ nativeMapId = 0 }, contract, {})
            local nodeX, nodeY = N.Position(landing.endNodeId)
            local beacon, ship = dock.arrived(N, again.dockTarget, nodeX, nodeY)
            t:assertNil(beacon)
            t:assertNotNil(ship, "the route to the point on board starts")
            t:assertEqual(ship.id, boardRow.tid)
            -- the point on board and a walk-in target's activation come along too
            local boarding = Route.searchAgain({ contract = contract, boardingTarget = shipTarget }, contract, start)
            t:assertTrue(boarding.boardingTarget == shipTarget, "its arrival sets the dock reached again")
            local activation = { id = "portal" }
            t:assertTrue(Route.searchAgain({ activationTarget = activation }, contract, start).activationTarget
                == activation, "a portal is still walked into")
            -- the module searches again only through it (the new route and the recalculation)
            local file = io.open("camelot/wownav/module.lua", "rb")
            if file ~= nil then
                local source = file:read("*a")
                file:close()
                local _, uses = source:gsub("Route%.searchAgain%(request, contract, start%)", "")
                t:assertEqual(uses, 2, "the new route and the recalculation")
                t:assertNil(source:find("search%(self, {"), "no request is built by hand for a search")
            end
        end)
        _G.UnitPosition = saved
        _G.WowVisionNavigationDockNavigation:Reset(false)
        text.say = nil
        if not ok then
            error(err, 0)
        end
    end

    -- N.LoadZoneInSteps: the zones around the player are decoded over several frames.
    local function firstZone()
        local ids = {}
        for id in pairs(N.index) do
            if N.ZoneAvailable(id) then
                ids[#ids + 1] = id
            end
        end
        table.sort(ids)
        return ids[1]
    end

    -- A clock that moves on by one at every look, so a budget is a number of pause points.
    local function tickClock()
        local now = 0
        return function()
            now = now + 1
            return now
        end
    end

    local ZONE_ARRAYS = {
        "x", "y", "z", "bits", "area", "radius", "noExit", "layer", "lu", "lv", "lflag", "ldir", "llen",
        "cellX", "cellY", "cellSize", "cellKind", "cellZMin", "cellZMax", "cellLayer", "cellStart", "cellCount",
        "attLink", "attNode", "attT", "attMask", "cellFloor",
    }

    suite["a zone decoded in steps is the zone a decode in one piece gives"] = function(t)
        setup()
        local id = firstZone()
        N.UnloadZone(id)
        local whole = N.LoadZone(id)
        t:assertNotNil(whole)
        N.UnloadZone(id)

        local clock = tickClock()
        local steps = 0
        repeat
            steps = steps + 1
            t:assertTrue(steps < 100000, "the decoding ends")
        until N.LoadZoneInSteps(id, 20, clock)
        t:assertTrue(steps > 10, "it took several steps: " .. steps)
        t:assertNil(N.loading)
        local stepped = N.zones[id]
        t:assertNotNil(stepped, "the zone is attached, as after N.LoadZone")
        t:assertEqual(N.decoded[id], stepped)
        t:assertNil(stepped.raw, "the raw tables are let go")
        t:assertNil(_G.WVN7[id])

        t:assertEqual(stepped.n, whole.n)
        t:assertEqual(stepped.cells, whole.cells)
        t:assertEqual(#stepped.actions, #whole.actions)
        for _, key in ipairs(ZONE_ARRAYS) do
            local a, b = whole[key], stepped[key]
            t:assertEqual(b == nil, a == nil, key)
            if a ~= nil then
                local last = 0
                for i in pairs(a) do
                    if i > last then
                        last = i
                    end
                end
                local same = true
                for i = 1, last do
                    if a[i] ~= b[i] then
                        same = false
                        break
                    end
                end
                t:assertTrue(same, key .. " is the same")
            end
        end
        for i = 1, whole.n do
            local a, b = whole.adj[i], stepped.adj[i]
            if #a ~= #b or table.concat(a, ",") ~= table.concat(b, ",") then
                t:assertTrue(false, "the neighbours of waypoint " .. i .. " are the same")
            end
        end
        -- once decoded there is nothing left to do
        t:assertTrue(N.LoadZoneInSteps(id, 20, clock))
    end

    suite["a zone needed while it is decoded in steps is decoded at once, and that copy stays"] = function(t)
        setup()
        local id = firstZone()
        N.UnloadZone(id)
        local clock = tickClock()
        t:assertFalse(N.LoadZoneInSteps(id, 20, clock))
        t:assertFalse(N.LoadZoneInSteps(id, 20, clock))
        t:assertNotNil(N.loading)
        local zone = N.LoadZone(id)
        t:assertNotNil(zone, "a route gets the zone at once")
        t:assertTrue(N.LoadZoneInSteps(id, 20, clock), "nothing left to do")
        t:assertNil(N.loading)
        t:assertEqual(N.zones[id], zone, "the zone a route already uses is not replaced")
    end

    suite["a zone dropped while it is decoded in steps starts again when asked for"] = function(t)
        setup()
        local id = firstZone()
        N.UnloadZone(id)
        local clock = tickClock()
        t:assertFalse(N.LoadZoneInSteps(id, 20, clock))
        t:assertNotNil(N.loading)
        N.UnloadZone(id)
        t:assertNil(N.loading, "the unfinished work goes with the zone")
        t:assertNil(N.zones[id])
        local steps = 0
        repeat
            steps = steps + 1
        until N.LoadZoneInSteps(id, 20, clock) or steps > 100000
        t:assertNotNil(N.zones[id])
    end

    -- A route as positions and cost: virtual points are numbered in the order they are made, which the search order
    -- decides, so two searches of the same route compare by where their points lie.
    local function routeShape(result)
        if result == nil then
            return "none"
        end
        local parts = { string.format("%.9f", result.cost) }
        for _, id in ipairs(result.path) do
            if id >= N.VIRT_BASE then
                parts[#parts + 1] = string.format("%.4f/%.4f/%.4f", N.Position(id))
            else
                parts[#parts + 1] = string.format("%.0f", id)
            end
        end
        return table.concat(parts, ",")
    end

    local TELDRASSIL, DARNASSUS = 57, 1457

    suite["the action ends of the packed data are the decoded actions' waypoints"] = function(t)
        setup()
        local ends = _G.WVN7ActionEnds
        t:assertNotNil(ends, "tools/wownav-pack.lua writes actions.lua")
        local count = 0
        for _, entry in ipairs(ends) do
            local zone = N.zones[math.floor(entry.from / N.ZONE_BASE)] or N.LoadZone(math.floor(entry.from / N.ZONE_BASE))
            local found
            for _, action in ipairs(zone.actions) do
                if action.fromNode == entry.from and action.toNode == entry.to and action.cost == entry.cost then
                    found = action
                end
            end
            t:assertNotNil(found, string.format("action %.0f -> %.0f", entry.from, entry.to))
            N.LoadZone(math.floor(entry.to / N.ZONE_BASE))
            local fx, fy, fz = N.Position(entry.from)
            local tx, ty, tz = N.Position(entry.to)
            t:assertEqual(string.format("%.6f %.6f %.6f %.6f %.6f %.6f", fx, fy, fz, tx, ty, tz),
                string.format("%.6f %.6f %.6f %.6f %.6f %.6f", entry.fx, entry.fy, entry.fz, entry.tx, entry.ty, entry.tz))
            count = count + 1
        end
        t:assertTrue(count > 40, "every action of the data: " .. count)
    end

    suite["the estimate with actions finds the routes of the search without an estimate"] = function(t)
        -- Stormwind has a tram into another map and portals; Teldrassil and Darnassus a portal far cheaper than its
        -- straight line. Without the action ends his rule turns the estimate off there (a search around the start).
        setup()
        local ends = _G.WVN7ActionEnds
        t:assertNotNil(ends)
        N.LoadZone(STORMWIND)
        N.LoadZone(TELDRASSIL)
        N.LoadZone(DARNASSUS)
        t:assertTrue(N.actionCount > 0, "zones with actions are decoded")
        local pairsToRoute = {
            { STORMWIND * N.ZONE_BASE + 8390, STORMWIND * N.ZONE_BASE + 2959 },
            { STORMWIND * N.ZONE_BASE + 7278, STORMWIND * N.ZONE_BASE + 5903 },
            { STORMWIND * N.ZONE_BASE + 3149, ELWYNN * N.ZONE_BASE + 7703 },
            { TELDRASSIL * N.ZONE_BASE + 20076, DARNASSUS * N.ZONE_BASE + 1419 },
            { DARNASSUS * N.ZONE_BASE + 1921, TELDRASSIL * N.ZONE_BASE + 24255 },
        }
        for _, pair in ipairs(pairsToRoute) do
            local with = N.RouteIds(pair[1], pair[2])
            _G.WVN7ActionEnds = nil
            local without = N.RouteIds(pair[1], pair[2])
            _G.WVN7ActionEnds = ends
            t:assertNotNil(with, string.format("a route %.0f -> %.0f", pair[1], pair[2]))
            t:assertEqual(routeShape(with), routeShape(without))
            t:assertTrue(with.expansions <= without.expansions, "no more waypoints searched than without the estimate")
        end
    end

    suite["a route on foot into another map is no route at once, without a whole search"] = function(t)
        setup()
        local tramZone
        for id, entry in pairs(N.index) do
            if entry.dir == "DeeprunTram" then
                tramZone = id
            end
        end
        t:assertNotNil(tramZone)
        N.LoadZone(STORMWIND)
        N.LoadZone(tramZone)
        local result, why, slices = runJob(N.Job(function()
            return N.RouteIds(STORMWIND * N.ZONE_BASE + 1, tramZone * N.ZONE_BASE + 1, nil, true)
        end))
        t:assertNil(result)
        t:assertEqual(why, "no_route")
        t:assertEqual(slices, 1, "answered in the first slice")
    end

    suite["a search repeated inside a job is answered from the first, as a copy"] = function(t)
        setup()
        N.LoadZone(STORMWIND)
        local from, to = STORMWIND * N.ZONE_BASE + 8390, STORMWIND * N.ZONE_BASE + 2959
        local repeated = N.repeatedSearches
        local first, second = runJob(N.Job(function()
            local a = N.RouteIds(from, to)
            local b = N.RouteIds(from, to)
            return a, b
        end))
        t:assertNotNil(first)
        t:assertEqual(N.repeatedSearches, repeated + 1, "the second search was not run again")
        t:assertEqual(routeShape(second), routeShape(first))
        t:assertTrue(second.path ~= first.path, "a copy: a caller changing it changes nothing else")
        -- outside a job every search runs
        N.RouteIds(from, to)
        t:assertEqual(N.repeatedSearches, repeated + 1)
    end

    -- his safe routes (/vn safety): monster spawns on the shortest route; off (0) nothing changes and no spawn is read
    suite["safe routes: off the route is the shortest and reads no spawns; on it keeps away within the factor"] = function(t)
        setup()
        local zone = N.LoadZone(STORMWIND)
        local from, to = STORMWIND * N.ZONE_BASE + 8390, STORMWIND * N.ZONE_BASE + 2959
        local source, asked = N.DangerSource, 0
        local spawns = {}
        N.DangerSource = function(zoneId)
            asked = asked + 1
            return zoneId == STORMWIND and spawns or nil, zoneId == STORMWIND and spawns or nil
        end
        N.dangerGen = N.dangerGen + 1
        local ok, err = pcall(function()
            N.SetSafety(0)
            local plain = N.RouteIds(from, to)
            t:assertNotNil(plain, "a route across Stormwind")
            t:assertNil(plain.danger, "off: no danger in the result")
            t:assertEqual(asked, 0, "off: no spawn table is built")
            -- spawns around the middle third of the shortest route
            local n = #plain.path
            for i = math.floor(n / 3), math.floor(2 * n / 3) do
                local x, y, z = N.Position(plain.path[i])
                spawns[#spawns + 1] = { x = x, y = y, z = z, name = "Spawn " .. i }
            end
            N.dangerGen = N.dangerGen + 1
            t:assertEqual(routeShape(N.RouteIds(from, to)), routeShape(plain), "off: the same route with spawns")
            N.SetSafety(300)
            local safe = N.RouteIds(from, to)
            t:assertNotNil(safe, "on: still a route")
            t:assertTrue(asked > 0, "on: the spawns are read")
            t:assertTrue(safe.dangerA > 0, "the shortest route passes the spawns")
            t:assertTrue(safe.danger < safe.dangerA, "the safe route passes fewer of them")
            -- the yards said to the player: each stretch once (the spawns lie on neighbouring waypoints, so their circles
            -- overlap and the per-spawn sum is larger), never more than the route is long
            t:assertTrue(safe.nearA > 0, "the shortest route has yards near the spawns")
            t:assertTrue(safe.nearA < safe.dangerA, "overlapping circles count once")
            t:assertTrue(safe.nearA <= safe.lengthA + 1e-6, "never more yards than the shortest route has")
            t:assertTrue(safe.near <= safe.length + 1e-6 and safe.near <= safe.danger + 1e-6,
                "the chosen route: within its length and its sum")
            t:assertTrue(safe.length <= N.SAFETY_RATIO * safe.lengthA + 1e-6, "within the factor")
            t:assertEqual(safe.pass, "s", "a safety pass won")
            -- the same answer inside a job, where the cache key carries the factor
            local inJob = runJob(N.Job(function()
                return N.RouteIds(from, to)
            end))
            t:assertEqual(routeShape(inJob), routeShape(safe))
            -- a factor too small for any detour keeps the former choice
            N.SetSafety(0.001)
            local tight = N.RouteIds(from, to)
            t:assertTrue(tight.length <= N.SAFETY_RATIO * tight.lengthA + 1e-6, "never longer than the factor")
        end)
        N.DangerSource = source
        N.SetSafety(0)
        N.dangerGen = N.dangerGen + 1
        zone.danger = nil
        if not ok then
            error(err, 0)
        end
    end

    suite["safe routes: the monster spawns of a zone come from its logical catalogue"] = function(t)
        setup()
        local rows = zoneRows(ELWYNN)
        t:assertTrue(#rows > 0, "Elwynn's catalogue is active")
        local token, list = C:DangerSpawns(ELWYNN)
        t:assertNotNil(token, "a catalogue")
        t:assertTrue(#list > 100, "Elwynn has monster spawns")
        t:assertEqual(type(list[1].x), "number")
        t:assertEqual(type(list[1].name), "string")
    end

    -- Trial 2026-11-26: Deathguard Kristof (kind npc, quest giver, 251001) killed an Alliance player beside a route that
    -- counted only mobs and creatures. With a faction source he counts for an Alliance player and not for a Horde one;
    -- the Argent Defender (creature, friendly to both) no longer counts.
    suite["safe routes: creatures of the other faction count whatever their kind (faction source)"] = function(t)
        setup()
        local TIRISFAL = 18
        t:assertTrue(#zoneRows(TIRISFAL) > 0, "Tirisfal's catalogue is active")
        local function names(list)
            local out = {}
            for _, spawn in ipairs(list or {}) do
                out[spawn.name] = true
            end
            return out
        end
        local factions = { [251001] = "H", [1495] = "H", [11194] = "AH", [1740] = "H" }
        local source, savedFaction = C.NpcFaction, N.playerFaction
        local ok, err = pcall(function()
            N.SetPlayerFaction("Alliance")
            local plainToken, plain = C:DangerSpawns(TIRISFAL)
            local before = names(plain)
            t:assertNil(before["Deathguard Kristof"], "his kind rule: a quest giver does not count")
            C.NpcFaction = function(entry)
                return factions[entry]
            end
            local token, list = C:DangerSpawns(TIRISFAL)
            local after = names(list)
            t:assertTrue(after["Deathguard Kristof"] == true, "Kristof is friendly to the Horde only: he counts")
            t:assertTrue(after["Deathguard Linnea"] == true, "so does Linnea")
            t:assertNil(after["Argent Defender (The Argent Dawn)"], "friendly to both: no danger")
            t:assertTrue(after["Vampiric Duskbat"] == true, "a monster friendly to neither still counts")
            t:assertTrue(token ~= plainToken, "another rule, another token")
            local again = C:DangerSpawns(TIRISFAL)
            t:assertTrue(again == token, "the same rule keeps its token (the danger table is not rebuilt)")
            N.SetPlayerFaction("Horde")
            local horde = names(select(2, C:DangerSpawns(TIRISFAL)))
            t:assertNil(horde["Deathguard Kristof"], "a Horde player's own guards do not count")
            -- a source that cannot answer (Questie not ready) keeps his kind rule, and so his token: the result is his
            C.NpcFaction = function()
                return false
            end
            N.SetPlayerFaction("Alliance")
            local waitingToken, waiting = C:DangerSpawns(TIRISFAL)
            t:assertNil(names(waiting)["Deathguard Kristof"], "no answer: his rule")
            t:assertTrue(waitingToken == plainToken, "no answer: his result, his token")
            -- review 2026-11-27: a source that answers for some classes only gives a token of its own, and the full
            -- answer another one (before, both were ":partial" and the stale table was kept)
            C.NpcFaction = function(entry)
                if entry == 251001 then
                    return "H"
                end
                return false
            end
            local partialToken, partial = C:DangerSpawns(TIRISFAL)
            t:assertTrue(names(partial)["Deathguard Kristof"] == true, "the class it answered for counts")
            t:assertNil(names(partial)["Deathguard Linnea"], "the others keep his rule")
            t:assertTrue(partialToken ~= plainToken and partialToken ~= token, "a partial answer: its own token")
            C.NpcFaction = function(entry)
                return factions[entry]
            end
            t:assertTrue(C:DangerSpawns(TIRISFAL) == token, "the full answer again: the full answer's token")
            -- the token holds no reference to its catalogue (a weak-keyed map would keep it alive)
            for _, value in pairs(token) do
                t:assertTrue(type(value) ~= "table", "no table inside the token")
            end
        end)
        C.NpcFaction = source
        N.playerFaction = savedFaction
        if not ok then
            error(err, 0)
        end
    end

    suite["safe routes: the danger table built in the background equals the one built at once"] = function(t)
        setup()
        t:assertTrue(#zoneRows(ELWYNN) > 0, "Elwynn's catalogue is active")
        local zone = N.LoadZone(ELWYNN)
        local safety = N.safety
        local ok, err = pcall(function()
            N.SetSafety(0)
            t:assertNil(N.BuildDangerInSteps(ELWYNN, 1, function() return 0 end), "safe routes off: nothing to build")
            N.SetSafety(30)
            N.dangerGen = N.dangerGen + 1
            zone.danger = nil
            local whole = N.ZoneDanger(zone)
            local wholeLen, count = {}, 0
            for k, yards in pairs(whole.len) do
                wholeLen[k] = yards
                count = count + 1
            end
            t:assertTrue(count > 1000, "Elwynn has dangerous links")
            -- again, in slices: a clock that runs out after every check
            N.dangerGen = N.dangerGen + 1
            zone.danger = nil
            local clock, steps = 0, 0
            local function tick()
                clock = clock + 1
                return clock
            end
            while N.BuildDangerInSteps(ELWYNN, 1, tick) == false do
                steps = steps + 1
                t:assertTrue(steps < 100000, "the build ends")
            end
            t:assertTrue(steps > 10, "it took many slices")
            local sliced = zone.danger
            local same = true
            for k, yards in pairs(wholeLen) do
                if sliced.len[k] ~= yards then same = false end
            end
            for k in pairs(sliced.len) do
                if wholeLen[k] == nil then same = false end
            end
            t:assertTrue(same, "the same danger yards on every link")
            t:assertTrue(N.ZoneDanger(zone) == sliced, "the search uses the background table")
            -- a half-done table is finished by the search that needs it
            N.dangerGen = N.dangerGen + 1
            zone.danger = nil
            clock = 0
            t:assertEqual(N.BuildDangerInSteps(ELWYNN, 1, tick), false, "one slice leaves work")
            local finished = N.ZoneDanger(zone)
            local all = true
            for k, yards in pairs(wholeLen) do
                if finished.len[k] ~= yards then all = false end
            end
            t:assertTrue(all, "the search finished the table")
        end)
        N.SetSafety(safety)
        N.dangerGen = N.dangerGen + 1
        zone.danger = nil
        if not ok then
            error(err, 0)
        end
    end
    -- A spawn may bring its own danger radius (spawn.radius); without one it keeps DANGER_RADIUS.
    suite["safe routes: a spawn's own radius widens its danger"] = function(t)
        setup()
        t:assertTrue(#zoneRows(ELWYNN) > 0, "Elwynn's catalogue is active")
        local zone = N.LoadZone(ELWYNN)
        local saved = { N.DangerSource, N.safety }
        local ok, err = pcall(function()
            N.SetSafety(30)
            local function yards()
                N.dangerGen = N.dangerGen + 1
                zone.danger = nil
                local danger = N.ZoneDanger(zone)
                local sum = 0
                for _, y in pairs(danger.len) do
                    sum = sum + y
                end
                return sum, danger
            end
            local plain, before = yards()
            t:assertEqual(before.maxRadius, N.DANGER_RADIUS, "no spawn radius: the usual one")
            local WIDE = 45
            N.DangerSource = function(zoneId)
                local token, list = saved[1](zoneId)
                local wide = {}
                for i, spawn in ipairs(list or {}) do
                    local copy = {}
                    for k, v in pairs(spawn) do
                        copy[k] = v
                    end
                    copy.radius = WIDE
                    wide[i] = copy
                end
                return { wide = token }, wide
            end
            local wideSum, after = yards()
            t:assertEqual(after.maxRadius, WIDE)
            t:assertTrue(wideSum > plain * 1.5, "the wider radius endangers more of the links")
        end)
        N.DangerSource = saved[1]
        N.SetSafety(saved[2])
        N.dangerGen = N.dangerGen + 1
        zone.danger = nil
        if not ok then
            error(err, 0)
        end
    end
    -- Runs fn with N.DangerSource = source (a function(zoneId) -> token, spawns) and safe routes at `safety`; puts back
    -- the source, the factor and the danger tables of `zones` afterwards.
    local function withSpawns(source, safety, zones, fn)
        local saved = { N.DangerSource, N.safety }
        N.DangerSource = source
        N.SetSafety(safety)
        N.dangerGen = N.dangerGen + 1
        local ok, err = pcall(fn)
        N.DangerSource = saved[1]
        N.SetSafety(saved[2])
        N.dangerGen = N.dangerGen + 1
        for _, zone in ipairs(zones) do
            zone.danger = nil
        end
        if not ok then
            error(err, 0)
        end
    end

    -- The length limit of a safety pass (Pass, danger.limit) is a lower bound also when the goal is a point on a link:
    -- the length the result counts ends at the link's end waypoint, not at the point. With the limit at the length of
    -- the cheapest route, that route is still found (2026-11-27: the straight line to the point cut it).
    suite["safe routes: the length limit keeps a route that fits when the goal is a point on a link"] = function(t)
        setup()
        local zone = N.LoadZone(STORMWIND)
        local from = STORMWIND * N.ZONE_BASE + 8390
        local fx, fy = N.Position(from)
        -- a long two-way link far from the start, its middle as the goal
        local link
        for k = 1, #zone.lu do
            local u = zone.lu[k] + 1
            if zone.ldir[k] == 0 and zone.llen[k] > 25 and zone.lflag[k] < 8
                and math.sqrt((zone.x[u] - fx) ^ 2 + (zone.y[u] - fy) ^ 2) > 300 then
                link = k
                break
            end
        end
        t:assertNotNil(link, "a long link in Stormwind")
        local starts = { { binding = N.BindingFromId(from), extra = 0, rank = 1 } }
        local goals = { { binding = N.BindingFromId(N.LinkpointNode(zone, link, 128)), extra = 0, rank = 1 } }
        t:assertEqual(goals[1].binding.type, "link")
        withSpawns(function()
            return "none", {}
        end, 30, { zone }, function()
            for _, footOnly in ipairs({ false, true }) do
                local plain = N.SearchPass(starts, goals, false, nil, footOnly, nil)
                t:assertNotNil(plain, "a route to the point")
                local limited = N.SearchPass(starts, goals, false, nil, footOnly, nil,
                    { w = 0, excl = {}, limit = plain.length + 1e-6 })
                t:assertNotNil(limited, "the route that fits is not cut")
                t:assertTrue(math.abs(limited.length - plain.length) < 1e-6, "the same length")
                t:assertTrue(limited.expansions <= plain.expansions, "never more waypoints searched")
                local tight = N.SearchPass(starts, goals, false, nil, footOnly, nil,
                    { w = 0, excl = {}, limit = plain.length * 0.9 })
                t:assertNil(tight, "a limit below the shortest route: nothing fits")
            end
        end)
    end

    -- A spawn without a radius has the usual DANGER_RADIUS; of two duplicates (same name within DANGER_DEDUP) the larger
    -- radius stays.
    suite["safe routes: a duplicate spawn keeps the larger radius"] = function(t)
        setup()
        local zone = N.LoadZone(STORMWIND)
        local x, y, z = N.Position(STORMWIND * N.ZONE_BASE + 8390)
        local spawns = {
            { x = x, y = y, z = z, name = "plain" },
            { x = x + 400, y = y, z = z, name = "twice", radius = 20 },
            { x = x + 401, y = y, z = z, name = "twice", radius = 45 },
        }
        withSpawns(function()
            return spawns, spawns
        end, 30, { zone }, function()
            local danger = N.ZoneDanger(zone)
            t:assertEqual(danger.count, 2, "the duplicate counts once")
            t:assertEqual(danger.sr[1], N.DANGER_RADIUS)
            t:assertEqual(danger.sr[2], 45, "the larger radius of the two")
            t:assertEqual(danger.maxRadius, 45)
        end)
    end

    -- A wide spawn lies in several grid cells but counts once per link: the table equals the sum over all spawns.
    suite["safe routes: a wide spawn counts once on every link it reaches"] = function(t)
        setup()
        local zone = N.LoadZone(ELWYNN)
        local spawns = {}
        for i, radius in ipairs({ 20, 45, 100, 33, 61 }) do
            local x, y, z = N.Position(ELWYNN * N.ZONE_BASE + i * 997)
            spawns[#spawns + 1] = { x = x, y = y, z = z, name = "Spawn " .. i, radius = radius }
        end
        withSpawns(function()
            return spawns, spawns
        end, 30, { zone }, function()
            local danger = N.ZoneDanger(zone)
            -- the yards of each link, spawn by spawn (the same clip as the table: horizontal, DANGER_DZ at the nearest point)
            local function clip(k, s)
                local u, v = zone.lu[k] + 1, zone.lv[k] + 1
                local x1, y1, z1, x2, y2, z2 = zone.x[u], zone.y[u], zone.z[u], zone.x[v], zone.y[v], zone.z[v]
                local dx, dy = x2 - x1, y2 - y1
                local a = dx * dx + dy * dy
                if a <= 1e-9 then return 0 end
                local px, py = x1 - s.x, y1 - s.y
                local b = dx * px + dy * py
                local disc = b * b - a * (px * px + py * py - s.radius * s.radius)
                if disc <= 0 then return 0 end
                local r = math.sqrt(disc)
                local t1, t2 = math.max(0, (-b - r) / a), math.min(1, (-b + r) / a)
                if t2 <= t1 then return 0 end
                local tn = math.min(1, math.max(0, -b / a))
                if math.abs(z1 + (z2 - z1) * tn - s.z) > N.DANGER_DZ then return 0 end
                return (t2 - t1) * math.sqrt(a)
            end
            local same, reached = true, 0
            for k = 1, #zone.lu do
                local sum = 0
                for _, s in ipairs(spawns) do
                    sum = sum + clip(k, s)
                end
                local yards = danger.len[k] or 0
                if sum > 0 then reached = reached + 1 end
                if math.abs(yards - sum) > 1e-6 then same = false end
            end
            t:assertTrue(reached > 50, "the spawns reach many links")
            t:assertTrue(same, "every link: the sum over the spawns, each once")
        end)
    end

    -- The spawns at the start or the target of a route do not count for it: those within DANGER_RADIUS of the point, also
    -- when their own radius is wider (a wide spawn still counts for a route that starts in its outer ring).
    suite["safe routes: a wide spawn is left out only when the start stands at it"] = function(t)
        setup()
        local zone = N.LoadZone(STORMWIND)
        local from, to = STORMWIND * N.ZONE_BASE + 8390, STORMWIND * N.ZONE_BASE + 2959
        local x, y, z = N.Position(from)
        local spawns = {}
        withSpawns(function()
            return spawns[1], spawns      -- the token: the spawn, so a new one builds a new table
        end, 30, { zone }, function()
            -- 30 yd from the start with 45 yd: outside the 20 yd of "at the start", so it endangers the route
            spawns[1] = { x = x + 30, y = y, z = z, name = "ring", radius = 45 }
            N.dangerGen = N.dangerGen + 1
            local ring = N.RouteIds(from, to)
            t:assertNotNil(ring)
            t:assertTrue(ring.dangerA > 0, "a spawn 30 yd away with 45 yd counts")
            -- 10 yd from the start: the start stands at it, so it does not count, whatever its radius
            spawns[1] = { x = x + 10, y = y, z = z, name = "camp", radius = 45 }
            N.dangerGen = N.dangerGen + 1
            local camp = N.RouteIds(from, to)
            t:assertEqual(camp.dangerA, 0, "a spawn at the start does not count")
        end)
    end

    -- Inside a job, a danger table is built in slices (the job yields between them); outside one at once.
    suite["safe routes: inside a job the danger table is built in slices"] = function(t)
        setup()
        t:assertTrue(#zoneRows(ELWYNN) > 0, "Elwynn's catalogue is active")
        local zone = N.LoadZone(ELWYNN)
        withSpawns(N.DangerSource, 30, { zone }, function()
            local whole = N.ZoneDanger(zone)
            local wholeLen = {}
            for k, yards in pairs(whole.len) do
                wholeLen[k] = yards
            end
            N.dangerGen = N.dangerGen + 1
            zone.danger = nil
            local danger, _, slices = runJob(N.Job(function()
                return N.ZoneDanger(zone)
            end))
            t:assertTrue(slices > 10, "the job took many slices")
            t:assertNil(danger.nextLink, "the table is done")
            local same = true
            for k, yards in pairs(wholeLen) do
                if danger.len[k] ~= yards then same = false end
            end
            for k in pairs(danger.len) do
                if wholeLen[k] == nil then same = false end
            end
            t:assertTrue(same, "the same danger yards as built at once")
        end)
    end

    -- 2026-11-27: blocked passages on the real data (blocked.lua), Western Plaguelands (zone 1422) near Chillwind Camp.
    local blocked = WowVision.wownavBlocked
    local cp = WowVision.customPoints
    local WPL = 1422
    -- the first passages shipped for WoW: Forever (camelot/customPointsData.lua, not loaded here): a rock link and the
    -- rock top
    local function shippedStore()
        local store = cp.store({})
        cp.mergeShipped(store, {
            { id = "wv:forever:wpl-rock-1", kind = "blocked", map = 0, a = 14220006522, ax = 1164.8, ay = -1201.3,
                b = 14220006538, bx = 1177.1, by = -1182.2, x = 1171.0, y = -1191.8 },
            { id = "wv:forever:wpl-rock-top", kind = "blocked", map = 0, x = 1185.5, y = -1182.0, z = 81.5,
                radius = 12 },
        })
        return store
    end

    suite["blocked passages: a zone decoded after the route started still gets its penalties"] = function(t)
        setup()
        N.UnloadZone(WPL)
        local store = shippedStore()
        t:assertEqual(#store.blocked, 2)
        local penalties, stats = blocked.penaltyTable(N, cp, store)
        t:assertEqual(stats.zones, 0, "nothing filled before the search asks")
        t:assertNil(penalties[14220006522], "the zone is not decoded: nothing yet")
        N.LoadZone(WPL)
        local row = penalties[14220006522]
        t:assertTrue(row ~= nil and row[14220006538] == cp.BLOCKED_PENALTY, "the shipped rock link, once decoded")
        t:assertEqual(penalties[14220006538][14220006522], cp.BLOCKED_PENALTY, "both ways")
        t:assertEqual(stats.zones, 1)
        t:assertTrue(stats.links > 100, "the rock top: " .. stats.links .. " links")
        local filledLinks = stats.links
        t:assertNil(penalties[14220000001], "a waypoint far from every passage: no row")
        t:assertEqual(stats.links, filledLinks, "the zone is filled once")
        t:assertEqual(stats.zones, 1)
        -- the same store on another map: nothing
        for _, point in ipairs(store.blocked) do
            point.map = 1
        end
        local other, otherStats = blocked.penaltyTable(N, cp, store)
        t:assertNil(other[14220006522])
        t:assertEqual(otherStats.links, 0, "passages of another map are left out")
    end

    suite["blocked spots: every link leaving a waypoint in the circle and the band"] = function(t)
        setup()
        N.LoadZone(WPL)
        local spot = { x = 1185.5, y = -1182.0, z = 81.5 }
        local links = blocked.spotLinks(N, WPL, spot, 12, cp.BLOCKED_HEIGHT_BAND)
        t:assertTrue(#links > 100, #links .. " links")
        local outside = nil
        for _, link in ipairs(links) do
            local x, y, z = N.Position(link[1])
            if (x - spot.x) ^ 2 + (y - spot.y) ^ 2 > 144 or math.abs(z - spot.z) > cp.BLOCKED_HEIGHT_BAND then
                outside = link[1]
                break
            end
        end
        t:assertNil(outside, "every link starts at a waypoint inside the circle and the band")
        t:assertTrue(blocked.spotLinks(N, WPL, spot, 12, cp.BLOCKED_HEIGHT_BAND) == links, "cached for the zone")
        t:assertEqual(#blocked.spotLinks(N, WPL, { x = spot.x, y = spot.y, z = spot.z + 30 }, 12, 8), 0,
            "a spot 30 yd above: nothing in the band")
    end

    suite["blocked spots: a circle that only reaches into a zone over its edge is found there"] = function(t)
        setup()
        local zone = N.LoadZone(WPL)
        local entry = N.index[WPL]
        local xmin = math.huge
        for _, box in pairs(entry.worldBoxes) do
            xmin = math.min(xmin, box.xmin)
        end
        -- the zone's westmost waypoint with links, and a circle round a point 1 yd west of the zone's boxes that just
        -- reaches it (in data 1f8530e 57 yd: the boxes are the zone map's rectangle)
        local best = nil
        for i = 1, zone.n do
            if #zone.adj[i] > 0 and (best == nil or zone.x[i] < zone.x[best]) then
                best = i
            end
        end
        local id = zone.base + best - 1
        local cx = xmin - 1
        for _, zoneId in ipairs(N.ZonesForPoint(cx, zone.y[best])) do
            t:assertTrue(zoneId ~= WPL, "the centre lies outside the zone")
        end
        local store = cp.store({})
        cp.addBlockedSpot(store, cx, zone.y[best], nil, entry.nativeMapId or N.activeMapId, zone.x[best] - cx + 1)
        local penalties = blocked.penaltyTable(N, cp, store)
        local row = penalties[id]
        t:assertTrue(row ~= nil and next(row) ~= nil, "the waypoint's links are penalised")
    end

    suite["the manual new route: what is saved for the pair the player is stuck on"] = function(t)
        setup()
        local zone = N.LoadZone(WPL)
        local a, b = 14220006522, 14220006538
        local ax, ay, az = N.Position(a)
        local bx, by, bz = N.Position(b)
        local mx, my, mz = (ax + bx) / 2, (ay + by) / 2, (az + bz) / 2
        local found = blocked.stuckSave(N, cp, a, b, mx + 2, my, mz)
        t:assertTrue(found ~= nil and found.links ~= nil and #found.links == 1, "a link of the network")
        t:assertEqual(found.links[1][1], a)
        t:assertEqual(found.links[1][2], b)
        t:assertTrue(blocked.stuckSave(N, cp, a, b, mx, my, nil) ~= nil, "height unknown (swimming): the plane only")
        local _, why = blocked.stuckSave(N, cp, a, b, mx + 25, my + 25, mz)
        t:assertEqual(why, "far", "the player is not near the link")
        _, why = blocked.stuckSave(N, cp, a, b, mx, my, mz + 20)
        t:assertEqual(why, "far", "the player is far above or below it")
        -- a branch waypoint his steering targets leave out: the two links around it
        local branchFound = false
        for localId, pair in pairs(zone.branch) do
            local c, p, q = zone.base + localId, zone.base + pair[1], zone.base + pair[2]
            local cx, cy, cz = N.Position(c)
            local save = blocked.stuckSave(N, cp, p, q, cx, cy, cz)
            if save ~= nil and save.links ~= nil and #save.links == 2 then
                t:assertEqual(save.links[1][2], c)
                t:assertEqual(save.links[2][1], c)
                -- the running route feels them at once (its own penalty lies on p - q, no link)
                local penalties = {}
                blocked.apply(N, cp, penalties, save)
                t:assertEqual(penalties[p][c], cp.BLOCKED_PENALTY)
                t:assertEqual(penalties[q][c], cp.BLOCKED_PENALTY)
                branchFound = true
                break
            end
        end
        t:assertTrue(branchFound, "a branch waypoint of the zone")
        -- a seam step into the next zone (no link of a zone joins them): a spot over both ends
        local p, q = nil, nil
        for localId, seams in pairs(zone.seam) do
            for _, seam in ipairs(seams) do
                if not seam.link and seam[1] ~= nil then
                    p, q = zone.base + localId, seam[1]
                    break
                end
            end
            if p ~= nil then
                break
            end
        end
        t:assertTrue(p ~= nil, "a seam step of the zone")
        N.LoadZone(math.floor(q / N.ZONE_BASE))
        local px, py, pz = N.Position(p)
        local qx, qy = N.Position(q)
        local save = blocked.stuckSave(N, cp, p, q, (px + qx) / 2, (py + qy) / 2, pz)
        t:assertTrue(save ~= nil and save.spot ~= nil, "no link: a spot")
        local touches = false
        for _, link in ipairs(blocked.spotLinks(N, WPL, save.spot, save.spot.radius, cp.BLOCKED_HEIGHT_BAND)) do
            if link[1] == p then touches = true end
        end
        t:assertTrue(touches, "the spot covers the pair's waypoints")
        local penalties = {}
        blocked.apply(N, cp, penalties, save)
        t:assertTrue(penalties[p] ~= nil and next(penalties[p]) ~= nil, "the running route feels the spot at once")
    end

    -- Trial 2026-11-26: a level 56 Skeletal Acolyte attacked a level 34 player from about 30 yd; creatures at least
    -- C.HIGH_LEVEL_GAP levels above the player endanger within C.HIGH_LEVEL_RADIUS instead of DANGER_RADIUS.
    suite["safe routes: creatures far above the player's level endanger from further away"] = function(t)
        setup()
        t:assertTrue(#zoneRows(ELWYNN) > 0, "Elwynn's catalogue is active")
        local zone = N.LoadZone(ELWYNN)
        local saved = { C.NpcLevel, C.PlayerLevel, N.safety }
        local ok, err = pcall(function()
            N.SetSafety(30)
            local function yards(levelOf, player)
                C.NpcLevel, C.PlayerLevel = levelOf, player
                N.dangerGen = N.dangerGen + 1
                zone.danger = nil
                local danger = N.ZoneDanger(zone)
                local sum = 0
                for _, y in pairs(danger.len) do
                    sum = sum + y
                end
                return sum, danger
            end
            local _, list = C:DangerSpawns(ELWYNN)
            t:assertNil(list[1].radius, "no level source: the usual radius")
            local plain = yards(nil, nil)
            local high, danger = yards(function()
                return 60
            end, function()
                return 10
            end)
            t:assertEqual(danger.maxRadius, C.HIGH_LEVEL_RADIUS, "every spawn is far above a level 10 player")
            t:assertTrue(high > plain * 1.5, "the wider radius endangers more of the links")
            local _, high4 = C:DangerSpawns(ELWYNN)
            t:assertEqual(high4[1].radius, C.HIGH_LEVEL_RADIUS)
            -- four levels above: not high level
            C.NpcLevel, C.PlayerLevel = function()
                return 14
            end, function()
                return 10
            end
            local _, near = C:DangerSpawns(ELWYNN)
            t:assertNil(near[1].radius, "four levels above keeps the usual radius")
            local same = yards(C.NpcLevel, C.PlayerLevel)
            t:assertTrue(math.abs(same - plain) < 1e-6, "and the same danger as without levels")
        end)
        C.NpcLevel, C.PlayerLevel = saved[1], saved[2]
        N.SetSafety(saved[3])
        N.dangerGen = N.dangerGen + 1
        zone.danger = nil
        if not ok then
            error(err, 0)
        end
    end

    -- Review 2026-11-27: the token is a fingerprint of the result (which classes endanger, with which radius), so a
    -- known player level (the game's path: C.PlayerLevel is always set there) changes nothing while no radius changes,
    -- and a level-up that moves no creature over C.HIGH_LEVEL_GAP keeps the table.
    suite["safe routes: the danger token follows the spawn list, not the player's level"] = function(t)
        setup()
        t:assertTrue(#zoneRows(ELWYNN) > 0, "Elwynn's catalogue is active")
        local saved = { C.NpcLevel, C.PlayerLevel }
        local ok, err = pcall(function()
            local npcLevel, player = 38, 34
            C.NpcLevel, C.PlayerLevel = nil, nil
            local plainToken = C:DangerSpawns(ELWYNN)
            C.NpcLevel = function()
                return npcLevel
            end
            C.PlayerLevel = function()
                return player
            end
            t:assertTrue(C:DangerSpawns(ELWYNN) == plainToken, "level known, no creature far above: his token")
            player = 35
            t:assertTrue(C:DangerSpawns(ELWYNN) == plainToken, "a level-up that changes no radius keeps the token")
            player = 33
            local highToken, list = C:DangerSpawns(ELWYNN)
            t:assertEqual(list[1].radius, C.HIGH_LEVEL_RADIUS, "five levels above: the wider radius")
            t:assertTrue(highToken ~= plainToken, "another radius, another token")
            player = 30
            t:assertTrue(C:DangerSpawns(ELWYNN) == highToken, "the same radii at another level: the same token")
        end)
        C.NpcLevel, C.PlayerLevel = saved[1], saved[2]
        if not ok then
            error(err, 0)
        end
    end

    -- Review 2026-11-27: a source that gets ready after the first build: the table stays until the danger generation is
    -- bumped (the module does that when an input changes, danger.lua), is then built again, and a bump that changes
    -- nothing keeps it.
    suite["safe routes: a faction source that gets ready rebuilds the danger table after a bump"] = function(t)
        setup()
        local TIRISFAL = 18
        t:assertTrue(#zoneRows(TIRISFAL) > 0, "Tirisfal's catalogue is active")
        local zone = N.LoadZone(TIRISFAL)
        local saved = { C.NpcFaction, C.PlayerLevel, N.playerFaction, N.safety }
        local ok, err = pcall(function()
            N.SetSafety(30)
            N.SetPlayerFaction("Alliance")
            local isReady = false
            C.NpcFaction = function(entry)
                if not isReady then
                    return false
                end
                return entry == 251001 and "H" or false
            end
            C.PlayerLevel = function()
                return 34
            end
            N.dangerGen = N.dangerGen + 1
            zone.danger = nil
            local waiting = N.ZoneDanger(zone)
            isReady = true
            t:assertTrue(N.ZoneDanger(zone) == waiting, "no bump: the table is kept")
            N.dangerGen = N.dangerGen + 1
            local judged = N.ZoneDanger(zone)
            t:assertTrue(judged ~= waiting, "after the bump: built again")
            t:assertTrue(judged.count > waiting.count, "with Deathguard Kristof's spawns")
            N.dangerGen = N.dangerGen + 1
            t:assertTrue(N.ZoneDanger(zone) == judged, "a bump that changes no input keeps the table")
        end)
        C.NpcFaction, C.PlayerLevel, N.playerFaction = saved[1], saved[2], saved[3]
        N.SetSafety(saved[4])
        N.dangerGen = N.dangerGen + 1
        zone.danger = nil
        if not ok then
            error(err, 0)
        end
    end

    -- As few zone changes as possible (setting of the wownav module, default off). The user's case: in Silverpine at the
    -- border to Hillsbrad, a route to the border to Tirisfal led out into Hillsbrad and back (shorter, but the monsters
    -- there were too strong).
    local SILVERPINE, HILLSBRAD, TIRISFAL = 1421, 1424, 18
    local SP_AT_HILLSBRAD = SILVERPINE * N.ZONE_BASE + 1078     -- the Silverpine end of a seam to Hillsbrad
    local SP_AT_TIRISFAL = SILVERPINE * N.ZONE_BASE + 28826     -- the Silverpine end of a seam to Tirisfal

    -- the waypoints of a route (routeShape without the cost)
    local function pathShape(result)
        return (routeShape(result):gsub("^[^,]*,?", ""))
    end

    local function zonesOf(result)
        local list, last = {}, nil
        for _, id in ipairs(result.path) do
            local zoneId = N.ZoneIdOf(id)
            if zoneId ~= last then
                list[#list + 1] = zoneId
                last = zoneId
            end
        end
        return list
    end

    local function visits(result, zoneId)
        for _, id in ipairs(zonesOf(result)) do
            if id == zoneId then
                return true
            end
        end
        return false
    end

    -- runs fn with the rule on or off and puts every changed engine setting back, also when fn fails
    local function withZoneRule(enabled, fn)
        local before, estimate, comfort = N.fewestZoneChanges, N.zoneChangeEstimate, N.comfort
        N.SetFewestZoneChanges(enabled)
        local ok, a, b = pcall(fn)
        N.SetFewestZoneChanges(before)
        N.zoneChangeEstimate = estimate
        N.SetComfort(comfort)
        if not ok then
            error(a, 0)
        end
        return a, b
    end

    local function loadSilverpine()
        for _, zoneId in ipairs({ SILVERPINE, HILLSBRAD, TIRISFAL }) do
            N.LoadZone(zoneId)
        end
    end

    suite["fewest zone changes: off by default, and off the routes are the ones without it"] = function(t)
        t:assertEqual(N.fewestZoneChanges, false, "the engine starts with the rule off")
        setup()
        loadSilverpine()
        local plain = N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
        t:assertNotNil(plain)
        t:assertEqual(plain.zoneChanges, N.ZoneChanges(plain.path), "off, the result still counts its zone changes")
        -- the user's case: the shortest route leaves Silverpine for Hillsbrad and comes back
        t:assertTrue(visits(plain, HILLSBRAD), "off: the route runs through Hillsbrad")
        t:assertEqual(plain.zoneChanges, 2, "off: out into Hillsbrad and back")
    end

    suite["fewest zone changes: in Silverpine from the Hillsbrad border to the Tirisfal border, the route stays in Silverpine"] = function(t)
        setup()
        loadSilverpine()
        local plain = N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
        local kept = withZoneRule(true, function()
            return N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
        end)
        t:assertNotNil(kept, "a route with the rule on")
        t:assertEqual(kept.zoneChanges, 0, "no zone change")
        t:assertEqual(N.ZoneChanges(kept.path), 0)
        for _, id in ipairs(kept.path) do
            t:assertEqual(N.ZoneIdOf(id), SILVERPINE, "every waypoint lies in Silverpine")
        end
        t:assertFalse(visits(kept, HILLSBRAD))
        t:assertTrue(kept.path[1] ~= nil and kept.path[#kept.path] ~= nil)
        -- the cost is the route's own (yards with the factors), without the cost of the rule
        t:assertTrue(kept.cost < N.ZONE_CHANGE_COST / 10, "the cost carries no zone change cost")
        t:assertTrue(kept.total < N.ZONE_CHANGE_COST / 10)
        -- the rule is off again: the same route as before
        t:assertEqual(routeShape(N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)), routeShape(plain))
    end

    suite["fewest zone changes: however much longer the route gets (pass (a) alone, comfort 0)"] = function(t)
        setup()
        loadSilverpine()
        N.SetComfort(0)
        local ok, err = pcall(function()
            local plain = N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            local kept = withZoneRule(true, function()
                return N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            end)
            t:assertEqual(plain.pass, "a")
            t:assertEqual(kept.pass, "a")
            t:assertTrue(plain.zoneChanges > 0, "the cheapest route leaves Silverpine")
            t:assertEqual(kept.zoneChanges, 0)
            -- the cheapest route of all is never cheaper than the cheapest one that stays: the rule paid for staying
            t:assertTrue(kept.cost >= plain.cost - 1e-6, "staying costs at least as much as the cheapest route")
        end)
        N.SetComfort(50)
        if not ok then
            error(err, 0)
        end
    end

    suite["fewest zone changes: a route into other zones crosses the fewest borders there are"] = function(t)
        setup()
        for _, zoneId in ipairs({ TIRISFAL, SILVERPINE, HILLSBRAD, 1416, 1417, 1422 }) do
            N.LoadZone(zoneId)
        end
        local from, to = TIRISFAL * N.ZONE_BASE + 5, HILLSBRAD * N.ZONE_BASE + 5
        local plain = N.RouteIds(from, to)
        local fewest, unaided = withZoneRule(true, function()
            local a = N.RouteIds(from, to)
            -- the same search without the estimate of the zone changes left: an exhaustive search over the same costs
            N.zoneChangeEstimate = false
            local b = N.RouteIds(from, to)
            return a, b
        end)
        t:assertNotNil(plain)
        t:assertNotNil(fewest)
        t:assertTrue(fewest.zoneChanges < plain.zoneChanges, "fewer zone changes than the shortest route")
        t:assertEqual(fewest.zoneChanges, 2, "Tirisfal, Silverpine, Hillsbrad")
        local zones = zonesOf(fewest)
        t:assertEqual(table.concat(zones, ">"), table.concat({ TIRISFAL, SILVERPINE, HILLSBRAD }, ">"))
        -- the estimate never overestimates: the same number of changes and the same cost without it
        t:assertEqual(unaided.zoneChanges, fewest.zoneChanges, "the estimate keeps the fewest changes")
        t:assertTrue(math.abs(unaided.cost - fewest.cost) < 1e-6, "and the same cost")
        t:assertTrue(fewest.expansions <= unaided.expansions, "the estimate saves search work")
    end

    suite["fewest zone changes: a target in the zone its network does not reach still gets a route, through as few zones as needed"] = function(t)
        setup()
        loadSilverpine()
        -- Silverpine's south coast (waypoint 5): the network joins it to the rest of Silverpine only through Hillsbrad
        local from, to = SILVERPINE * N.ZONE_BASE + 1000, SILVERPINE * N.ZONE_BASE + 5
        local result = withZoneRule(true, function()
            return N.RouteIds(from, to)
        end)
        t:assertNotNil(result, "the rule never leaves the player without a route")
        t:assertEqual(result.zoneChanges, 2, "out into Hillsbrad and back, nothing more")
        t:assertTrue(visits(result, HILLSBRAD))
    end

    suite["fewest zone changes: a route that is the same either way is unchanged"] = function(t)
        setup()
        N.LoadZone(HILLSBRAD)
        N.LoadZone(1417)
        local from, to = HILLSBRAD * N.ZONE_BASE + 5, 1417 * N.ZONE_BASE + 5
        local plain = N.RouteIds(from, to)
        local kept = withZoneRule(true, function()
            return N.RouteIds(from, to)
        end)
        t:assertEqual(plain.zoneChanges, 1)
        t:assertEqual(kept.zoneChanges, 1)
        t:assertEqual(pathShape(kept), pathShape(plain), "the same waypoints")
        -- the same cost: the rule's cost is taken out again (up to the rounding of adding and taking out 10^8)
        t:assertTrue(math.abs(kept.cost - plain.cost) < 1e-6, "the same cost")
        t:assertTrue(math.abs(kept.total - plain.total) < 1e-6)
        -- inside the zone: a route in Stormwind is the same with the rule, cost and all
        N.LoadZone(STORMWIND)
        local a, b = STORMWIND * N.ZONE_BASE + 8390, STORMWIND * N.ZONE_BASE + 2959
        local inside = N.RouteIds(a, b)
        t:assertEqual(routeShape(withZoneRule(true, function()
            return N.RouteIds(a, b)
        end)), routeShape(inside))
    end

    suite["fewest zone changes: inside a job the rule is part of the repeated-search key"] = function(t)
        setup()
        loadSilverpine()
        local plain, kept = runJob(N.Job(function()
            local a = N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            local b = withZoneRule(true, function()
                return N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            end)
            return a, b
        end))
        t:assertEqual(plain.zoneChanges, 2, "off in the job: through Hillsbrad")
        t:assertEqual(kept.zoneChanges, 0, "on in the same job: searched anew, stays in Silverpine")
    end

    -- the rule is above the others: road preference, safe routes and enemy outposts only choose among the routes with
    -- the fewest zone changes
    suite["fewest zone changes: safe routes choose among the routes that stay in the zone"] = function(t)
        setup()
        loadSilverpine()
        local kept = withZoneRule(true, function()
            return N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
        end)
        local source = N.DangerSource
        local spawns = {}
        N.DangerSource = function(zoneId)
            return zoneId == SILVERPINE and spawns or nil, zoneId == SILVERPINE and spawns or nil
        end
        -- monsters along the middle of the route that stays in Silverpine, none in Hillsbrad
        local n = #kept.path
        for i = math.floor(n / 4), math.floor(3 * n / 4) do
            local x, y, z = N.Position(kept.path[i])
            spawns[#spawns + 1] = { x = x, y = y, z = z, name = "Spawn " .. i }
        end
        N.dangerGen = N.dangerGen + 1
        local ok, err = pcall(function()
            N.SetSafety(300)
            local safe = withZoneRule(true, function()
                return N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            end)
            t:assertNotNil(safe)
            t:assertEqual(safe.zoneChanges, 0, "the safe route stays in Silverpine too")
            t:assertTrue(safe.dangerA > 0, "the monsters stand on the route")
            t:assertTrue(safe.danger <= safe.dangerA + 1e-6, "never more danger than the route without safety")
            -- off, the safety may take the way through Hillsbrad
            local free = N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            t:assertNotNil(free)
        end)
        N.DangerSource = source
        N.SetSafety(0)
        N.dangerGen = N.dangerGen + 1
        N.zones[SILVERPINE].danger = nil
        N.zones[HILLSBRAD].danger = nil
        if not ok then
            error(err, 0)
        end
    end

    -- Safe routes with a route that crosses a border: a safety pass counts the zone changes in its costs, the totals of
    -- a result leave them out. The pass's cost cap (the cost of the route chosen so far) has to count them too, or the
    -- pass stops before it searched anything and safe routes do nothing for every route into another zone.
    suite["fewest zone changes: safe routes still find the safer route across a zone border"] = function(t)
        setup()
        for _, zoneId in ipairs({ TIRISFAL, SILVERPINE, HILLSBRAD, 1416, 1417, 1422 }) do
            N.LoadZone(zoneId)
        end
        local from, to = TIRISFAL * N.ZONE_BASE + 5, HILLSBRAD * N.ZONE_BASE + 5
        local source, comfort = N.DangerSource, N.comfort
        local spawns = {}
        local ok, err = pcall(function()
            -- comfort 0: pass (a) alone, so the route without safety is the one the monsters are put on
            N.SetComfort(0)
            local kept = withZoneRule(true, function()
                return N.RouteIds(from, to)
            end)
            N.SetComfort(0)
            t:assertEqual(kept.zoneChanges, 2, "Tirisfal, Silverpine, Hillsbrad")
            -- monsters along a stretch in the middle of the route's part in Silverpine
            local inSilverpine = {}
            for _, id in ipairs(kept.path) do
                if N.ZoneIdOf(id) == SILVERPINE then
                    inSilverpine[#inSilverpine + 1] = id
                end
            end
            local n = #inSilverpine
            t:assertTrue(n >= 10, "the route has a part in Silverpine")
            for i = math.floor(0.45 * n), math.floor(0.55 * n) do
                local x, y, z = N.Position(inSilverpine[i])
                spawns[#spawns + 1] = { x = x, y = y, z = z, name = "Spawn " .. i }
            end
            N.DangerSource = function(zoneId)
                return zoneId == SILVERPINE and spawns or nil, zoneId == SILVERPINE and spawns or nil
            end
            N.dangerGen = N.dangerGen + 1
            N.SetSafety(300)
            local safe = withZoneRule(true, function()
                return N.RouteIds(from, to)
            end)
            t:assertNotNil(safe)
            t:assertTrue(safe.dangerA > 0, "the monsters stand on the route")
            t:assertEqual(safe.zoneChanges, 2, "still the fewest borders")
            t:assertEqual(safe.pass, "s", "the safety pass searches and finds a safer route")
            t:assertTrue(safe.danger < safe.dangerA - 1e-6, "with less danger")
            t:assertTrue(safe.total < N.ZONE_CHANGE_COST / 10, "and a total without the cost of the rule")
        end)
        N.DangerSource = source
        N.SetSafety(0)
        N.SetComfort(comfort)
        N.dangerGen = N.dangerGen + 1
        for _, zoneId in ipairs({ TIRISFAL, SILVERPINE, HILLSBRAD, 1416, 1417, 1422 }) do
            if N.zones[zoneId] then
                N.zones[zoneId].danger = nil
            end
        end
        if not ok then
            error(err, 0)
        end
    end

    suite["fewest zone changes: through an enemy outpost rather than around it through another zone"] = function(t)
        setup()
        loadSilverpine()
        local zone = N.zones[SILVERPINE]
        -- a stand-in outpost of the Horde: every Silverpine waypoint except those of the shortest route (which leaves
        -- Silverpine for Hillsbrad and comes back). An Alliance player then has a way around it, through Hillsbrad;
        -- staying in Silverpine leads through it. (Long links of the data cross any narrow band, so a band would not do.)
        local plain = N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
        local open = {}
        for _, id in ipairs(plain.path) do
            open[id] = true
        end
        local hostile, group = {}, nil
        for i = 1, zone.n do
            if not open[zone.base + i - 1] then
                group = group or (zone.base + i - 1)
                hostile[i] = group
            end
        end
        local saved = { zone.hasFactions, zone.hostileFor, zone.hostile }
        zone.hasFactions, zone.hostileFor, zone.hostile = true, "alliance", hostile
        N.SetPlayerFaction("Alliance")
        local ok, err = pcall(function()
            local around = N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            t:assertNotNil(around, "off: a route")
            t:assertNil(around.outpost, "off: around the outpost")
            t:assertEqual(around.zoneChanges, 2, "off: the way around leaves Silverpine for Hillsbrad")
            local through = withZoneRule(true, function()
                return N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            end)
            t:assertNotNil(through)
            t:assertEqual(through.zoneChanges, 0, "on: the route stays in Silverpine")
            t:assertEqual(through.outpost, "through", "and says it leads through the outpost")
            -- the route through is the one without outpost avoidance
            N.SetAvoidOutposts(false)
            local ignored = withZoneRule(true, function()
                return N.RouteIds(SP_AT_HILLSBRAD, SP_AT_TIRISFAL)
            end)
            N.SetAvoidOutposts(true)
            t:assertEqual(pathShape(through), pathShape(ignored))
        end)
        N.SetAvoidOutposts(true)
        N.SetPlayerFaction(nil)
        zone.hasFactions, zone.hostileFor, zone.hostile = saved[1], saved[2], saved[3]
        if not ok then
            error(err, 0)
        end
    end
end

-- The danger rules' sources (danger.lua) on a stand-in Questie read through the Questie backend
-- (classic/quests/questie.lua): Questie's field names, not ready / ready, the player's level from nil to known and at a
-- level-up, and the events that make the module ask the catalogue again (no polling: the quest module's events.ready,
-- PLAYER_LEVEL_UP, PLAYER_ENTERING_WORLD).
suite["safe routes: Questie's factions and levels through the Questie backend"] = function(t)
    local danger = WowVision.wownavDanger
    local saved = { rawget(_G, "Questie"), rawget(_G, "QuestieLoader"), rawget(_G, "UnitLevel"), rawget(_G, "CreateFrame") }
    local ok, err = pcall(function()
        if saved[4] == nil then
            -- the backend makes its (here unused) index frame
            _G.CreateFrame = function()
                return { Hide = function() end, Show = function() end, SetScript = function() end }
            end
        end
        local rows = {
            [251001] = { friendlyToFaction = "H", maxLevel = 15 },
            [11194] = { friendlyToFaction = "AH", maxLevel = 60 },
            [1740] = { friendlyToFaction = nil, maxLevel = 56 },
        }
        local QuestieDB = {
            NPCPointers = { [251001] = 1, [11194] = 2, [1740] = 3 },
            QueryQuest = function() end,
            QueryNPCSingle = function(id, field)
                return rows[id][field]
            end,
        }
        local modules = { QuestieDB = QuestieDB, ZoneDB = {} }
        _G.QuestieLoader = {
            ImportModule = function(_, name)
                return modules[name]
            end,
        }
        _G.Questie = { API = { isReady = false } }
        local level = nil
        _G.UnitLevel = function()
            return level
        end
        danger.reset()
        local C = {}
        danger.install(C)
        t:assertTrue(C.NpcFaction == danger.npcFaction and C.NpcLevel == danger.npcLevel, "the hooks are set")
        t:assertTrue(C.PlayerLevel == danger.playerLevel)
        t:assertEqual(danger.npcFaction(251001), false, "Questie not ready: no answer")
        t:assertNil(danger.npcLevel(1740))
        t:assertNil(danger.playerLevel(), "no level yet")
        -- the quest module's ready event asks again (a stand-in module with the real Event class)
        local quests = { events = { ready = WowVision.Event:new("questsReady") } }
        local subscriber = {}
        local asks = 0
        danger.watch(subscriber, quests, function()
            asks = asks + 1
        end)
        _G.Questie.API.isReady = true
        quests.events.ready:emit()
        t:assertEqual(asks, 1, "Questie got ready: the catalogue is asked again")
        t:assertEqual(danger.npcFaction(251001), "H")
        t:assertEqual(danger.npcFaction(11194), "AH")
        t:assertNil(danger.npcFaction(1740), "friendly to neither")
        t:assertEqual(danger.npcFaction(99999), false, "an ID Questie does not know: no answer")
        t:assertEqual(danger.npcLevel(1740), 56, "maxLevel")
        danger.unwatch(subscriber, quests)
        quests.events.ready:emit()
        t:assertEqual(asks, 1, "unwatched: no more asks")
        danger.watch(subscriber, nil, function() end) -- no quest module: nothing, no error
        -- the game events
        level = 34
        t:assertTrue(danger.onEvent("PLAYER_ENTERING_WORLD"), "the login asks again")
        t:assertEqual(danger.playerLevel(), 34)
        t:assertTrue(danger.onEvent("PLAYER_LEVEL_UP", 35), "a level-up asks again")
        t:assertEqual(danger.playerLevel(), 35, "UnitLevel still gives the old level: the event's level counts")
        level = 35
        t:assertEqual(danger.playerLevel(), 35)
        level = 36
        t:assertEqual(danger.playerLevel(), 36, "UnitLevel ahead of the noted level-up: UnitLevel counts")
        t:assertFalse(danger.onEvent("PLAYER_DEAD"), "another event does not ask")
        local registered = {}
        for _, event in ipairs(danger.EVENTS) do
            registered[event] = true
        end
        t:assertTrue(registered.PLAYER_LEVEL_UP and registered.PLAYER_ENTERING_WORLD, "the module registers both events")
    end)
    _G.Questie, _G.QuestieLoader, _G.UnitLevel, _G.CreateFrame = saved[1], saved[2], saved[3], saved[4]
    danger.reset()
    if not ok then
        error(err, 0)
    end
end

testRunner:addSuite("WowNav routes", suite)
