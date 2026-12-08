local module = WowVision.base.navigation.maps
local L = module.L

local graph = WowVision.graph
local nodes = graph.nodes
local ControlId = graph.ControlId
local kinds = graph.kinds

-- The navigation window (F10): pick your entry point into the waypoint
-- network, search for a destination, route there.
--
-- Layout: the landing stop is the 20 closest waypoints -- WoW geometry is
-- fully 3D, so the closest match is often the road under the bridge, and
-- each candidate announces name, distance, and relative direction so the
-- player can tell them apart. Enter SELECTS the entry (the closest is
-- preselected). Tab reaches the destination search box; tab again the
-- destination list -- every continent waypoint matching the search, sorted
-- by distance, presented as ONE cursor node (chat-reader pattern: tens of
-- thousands of entries cannot be per-tick builder nodes). Enter on a
-- destination routes from the selected entry and closes the window.
--
-- A route engine (WowNav) gets the same window: its nearest points to start
-- at are the entry points and the route starts at the one selected.
-- While the player swims or dives the nearest water point is preselected,
-- in its place by distance (dry land may be nearer).
--
-- The first stop is the "Direct" checkbox (off on every open; the window
-- still lands on the entry points, Shift-Tab reaches it). Checked, there is
-- no entry point to pick: Tab goes from it to the search, then to the
-- destinations, and Enter on a destination sets exactly that point -- a
-- straight beacon, no route (WowNav's /vn direct). The destinations are the
-- same, a route engine's without its reachability check.
--
-- Shift-F10 on a destination or an entry point offers its auto chains: Auto
-- Direct and Auto Route lead on, one after the other, to every unvisited
-- destination of its name (navigation/visited.lua).
-- Backspace on a destination always sets the direct point, checkbox or not
-- (Enter routes, Backspace goes straight; user's wish 2026-11-06).

local function entryLabel(entry)
    local wp = entry.waypoint
    local parts = { wp.n or wp.id }
    tinsert(parts, string.format("%d %s", entry.distance, L["yards"]))
    local direction = module:directionTo(wp.x, wp.y)
    if direction ~= nil then
        tinsert(parts, direction)
    end
    return table.concat(parts, ", ")
end

-- Snapshot the network and the entry candidates once per open. A pending
-- target (the scanner's Enter, module:openNavigationTo) joins the snapshot
-- as a destination without links: the router ends the route with a straight
-- leg to it. It heads the destination list and takes the landing focus, so
-- the closest entry point and the target are both selected on open.
local TARGET_ID = "navigation:target"
-- Typed coordinates are a destination of the same kind: a position without links, found by this id in the list
-- the classic router and Auto Route are given.
local COORDINATES_ID = "navigation:coordinates"

-- The target joins the destinations (in place of an earlier one), heads the list and takes the focus.
local function joinTarget(screen, target)
    local wp = { id = TARGET_ID, n = target.label, x = target.x, y = target.y, virtual = true, onArrive = target.onArrive,
        routeData = target.data }
    -- a route engine that knows the same target (WowNav: the creature, or a target of that name, near the
    -- position) routes to its own row, with the height the position alone lacks
    local row = module:engineMatch(screen._engine, target, screen._map)
    if row ~= nil then
        wp.x, wp.y, wp.z, wp.routeData = row.x, row.y, row.z, row
    end
    -- a destination of its own at the same place (a custom point opened from its list) is not listed twice
    for id, other in pairs(screen._waypoints) do
        if other.virtual and other.x == target.x and other.y == target.y then
            screen._waypoints[id] = nil
        end
    end
    screen._waypoints[TARGET_ID] = wp
    screen._target = wp
    screen._destinations = nil
    screen._destIndex = 1
    if screen.state ~= nil then
        screen.state.nextSuggestedMove = ControlId.structural("destinations")
    end
end

local function ensureData(screen)
    if screen._waypoints ~= nil then
        return true
    end
    local px, py = UnitPosition("player")
    if px == nil then
        -- nothing to show without a position: a target meant for this open is not kept for a later one
        module.pendingTarget = nil
        return false
    end
    local _, _, _, map = UnitPosition("player")
    screen._px, screen._py, screen._map = px, py, map
    -- With a route engine on (WowNav), its targets are the destinations and its network's waypoints the entry points.
    screen._waypoints, screen._engine = module:destinationWaypoints()
    screen._entries = module:entryPoints(screen._waypoints, px, py, map, screen._engine)
    local entry, noWater = module:preselectedEntry(screen._entries)
    if entry ~= nil then
        screen._entryId = entry.waypoint.id
    end
    -- only the engine's points know water: swimming without one nearby is said
    if noWater and screen._engine ~= nil then
        WowVision:notify(L["No water point nearby"])
    end
    screen._search = ""
    local target = module.pendingTarget
    module.pendingTarget = nil
    if target ~= nil then
        joinTarget(screen, target)
    elseif screen.state ~= nil then
        -- the Direct checkbox comes first, the window lands on the selected entry point as before
        screen.state.nextSuggestedMove = ControlId.structural(screen._entryId ~= nil and ("entry:" .. screen._entryId)
            or "entriesEmpty")
    end
    screen._direct = false
    return true
end

-- Locales that write 1,5 rather than 1.5 (the speech engine reads a point there as the word "point").
local DECIMAL_COMMA = { frFR = true, deDE = true, esES = true, itIT = true, ptBR = true, ruRU = true }

-- A typed coordinate as said back: at most two decimals, the locale's decimal mark.
local function coordinateText(value)
    local text = string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", "")
    if GetLocale ~= nil and DECIMAL_COMMA[GetLocale()] then
        text = text:gsub("%.", ",")
    end
    return text
end

-- Coordinates typed into the search (mapCoordinates.parse: map percent of the player's zone, "world x y", a guide's
-- "/way x y"): a destination of their own that heads the list, named with the numbers as understood, so a wrong
-- reading is heard at once. Nil when the text is no coordinates or the game gives no position for them.
local function coordinateRow(screen)
    local coords = WowVision.mapCoordinates
    if coords == nil or screen._search == "" then
        return nil
    end
    local mode, a, b = coords.parse(screen._search)
    if mode == nil then
        return nil
    end
    local x, y = a, b
    if mode == "map" then
        x, y = coords.toWorld(a, b)
        if x == nil then
            return nil
        end
    end
    local name = string.format(L["Coordinates %s, %s"], coordinateText(a), coordinateText(b))
    local wp = { id = COORDINATES_ID, n = name, x = x, y = y, virtual = true, coordinates = true }
    local dx, dy = x - screen._px, y - screen._py
    return { waypoint = wp, distance = math.sqrt(dx * dx + dy * dy) }
end

-- Show the window for module.pendingTarget (F10 from the quest log, the scanner's Enter, the target route). Closed,
-- it opens and its first read takes the target. Already open, it comes to the front on its first screen and takes
-- the target there: it reads the network and the entry points again from where the player is now, and keeps what
-- the player set in it (the search, Direct, the entry point while it is still among the nearest); the target heads
-- the destinations, in place of an earlier one, and takes the focus. The target is never left over for a later
-- open. False when the window could not be shown.
function module:showNavigation()
    local UIHost = WowVision.UIHost
    if UIHost:openWindowStack("atlas") == nil then
        if UIHost:openWindow("atlas") ~= nil then
            return true
        end
        self.pendingTarget = nil
        return false
    end
    local target = self.pendingTarget
    self.pendingTarget = nil
    local stack = UIHost:bringWindowToFront("atlas", true)
    local screen = stack ~= nil and stack.screens[1] or nil
    if screen == nil or target == nil then
        return screen ~= nil
    end
    if UnitPosition("player") == nil then
        -- no position now: the snapshot from the open stays, the target joins it
        if screen._waypoints ~= nil then
            joinTarget(screen, target)
        end
        return true
    end
    local kept = screen._waypoints ~= nil
        and { search = screen._search, direct = screen._direct, entryId = screen._entryId }
        or nil
    screen._waypoints = nil
    screen._entryId = nil
    self.pendingTarget = target
    ensureData(screen)
    self.pendingTarget = nil
    if kept ~= nil then
        screen._search = kept.search
        screen._direct = kept.direct
        for _, entry in ipairs(screen._entries) do
            if entry.waypoint.id == kept.entryId then
                screen._entryId = kept.entryId
            end
        end
    end
    return true
end

-- The destination list: every continent waypoint matching the search,
-- sorted by distance from where the window opened, with the route engine's
-- hits (its own search, nearest first). Cached until the search changes --
-- the full-continent sort runs once, not per tick. An engine that cut its
-- hits leaves a notice that the next spoken entry starts with.
local function allDestinations(screen)
    if screen._destinations ~= nil then
        return screen._destinations
    end
    local foldCase = WowVision.utils.foldCase
    local needle = screen._search ~= "" and foldCase(screen._search) or nil
    local found = {}
    local target = screen._target
    for _, wp in pairs(screen._waypoints) do
        -- an engine's row may bring its own search text (names in both languages, categories, zone), already folded
        -- typed coordinates head the list by themselves; an earlier pick left in the list is no row of its own
        if wp ~= target and not wp.coordinates and wp.n ~= nil and (needle == nil or (wp.search or foldCase(wp.n)):find(needle, 1, true) ~= nil) then
            local dx = wp.x - screen._px
            local dy = wp.y - screen._py
            tinsert(found, { waypoint = wp, distance = math.sqrt(dx * dx + dy * dy) })
        end
    end
    if screen._engine ~= nil then
        -- a direct point needs no route to it: the engine's hits without its reachability check
        local hits, info = screen._engine:search(screen._search, screen._px, screen._py, screen._map,
            { direct = screen._direct })
        for _, wp in ipairs(hits or {}) do
            local dx = wp.x - screen._px
            local dy = wp.y - screen._py
            tinsert(found, { waypoint = wp, distance = math.sqrt(dx * dx + dy * dy) })
        end
        if info ~= nil and info.capped then
            screen._notice = string.format(L["The nearest %d of %d results"], info.shown, info.total)
        end
    end
    table.sort(found, function(a, b)
        return a.distance < b.distance
    end)
    -- The target the window was opened for always heads the list.
    if target ~= nil then
        local dx = target.x - screen._px
        local dy = target.y - screen._py
        table.insert(found, 1, { waypoint = target, distance = math.sqrt(dx * dx + dy * dy) })
    end
    -- typed coordinates head the list, before the window's own target
    local typed = coordinateRow(screen)
    if typed ~= nil then
        table.insert(found, 1, typed)
    end
    screen._destinations = found
    return found
end

-- What the cursor walks: the whole list, or while letters filter it a Filter line and the matches (listCursor).
local function destinations(screen)
    return screen._filterRows or allDestinations(screen)
end

-- The entry point the player selected (or the preselected one), nil without any.
local function selectedEntry(screen)
    for _, entry in ipairs(screen._entries) do
        if entry.waypoint.id == screen._entryId then
            return entry
        end
    end
    return nil
end

-- Shift-F10 on a destination or an entry point: the auto chains of its name (navigation/visited.lua).
-- waypointOf returns the focused row's waypoint, nil on an empty list; startOf (destinations only) the entry point
-- the first leg starts at, as Enter would.
local function autoActions(waypointOf, startOf)
    return function(add)
        local visited = WowVision.base.navigation.visited
        local wp = waypointOf()
        if wp == nil or wp.n == nil or visited == nil then
            return
        end
        local function auto(mode)
            return function()
                local start = startOf ~= nil and startOf() or nil
                WowVision.UIHost:closeWindow("atlas")
                visited:startAuto(wp, mode, start)
            end
        end
        add({ label = L["Auto Direct"], onActivate = auto("direct") })
        add({ label = L["Auto Route"], onActivate = auto("route") })
    end
end

local function destinationCursor(screen)
    local function clampedIndex()
        local list = destinations(screen)
        local count = #list
        local index = screen._destIndex or 1
        if index > count then
            index = count
        end
        if index < 1 then
            index = count > 0 and 1 or 0
        end
        screen._destIndex = index
        return list, index, count
    end

    -- an engine's row may add a detail after the distance (WowNav: its categories and zone); a destination reached
    -- in the last minutes says so first (navigation/visited.lua)
    local visited = WowVision.base.navigation.visited
    local function labelOf(entry)
        if entry.filterLine ~= nil then
            return entry.filterLine
        end
        local text = string.format("%s, %d %s", entry.waypoint.n, entry.distance, L["yards"])
        if entry.waypoint.detail ~= nil then
            text = text .. ", " .. entry.waypoint.detail
        end
        if visited ~= nil and visited:isVisited(entry.waypoint) then
            text = L["Visited"] .. ", " .. text
        end
        return text
    end

    -- the engine's notice of a cut list goes before the first entry said after the search
    local function withNotice(text)
        local notice = screen._notice
        screen._notice = nil
        return notice ~= nil and (notice .. ", " .. text) or text
    end

    local function speak()
        local list, index = clampedIndex()
        local entry = list[index]
        if entry ~= nil then
            WowVision:speak(withNotice(labelOf(entry)))
        end
    end

    local function moveTo(target)
        local list, index, count = clampedIndex()
        if count == 0 then
            return
        end
        if target < 1 then
            target = 1
        end
        if target > count then
            target = count
        end
        if target == index then
            return
        end
        screen._destIndex = target
        speak()
    end

    -- Enter routes there (or a direct point while the Direct checkbox is on), Backspace always sets a direct point.
    local function go(direct)
        local list, index = clampedIndex()
        local entry = list[index]
        if entry == nil or entry.filterLine ~= nil then
            return
        end
        WowVision.UIHost:closeWindow("atlas")
        local wp = entry.waypoint
        -- the picked destination (not a waypoint on the way) is remembered as visited once reached
        module.lastDestination = wp
        local onArrive = module:arrivalFor(wp)
        if direct then
            module:directTo(wp.x, wp.y, wp.n, onArrive)
            return
        end
        if screen._engine ~= nil then
            -- the engine's own row is its target data; the window's target brings its source's (scanner)
            local data = wp
            if wp.virtual then
                data = wp.routeData
            end
            local start = selectedEntry(screen)
            if module:routeTo(wp.x, wp.y, wp.n, onArrive, wp.z, data, start and start.waypoint) then
                return
            end
            if wp.virtual then
                module:beaconTo(wp.x, wp.y, wp.n, onArrive)
            else
                WowVision:notify(L["No route found"])
            end
            return
        end
        if wp.coordinates then
            -- the router looks its destination up by id in this list
            screen._waypoints[wp.id] = wp
        end
        local routed = module:navigateTo(wp.id, screen._waypoints, { entryId = screen._entryId, onArrive = onArrive })
        -- A target too far from the network for a last leg still gets a
        -- straight beacon, as the scanner gave before.
        if not routed and wp.virtual then
            module:beaconTo(wp.x, wp.y, wp.n, onArrive)
        end
    end

    return {
        controlType = graph.controlTypes.button,
        announcements = {
            {
                text = function()
                    local list, index = clampedIndex()
                    local entry = list[index]
                    return entry ~= nil and withNotice(labelOf(entry)) or L["Empty"]
                end,
                kind = kinds.label,
                live = false,
            },
            {
                text = function()
                    local _, index, count = clampedIndex()
                    if count == 0 then
                        return nil
                    end
                    return index .. " / " .. count
                end,
                kind = kinds.position,
                live = false,
            },
        },
        listCursor = {
            labels = function()
                local names = {}
                for i, entry in ipairs(allDestinations(screen)) do
                    names[i] = entry.waypoint.n
                end
                return names
            end,
            index = function()
                local _, index = clampedIndex()
                return index
            end,
            go = function(index)
                screen._destIndex = index
                speak()
            end,
            show = function(matches, text)
                local all = allDestinations(screen)
                if matches == nil then
                    local list, index = clampedIndex()
                    local entry = list[index]
                    screen._filterRows = nil
                    screen._destIndex = 1
                    for i, row in ipairs(all) do
                        if row == entry then
                            screen._destIndex = i
                            break
                        end
                    end
                    return
                end
                local rows = { { filterLine = L["Filter"] .. ": " .. text } }
                for _, index in ipairs(matches) do
                    tinsert(rows, all[index])
                end
                screen._filterRows = rows
                screen._destIndex = 1
            end,
        },
        onActivate = function()
            go(screen._direct)
        end,
        -- Backspace: a direct point to the destination, whatever the checkbox says
        onSecondary = function()
            go(true)
        end,
        contextActions = autoActions(function()
            local list, index = clampedIndex()
            local entry = list[index]
            return entry ~= nil and entry.waypoint or nil
        end, function()
            return selectedEntry(screen)
        end),
        bindings = {
            {
                binding = "up",
                type = "Function",
                interruptSpeech = true,
                func = function()
                    moveTo((screen._destIndex or 1) - 1)
                end,
            },
            {
                binding = "down",
                type = "Function",
                interruptSpeech = true,
                func = function()
                    moveTo((screen._destIndex or 1) + 1)
                end,
            },
            {
                binding = "home",
                type = "Function",
                interruptSpeech = true,
                func = function()
                    moveTo(1)
                end,
            },
            {
                binding = "end",
                type = "Function",
                interruptSpeech = true,
                func = function()
                    local list = destinations(screen)
                    moveTo(#list)
                end,
            },
        },
    }
end

-- The entry point stop: the closest waypoints, Enter selects one.
local function renderEntries(builder, screen)
    builder:beginStop("entries")
    builder:pushContext("entries", L["Entry Points"])
    if #screen._entries == 0 then
        builder:addItem(ControlId.structural("entriesEmpty"), nodes.text({ label = L["Empty"] }))
    end
    for _, entry in ipairs(screen._entries) do
        local captured = entry
        builder:addItem(ControlId.structural("entry:" .. entry.waypoint.id), {
            controlType = graph.controlTypes.button,
            announcements = {
                {
                    text = function()
                        return entryLabel(captured)
                    end,
                    kind = kinds.label,
                },
                {
                    text = function()
                        if screen._entryId == captured.waypoint.id then
                            return L["selected"]
                        end
                        return nil
                    end,
                    kind = kinds.selected,
                },
            },
            contextActions = autoActions(function()
                return captured.waypoint
            end),
            onActivate = function()
                screen._entryId = captured.waypoint.id
            end,
        })
    end
    builder:popContext()
end

local function render(builder, screen)
    if not ensureData(screen) then
        return
    end
    builder:pushContext("navigation", L["Navigation"])

    builder:beginStop("direct")
    builder:addItem(ControlId.structural("direct"), nodes.toggle({
        label = L["Direct"],
        get = function()
            return screen._direct
        end,
        set = function(value)
            screen._direct = value == true
            WowVision.graphHost:clearListFilter(screen, false)
            -- an engine's list depends on the mode (its reachability check)
            if screen._engine ~= nil then
                screen._destinations = nil
                screen._destIndex = 1
            end
        end,
    }))

    if not screen._direct then
        renderEntries(builder, screen)
    end

    builder:beginStop("search")
    builder:addItem(
        ControlId.structural("search"),
        nodes.textInput({
            label = L["Search"],
            get = function()
                return screen._search
            end,
            set = function(value)
                WowVision.graphHost:clearListFilter(screen, false)
                screen._search = value or ""
                screen._destinations = nil
                screen._destIndex = 1
            end,
        })
    )

    builder:beginStop("targets")
    builder:pushContext("targets", L["Destinations"], nil, false)
    builder:addItem(ControlId.structural("destinations"), destinationCursor(screen))
    builder:popContext()

    builder:popContext()
end

module:registerWindow({
    type = "ManualWindow",
    name = "atlas",
    letterSettings = WowVision.base.navigation,
    graphScreen = { render = render, captureClose = true },
})

module:registerBinding({
    type = "Script",
    key = "maps/openNavigation",
    opensWindow = true,
    label = L["Navigation"],
    inputs = { "F10" },
    script = "/run WowVision.base.navigation.maps:openNavigationFromKey()",
})
