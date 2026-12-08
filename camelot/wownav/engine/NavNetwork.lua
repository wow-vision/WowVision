-- WowNav engine by Broesel33 (github.com/Broesel33/WoW_NavigationData, DemoAddon/WowVisionNavigation/NavNetwork.lua at
-- 72777e3), carried in WowVision with his permission. Changes for WowVision: see camelot/wownav/engine/README.md.

-- NavNetwork (schema 7, concept chapters 7, 7a and 8): loader/decoder, continent graph, attachment cells and the
-- A* search. Replaces the graph, funnel, guidance and zone-by-zone world travel of the old core.
--
-- Data format: tools/wegenetz/schema7_codec.py (same description). A zone is held in memory as WVN7[zoneId]
-- (header plus the fields x,y,z,c,s,lo,lt,lf,e,cx,cy,cz,ch,cc,cl,an,ar,aq). It is decoded only when a route needs it
-- (start zone, target zone, zone reached over a seam).
--
-- Node IDs are global: zoneId * 10^7 + local index. Virtual points (link-point attachments, start and target
-- bindings) carry IDs from VIRT_BASE on and are discarded after the route.
WowVisionNavigationNavNetwork = WowVisionNavigationNavNetwork or {}
local N = WowVisionNavigationNavNetwork

local VIRT_BASE = 1000000000000
local ZONE_BASE = 10000000
N.VIRT_BASE, N.ZONE_BASE = VIRT_BASE, ZONE_BASE

local floor, sqrt, abs, min, max = math.floor, math.sqrt, math.abs, math.min, math.max
local sbyte = string.byte

-- Base codes (chapter 5)
local BIT_BRANCH = 512
local BIT_EXIT = 8
local BIT_GATEWAY = 64
N.BITS = { CORNER = 1, GATE = 2, ROAD = 4, EXIT = 8, LAYER = 16, ACTION = 32,
    GATEWAY = 64, TARGET = 128, COVERAGE = 256, BRANCH = 512 }
N.AREAS = { [0] = "OPEN", [1] = "FINE", [2] = "WATER" }

-- Link flags (K6): road 1, water exit 2, fine 4, swimming 8
-- Costs (chapter 4.4)
N.FINE_FACTOR = 1.5
-- 4.56 (user decision 2026-10-25, variant "neutral"): every land link that the route walks costs (length + HOP_COST) x LinkFactor, in both passes: the
-- hop cost counts the waypoint the player has to steer to, and the factors of the pass (the road factor 1/r in pass (b), the fine factor) scale it like
-- the length. So the comfort level stays the one knob between roads and cross-country (comfort 0: no road preference, the hop cost is the same on every
-- link). Partial links to seam points, seams and actions carry none. The pass choice (b against a) still compares geometric lengths. Value 15 yd
-- (measured on the Elwynn - Westfall routes: chapter 14).
N.HOP_COST = 15
N.SWIM_FACTOR = 1.5     -- the build; at run time a swimming link costs SWIM_FACTOR x (1 + p/100) x length (4.49, comfort p)
-- Comfort level (4.34, /vn comfort <p>): p percent, 0 to 300, default 60 (user decision 2026-10-25; 50 before). r = 1 + p/100; the road factor of
-- pass (b) is 1/r and (b) wins when its length is at most r times that of (a). p = 0: no pass (b).
N.COMFORT_DEFAULT, N.COMFORT_MAX = 60, 300
function N.SetComfort(percent)
    if type(percent) ~= "number" or percent ~= percent or percent < 0 or percent > N.COMFORT_MAX then return false end
    local r = 1 + percent / 100
    N.comfort, N.ROAD_MAX_RATIO, N.ROAD_FACTOR = percent, r, 1 / r
    N.SWIM_COMFORT = r      -- 4.49: swimming (links, partial links, water seams) costs r times more than the build says
    return true
end
N.SetComfort(N.COMFORT_DEFAULT)

-- Safety factor (user request 2026-11-23, /vn safety <p>): p percent, 0 to 300, default 0 = off. X = 1 + p/100 is how much longer a safer route may be
-- than the shortest one (pass (a)). The danger of a link is the length of the link (yd, horizontal) within DANGER_RADIUS of a monster spawn of the
-- logical targets (classes of kind mob / creature; npc and objects do not count). Values to be confirmed by the user.
-- WowVision (2026-11-26/27): with a faction source the spawns are judged by faction (TargetCatalog C:DangerSpawns: creatures of the other
-- faction count whatever their kind), and with a level source a creature far above the player brings a wider radius (spawn.radius).
N.SAFETY_DEFAULT, N.SAFETY_MAX = 0, 300
N.DANGER_RADIUS = 20.0        -- yd: a spawn endangers the part of a link that lies this close to it (aggro range of the usual mobs plus a margin)
N.DANGER_DZ = 8.0             -- yd: a spawn whose height differs this much from the link at its nearest point does not count (caves, floors)
N.DANGER_DEDUP = 2.0          -- yd: spawns of the same name this close to each other (several sources of one spawn) count once
-- WowVision trial 2026-11-26: his { 30, 8, 2 } without the 2, which won none of eight measured routes (Chillwind Camp, Chillwind Point and
-- Alterac to Scarlet Monastery, Chillwind Camp to Hillsbrad, safety 30 and 100) and cost a fifth of the search
N.DANGER_WEIGHTS = { 30, 8 }      -- cost per yd of danger of the safety passes, strongest first: a long detour for a certain gain, then a milder one
function N.SetSafety(percent)
    if type(percent) ~= "number" or percent ~= percent or percent < 0 or percent > N.SAFETY_MAX then return false end
    N.safety, N.SAFETY_RATIO = percent, 1 + percent / 100
    return true
end
N.SetSafety(N.SAFETY_DEFAULT)
-- WowVision: as few zone changes as possible (user request 2026-11-26, setting of the wownav module, default off). On, a
-- route crosses the fewest zone borders there are between its start and its target; that is a hard rule, however much
-- longer the route gets. Comfort, enemy outposts and safe routes then choose among the routes with that number only.
-- Every step from a waypoint of one zone to a waypoint of another (a seam, an action into another zone) costs
-- ZONE_CHANGE_COST on top: far more than any route on a continent costs, with every factor, danger weight and penalty.
N.ZONE_CHANGE_COST = 1e8
N.fewestZoneChanges = false
N.zoneChangeEstimate = true   -- the search estimates the zone changes left (ZoneChangeBound); false only for the tests
function N.SetFewestZoneChanges(enabled)
    N.fewestZoneChanges = enabled == true
    return true
end
N.dangerGen = 0               -- counts the changes of the catalogue the spawns come from (the target catalogue bumps it on activation)
-- The spawns of a zone: function(zoneId) -> token, { {x, y, z (or nil), name, radius (optional)}, ... } | nil. The token identifies the
-- data (the zone keeps its danger table while the token stays). Default: the compact logical catalogue of the target catalogue.
-- WowVision (2026-11-26): radius = the spawn's own danger radius in yd (set by WowVision's own sources), else DANGER_RADIUS.
N.DangerSource = function(zoneId)
    local catalog = _G.WowVisionNavigationTargetCatalog
    if catalog and catalog.DangerSpawns then return catalog:DangerSpawns(zoneId) end
    return nil
end

-- Attachment parameters (chapter 7)
N.HEIGHT_TOLERANCE = 3.0     -- yd: height band of the cell +- 3 yd
N.START_RADIUS = 3.0         -- yd: nearest cell when the position is in none
N.TARGET_RADIUS = 30.0       -- yd: approach to the nearest cell for a target outside every cell
local FIELDS = 4

-- ---------------------------------------------------------------------------
-- Character alphabet (K3): printable ASCII 0x21..0x7E without " and \
-- ---------------------------------------------------------------------------
local LOOK = {}
do
    local index = 0
    for byte = 33, 126 do
        if byte ~= 34 and byte ~= 92 then LOOK[byte] = index; index = index + 1 end
    end
end
local BASE = 92

-- pause (optional, also in PrefixSum and Decode): called between pieces of the work; it may yield (N.LoadZoneInSteps).
local function Chars(text, pause)
    local n, result, i = #text, {}, 1
    while i <= n do
        local j = min(n, i + 3999)
        local bytes = { sbyte(text, i, j) }
        for k = 1, #bytes do
            local value = LOOK[bytes[k]]
            if value == nil then error("invalid character in schema 7 field") end
            result[i + k - 1] = value
        end
        i = j + 1
        if pause then pause() end
    end
    return result
end

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------
N.zones = {}          -- [zoneId] = decoded zone of the active zone state
N.decoded = {}        -- [zoneId] = decoded zone, kept until N.UnloadZone or N.KeepZones drops it: Reset only detaches it
N.generation = 0      -- counts the changes of N.zones (a decoded zone can change what a list may check)
N.activeMapId = nil   -- native map of the active continent (set by the core): zones of other maps never contain a point
N.index = {}          -- [zoneId] = index entry (name, maps, boxes, seams)
N.virt = {}           -- [virtual id] = point
N.virtNext = VIRT_BASE
N.continents = {}     -- [name] = { mapId = id, zones = { [zoneId] = entry } }
N.seamProblems = {}   -- seam records that were not used (data errors)
N.memory = {}         -- G21: kB after login and after decoding each zone
N.linkpoints = {}
N.actionCount = 0     -- loaded action edges: the straight-line heuristic is invalid once cheap teleports exist
N.onZoneLoaded = nil  -- optional callback(zone) after a zone was decoded (the core registers the action module)
N.onZoneUnloaded = nil -- optional callback(zone) after N.UnloadZone dropped a zone
N.ActionAllowed = nil -- optional function(action) -> bool; nil allows every action

-- Concept 4.54 (user decision 19.10.2026): routes are always on foot. Walking into a portal or an instance entrance and riding a lift
-- are part of the way; boarding a vehicle (tram, ship, zeppelin) is not: the player takes it himself, a route never contains it.
function N.WalkingAction(action)
    local mode = type(action.activation) == "table" and action.activation.mode or nil
    return mode ~= "board" or action.kind == "lift"
end

-- An action bound to a faction (a portal whose destination depends on the faction of the player; the record has `faction` = "horde" |
-- "alliance", the keys of the factions block) is part of a route only for the player of that faction. Without a known faction of the
-- player, a faction-bound action is not used. An action without `faction` is for everybody.
function N.FactionAction(action)
    if action.faction == nil then return true end
    local faction = type(action.faction) == "string" and action.faction:lower() or nil
    return faction ~= nil and faction == N.PlayerFaction()
end

local function Memory() return collectgarbage("count") end

function N.Reset()
    N.zones = {}
    N.generation = N.generation + 1
    N.activeMapId = nil
    N.seamProblems = {}
    N.virt = {}
    N.virtNext = VIRT_BASE
    N.linkpoints = {}
    N.actionCount = 0
end

function N.DiscardVirtual()
    N.virt = {}
    N.virtNext = VIRT_BASE
    N.linkpoints = {}
end

-- Keeps only the listed virtual IDs (lists or single IDs), everything else is discarded.
function N.KeepVirtual(...)
    local keep = {}
    for i = 1, select("#", ...) do
        local item = select(i, ...)
        if type(item) == "table" then
            for _, id in ipairs(item) do if id >= VIRT_BASE then keep[id] = N.virt[id] end end
        elseif type(item) == "number" and item >= VIRT_BASE then
            keep[item] = N.virt[item]
        end
    end
    N.virt = keep
    N.linkpoints = {}
    for id, point in pairs(keep) do
        if point.type == "linkpoint" then
            N.linkpoints[point.zone.id .. ":" .. point.link .. ":" .. point.t] = id
        end
    end
end

-- ---------------------------------------------------------------------------
-- Index (maps/<continent>/index.lua) and raw data
-- ---------------------------------------------------------------------------
function N.LoadIndex(source)
    source = source or _G.WVN7Index
    N.continents = {}
    N.index = {}
    if type(source) ~= "table" then return false end
    for name, continent in pairs(source) do
        local entry = { name = name, mapId = continent.mapId, zones = {} }
        for id, zone in pairs(continent.zones or {}) do
            zone.zoneId = zone.zoneId or id
            zone.continent = name
            zone.mapId = continent.mapId
            entry.zones[id] = zone
            N.index[id] = zone
        end
        N.continents[name] = entry
    end
    return true
end

-- Packed zone files (tools/pack_runtime_data.py): WVN7Src / WVN7LogicalSrc / WVN7DynSrc[zoneId] hold the exporter's
-- source as text; it is compiled the first time the zone is needed and builds WVN7 / WVN7Logical / WVN7Dyn[zoneId] as an
-- unpacked file does at login. Unpacked files keep working unchanged.
local compile = loadstring or load

local function Unpacked(globalName, sourceName, zoneId)
    local tables = _G[globalName]
    if type(tables) == "table" and type(tables[zoneId]) == "table" then return tables[zoneId] end
    local sources = _G[sourceName]
    local source = type(sources) == "table" and sources[zoneId] or nil
    if type(source) ~= "string" then return nil end
    local chunk, err = compile(source, "=" .. sourceName .. "[" .. tostring(zoneId) .. "]")
    if not chunk then return nil, err end
    local ok, failure = pcall(chunk)
    if not ok then return nil, failure end
    tables = _G[globalName]
    return type(tables) == "table" and tables[zoneId] or nil
end

local function IsPacked(sourceName, zoneId)
    local sources = _G[sourceName]
    return type(sources) == "table" and type(sources[zoneId]) == "string"
end

-- ---------------------------------------------------------------------------
-- Map position -> world coordinates (ONE implementation for the core, the quest/Questie paths and the live providers)
-- ---------------------------------------------------------------------------
-- N.zoneBoxes[uiMapID] = world rectangle of the map from the continent index. It is rebuilt in place (other modules hold
-- the table) at addon start and lazily whenever the index table was replaced.
N.zoneBoxes = {}
local boxesIndex = nil

function N.BuildZoneBoxes()
    local boxes = N.zoneBoxes
    for mapID in pairs(boxes) do boxes[mapID] = nil end
    boxesIndex = N.index
    for _, zone in pairs(N.index) do
        for mapID, box in pairs(zone.worldBoxes or {}) do
            boxes[mapID] = box
        end
    end
end

-- notes[mapID] holds the first comparison of the client conversion with the embedded box per map, for /vn log.
local MapConversion = { notes = {} }
N.MapConversion = MapConversion

-- Converts a normalized map position with the CLIENT's own map data (C_Map.GetWorldPosFromMapPos, available in the
-- Classic Era / TBC / Forever clients). The embedded boxes come from the Forever client's UiMapAssignment, whose UiMap
-- frame differs from the Era/TBC client in some zones (Redridge Mountains, Mulgore, Eastern Plaguelands, Stormwind
-- City); only the running client's own conversion matches the player position that client reports.
-- Axis convention (verified against warcraft.wiki.gg API_C_Map.GetWorldPosFromMapPos, Elwynn Forest example, and the
-- embedded Elwynn box xmin=-10254.17 xmax=-7939.58 ymin=-1935.42 ymax=1535.42): the returned vector holds
-- (x, y) = (north axis, west axis) = the first and second value of UnitPosition("player") = our worldX / worldY.
-- Map (0,0) -> (-7939.58, 1535.42) = (xmax, ymax); map (1,1) -> (-10254.2, -1935.42) = (xmin, ymin). No swap.
-- expectedContinent (optional): a result for a different continent/instance id is not used.
-- Returns nil, nil when the API is missing, fails or returns nothing usable.
function MapConversion.Client(mapID, nx, ny, expectedContinent)
    local map = _G.C_Map
    if type(map) ~= "table" or type(map.GetWorldPosFromMapPos) ~= "function"
        or type(_G.CreateVector2D) ~= "function" then
        return nil, nil
    end
    local ok, continentID, vec = pcall(function()
        return map.GetWorldPosFromMapPos(mapID, _G.CreateVector2D(nx, ny))
    end)
    if not ok or type(vec) ~= "table" then return nil, nil end
    if expectedContinent ~= nil and type(continentID) == "number" and continentID ~= expectedContinent then
        return nil, nil
    end
    local wx, wy
    if type(vec.GetXY) == "function" then
        local okXY, x, y = pcall(vec.GetXY, vec)
        if okXY then wx, wy = x, y end
    else
        wx, wy = vec.x, vec.y
    end
    if type(wx) ~= "number" or type(wy) ~= "number" or wx ~= wx or wy ~= wy then return nil, nil end
    return wx, wy
end

-- Embedded-box conversion (fallback and comparison value).
function MapConversion.Embedded(mapID, nx, ny)
    if next(N.zoneBoxes) == nil or boxesIndex ~= N.index then N.BuildZoneBoxes() end
    local box = N.zoneBoxes[mapID]
    if not box then return nil, nil end
    -- The normalized X axis (map left->right) corresponds to world Y (west axis), the normalized Y axis (map
    -- top->bottom) corresponds to world X (north axis) - standard formula from UiMapAssignment.db2 (region0 = value at
    -- normalized 0/0, region1 = value at normalized 1/1).
    local worldY = box.ymax - nx * (box.ymax - box.ymin)
    local worldX = box.xmax - ny * (box.xmax - box.xmin)
    return worldX, worldY
end

function N.NormalizedToWorld(mapID, nx, ny, expectedContinent)
    local embeddedX, embeddedY = MapConversion.Embedded(mapID, nx, ny)
    -- Only maps the addon knows (embedded box present) are converted.
    if not embeddedX then return nil, nil end
    local clientX, clientY = MapConversion.Client(mapID, nx, ny, expectedContinent)
    if not clientX then
        if MapConversion.notes[mapID] == nil then
            MapConversion.notes[mapID] = { source = "embedded" }
        end
        return embeddedX, embeddedY
    end
    -- The client result always wins. The difference is only recorded (first observation per map, shown by /vn log).
    if MapConversion.notes[mapID] == nil or MapConversion.notes[mapID].source ~= "client" then
        local dx, dy = clientX - embeddedX, clientY - embeddedY
        MapConversion.notes[mapID] = {
            source = "client", diffX = dx, diffY = dy, diffYards = sqrt(dx * dx + dy * dy),
        }
    end
    return clientX, clientY
end

function N.ZoneAvailable(zoneId)
    return (type(_G.WVN7) == "table" and type(_G.WVN7[zoneId]) == "table") or IsPacked("WVN7Src", zoneId)
end

-- What a decoded zone was built from: the packed source text, else the raw tables of an unpacked file. A decoded copy in
-- N.decoded is reused only while this is unchanged.
local function ZoneSource(zoneId)
    if IsPacked("WVN7Src", zoneId) then return _G.WVN7Src[zoneId] end
    return type(_G.WVN7) == "table" and type(_G.WVN7[zoneId]) == "table" and _G.WVN7[zoneId] or nil
end

-- Catalog files of a zone (tables), compiled from the packed source on first use. Returns the table or nil, reason.
function N.LogicalTargets(zoneId)
    return Unpacked("WVN7Logical", "WVN7LogicalSrc", zoneId)
end

function N.DynTargets(zoneId)
    return Unpacked("WVN7Dyn", "WVN7DynSrc", zoneId)
end

-- Lets a packed catalog file go again (it is compiled anew when needed); an unpacked one stays.
function N.DropTargets(zoneId)
    if IsPacked("WVN7LogicalSrc", zoneId) and type(_G.WVN7Logical) == "table" then _G.WVN7Logical[zoneId] = nil end
    if IsPacked("WVN7DynSrc", zoneId) and type(_G.WVN7Dyn) == "table" then _G.WVN7Dyn[zoneId] = nil end
end

-- ---------------------------------------------------------------------------
-- Decoder
-- ---------------------------------------------------------------------------
local function PrefixSum(values, factor, pause)
    local sum, result = 0, {}
    for i = 1, #values do
        sum = sum + values[i]
        result[i] = sum * factor
        if pause and i % 4096 == 0 then pause() end
    end
    return result
end

local function CellKey(gx, gy)
    return (gx + 50000) * 100000 + (gy + 50000)
end

local CELL_SIZES = { [0] = 16, [1] = 8, [2] = 32 }

-- pause (optional): called every few hundred steps of the long loops, so a caller that runs the decoding in a coroutine
-- can spread it over several frames (N.LoadZoneInSteps). The result is the same with and without it.
local function Decode(raw, pause)
    local n = raw.nodeCount
    local zone = { id = raw.zoneId, base = raw.zoneId * ZONE_BASE, mapId = raw.mapId, n = n,
        fingerprint = raw.fingerprint, raw = raw }
    zone.x, zone.y, zone.z = PrefixSum(raw.x, 0.1, pause), PrefixSum(raw.y, 0.1, pause), PrefixSum(raw.z, 0.1, pause)
    if #zone.x ~= n or #zone.y ~= n or #zone.z ~= n then error("coordinate fields have the wrong length") end
    local dictionary = {}
    for i, code in ipairs(raw.codes) do
        dictionary[i - 1] = {
            bits = code % 1024,
            area = floor(code / 1024) % 4,
            radius = (raw.radii[floor(code / 4096) % 256 + 1] or 0) * 0.1,
            noExit = floor(code / 1048576) % 2 == 1,     -- 4.27: water component without a checked exit
        }
    end
    local codes = Chars(raw.c, pause)
    if #codes ~= n then error("code field has the wrong length") end
    zone.bits, zone.area, zone.radius, zone.noExit = {}, {}, {}, {}
    for i = 1, n do
        local entry = dictionary[codes[i]]
        if not entry then error("code outside the dictionary") end
        zone.bits[i], zone.area[i], zone.radius[i], zone.noExit[i] = entry.bits, entry.area, entry.radius, entry.noExit
        if pause and i % 1024 == 0 then pause() end
    end
    zone.layer = Chars(raw.s, pause)
    -- Links (CSR, K6/K7)
    local counts, offsets, flags = Chars(raw.lo, pause), raw.lt, Chars(raw.lf, pause)
    local linkCount = raw.linkCount
    if #counts ~= n or #offsets ~= linkCount or #flags ~= linkCount then error("link fields have the wrong length") end
    zone.lu, zone.lv, zone.lflag, zone.ldir, zone.llen = {}, {}, {}, {}, {}
    zone.adj = {}
    for i = 1, n do
        zone.adj[i] = {}
        if pause and i % 1024 == 0 then pause() end
    end
    local k = 0
    for u = 0, n - 1 do
        if pause and u % 64 == 0 then pause() end
        for _ = 1, counts[u + 1] do
            k = k + 1
            local v = u + offsets[k]
            local code = flags[k]
            local direction, flag = floor(code / 16), code % 16
            if v <= u or v >= n or direction > 2 then error("invalid link") end
            zone.lu[k], zone.lv[k], zone.lflag[k], zone.ldir[k] = u, v, flag, direction
            local dx, dy, dz = zone.x[v + 1] - zone.x[u + 1], zone.y[v + 1] - zone.y[u + 1],
                zone.z[v + 1] - zone.z[u + 1]
            zone.llen[k] = sqrt(dx * dx + dy * dy + dz * dz)
            if direction == 0 or direction == 1 then       -- u -> v
                local a = zone.adj[u + 1]
                a[#a + 1] = v; a[#a + 1] = k
            end
            if direction == 0 or direction == 2 then       -- v -> u
                local a = zone.adj[v + 1]
                a[#a + 1] = u; a[#a + 1] = k
            end
        end
    end
    if k ~= linkCount then error("link count does not match the header") end
    -- Extras (K9): gates (half widths), branch pairs, actions
    zone.gate, zone.branch, zone.actions = {}, {}, {}
    local extras = raw.e or {}
    if extras.gates then
        local id = 0
        for i = 1, #extras.gates, 2 do
            id = id + extras.gates[i]
            zone.gate[id] = extras.gates[i + 1] * 0.1
        end
    end
    if extras.branches then
        local id = 0
        for i = 1, #extras.branches, 3 do
            id = id + extras.branches[i]
            zone.branch[id] = { id + extras.branches[i + 1], id + extras.branches[i + 2] }
        end
    end
    -- Seams (S12): the seam IDs that end at a GATEWAY waypoint (the seam itself is in the continent index)
    zone.seamIds = {}
    if extras.seams then
        local id = 0
        for i = 1, #extras.seams, 2 do
            id = id + extras.seams[i]
            local list = zone.seamIds[id] or {}
            list[#list + 1] = extras.seams[i + 1]
            zone.seamIds[id] = list
        end
    end
    -- Interaction proofs (transit facilities at AKTION waypoints): the certificate records the target modules compare
    -- a facility target with (see TargetCatalog:CertifiedInteraction)
    zone.captures = extras.captures or {}
    -- Actions (B3 to B6): directed AKTION links with their data record (same fields as the old action edges);
    -- from is a zone-local node, to a global node ID
    zone.actionsFrom = {}
    for _, record in ipairs(extras.actions or {}) do
        -- (N.WalkingAction decides at route time whether an action may be part of a route)
        local action = {}
        for key, value in pairs(record) do action[key] = value end
        action.fromNode = zone.base + record.from
        action.toNode = record.to
        action.toZoneId = record.toZone
        action.toNativeMap = record.toMapId
        action.fromNativeMap = raw.mapId
        local list = zone.actionsFrom[record.from] or {}
        list[#list + 1] = action
        zone.actionsFrom[record.from] = list
        zone.actions[#zone.actions + 1] = action
    end
    -- Z2: the ranges of the hostile outposts (gap, length - 1 pairs per faction, schema7_codec.py); the table of the player's opponents is built on demand
    zone.factionRanges, zone.hasFactions = {}, false
    for _, faction in ipairs({ "horde", "alliance" }) do
        local list = raw.factions and raw.factions[faction]
        if list then
            local ranges, expected = {}, 0
            for i = 1, #list, 2 do
                local first = expected + list[i]
                local last = first + list[i + 1]
                if last >= n then error("faction range outside the network") end
                ranges[#ranges + 1] = { first, last }
                expected = last + 1
            end
            zone.factionRanges[faction], zone.hasFactions = ranges, true
        end
    end
    zone.seam = {}
    -- Attachment cells (K10)
    local cx, cy, cz, ch = raw.cx, raw.cy, raw.cz, raw.ch
    local classes, layers, attachmentCounts = Chars(raw.cc, pause), Chars(raw.cl, pause), Chars(raw.an, pause)
    local references, masks = raw.ar, Chars(raw.aq, pause)
    local m = raw.cellCount
    if #cx ~= m or #cy ~= m or #cz ~= m or #ch ~= m or #classes ~= m or #layers ~= m
        or #attachmentCounts ~= m or #masks ~= 3 * #references then
        error("cell fields have the wrong length")
    end
    zone.cells = m
    zone.cellX, zone.cellY, zone.cellSize, zone.cellKind = {}, {}, {}, {}
    zone.cellZMin, zone.cellZMax, zone.cellLayer, zone.cellStart, zone.cellCount = {}, {}, {}, {}, {}
    zone.attLink = {}     -- attachment: link index or nil
    zone.attNode = {}     -- attachment: local node (node attachment)
    zone.attT = {}        -- attachment: link-point fraction 1..255
    zone.attMask = {}     -- attachment: 16-bit field mask
    zone.cellMap = { {}, {}, {} }
    local ox, oy, mz, previous, a = 0, 0, 0, 0, 0
    for i = 1, m do
        if pause and i % 256 == 0 then pause() end
        ox, oy, mz = ox + cx[i], oy + cy[i], mz + cz[i]
        local kind = classes[i]
        local size = CELL_SIZES[kind]
        if not size then error("invalid cell class") end
        zone.cellX[i], zone.cellY[i], zone.cellSize[i], zone.cellKind[i] = ox * 8, oy * 8, size, kind
        zone.cellZMin[i], zone.cellZMax[i] = (mz - ch[i]) * 0.1, (mz + ch[i]) * 0.1
        zone.cellLayer[i] = layers[i]
        zone.cellStart[i], zone.cellCount[i] = a + 1, attachmentCounts[i]
        for _ = 1, attachmentCounts[i] do
            a = a + 1
            previous = previous + references[a]
            if previous >= 0 then
                if previous >= n then error("cell attachment outside the network") end
                zone.attNode[a] = previous
            else
                local encoded = -previous
                local link, t = floor(encoded / 256), encoded % 256
                if t < 1 or link >= linkCount then error("invalid link-point attachment") end
                zone.attLink[a], zone.attT[a] = link + 1, t
            end
            zone.attMask[a] = (masks[3 * a - 2] * BASE + masks[3 * a - 1]) * BASE + masks[3 * a]
        end
        if attachmentCounts[i] > 0 then
            local key = CellKey(floor((ox * 8) / size + 0.5), floor((oy * 8) / size + 0.5))
            local map = zone.cellMap[kind + 1]
            local list = map[key]
            if not list then list = {}; map[key] = list end
            list[#list + 1] = i
        end
    end
    if a ~= #references then error("attachment count does not match the references") end
    -- Floor of the cells (F10, optional field cm): 16-bit mask per cell, bit 4 * row + column of the 4 x 4 fields. Data without the field
    -- (older exports) leave zone.cellFloor nil: every cell then covers its whole square.
    if raw.cm ~= nil then
        local floors = Chars(raw.cm, pause)
        if #floors ~= 3 * m then error("cell floor field has the wrong length") end
        zone.cellFloor = {}
        for i = 1, m do
            zone.cellFloor[i] = (floors[3 * i - 2] * BASE + floors[3 * i - 1]) * BASE + floors[3 * i]
            if pause and i % 4096 == 0 then pause() end
        end
    end
    return zone
end

-- A seam record of the index ends at a GATEWAY waypoint of this zone whose seam IDs (extras) contain the record's ID.
-- 4.37 (one-sided seam): an end can also reference an existing waypoint (aref/bref = "node": no GATEWAY code, no seam
-- ID) or a link point (aref/bref = "link": link az/al/at, bz/bl/bt, link index 0-based, t in 1/256). Anything else is a
-- data error: the end is not used and the problem is listed in N.seamProblems (fail closed).
local function SeamEndOf(seam, side)
    local ref = seam[side .. "ref"]
    if ref == "link" then
        return { zoneId = seam[side .. "z"], link = seam[side .. "l"], t = seam[side .. "t"], ref = ref, pos = seam[side .. "p"] }
    end
    local gid = seam[side]
    return { zoneId = gid and floor(gid / ZONE_BASE) or nil, gid = gid, ref = ref, pos = seam[side .. "p"] }
end

-- Zones that share a seam with the zone (from the continent index, no decoding needed), sorted.
function N.NeighbourZones(zoneId)
    local found = {}
    for _, entry in pairs(N.index) do
        for _, seam in ipairs(type(entry.seams) == "table" and entry.seams or {}) do
            local a, b = SeamEndOf(seam, "a").zoneId, SeamEndOf(seam, "b").zoneId
            if a == zoneId and b and b ~= zoneId then found[b] = true end
            if b == zoneId and a and a ~= zoneId then found[a] = true end
        end
    end
    local list = {}
    for id in pairs(found) do list[#list + 1] = id end
    table.sort(list)
    return list
end

local function SeamEndProblem(zone, seam, e)
    if e.ref == "link" then
        local k = type(e.link) == "number" and e.link + 1 or nil
        if not k or not zone.lu[k] then return "link point: the link does not exist" end
        if type(e.t) ~= "number" or e.t < 1 or e.t > 255 or e.t ~= floor(e.t) then return "link point: t outside 1 to 255" end
        if e.pos then
            local u, v, f = zone.lu[k] + 1, zone.lv[k] + 1, e.t / 256
            local x, y, z = zone.x[u] + (zone.x[v] - zone.x[u]) * f, zone.y[u] + (zone.y[v] - zone.y[u]) * f,
                zone.z[u] + (zone.z[v] - zone.z[u]) * f
            local d = sqrt((x - e.pos[1]) ^ 2 + (y - e.pos[2]) ^ 2 + (z - e.pos[3]) ^ 2)
            if d > zone.llen[k] / 256 + 0.1 + 1e-6 then return "link point: the position differs from the seam position" end
        end
        return nil
    end
    local localId = e.gid - zone.base
    if localId < 0 or localId >= zone.n then return "outside the zone" end
    if e.ref == "node" then
        if e.pos then
            local i = localId + 1
            if max(abs(zone.x[i] - e.pos[1]), abs(zone.y[i] - e.pos[2]), abs(zone.z[i] - e.pos[3])) > 0.06 + 1e-6 then
                return "waypoint: the position differs from the seam position"
            end
        end
        return nil
    end
    if floor((zone.bits[localId + 1] or 0) / BIT_GATEWAY) % 2 ~= 1 then return "no GATEWAY waypoint" end
    if seam.id ~= nil then
        local ids, found = zone.seamIds[localId], false
        for _, id in ipairs(ids or {}) do found = found or id == seam.id end
        if not found then return "seam ID not in the waypoint extras" end
    end
    return nil
end

local function Seams(zone)
    zone.seam = {}
    zone.seamLinkEnds = {}   -- [local waypoint] = { {seamId, k, t}, ... } for the end waypoints of links that carry a seam point
    zone.seamLinkOk = {}     -- [seam ID] = { k, t, partner = global waypoint across the seam, cost }
    zone.seamBad = {}        -- [seam ID] = true when this zone's end of the seam failed the check (the seam is not crossed)
    local seen = {}
    for _, entry in pairs(N.index) do
        if type(entry.seams) == "table" then
            for _, seam in ipairs(entry.seams) do
                local ea, eb = SeamEndOf(seam, "a"), SeamEndOf(seam, "b")
                local key = seam.id ~= nil and ("id:" .. tostring(seam.id))
                    or (min(seam.a or 0, seam.b or 0) .. ":" .. max(seam.a or 0, seam.b or 0))
                if not seen[key] then
                    seen[key] = true
                    for _, pair in ipairs({ { ea, eb }, { eb, ea } }) do
                        local mine, other = pair[1], pair[2]
                        if mine.zoneId == zone.id then
                            local problem = SeamEndProblem(zone, seam, mine)
                            if not problem and mine.ref == "link" and other.ref == "link" then
                                problem = "both ends are link points"
                            end
                            if not problem and mine.ref == "link" and seam.id == nil then problem = "link point without a seam ID" end
                            if problem then
                                if seam.id ~= nil then zone.seamBad[seam.id] = true end
                                local at = mine.gid and zone.base + (mine.gid - zone.base) or ("link " .. tostring(mine.link))
                                N.seamProblems[#N.seamProblems + 1] = string.format("seam %s, %s: %s", tostring(seam.id), tostring(at), problem)
                            elseif mine.ref == "link" then
                                local k = mine.link + 1
                                zone.seamLinkOk[seam.id] = { k = k, t = mine.t, partner = other.gid, cost = seam.cost, partnerZone = other.zoneId, water = seam.water }
                                for _, localEnd in ipairs({ zone.lu[k], zone.lv[k] }) do
                                    local list = zone.seamLinkEnds[localEnd] or {}
                                    list[#list + 1] = { seamId = seam.id, k = k, t = mine.t }
                                    zone.seamLinkEnds[localEnd] = list
                                end
                            else
                                local localId = mine.gid - zone.base
                                zone.seam[localId] = zone.seam[localId] or {}
                                if other.ref == "link" then
                                    table.insert(zone.seam[localId], { false, seam.cost, link = true, zoneId = other.zoneId, seamId = seam.id, water = seam.water })
                                else
                                    table.insert(zone.seam[localId], { other.gid, seam.cost, seamId = seam.id, water = seam.water })
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end


-- Decodes a zone on demand. Returns the zone, or nil and a reason.
function N.LoadZone(zoneId)
    local existing = N.zones[zoneId]
    if existing then return existing end
    local before = Memory()
    local source = ZoneSource(zoneId)
    if source == nil then return nil, "zone data not loaded" end
    local zone = N.decoded[zoneId]
    if not zone or zone.source ~= source then     -- the decoded copy belongs to exactly this source
        local raw, why = Unpacked("WVN7", "WVN7Src", zoneId)
        if type(raw) ~= "table" then return nil, why and tostring(why) or "zone data not loaded" end
        local ok, decoded = pcall(Decode, raw)
        if not ok then return nil, tostring(decoded) end
        if type(source) == "string" then
            -- the text stays; the raw tables are rebuilt from it if the zone is decoded again after N.UnloadZone
            _G.WVN7[zoneId] = nil
            decoded.raw = nil
        end
        decoded.source = source
        zone, N.decoded[zoneId] = decoded, decoded
    end
    N.zones[zoneId] = zone
    N.generation = N.generation + 1
    N.actionCount = N.actionCount + #zone.actions
    for _, other in pairs(N.zones) do Seams(other) end
    if N.onZoneLoaded then N.onZoneLoaded(zone) end
    N.memory.zones = N.memory.zones or {}
    N.memory.zones[zoneId] = { before = before, after = Memory() }
    return zone
end

-- WowVision: decodes a zone over several calls, for work in the background (the zones prepared around the player). The
-- result is the one N.LoadZone gives; the decoding runs in a coroutine that yields once a call has used `budget` on
-- `clock` (clock() in the budget's unit; debugprofilestop: ms). Returns true when nothing is left to do for the zone
-- (decoded and attached; decoded meanwhile by N.LoadZone; or not decodable, which N.LoadZone reports when asked), false
-- while more remains. One zone at a time: another zone drops the unfinished one. Compiling the packed text is one piece
-- and takes as long as it takes; the call after it goes on with the decoding.
N.loading = nil       -- the unfinished zone: { zoneId, source, thread, pause, budget, clock, started, steps }

function N.LoadZoneInSteps(zoneId, budget, clock)
    local source = ZoneSource(zoneId)
    local ready = N.zones[zoneId] or N.decoded[zoneId]
    if source == nil or (ready and (N.zones[zoneId] or ready.source == source)) then
        -- nothing to decode, or N.LoadZone was faster (a route needed the zone): its copy is the zone
        if N.loading and N.loading.zoneId == zoneId then N.loading = nil end
        return true
    end
    local job = N.loading
    if not job or job.zoneId ~= zoneId or job.source ~= source then
        job = { zoneId = zoneId, source = source, steps = 0 }
        job.pause = function()
            if job.clock() - job.started >= job.budget then coroutine.yield() end
        end
        -- (no pcall around the decoding: Lua 5.1 cannot yield through one; resume reports an error instead)
        job.thread = coroutine.create(function()
            local raw = Unpacked("WVN7", "WVN7Src", zoneId)
            if type(raw) ~= "table" then return nil end
            job.pause()
            return Decode(raw, job.pause)
        end)
        N.loading = job
    end
    job.budget, job.clock, job.started, job.steps = budget, clock, clock(), job.steps + 1
    local ok, decoded = coroutine.resume(job.thread)
    if ok and coroutine.status(job.thread) ~= "dead" then return false end
    N.loading = nil
    if not ok or type(decoded) ~= "table" then return true end
    if type(source) == "string" then
        _G.WVN7[zoneId] = nil
        decoded.raw = nil
    end
    decoded.source = source
    N.decoded[zoneId] = decoded
    N.LoadZone(zoneId)      -- attaches the decoded copy (seams, callback), as a decode in one piece does
    return true
end

-- Drops a decoded zone, attached or only kept in N.decoded (it is decoded again on demand, from the packed source if there
-- is one). Virtual points on its links go with it. The other zones need no update: their seams point at waypoint IDs, and
-- the search decodes a zone behind a seam when it gets there. Never call this while a route job of that zone is running.
-- N.onZoneUnloaded(zone) (optional) lets the core drop what it derived from the zone (resolutions, lists).
function N.UnloadZone(zoneId)
    if N.loading and N.loading.zoneId == zoneId then N.loading = nil end
    local zone = N.zones[zoneId] or N.decoded[zoneId]
    if not zone then return false end
    N.decoded[zoneId] = nil
    if N.zones[zoneId] then
        N.zones[zoneId] = nil
        N.generation = N.generation + 1
        N.actionCount = N.actionCount - #zone.actions
        for id, point in pairs(N.virt) do
            if point.zone == zone then N.virt[id] = nil end
        end
        for key, id in pairs(N.linkpoints) do
            if not N.virt[id] then N.linkpoints[key] = nil end
        end
    end
    if N.memory.zones then N.memory.zones[zoneId] = nil end
    if N.onZoneUnloaded then N.onZoneUnloaded(zone) end
    return true
end

-- Keeps the decoded zones in the set (zoneId -> true), attached or not, and drops all others. Returns the number dropped.
function N.KeepZones(keep)
    local drop, seen = {}, {}
    for _, zones in ipairs({ N.zones, N.decoded }) do
        for id in pairs(zones) do
            if not keep[id] and not seen[id] then seen[id] = true; drop[#drop + 1] = id end
        end
    end
    table.sort(drop)
    for _, id in ipairs(drop) do N.UnloadZone(id) end
    return #drop
end

-- ---------------------------------------------------------------------------
-- Point access
-- ---------------------------------------------------------------------------
local function ZoneOf(id)
    return N.zones[floor(id / ZONE_BASE)]
end

function N.Exists(id)
    if id == nil then return false end
    if id >= VIRT_BASE then return N.virt[id] ~= nil end
    local zone = ZoneOf(id)
    if not zone then return false end
    local localId = id - zone.base
    return localId >= 0 and localId < zone.n
end

function N.Position(id)
    if id >= VIRT_BASE then
        local v = N.virt[id]
        if not v then return 0, 0, 0 end
        return v.x, v.y, v.z
    end
    local zone = ZoneOf(id)
    if not zone then return 0, 0, 0 end
    local i = id - zone.base + 1
    return zone.x[i], zone.y[i], zone.z[i]
end

-- Base-code bit field; virtual points carry no code.
function N.Bits(id)
    if id == nil or id >= VIRT_BASE then return 0 end
    local zone = ZoneOf(id)
    return zone and zone.bits[id - zone.base + 1] or 0
end

function N.Area(id)
    if id == nil or id >= VIRT_BASE then return nil end
    local zone = ZoneOf(id)
    local value = zone and zone.area[id - zone.base + 1]
    return value and N.AREAS[value] or nil
end

function N.Layer(id)
    if id == nil or id >= VIRT_BASE then return nil end
    local zone = ZoneOf(id)
    return zone and zone.layer[id - zone.base + 1] or nil
end

-- Arrival radius in yd. A link point takes the smaller radius of its two ends (derived from the data).
-- Seam IDs that end at a waypoint (list) or nil.
function N.SeamIds(id)
    local zone = id and id < VIRT_BASE and ZoneOf(id)
    local list = zone and zone.seamIds[id - zone.base]
    if not list then return nil end
    local copy = {}
    for i, value in ipairs(list) do copy[i] = value end
    return copy
end

-- True for a water waypoint of a water component without a checked exit (4.27).
function N.NoExit(id)
    if id == nil or id >= VIRT_BASE then return false end
    local zone = ZoneOf(id)
    return zone ~= nil and zone.noExit[id - zone.base + 1] == true
end

function N.Radius(id)
    if id == nil then return nil end
    if id >= VIRT_BASE then
        local v = N.virt[id]
        return v and v.radius or nil
    end
    local zone = ZoneOf(id)
    return zone and zone.radius[id - zone.base + 1] or nil
end

-- Half width of the gate in yd or nil (not a GATE waypoint).
function N.GateHalfWidth(id)
    if id == nil or id >= VIRT_BASE then return nil end
    local zone = ZoneOf(id)
    return zone and zone.gate[id - zone.base] or nil
end

-- Global IDs of the neighbours that belong to the two halves of the same split link (code BRANCH).
function N.BranchPair(id)
    if id == nil or id >= VIRT_BASE then return nil end
    local zone = ZoneOf(id)
    local pair = zone and zone.branch[id - zone.base]
    if not pair then return nil end
    return zone.base + pair[1], zone.base + pair[2]
end

-- Neighbours for announcements/diagnostics: { {id, linkIndex, flags}, ... } (allowed direction only)
function N.Neighbors(id)
    local zone = ZoneOf(id)
    if not zone then return {} end
    local adj, result = zone.adj[id - zone.base + 1], {}
    for j = 1, #adj, 2 do
        result[#result + 1] = { zone.base + adj[j], adj[j + 1], zone.lflag[adj[j + 1]] }
    end
    return result
end

function N.NodeCount()
    local sum = 0
    for _, zone in pairs(N.zones) do sum = sum + zone.n end
    return sum
end

-- Waypoint IDs of a zone within a radius (linear search, lists/diagnostics only)
function N.NodesWithin(zoneId, x, y, radius)
    local zone = N.zones[zoneId]
    local result = {}
    if not zone then return result end
    local r2 = radius * radius
    for i = 1, zone.n do
        local dx, dy = zone.x[i] - x, zone.y[i] - y
        if dx * dx + dy * dy <= r2 then result[#result + 1] = zone.base + i - 1 end
    end
    return result
end

-- ---------------------------------------------------------------------------
-- The node of a logical target (Weg B, user decision 10.11.2026)
-- ---------------------------------------------------------------------------
-- Every logical target of a zone built with Weg B has a fixed node of the network: the build puts it on the target's access point and
-- links it like every other node. The core finds it by the target's coordinates: a node whose x and y lie within TARGET_XY_TOLERANCE of
-- the target's (half the export resolution of the node coordinates, 0.1 yd; a tolerance, never an equality, because the build rounds
-- in Python and the decoder sums in Lua), of those the one with the smallest height difference within the height band (a water node:
-- the target not more than the band above it). Where that does not find it the catalog row carries the node number (n, see
-- TargetCatalog.lua). tools/wegenetz/target_nodes.py is the twin of this rule in the pipeline.
N.TARGET_XY_TOLERANCE = 0.05   -- yd: half the export resolution of the node coordinates (K2, 0.1 yd)
local XY_EPSILON = 1e-6        -- the noise of the prefix sums (0.1 * integer)
local POINT_OFFSET, POINT_SPAN = 1000000, 2000000
local NEAR_CELL = 10.0         -- yd: raster of the search for the nearest nodes (speed only)

local function PointKey(kx, ky)
    return (kx + POINT_OFFSET) * POINT_SPAN + (ky + POINT_OFFSET)
end

-- The nodes of a zone on the 0.1 yd raster of the export (built on first use, kept with the decoded zone).
local function PointMap(zone)
    if zone.pointMap then return zone.pointMap end
    local map = {}
    for i = 1, zone.n do
        local key = PointKey(floor(zone.x[i] * 10 + 0.5), floor(zone.y[i] * 10 + 0.5))
        local list = map[key]
        if not list then list = {}; map[key] = list end
        list[#list + 1] = i
    end
    zone.pointMap = map
    return map
end

local function FitsNode(zone, i, z, tolerance)
    if z == nil then return true end
    if zone.area[i] == 2 then return z <= zone.z[i] + tolerance end          -- a water node holds everything under its surface
    return abs(zone.z[i] - z) <= tolerance
end
N.FitsNode = FitsNode

-- The node of a target by its coordinates: the local index (1-based) or nil.
function N.TargetNodeAt(zone, x, y, z, tolerance)
    tolerance = tolerance or N.HEIGHT_TOLERANCE
    local map = PointMap(zone)
    local kx, ky = floor(x * 10 + 0.5), floor(y * 10 + 0.5)
    local limit = N.TARGET_XY_TOLERANCE + XY_EPSILON
    local best, bestDifference
    for dx = -1, 1 do
        for dy = -1, 1 do
            for _, i in ipairs(map[PointKey(kx + dx, ky + dy)] or {}) do
                if abs(zone.x[i] - x) <= limit and abs(zone.y[i] - y) <= limit and FitsNode(zone, i, z, tolerance) then
                    local difference = z and abs(zone.z[i] - z) or 0
                    if not best or difference < bestDifference or (difference == bestDifference and i < best) then
                        best, bestDifference = i, difference
                    end
                end
            end
        end
    end
    return best
end

-- A node as the binding of a target (choice: "target_node" by the coordinates, "target_node_id" by n, "nearest_node" the fallback).
function N.NodeTargetBinding(zone, i, x, y, choice)
    local nx, ny, nz = zone.x[i], zone.y[i], zone.z[i]
    return { zone = zone, type = "node", id = zone.base + i - 1, x = nx, y = ny, z = nz, choice = choice, node = i,
        cellDistance = 0, approach = false, airDistance = sqrt((nx - x) ^ 2 + (ny - y) ^ 2) }
end

local function NearMap(zone)
    if zone.nearMap then return zone.nearMap end
    local map = {}
    for i = 1, zone.n do
        local key = PointKey(floor(zone.x[i] / NEAR_CELL), floor(zone.y[i] / NEAR_CELL))
        local list = map[key]
        if not list then list = {}; map[key] = list end
        list[#list + 1] = i
    end
    zone.nearMap = map
    return map
end

-- The fallback of a target without its node (a target that came with a target update after the build): the physical nodes of the zone
-- within radius in the plane that fit its height, nearest first (a water node without an exit is left out). The last straight from such
-- a node to the target is not checked: the route says so ("approximate").
function N.NearestNodeBindings(zone, x, y, z, radius, tolerance)
    tolerance = tolerance or N.HEIGHT_TOLERANCE
    local map = NearMap(zone)
    local reach = floor(radius / NEAR_CELL) + 1
    local gx, gy = floor(x / NEAR_CELL), floor(y / NEAR_CELL)
    local found = {}
    for dx = -reach, reach do
        for dy = -reach, reach do
            for _, i in ipairs(map[PointKey(gx + dx, gy + dy)] or {}) do
                local d = sqrt((zone.x[i] - x) ^ 2 + (zone.y[i] - y) ^ 2)
                if d <= radius and FitsNode(zone, i, z, tolerance) and not zone.noExit[i] then
                    found[#found + 1] = N.NodeTargetBinding(zone, i, x, y, "nearest_node")
                end
            end
        end
    end
    table.sort(found, function(p, q)
        if p.airDistance ~= q.airDistance then return p.airDistance < q.airDistance end
        return p.id < q.id
    end)
    return found
end

-- ---------------------------------------------------------------------------
-- Virtual points
-- ---------------------------------------------------------------------------
local function NewVirtual(data)
    N.virtNext = N.virtNext + 1
    N.virt[N.virtNext] = data
    return N.virtNext
end
N.NewVirtual = NewVirtual

-- Link-point attachment (K10): point on link k (1-based) at t/256 from u to v.
function N.LinkpointNode(zone, k, t)
    local key = zone.id .. ":" .. k .. ":" .. t
    local existing = N.linkpoints[key]
    if existing and N.virt[existing] then return existing end
    local u, v = zone.lu[k] + 1, zone.lv[k] + 1
    local f = t / 256
    local id = NewVirtual({
        type = "linkpoint", zone = zone, link = k, t = t, radius = min(zone.radius[u], zone.radius[v]),
        water = zone.lflag[k] >= 8,
        x = zone.x[u] + (zone.x[v] - zone.x[u]) * f,
        y = zone.y[u] + (zone.y[v] - zone.y[u]) * f,
        z = zone.z[u] + (zone.z[v] - zone.z[u]) * f,
    })
    N.linkpoints[key] = id
    return id
end

local function LinkpointPosition(zone, k, t)
    local u, v = zone.lu[k] + 1, zone.lv[k] + 1
    local f = t / 256
    return zone.x[u] + (zone.x[v] - zone.x[u]) * f, zone.y[u] + (zone.y[v] - zone.y[u]) * f,
        zone.z[u] + (zone.z[v] - zone.z[u]) * f
end

function N.AttachmentPosition(zone, a)
    if zone.attLink[a] then return LinkpointPosition(zone, zone.attLink[a], zone.attT[a]) end
    local i = zone.attNode[a] + 1
    return zone.x[i], zone.y[i], zone.z[i]
end

-- ---------------------------------------------------------------------------
-- Cells and attachment choice
-- ---------------------------------------------------------------------------
local POWER = {}
for i = 0, 16 do POWER[i] = 2 ^ i end

local function BitSet(mask, bit)
    return floor(mask / POWER[bit]) % 2 == 1
end

local function Distance3(ax, ay, az, bx, by, bz)
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return sqrt(dx * dx + dy * dy + dz * dz)
end

-- Zones that can contain a point (index boxes); they are loaded on demand. The world boxes of different native maps overlap
-- (a continent and an island), so only zones of the active native map count.
function N.ZonesForPoint(x, y)
    local candidates = {}
    for id, entry in pairs(N.index) do
        local sameMap = N.activeMapId == nil or entry.nativeMapId == nil or entry.nativeMapId == N.activeMapId
        for _, box in pairs(sameMap and entry.worldBoxes or {}) do
            if x >= box.xmin and x <= box.xmax and y >= box.ymin and y <= box.ymax then
                candidates[#candidates + 1] = id
                break
            end
        end
    end
    table.sort(candidates)
    return candidates
end

local function RectDistance(zone, i, x, y)
    local size = zone.cellSize[i]
    local x0, y0 = zone.cellX[i], zone.cellY[i]
    local dx = max(x0 - x, 0, x - (x0 + size))
    local dy = max(y0 - y, 0, y - (y0 + size))
    return sqrt(dx * dx + dy * dy)
end

-- A water cell holds the surface height and everything below it is under water (the rule of TargetResolver.lua, FitsWater): for a water
-- cell (class 2) only the upper bound counts, so a point on the lake floor binds to the water cell above it. A land cell keeps the band +- 3 yd.
local function FitsHeight(zone, i, z)
    if z == nil then return true end
    if zone.cellKind and zone.cellKind[i] == 2 then return z <= zone.cellZMax[i] + N.HEIGHT_TOLERANCE end
    return zone.cellZMin[i] - N.HEIGHT_TOLERANCE <= z and z <= zone.cellZMax[i] + N.HEIGHT_TOLERANCE
end

-- F10: the area of a cell is its floor, not its square. The field mask of the floor (zone.cellFloor, field cm) has the bit 4 * row + column of
-- every 4 x 4 field under which the floor of the cell lies; a point over any other field of the square is not in the cell. Data without the field
-- (older exports) have no mask: the whole square counts.
local function FieldBit(zone, i, x, y)
    local field = zone.cellSize[i] / FIELDS
    local fx = min(FIELDS - 1, max(0, floor((x - zone.cellX[i]) / field)))
    local fy = min(FIELDS - 1, max(0, floor((y - zone.cellY[i]) / field)))
    return FIELDS * fy + fx
end

local function OverFloor(zone, i, x, y)
    local mask = zone.cellFloor and zone.cellFloor[i]
    return mask == nil or BitSet(mask, FieldBit(zone, i, x, y))
end

-- Distance in the plane from (x, y) to the floor of a cell (the nearest field of its mask; RectDistance without a mask).
local function FloorDistance(zone, i, x, y)
    local mask = zone.cellFloor and zone.cellFloor[i]
    if mask == nil then return RectDistance(zone, i, x, y) end
    local field, best = zone.cellSize[i] / FIELDS, nil
    for bit = 0, FIELDS * FIELDS - 1 do
        if BitSet(mask, bit) then
            local x0 = zone.cellX[i] + (bit % FIELDS) * field
            local y0 = zone.cellY[i] + floor(bit / FIELDS) * field
            local dx = max(x0 - x, 0, x - (x0 + field))
            local dy = max(y0 - y, 0, y - (y0 + field))
            local distance = sqrt(dx * dx + dy * dy)
            if not best or distance < best then best = distance end
        end
    end
    return best or math.huge
end

-- The cells of one class whose floor lies under (x, y) and whose band fits z (nil: any height).
local function CellCandidates(zone, kind, x, y, z)
    local size = CELL_SIZES[kind]
    local list = zone.cellMap[kind + 1][CellKey(floor(x / size), floor(y / size))]
    local result = {}
    for _, i in ipairs(list or {}) do
        if FitsHeight(zone, i, z) and OverFloor(zone, i, x, y) then result[#result + 1] = i end
    end
    return result
end

-- Bands at most 2 yd apart belong to the same layer (chapter 4.1).
local SAME_LAYER_GAP = 2.0
N.SAME_LAYER_GAP = SAME_LAYER_GAP   -- read by Guidance.ArrivalFloor (level grouping)

local function MiddleOf(hit)
    return (hit.zone.cellZMin[hit.cell] + hit.zone.cellZMax[hit.cell]) / 2
end

-- True when the height bands of two hits are at most 2 yd apart (same level).
local function SameLevel(p, q)
    local pLo, pHi = p.zone.cellZMin[p.cell], p.zone.cellZMax[p.cell]
    local qLo, qHi = q.zone.cellZMin[q.cell], q.zone.cellZMax[q.cell]
    return qLo - pHi <= SAME_LAYER_GAP and pLo - qHi <= SAME_LAYER_GAP
end

-- The best hit by a "better(p, q)" order (the first of equals wins).
local function BestHit(hits, better)
    local best
    for _, hit in ipairs(hits) do
        if not best or better(hit, best) then best = hit end
    end
    return best
end

-- Cells of different classes (8 yd fine, 16 yd open) are candidates together. On the level of the best hit the finest cell
-- wins (then the better of equals); a fine cell on another level never hides the cell of the level that fits.
local function FinestOnLevel(hits, best, better)
    local pick = best
    for _, hit in ipairs(hits) do
        if SameLevel(hit, best) then
            local size, pickSize = hit.zone.cellSize[hit.cell], pick.zone.cellSize[pick.cell]
            if size < pickSize or (size == pickSize and better(hit, pick)) then pick = hit end
        end
    end
    return pick
end

-- Orders by the distance of the band middle to a known height.
local function NearestMiddle(z)
    return function(p, q) return abs(MiddleOf(p) - z) < abs(MiddleOf(q) - z) end
end

-- Orders by the gap between the band and a last known height, then by the distance of the middle.
local function NearestBand(h)
    local function gap(hit)
        return max(hit.zone.cellZMin[hit.cell] - h, 0, h - hit.zone.cellZMax[hit.cell])
    end
    return function(p, q)
        local pGap, qGap = gap(p), gap(q)
        if pGap ~= qGap then return pGap < qGap end
        return abs(MiddleOf(p) - h) < abs(MiddleOf(q) - h)
    end
end

-- Looks up the cell for (x, y, z). z == nil means height unknown. Swimming: 32-yd water cells only.
-- Both land classes (fine, then open) are looked at together, so a fine cell of another level cannot hide the open cell of the
-- right one. Height known (or last known): the nearest band decides, on its level the finest cell. Height unknown: candidates on
-- different levels are ambiguous, on one level the finest cell wins. A cell counts only over the fields of its floor (F10, CellCandidates);
-- a point over no cell takes the cell whose floor is nearest within the radius.
--   opts.swimming, opts.radius (default START_RADIUS), opts.preferred (set of node IDs of the route state),
--   opts.candidates (output on "ambiguous")
-- Returns { zone, cell, distance, kind } | nil, reason ("ambiguous" | "no_attachment")
function N.FindCell(x, y, z, opts)
    opts = opts or {}
    local zones = opts.zones
    if not zones then
        zones = {}
        for _, id in ipairs(N.ZonesForPoint(x, y)) do
            local zone = N.LoadZone(id)
            if zone then zones[#zones + 1] = zone end
        end
        if #zones == 0 then
            for _, zone in pairs(N.zones) do zones[#zones + 1] = zone end
        end
    end
    local order = opts.swimming and { 2 } or { 1, 0 }
    local hits = {}
    for _, kind in ipairs(order) do
        for _, zone in ipairs(zones) do
            for _, i in ipairs(CellCandidates(zone, kind, x, y, z)) do
                hits[#hits + 1] = { zone = zone, cell = i, distance = 0, kind = kind }
            end
        end
    end
    if #hits > 0 then
        if #hits == 1 then return hits[1] end
        -- height known: nearest middle, on its level the finest cell. Height unknown: the route state decides, otherwise ambiguous.
        if z ~= nil then
            local better = NearestMiddle(z)
            return FinestOnLevel(hits, BestHit(hits, better), better)
        end
        -- Route state: a cell attached to a waypoint of the running route wins.
        if opts.preferred then
            for _, hit in ipairs(hits) do
                local zone = hit.zone
                for a = zone.cellStart[hit.cell], zone.cellStart[hit.cell] + zone.cellCount[hit.cell] - 1 do
                    local node = zone.attNode[a] and zone.base + zone.attNode[a]
                    if node and opts.preferred[node] then return hit end
                end
            end
        end
        -- Last known height (since 4.41): without any current height the band nearest to it decides, before the player is asked.
        if opts.lastHeight then
            local better = NearestBand(opts.lastHeight)
            return FinestOnLevel(hits, BestHit(hits, better), better)
        end
        -- Bands that are at most 2 yd apart belong to the same layer (chapter 4.1): not ambiguous, the finest cell wins.
        table.sort(hits, function(p, q) return MiddleOf(p) < MiddleOf(q) end)
        local first = hits[1]
        local ambiguous = false
        for i = 2, #hits do
            local hit = hits[i]
            if hit.zone.cellZMin[hit.cell] - first.zone.cellZMax[first.cell] > SAME_LAYER_GAP then ambiguous = true; break end
        end
        if not ambiguous then
            return FinestOnLevel(hits, first, function() return false end)
        end
        opts.candidates = hits
        return nil, "ambiguous"
    end
    -- no cell: nearest cell within the radius
    local radius = opts.radius or N.START_RADIUS
    local best
    for _, kind in ipairs(order) do
        local size = CELL_SIZES[kind]
        local reach = floor(radius / size) + 1
        for _, zone in ipairs(zones) do
            local gx, gy = floor(x / size), floor(y / size)
            for dx = -reach, reach do
                for dy = -reach, reach do
                    for _, i in ipairs(zone.cellMap[kind + 1][CellKey(gx + dx, gy + dy)] or {}) do
                        if FitsHeight(zone, i, z) then
                            local distance = FloorDistance(zone, i, x, y)
                            if distance <= radius and (not best or distance < best.distance) then
                                best = { zone = zone, cell = i, distance = distance, kind = kind }
                            end
                        end
                    end
                end
            end
        end
    end
    if best then return best end
    return nil, "no_attachment"
end

-- True when every zone that can contain the point is decoded already. Lists must not decode zones: resolving a target decodes all
-- candidate zones of its point (CellsWithin), and the boxes of neighbouring zones overlap, so one decoded zone would pull in the next
-- one, whose targets pull in the following, until the first opening of the list has decoded the whole continent (4.54: 15 zones,
-- +350 MB, seconds of stall). A target with an unloaded candidate is offered without a check and resolved when it is selected.
function N.PointZoneLoaded(x, y)
    local candidates = N.ZonesForPoint(x, y)
    if #candidates == 0 then return next(N.zones) ~= nil end
    for _, id in ipairs(candidates) do
        if not N.zones[id] then return false end
    end
    return true
end

-- All attachment cells with a distance of at most radius to (x, y): { {zone, cell, kind, distance, zMin, zMax} }
-- (distance 0 = the point lies in the cell). kinds: list of cell classes (0 open, 1 fine, 2 water).
function N.CellsWithin(x, y, radius, kinds)
    local result = {}
    local zones = {}
    for _, id in ipairs(N.ZonesForPoint(x, y)) do
        local zone = N.LoadZone(id)
        if zone then zones[#zones + 1] = zone end
    end
    if #zones == 0 then
        for _, zone in pairs(N.zones) do zones[#zones + 1] = zone end
    end
    for _, kind in ipairs(kinds or { 1, 0, 2 }) do
        local size = CELL_SIZES[kind]
        local reach = floor(radius / size) + 1
        local gx, gy = floor(x / size), floor(y / size)
        for _, zone in ipairs(zones) do
            for dx = -reach, reach do
                for dy = -reach, reach do
                    for _, i in ipairs(zone.cellMap[kind + 1][CellKey(gx + dx, gy + dy)] or {}) do
                        local distance = RectDistance(zone, i, x, y)
                        if distance <= radius then
                            result[#result + 1] = { zone = zone, cell = i, kind = kind, distance = distance,
                                zMin = zone.cellZMin[i], zMax = zone.cellZMax[i], layer = zone.cellLayer[i] }
                        end
                    end
                end
            end
        end
    end
    return result
end

-- Attachment choice by field mask (chapter 7, since 4.24): attachments whose bit is set for the field of the point,
-- the nearest of them; else a bit set in one of the 8 neighbouring fields; else the nearest attachment of the cell.
-- accept(a) (optional) restricts the attachments that may be chosen (swimming start: water attachments).
function N.ChooseAttachment(zone, cell, x, y, accept)
    local size = zone.cellSize[cell]
    local fx = min(FIELDS - 1, max(0, floor((x - zone.cellX[cell]) / (size / FIELDS))))
    local fy = min(FIELDS - 1, max(0, floor((y - zone.cellY[cell]) / (size / FIELDS))))
    local first, count = zone.cellStart[cell], zone.cellCount[cell]
    local own, neighbours, all = {}, {}, {}
    local ownBit = FIELDS * fy + fx
    for a = first, first + count - 1 do
        if not accept or accept(a) then
            all[#all + 1] = a
            local mask = zone.attMask[a]
            if BitSet(mask, ownBit) then
                own[#own + 1] = a
            else
                local near = false
                for dy = -1, 1 do
                    for dx = -1, 1 do
                        if (dx ~= 0 or dy ~= 0) and fx + dx >= 0 and fx + dx < FIELDS
                            and fy + dy >= 0 and fy + dy < FIELDS
                            and BitSet(mask, FIELDS * (fy + dy) + fx + dx) then
                            near = true
                        end
                    end
                end
                if near then neighbours[#neighbours + 1] = a end
            end
        end
    end
    local pool = #own > 0 and own or (#neighbours > 0 and neighbours or all)
    local best, distance
    for _, a in ipairs(pool) do
        local ax, ay = N.AttachmentPosition(zone, a)
        local d = sqrt((ax - x) ^ 2 + (ay - y) ^ 2)
        if not best or d < distance then best, distance = a, d end
    end
    return best, (#own > 0 and "own_field") or (#neighbours > 0 and "neighbour_field" or "nearest")
end

-- Binding of one given attachment of a cell.
local function BindingOfAttachment(zone, cell, attachment, choice, x, y, cellDistance)
    local ax, ay, az = N.AttachmentPosition(zone, attachment)
    local binding = { zone = zone, cell = cell, attachment = attachment, choice = choice,
        x = ax, y = ay, z = az, cellDistance = cellDistance or 0, approach = (cellDistance or 0) > 0,
        airDistance = sqrt((ax - x) ^ 2 + (ay - y) ^ 2) }
    if zone.attLink[attachment] then
        binding.type = "link"
        binding.link, binding.t = zone.attLink[attachment], zone.attT[attachment]
        binding.id = N.LinkpointNode(zone, binding.link, binding.t)
    else
        binding.type = "node"
        binding.id = zone.base + zone.attNode[attachment]
    end
    return binding
end

-- Builds the binding of one specific cell (used by the target resolver for every candidate band).
function N.BindCell(zone, cell, x, y, cellDistance, accept)
    local attachment, choice = N.ChooseAttachment(zone, cell, x, y, accept)
    if not attachment then return nil, "no_attachment" end
    return BindingOfAttachment(zone, cell, attachment, choice, x, y, cellDistance)
end

-- All attachments of one cell as bindings, the field-mask choice first, then the others by distance (4.44: a target end
-- binding that no route reaches, e.g. a source, is replaced by another attachment of the cell). noExit water nodes are left out.
function N.CellBindings(zone, cell, x, y, cellDistance)
    local first = N.BindCell(zone, cell, x, y, cellDistance)
    if not first then return {} end
    local list, seen = { first }, { [first.id] = true }
    local others = {}
    for a = zone.cellStart[cell], zone.cellStart[cell] + zone.cellCount[cell] - 1 do
        local binding = BindingOfAttachment(zone, cell, a, "alternative", x, y, cellDistance)
        if not seen[binding.id] and not (binding.type == "node" and N.NoExit(binding.id)) then others[#others + 1] = binding end
    end
    table.sort(others, function(p, q)
        if p.airDistance ~= q.airDistance then return p.airDistance < q.airDistance end
        return p.id < q.id
    end)
    for _, binding in ipairs(others) do
        if not seen[binding.id] then seen[binding.id] = true; list[#list + 1] = binding end
    end
    return list
end

-- The checked attachments of a cell for a point (cost comparison K): those whose field mask holds the field of the point (the
-- pool of ChooseAttachment "own_field"), the field-mask choice first, then the others by distance. When the choice had to fall
-- back to a neighbouring field or to the nearest attachment, the point has no checked attachment and the list holds only that
-- one: a comparison never offers an unchecked attachment, and never one of a neighbouring cell. A point outside the cell (an
-- approach) has no field of its own, so its list holds only the choice, too. noExit water nodes are left out.
function N.CertifiedBindings(zone, cell, x, y, cellDistance)
    local first = N.BindCell(zone, cell, x, y, cellDistance)
    if not first then return {} end
    local list = { first }
    if first.choice ~= "own_field" or (cellDistance or 0) > 0 then return list end
    local size = zone.cellSize[cell]
    local fx = min(FIELDS - 1, max(0, floor((x - zone.cellX[cell]) / (size / FIELDS))))
    local fy = min(FIELDS - 1, max(0, floor((y - zone.cellY[cell]) / (size / FIELDS))))
    local ownBit = FIELDS * fy + fx
    local seen, others = { [first.id] = true }, {}
    for a = zone.cellStart[cell], zone.cellStart[cell] + zone.cellCount[cell] - 1 do
        if BitSet(zone.attMask[a], ownBit) then
            local binding = BindingOfAttachment(zone, cell, a, "own_field", x, y, cellDistance)
            if not seen[binding.id] and not (binding.type == "node" and N.NoExit(binding.id)) then
                seen[binding.id] = true
                others[#others + 1] = binding
            end
        end
    end
    table.sort(others, function(p, q)
        if p.airDistance ~= q.airDistance then return p.airDistance < q.airDistance end
        return p.id < q.id
    end)
    for _, binding in ipairs(others) do list[#list + 1] = binding end
    return list
end

-- Start while swimming or diving (opts.swimming): only water points are start attachments, i.e. nodes of a WATER area and
-- points on swimming links, never a land attachment on the lake floor or on the shore above. Without a water point in reach
-- the nearest water exit (code EXIT) is the start.
N.WATER_EXIT_RADIUS = 100.0     -- yd: reach of the water exit fallback
N.WATER_EXIT_ALTERNATIVES = 3   -- water exits offered as the last start alternatives

local function WaterFilter(zone)
    return function(a)
        local link = zone.attLink[a]
        if link then return zone.lflag[link] >= 8 end        -- link flag 8: swimming
        return zone.area[zone.attNode[a] + 1] == 2
    end
end

-- A node as a start binding (a water exit is no cell attachment).
local function NodeBinding(zone, i, x, y, cell)
    local nx, ny, nz = zone.x[i], zone.y[i], zone.z[i]
    return { zone = zone, cell = cell, choice = "water_exit", type = "node", id = zone.base + i - 1, x = nx, y = ny, z = nz,
        cellDistance = 0, approach = true, airDistance = sqrt((nx - x) ^ 2 + (ny - y) ^ 2) }
end

-- Water exits (code EXIT) of the zone within WATER_EXIT_RADIUS, nearest first.
local function WaterExits(zone, cell, x, y, limit)
    local found = {}
    for i = 1, zone.n do
        if floor(zone.bits[i] / BIT_EXIT) % 2 == 1 then
            local binding = NodeBinding(zone, i, x, y, cell)
            if binding.airDistance <= N.WATER_EXIT_RADIUS then found[#found + 1] = binding end
        end
    end
    table.sort(found, function(p, q)
        if p.airDistance ~= q.airDistance then return p.airDistance < q.airDistance end
        return p.id < q.id
    end)
    while #found > limit do found[#found] = nil end
    return found
end

-- Binding of a swimming start: water attachment of the cell, else of a water cell next to it, else the nearest water exit.
function N.BindWater(hit, x, y)
    local zone = hit.zone
    local binding = N.BindCell(zone, hit.cell, x, y, hit.distance, WaterFilter(zone))
    if binding then return binding end
    local cells = N.CellsWithin(x, y, zone.cellSize[hit.cell], { 2 })
    table.sort(cells, function(p, q)
        if p.distance ~= q.distance then return p.distance < q.distance end
        if p.zone.id ~= q.zone.id then return p.zone.id < q.zone.id end
        return p.cell < q.cell
    end)
    for _, near in ipairs(cells) do
        binding = N.BindCell(near.zone, near.cell, x, y, near.distance, WaterFilter(near.zone))
        if binding then return binding end
    end
    local exits = WaterExits(zone, hit.cell, x, y, 1)
    if exits[1] then return exits[1] end
    return nil, "no_attachment"
end

-- All start attachments for a position, best first (chapter 7, since 4.41): the binding of N.Bind, then the other
-- attachments of its cell (nearest first), then the attachments of the cells next to it (same layer first, then by
-- distance; with a known height the band nearest to it first). Water nodes without a checked exit (noExit) are never
-- offered as an alternative. Used when the route from the first attachment finds no way.
-- Returns { binding, ... } | nil, reason
function N.StartBindings(x, y, z, opts)
    opts = opts or {}
    local primary, reason = N.Bind(x, y, z, opts)
    if not primary then return nil, reason end
    local list, seen = { primary }, { [primary.id] = true }
    local function addCell(zone, cell, cellDistance)
        local found = {}
        local accept = opts.swimming and WaterFilter(zone) or nil
        for a = zone.cellStart[cell], zone.cellStart[cell] + zone.cellCount[cell] - 1 do
            local binding = (not accept or accept(a))
                and BindingOfAttachment(zone, cell, a, "alternative", x, y, cellDistance) or nil
            if binding and not seen[binding.id] and not (binding.type == "node" and N.NoExit(binding.id)) then
                found[#found + 1] = binding
            end
        end
        table.sort(found, function(p, q)
            if p.airDistance ~= q.airDistance then return p.airDistance < q.airDistance end
            return p.id < q.id
        end)
        for _, binding in ipairs(found) do
            if not seen[binding.id] then
                seen[binding.id] = true
                list[#list + 1] = binding
            end
        end
    end
    addCell(primary.zone, primary.cell, primary.cellDistance)
    local kind = primary.zone.cellKind and primary.zone.cellKind[primary.cell]
    local size = primary.zone.cellSize[primary.cell]
    local layer = primary.zone.cellLayer[primary.cell]
    local neighbours = {}
    for _, cell in ipairs(N.CellsWithin(x, y, size, kind and { kind } or nil)) do
        if not (cell.zone == primary.zone and cell.cell == primary.cell) then
            local middle = (cell.zMin + cell.zMax) / 2
            cell.heightGap = z and abs(middle - z) or 0
            cell.sameLayer = cell.layer == layer
            neighbours[#neighbours + 1] = cell
        end
    end
    table.sort(neighbours, function(p, q)
        if p.sameLayer ~= q.sameLayer then return p.sameLayer end
        if p.distance ~= q.distance then return p.distance < q.distance end
        if p.heightGap ~= q.heightGap then return p.heightGap < q.heightGap end
        if p.zone.id ~= q.zone.id then return p.zone.id < q.zone.id end
        return p.cell < q.cell
    end)
    for _, cell in ipairs(neighbours) do addCell(cell.zone, cell.cell, cell.distance) end
    if opts.swimming then
        for _, binding in ipairs(WaterExits(primary.zone, primary.cell, x, y, N.WATER_EXIT_ALTERNATIVES)) do
            if not seen[binding.id] then seen[binding.id] = true; list[#list + 1] = binding end
        end
    end
    return list
end

-- Binds a point to the network: find the cell, choose the attachment.
-- Returns binding { zone, cell, attachment, type, id (global node or link-point node), x, y, z of the attachment,
-- airDistance, cellDistance, approach } | nil, reason
function N.Bind(x, y, z, opts)
    opts = opts or {}
    local hit, reason = N.FindCell(x, y, z, opts)
    if not hit then return nil, reason end
    if opts.swimming then return N.BindWater(hit, x, y) end
    return N.BindCell(hit.zone, hit.cell, x, y, hit.distance)
end

-- Height bands of all cells above a point (diagnostics, level choice)
function N.HeightBands(x, y, opts)
    opts = opts or {}
    local bands = {}
    local order = opts.swimming and { 2 } or { 1, 0 }
    for _, id in ipairs(N.ZonesForPoint(x, y)) do
        local zone = N.LoadZone(id)
        if zone then
            for _, kind in ipairs(order) do
                for _, i in ipairs(CellCandidates(zone, kind, x, y, nil)) do
                    bands[#bands + 1] = { zone = zone, cell = i, zMin = zone.cellZMin[i], zMax = zone.cellZMax[i],
                        layer = zone.cellLayer[i] }
                end
            end
        end
    end
    table.sort(bands, function(a, b) return a.zMin < b.zMin end)
    return bands
end

-- A binding as an ID, so that callers (list, resolver, core) can keep working with "node IDs".
function N.BindingId(binding)
    return binding.id
end

-- Inverse: real node ID or link-point ID -> binding
function N.BindingFromId(id)
    if id == nil then return nil end
    if id >= VIRT_BASE then
        local v = N.virt[id]
        if not v then return nil end
        if v.type == "linkpoint" then
            return { type = "link", zone = v.zone, link = v.link, t = v.t, id = id, x = v.x, y = v.y, z = v.z }
        end
        return nil
    end
    -- A route can end in a zone that is not decoded (after an action into another map the loaded zones are those of the new
    -- map only): decode the zone of the ID on demand, like a seam or an action does while the search runs.
    local zone = ZoneOf(id) or N.LoadZone(floor(id / ZONE_BASE))
    if not zone then return nil end
    local i = id - zone.base + 1
    if i < 1 or i > zone.n then return nil end
    return { type = "node", id = id, zone = zone, x = zone.x[i], y = zone.y[i], z = zone.z[i] }
end

-- Route between two IDs (bindings, link points or real nodes). Result as N.Route.
function N.RouteIds(startId, targetId, penalties, footOnly, startPool, targetPool, points)
    local start, target = N.BindingFromId(startId), N.BindingFromId(targetId)
    if not start or not target then return nil, "invalid_point" end
    return N.Route(start, target, penalties, footOnly, startPool, targetPool, points)
end

-- ---------------------------------------------------------------------------
-- A* (chapter 7, point 4)
-- ---------------------------------------------------------------------------
-- Binary min-heap with parallel fields
local function HeapNew() return { n = 0, f = {}, id = {}, g = {} } end

local function HeapPush(h, f, id, g)
    local i = h.n + 1
    h.n = i
    local hf, hi, hg = h.f, h.id, h.g
    while i > 1 do
        local p = floor(i / 2)
        if hf[p] <= f then break end
        hf[i], hi[i], hg[i] = hf[p], hi[p], hg[p]
        i = p
    end
    hf[i], hi[i], hg[i] = f, id, g
end

local function HeapPop(h)
    local n = h.n
    if n == 0 then return nil end
    local hf, hi, hg = h.f, h.id, h.g
    local f0, id0, g0 = hf[1], hi[1], hg[1]
    local f, id, g = hf[n], hi[n], hg[n]
    hf[n], hi[n], hg[n] = nil, nil, nil
    n = n - 1
    h.n = n
    if n > 0 then
        local i = 1
        while true do
            local child = i * 2
            if child > n then break end
            if child < n and hf[child + 1] < hf[child] then child = child + 1 end
            if hf[child] >= f then break end
            hf[i], hi[i], hg[i] = hf[child], hi[child], hg[child]
            i = child
        end
        hf[i], hi[i], hg[i] = f, id, g
    end
    return f0, id0, g0
end

local function LinkFactor(flag, road)
    local factor = 1.0
    if flag >= 8 then factor = N.SWIM_FACTOR * N.SWIM_COMFORT       -- swimming (8): 1.5 x (1 + p/100), 4.49
    elseif flag % 8 >= 4 then factor = N.FINE_FACTOR end             -- fine (4)
    if road and flag % 2 == 1 then factor = factor * N.ROAD_FACTOR end
    return factor
end

-- Start/target options of a binding: { {id, cost}, ... }. A node attachment has one option, a link point two
-- (depending on the link direction).
local function Options(binding, road, asStart)
    local options = {}
    if binding.type == "node" then
        options[1] = { id = binding.id, cost = 0 }
        return options
    end
    local zone, k, t = binding.zone, binding.link, binding.t
    local length = zone.llen[k] * LinkFactor(zone.lflag[k], road)
    local direction = zone.ldir[k]
    local u, v = zone.base + zone.lu[k], zone.base + zone.lv[k]
    if asStart then
        -- from the link point to u (v -> u) needs the reverse direction, to v (u -> v) the forward direction
        if direction == 0 or direction == 2 then options[#options + 1] = { id = u, cost = length * t / 256 } end
        if direction == 0 or direction == 1 then options[#options + 1] = { id = v, cost = length * (256 - t) / 256 } end
    else
        if direction == 0 or direction == 1 then options[#options + 1] = { id = u, cost = length * t / 256 } end
        if direction == 0 or direction == 2 then options[#options + 1] = { id = v, cost = length * (256 - t) / 256 } end
    end
    return options
end

-- Time slicing (chapter 7 point 4, "at most 30 ms per frame"): set while a route job's coroutine runs.
-- (WowVision: declared before the safe routes, whose danger tables are built in slices inside a job too)
local slicing = nil
local SLICE_CHECK = 64     -- expansions between clock reads

-- ---------------------------------------------------------------------------
-- Safe routes (/vn safety). Per zone, once: the spawns (deduplicated, on a grid of cell size DANGER_RADIUS) and, per link, the yards of the
-- link within a spawn's radius of it (DANGER_RADIUS; WowVision: or the spawn's own), summed over the spawns (danger.len[k], only links with
-- danger > 0; one number per link keeps the table small). WowVision (2026-11-26): the table is built in the background (N.BuildDangerInSteps,
-- the module's preloader) or by the first route that needs it, in slices inside a job (DangerOf). The spawns around the start and the end of
-- a route do not count for that route (the quest target often lies in the camp): `excl[zone] = { list = {spawn, ...}, cache = {} }`; the
-- yards of those few spawns are computed again for a link when the search first touches it, and subtracted.
-- ---------------------------------------------------------------------------
local function DangerCell(value) return floor(value / N.DANGER_RADIUS) end
local function DangerKey(cx, cy) return (cx + 4096) * 8192 + (cy + 4096) end

-- Yards of the link (x1, y1, z1) - (x2, y2, z2) (horizontal) within `radius` of the spawn (sx, sy, sz or false = height unknown); 0 when the spawn
-- is farther than `dz` above or below the link at its nearest point. root = horizontal length, a = root squared.
-- WowVision (2026-12-01): ClipSpan gives the part as t1, t2 along the link (0..1), nil when there is none; ClipLink its yards.
local function ClipSpan(x1, y1, z1, x2, y2, z2, a, sx, sy, sz, radius, dz)
    local dx, dy = x2 - x1, y2 - y1
    local px, py = x1 - sx, y1 - sy
    local b = dx * px + dy * py
    local disc = b * b - a * (px * px + py * py - radius * radius)
    if disc <= 0 then return nil end
    local s = sqrt(disc)
    local t1, t2 = (-b - s) / a, (-b + s) / a
    if t1 < 0 then t1 = 0 end
    if t2 > 1 then t2 = 1 end
    if t2 <= t1 then return nil end
    if sz then
        local tn = -b / a
        if tn < 0 then tn = 0 elseif tn > 1 then tn = 1 end
        if abs(z1 + (z2 - z1) * tn - sz) > dz then return nil end
    end
    return t1, t2
end

local function ClipLink(x1, y1, z1, x2, y2, z2, a, root, sx, sy, sz, radius, dz)
    local t1, t2 = ClipSpan(x1, y1, z1, x2, y2, z2, a, sx, sy, sz, radius, dz)
    if not t1 then return 0 end
    return (t2 - t1) * root
end

-- WowVision (2026-11-27): a spawn's own danger radius (spawn.radius), else DANGER_RADIUS. Only WowVision's own sources set it.
local function SpawnRadius(value)
    return value or N.DANGER_RADIUS
end

local function BuildDanger(zone, spawns)
    local radius = N.DANGER_RADIUS
    -- WowVision (2026-11-26): sr[i] = the spawn's own radius (SpawnRadius); maxRadius = the largest. WowVision (2026-11-27): a spawn
    -- wider than DANGER_RADIUS lies in every grid cell within (its radius - DANGER_RADIUS) of it, so the search around a link stays
    -- DANGER_RADIUS wide; cx0[i], cy0[i] = its first cell (nil for a spawn in one cell), so it counts once per link (DangerLinks).
    local danger = { len = {}, sx = {}, sy = {}, sz = {}, sr = {}, cx0 = {}, cy0 = {}, grid = {}, count = 0, maxRadius = radius }
    local sx, sy, sz, sr, grid = danger.sx, danger.sy, danger.sz, danger.sr, danger.grid
    -- deduplication: the same name within DANGER_DEDUP counts once (WowVision: with the larger radius of the two)
    local names, dedup, step = {}, {}, N.DANGER_DEDUP
    for _, spawn in ipairs(spawns or {}) do
        local x, y = spawn.x, spawn.y
        local own = SpawnRadius(spawn.radius)
        local cx, cy = floor(x / step), floor(y / step)
        local duplicate
        for gx = cx - 1, cx + 1 do
            for gy = cy - 1, cy + 1 do
                local list = dedup[DangerKey(gx, gy)]
                if list then
                    for _, i in ipairs(list) do
                        if names[i] == spawn.name and (sx[i] - x) ^ 2 + (sy[i] - y) ^ 2 <= step * step then duplicate = i; break end
                    end
                end
                if duplicate then break end
            end
            if duplicate then break end
        end
        if duplicate then
            if own > sr[duplicate] then sr[duplicate] = own end
        else
            local i = danger.count + 1
            danger.count = i
            sx[i], sy[i], sz[i], sr[i], names[i] = x, y, spawn.z or false, own, spawn.name
            local key = DangerKey(cx, cy)
            local list = dedup[key]
            if not list then list = {}; dedup[key] = list end
            list[#list + 1] = i
        end
    end
    -- the grid, once every spawn has its radius
    for i = 1, danger.count do
        local x, y, own = sx[i], sy[i], sr[i]
        if own > danger.maxRadius then danger.maxRadius = own end
        local reach = own - radius
        local fx, fy, lx, ly
        if reach > 0 then
            fx, fy, lx, ly = DangerCell(x - reach), DangerCell(y - reach), DangerCell(x + reach), DangerCell(y + reach)
            danger.cx0[i], danger.cy0[i] = fx, fy
        else
            fx, fy = DangerCell(x), DangerCell(y)
            lx, ly = fx, fy
        end
        for gx = fx, lx do
            for gy = fy, ly do
                local key = DangerKey(gx, gy)
                local list = grid[key]
                if not list then list = {}; grid[key] = list end
                list[#list + 1] = i
            end
        end
    end
    if danger.count == 0 then return danger end
    danger.nextLink = 1
    return danger
end

-- WowVision (2026-11-26): the links' danger yards, from link danger.nextLink on. clock/deadline (optional): stop once the
-- clock passes the deadline (checked every DANGER_SLICE links) and return false; true when every link is done.
local DANGER_SLICE = 256
local function DangerLinks(zone, danger, clock, deadline)
    local k = danger.nextLink
    if not k then return true end
    local radius, dz = N.DANGER_RADIUS, N.DANGER_DZ
    local sx, sy, sz, sr, cx0, cy0, grid = danger.sx, danger.sy, danger.sz, danger.sr, danger.cx0, danger.cy0, danger.grid
    local len = danger.len
    local lu, lv, nx, ny, nz = zone.lu, zone.lv, zone.x, zone.y, zone.z
    local last, first = #lu, k
    while k <= last do
        -- every DANGER_SLICE links, never before the first batch of this call (a slice always gets on)
        if clock and k > first and (k - first) % DANGER_SLICE == 0 and clock() >= deadline then
            danger.nextLink = k
            return false
        end
        local u, v = lu[k] + 1, lv[k] + 1
        local x1, y1, z1, x2, y2, z2 = nx[u], ny[u], nz[u], nx[v], ny[v], nz[v]
        local dx, dy = x2 - x1, y2 - y1
        local a = dx * dx + dy * dy
        if a > 1e-9 then
            local total
            local root = sqrt(a)
            local qx, qy = DangerCell(min(x1, x2) - radius), DangerCell(min(y1, y2) - radius)
            for cx = qx, DangerCell(max(x1, x2) + radius) do
                for cy = qy, DangerCell(max(y1, y2) + radius) do
                    local bucket = grid[DangerKey(cx, cy)]
                    if bucket then
                        for _, i in ipairs(bucket) do
                            -- a wide spawn counts in the first cell of this window that holds it
                            local wx = cx0[i]
                            if wx == nil or (cx == max(wx, qx) and cy == max(cy0[i], qy)) then
                                local yards = ClipLink(x1, y1, z1, x2, y2, z2, a, root, sx[i], sy[i], sz[i], sr[i], dz)
                                if yards > 0 then total = (total or 0) + yards end
                            end
                        end
                    end
                end
            end
            if total then len[k] = total end
        end
        k = k + 1
    end
    danger.nextLink = nil
    return true
end

-- WowVision (2026-11-27): the danger table of a zone for the current catalogue: kept while the generation or the source's
-- token stays, else rebuilt (the spawns and the grid; the links are left to DangerLinks). Second result: true when just built.
local function CurrentDanger(zone)
    local danger = zone.danger
    if danger and danger.gen == N.dangerGen then return danger, false end
    local token, spawns = N.DangerSource(zone.id)
    if danger and danger.token == token then
        danger.gen = N.dangerGen
        return danger, false
    end
    danger = BuildDanger(zone, spawns)
    danger.token, danger.gen = token, N.dangerGen
    zone.danger = danger
    return danger, true
end

-- The danger table of a zone (built on first use; rebuilt when the catalogue changed). WowVision (2026-11-27): a table the
-- background left half done (N.BuildDangerInSteps) is finished here; inside a job in slices that yield once the frame's
-- budget is used (as the search does), outside a job at once.
local function DangerOf(zone)
    local danger = CurrentDanger(zone)
    if not danger.nextLink then return danger end
    if slicing then
        while not DangerLinks(zone, danger, slicing.clock, slicing.deadline) do
            coroutine.yield()
            danger = CurrentDanger(zone)       -- the catalogue may have changed in between
        end
    else
        DangerLinks(zone, danger)
    end
    return danger
end

-- WowVision (2026-11-26): the danger table of a decoded zone built in the background, a slice per call, so the first safe
-- route of a session does not build it (about half of that search offline; in the game in frames that cannot be cut).
-- budget in the clock's unit (debugprofilestop: ms). True when the table is current, false while work is left, nil when
-- nothing is to be done (safe routes off, zone not decoded).
function N.BuildDangerInSteps(zoneId, budget, clock)
    if N.safety <= 0 then return nil end
    local zone = N.zones[zoneId]
    if not zone then return nil end
    local deadline = clock() + budget
    local danger, built = CurrentDanger(zone)
    if built and clock() >= deadline then return not danger.nextLink end
    return DangerLinks(zone, danger, clock, deadline)
end
N.ZoneDanger = DangerOf          -- tests and measurements

-- Danger of link k in yd for a route whose start and end spawns are `excl` (nil = none).
local function EdgeDanger(zone, danger, k, excl)
    local yards = danger.len[k]
    if not yards then return 0 end
    local skip = excl and excl[zone]
    if skip then
        local cached = skip.cache[k]
        if cached == nil then
            local u, v = zone.lu[k] + 1, zone.lv[k] + 1
            local x1, y1, z1, x2, y2, z2 = zone.x[u], zone.y[u], zone.z[u], zone.x[v], zone.y[v], zone.z[v]
            local a = (x2 - x1) ^ 2 + (y2 - y1) ^ 2
            local root = sqrt(a)
            local dz = N.DANGER_DZ
            -- WowVision (2026-11-26): with the radius the table counted for that spawn
            for _, i in ipairs(skip.list) do
                yards = yards - ClipLink(x1, y1, z1, x2, y2, z2, a, root, danger.sx[i], danger.sy[i], danger.sz[i], danger.sr[i], dz)
            end
            if yards < 1e-9 then yards = 0 end
            skip.cache[k] = yards
            return yards
        end
        return cached
    end
    return yards
end

-- Spawns around a point (start or end of a route): they do not endanger this route. WowVision (2026-11-27): "around" stays
-- DANGER_RADIUS (the point stands at the spawn) for a wider spawn too, or the spawn's own radius when that is smaller; so a
-- wide spawn still counts for a route that starts or ends in its outer ring. A wide spawn lies in several cells (seen: once).
local function ExcludeAround(excl, zone, x, y, z)
    local danger = DangerOf(zone)
    if danger.count == 0 then return end
    local radius = N.DANGER_RADIUS
    local cx, cy = DangerCell(x), DangerCell(y)
    for gx = cx - 1, cx + 1 do
        for gy = cy - 1, cy + 1 do
            local bucket = danger.grid[DangerKey(gx, gy)]
            if bucket then
                for _, i in ipairs(bucket) do
                    local zs = danger.sz[i]
                    local near = min(danger.sr[i], radius)
                    if (danger.sx[i] - x) ^ 2 + (danger.sy[i] - y) ^ 2 <= near * near
                        and (not z or not zs or abs(z - zs) <= N.DANGER_DZ) then
                        local skip = excl[zone]
                        if not skip then skip = { list = {}, seen = {}, cache = {} }; excl[zone] = skip end
                        if not skip.seen[i] then skip.seen[i] = true; skip.list[#skip.list + 1] = i end
                    end
                end
            end
        end
    end
end

-- starts/goals: pass entries ({ binding = ... }); points: optional list of { x, y, z } (the exact player and target positions).
local function ExcludedSpawns(starts, goals, points)
    local excl = {}
    for _, side in ipairs({ starts, goals }) do
        for _, entry in ipairs(side) do
            local binding = entry.binding
            if binding.zone then ExcludeAround(excl, binding.zone, binding.x, binding.y, binding.z) end
        end
    end
    for _, point in ipairs(points or {}) do
        for _, zoneId in ipairs(N.ZonesForPoint(point.x, point.y)) do
            local zone = N.zones[zoneId]
            if zone then ExcludeAround(excl, zone, point.x, point.y, point.z) end
        end
    end
    return excl
end

-- Danger of a search result in yd: the links it walks completely (partial links to seam points and link-point starts count 0).
local function RouteDanger(result, excl)
    local sum = 0
    for _, edge in ipairs(result.edges) do
        if edge.zone and edge.link and not edge.partial then
            sum = sum + EdgeDanger(edge.zone, DangerOf(edge.zone), edge.link, excl)
        end
    end
    return sum
end

-- WowVision (2026-12-01): the yards of a search result that lie near any monster, each stretch once however many spawns
-- reach it (RouteDanger sums per spawn: a stretch near three spawns counts three times, so the shortest route's number
-- could exceed its length; the search keeps that sum as its weight, the player is told these yards). The same links,
-- radii, height band and left-out spawns as RouteDanger. Only for the routes said, so it reads the spawn grid directly.
local function RouteNearYards(result, excl)
    local sum = 0
    for _, edge in ipairs(result.edges) do
        local zone, k = edge.zone, edge.link
        if zone and k and not edge.partial then
            local danger = DangerOf(zone)
            if danger.len[k] then
                local skip = excl and excl[zone]
                local u, v = zone.lu[k] + 1, zone.lv[k] + 1
                local x1, y1, z1, x2, y2, z2 = zone.x[u], zone.y[u], zone.z[u], zone.x[v], zone.y[v], zone.z[v]
                local a = (x2 - x1) ^ 2 + (y2 - y1) ^ 2
                if a > 1e-9 then
                    local radius, dz = N.DANGER_RADIUS, N.DANGER_DZ
                    local spans, seen = {}, {}
                    -- a wide spawn lies in every cell within (its radius - DANGER_RADIUS): this window holds it once or more
                    for cx = DangerCell(min(x1, x2) - radius), DangerCell(max(x1, x2) + radius) do
                        for cy = DangerCell(min(y1, y2) - radius), DangerCell(max(y1, y2) + radius) do
                            local bucket = danger.grid[DangerKey(cx, cy)]
                            if bucket then
                                for _, i in ipairs(bucket) do
                                    if not seen[i] and not (skip and skip.seen[i]) then
                                        seen[i] = true
                                        local t1, t2 = ClipSpan(x1, y1, z1, x2, y2, z2, a, danger.sx[i], danger.sy[i],
                                            danger.sz[i], danger.sr[i], dz)
                                        if t1 then spans[#spans + 1] = { t1, t2 } end
                                    end
                                end
                            end
                        end
                    end
                    if #spans > 0 then
                        table.sort(spans, function(p, q) return p[1] < q[1] end)
                        local covered, from, to = 0, spans[1][1], spans[1][2]
                        for j = 2, #spans do
                            local span = spans[j]
                            if span[1] > to then
                                covered = covered + (to - from)
                                from, to = span[1], span[2]
                            elseif span[2] > to then
                                to = span[2]
                            end
                        end
                        covered = covered + (to - from)
                        sum = sum + covered * sqrt(a)
                    end
                end
            end
        end
    end
    return sum
end

-- Danger (yd) of any result of N.Route, with the spawns around its start, its target and `points` (as in N.Route) left out. Tests and measurements:
-- a route computed without safety carries no danger.
function N.RouteDangerOf(result, points)
    return RouteDanger(result, ExcludedSpawns({ { binding = result.startBinding } }, { { binding = result.targetBinding } }, points))
end

-- ---------------------------------------------------------------------------
-- Z2: outposts and capitals of the opposing faction. A route avoids their waypoints (a detour), never fails because of them: when no
-- route exists without one, the route leads through (N.Route). An outpost that holds the start or the target of the route is open.
-- ---------------------------------------------------------------------------
N.avoidOutposts = true                      -- /vn outposts on|off
local OPPONENT = { horde = "alliance", alliance = "horde" }

function N.SetAvoidOutposts(enabled)
    N.avoidOutposts = enabled ~= false
end

-- group: "Alliance" | "Horde" (UnitFactionGroup("player")); anything else means no faction and no avoidance
function N.SetPlayerFaction(group)
    local faction = type(group) == "string" and group:lower() or nil
    N.playerFaction = OPPONENT[faction] and faction or nil
end

function N.PlayerFaction()
    if N.playerFaction then return N.playerFaction end
    if type(_G.UnitFactionGroup) == "function" then
        local ok, group = pcall(_G.UnitFactionGroup, "player")
        if ok then N.SetPlayerFaction(group) end
    end
    return N.playerFaction
end

-- zone.hostile[local index + 1] = group key (the global ID of one waypoint of the connected hostile waypoints) for the opponents of faction
local function HostileTable(zone, faction)
    if zone.hostileFor ~= faction then
        zone.hostileFor, zone.hostile = faction, nil
        local ranges = zone.factionRanges[OPPONENT[faction]]
        if ranges then
            local parent = {}
            for _, range in ipairs(ranges) do
                for i = range[1] + 1, range[2] + 1 do parent[i] = i end
            end
            local function find(i)
                while parent[i] ~= i do
                    parent[i] = parent[parent[i]]
                    i = parent[i]
                end
                return i
            end
            for k = 1, #zone.lu do
                local u, v = zone.lu[k] + 1, zone.lv[k] + 1
                if parent[u] and parent[v] then
                    local ru, rv = find(u), find(v)
                    if ru ~= rv then parent[ru] = rv end
                end
            end
            local hostile = {}
            for i in pairs(parent) do hostile[i] = zone.base + find(i) - 1 end
            zone.hostile = hostile
        end
    end
    return zone.hostile
end

-- The group key of a hostile waypoint (global ID) for the player of `faction`, else nil.
local function HostileGroup(id, faction)
    if id >= VIRT_BASE then return nil end
    local zone = N.zones[floor(id / ZONE_BASE)]
    if not zone or not zone.hasFactions then return nil end
    local hostile = HostileTable(zone, faction)
    return hostile and hostile[id - zone.base + 1] or nil
end

local function BindingEnds(binding)
    if binding.type == "node" then return { binding.id } end
    local zone, k = binding.zone, binding.link
    return { zone.base + zone.lu[k], zone.base + zone.lv[k] }
end

-- nil without avoidance (off, no faction known); else { faction, open = {group key = true}, targetInside = bool }
-- startBindings/targetBindings: lists (one binding each, or the checked attachments of a cost comparison, K)
local function AvoidanceFor(startBindings, targetBindings)
    if not N.avoidOutposts then return nil end
    local faction = N.PlayerFaction()
    if not faction then return nil end
    local avoid = { faction = faction, open = {}, targetInside = false }
    for side, bindings in ipairs({ startBindings, targetBindings }) do
        for _, binding in ipairs(bindings) do
            for _, id in ipairs(BindingEnds(binding)) do
                local group = HostileGroup(id, faction)
                if group then
                    avoid.open[group] = true
                    if side == 2 then avoid.targetInside = true end
                end
            end
        end
    end
    return avoid
end

local function Blocked(avoid, id)
    local group = HostileGroup(id, avoid.faction)
    return group ~= nil and not avoid.open[group]
end

-- WowVision: the waypoints reached by the plain searches of the running job that found no target (N.Route), one list
-- per foot-only switch. Such a set holds everything reachable from each of its waypoints, so it also bounds every
-- start whose options all lie in it.
local reachCache = nil
-- counters for WowVision's trail: whole searches that missed (kept as sets) and targets answered from those sets
N.wholeMisses, N.knownMissAnswers = 0, 0
-- WowVision: the answers of the running job's searches by their arguments. Planning a route asks the same search twice:
-- the resolver routes to the target's attachment (context.route), then Route:planToNode routes the same pair again.
-- Inside one job nothing a search depends on changes (zones, virtual points, penalties, comfort), so the second is
-- answered from the first. N.repeatedSearches counts them for the module's trail.
local routeCache = nil
N.repeatedSearches = 0

-- WowVision: closed water. S10b keeps the water nodes of a water body without a checked exit (flag noExit, 4.27) for
-- the announcement only, without links; no search can arrive at such a node. N.Route drops it as a goal, and answers
-- "no route" at once when no goal is left, instead of searching the whole continent first (a corpse run in the Wetlands
-- marsh: the cell under the corpse offered such a node first, 72 s in the game). Only a node with no way in or out
-- counts: noExit, no link in its zone in either direction, no seam, no action from it. An action of another zone that
-- ended on it would not be seen here; in data 1f8530e none does (1,265 such nodes, all noExit water, none an action's end).
N.closedWaterGoals = 0      -- goals dropped, for WowVision's trail

-- The nodes of a zone that a link enters, built once per decoded zone.
local function Inbound(zone)
    if not zone.inbound then
        local set = {}
        for i = 1, zone.n do
            local adj = zone.adj[i]
            for j = 1, #adj, 2 do set[adj[j]] = true end
        end
        zone.inbound = set
    end
    return zone.inbound
end

function N.ClosedWater(id)
    if id == nil or id >= VIRT_BASE then return false end
    local zone = ZoneOf(id)
    if not zone then return false end
    local localId = id - zone.base
    return zone.noExit[localId + 1] == true and #zone.adj[localId + 1] == 0 and not Inbound(zone)[localId]
        and not zone.seam[localId] and not zone.seamLinkEnds[localId] and not zone.actionsFrom[localId]
end

-- The goals a search can arrive at: those in closed water leave, unless a start is that node itself.
local function OpenGoals(starts, goals)
    local open = {}
    for _, entry in ipairs(goals) do
        local id, own = entry.binding.id, false
        for _, start in ipairs(starts) do own = own or start.binding.id == id end
        if own or not N.ClosedWater(id) then open[#open + 1] = entry end
    end
    N.closedWaterGoals = N.closedWaterGoals + #goals - #open
    return open
end

-- B1: start and target are link points of the same link. Walking along the link between the two points is the route (the
-- piece lies on the checked link; no run to a link end and back). Returns cost, geometric length, edge | nil when the points
-- are not on one link, the link direction forbids the way between them (the search decides then), or the link carries a penalty.
local function DirectOnLink(startBinding, targetBinding, road, penalties)
    if startBinding.type ~= "link" or targetBinding.type ~= "link"
        or startBinding.zone ~= targetBinding.zone or startBinding.link ~= targetBinding.link then
        return nil
    end
    local zone, k = startBinding.zone, startBinding.link
    local t1, t2 = startBinding.t, targetBinding.t
    if t1 == t2 then return 0, 0, nil end
    local direction = zone.ldir[k]
    if t2 > t1 then
        if direction ~= 0 and direction ~= 1 then return nil end      -- u -> v
    elseif direction ~= 0 and direction ~= 2 then
        return nil                                                    -- v -> u
    end
    if penalties then
        local u, v = zone.base + zone.lu[k], zone.base + zone.lv[k]
        if (penalties[u] and penalties[u][v]) or (penalties[v] and penalties[v][u]) then return nil end
    end
    local fraction = abs(t2 - t1) / 256
    local length = Distance3(startBinding.x, startBinding.y, startBinding.z, targetBinding.x, targetBinding.y, targetBinding.z)
    return zone.llen[k] * LinkFactor(zone.lflag[k], road) * fraction, length,
        { zone = zone, link = k, flag = zone.lflag[k], partial = true }
end

-- true when a search from the starts can be told without searching that it cannot reach any of the goals (lists of
-- { binding, ... }, see SideEntries). A pair on one link is never told so: the piece of the link joins it without a waypoint,
-- and on a link walked one way its start only leads to the far end, from which the near end may be out of reach.
local function KnownUnreachable(sets, starts, goals, penalties)
    for _, s in ipairs(starts) do
        for _, t in ipairs(goals) do
            if DirectOnLink(s.binding, t.binding, false, penalties) then return false end
        end
    end
    local startOptions, goalOptions = {}, {}
    for _, entry in ipairs(starts) do
        for _, option in ipairs(Options(entry.binding, false, true)) do startOptions[#startOptions + 1] = option end
    end
    for _, entry in ipairs(goals) do
        for _, option in ipairs(Options(entry.binding, false, false)) do goalOptions[#goalOptions + 1] = option end
    end
    for _, reached in ipairs(sets) do
        local inside = true
        for _, option in ipairs(startOptions) do
            if reached[option.id] == nil then inside = false; break end
        end
        if inside then
            local hit = false
            for _, option in ipairs(goalOptions) do
                if reached[option.id] ~= nil then hit = true; break end
            end
            if not hit then return true end
        end
    end
    return false
end

-- One pass. road = with road factor. starts/goals: lists of { binding, extra } (extra = approach length added to the cost: from the
-- player to the start attachment, from the goal attachment to the target point; 0 without a cost comparison). The search starts
-- from all starts at once (initial cost = extra + part of the link) and ends at the cheapest goal (K). Returns
-- { path = {global IDs}, edges = {link refs}, length = geometric length of the links walked, cost = network cost,
-- total = cost with the approach lengths, startBinding, targetBinding }
-- WowVision: the straight-line estimate with actions. His rule turns the estimate off while any decoded zone has an
-- action (cheap teleports make the straight line too high); the search then expands everything around the start, in
-- every capital with a portal, a tram or a lift. Most actions cost at least the straight line between their two
-- waypoints (lifts, dives, the portals of Zephra's Isle): behind such an action the straight line is still a lower
-- bound. Only a shortcut breaks it: an action into another map (the tram) or one cheaper than its straight line (the
-- portal between Teldrassil and Darnassus; a lift whose cost is rounded below its straight line). A route from a
-- waypoint either takes no shortcut, or walks to the start of its first shortcut (on the waypoint's map) and walks
-- from the end of its last one (on the goals' map) to a goal. So it costs at least
--   hmin x min(straight line to the nearest goal, straight line to the nearest shortcut start + E),
-- E = the straight line from the nearest shortcut end on the goals' map to the nearest goal; on another map than the
-- goals only the second term. Both terms never drop by more than a link or an action costs, so the estimate stays
-- consistent. The action ends of the whole data come from tools/wownav-pack.lua (actions.lua, WVN7ActionEnds: exact
-- positions, before any zone is decoded). Without them, or with goals on two maps, his rule stays.
-- Returns E (math.huge: no shortcut onto the goals' map), the goals' map and the shortcut starts by map
-- ({ [map] = { x, y, z, x, y, z, ... } }), or math.huge, nil when his rule applies.
local function ActionBound(goals, hmin, footOnly)
    local ends = _G.WVN7ActionEnds
    if type(ends) ~= "table" then return math.huge, nil, nil end
    local goalMap
    for _, entry in ipairs(goals) do
        local binding = entry.binding
        local zone = binding.zone or ZoneOf(binding.id)
        local index = zone and N.index[zone.id]
        local map = index and index.mapId
        if map == nil or (goalMap ~= nil and map ~= goalMap) then return math.huge, nil, nil end
        goalMap = map
    end
    if goalMap == nil then return math.huge, nil, nil end
    local nearest, startsByMap = math.huge, {}
    -- a route on foot takes no action
    if not footOnly then
        for _, action in ipairs(ends) do
            local shortcut = action.fromMap ~= action.toMap
                or action.cost < hmin * Distance3(action.fx, action.fy, action.fz, action.tx, action.ty, action.tz)
            if shortcut then
                local list = startsByMap[action.fromMap] or {}
                list[#list + 1], list[#list + 2], list[#list + 3] = action.fx, action.fy, action.fz
                startsByMap[action.fromMap] = list
                if action.toMap == goalMap then
                    for _, entry in ipairs(goals) do
                        local binding = entry.binding
                        local d = Distance3(action.tx, action.ty, action.tz, binding.x, binding.y, binding.z)
                        if d < nearest then nearest = d end
                    end
                end
            end
        end
    end
    return nearest, goalMap, startsByMap
end

-- WowVision, fewest zone changes: the zone of a waypoint (a virtual point: the zone of its link).
local function ZoneIdOf(id)
    if id >= VIRT_BASE then
        local point = N.virt[id]
        return point and point.zone and point.zone.id or nil
    end
    return floor(id / ZONE_BASE)
end
N.ZoneIdOf = ZoneIdOf

-- The number of zone changes along a path of waypoints.
function N.ZoneChanges(path)
    local changes, last = 0, nil
    for _, id in ipairs(path or {}) do
        local zoneId = ZoneIdOf(id)
        if zoneId ~= nil then
            if last ~= nil and zoneId ~= last then changes = changes + 1 end
            last = zoneId
        end
    end
    return changes
end

-- The zones next to each other, in both directions: every seam of the index, and (unless foot-only) every action of the
-- whole data (WVN7ActionEnds) and of the decoded zones. Kept per index and data; nil when an action could be missing
-- (no WVN7ActionEnds for a route that may take actions).
local zoneGraph = { foot = nil, all = nil, index = nil, ends = nil, generation = nil }
local function ZoneGraph(footOnly)
    local ends = _G.WVN7ActionEnds
    if not footOnly and type(ends) ~= "table" then return nil end
    if zoneGraph.index ~= N.index or zoneGraph.ends ~= ends or zoneGraph.generation ~= N.generation then
        zoneGraph.index, zoneGraph.ends, zoneGraph.generation = N.index, ends, N.generation
        zoneGraph.foot, zoneGraph.all = nil, nil
    end
    local key = footOnly and "foot" or "all"
    if zoneGraph[key] then return zoneGraph[key] end
    local graph = {}
    local function join(a, b)
        if a == nil or b == nil or a == b then return end
        graph[a] = graph[a] or {}
        graph[b] = graph[b] or {}
        graph[a][b], graph[b][a] = true, true
    end
    for _, entry in pairs(N.index or {}) do
        for _, seam in ipairs(type(entry.seams) == "table" and entry.seams or {}) do
            join(SeamEndOf(seam, "a").zoneId, SeamEndOf(seam, "b").zoneId)
        end
    end
    if not footOnly then
        for _, action in ipairs(ends) do
            if action.from and action.to then join(floor(action.from / ZONE_BASE), floor(action.to / ZONE_BASE)) end
        end
        for zoneId, zone in pairs(N.zones) do
            for _, list in pairs(zone.actionsFrom or {}) do
                for _, action in ipairs(list) do
                    if action.toNode then join(zoneId, floor(action.toNode / ZONE_BASE)) end
                end
            end
        end
    end
    zoneGraph[key] = graph
    return graph
end

-- The fewest zone changes from each zone to a zone of the goals (breadth first over ZoneGraph, from the goals). Never
-- more than a route needs (the graph holds every way between zones, in both directions), so it stays a lower bound for
-- the search. A zone the graph does not reach gets none (0). Returns { [zoneId] = changes } | nil (no bound).
local function ZoneChangeBound(goals, footOnly)
    local graph = ZoneGraph(footOnly)
    if not graph then return nil end
    local bound, queue = {}, {}
    for _, entry in ipairs(goals) do
        local binding = entry.binding
        local zoneId = binding.zone and binding.zone.id or ZoneIdOf(binding.id)
        if zoneId ~= nil and bound[zoneId] == nil then
            bound[zoneId] = 0
            queue[#queue + 1] = zoneId
        end
    end
    local head = 1
    while head <= #queue do
        local zoneId = queue[head]
        head = head + 1
        for other in pairs(graph[zoneId] or {}) do
            if bound[other] == nil then
                bound[other] = bound[zoneId] + 1
                queue[#queue + 1] = other
            end
        end
    end
    return bound
end

-- WowVision (2026-11-27): the length limit of a safety pass (Pass, danger.limit). The result counts a route's length from the
-- waypoint of its start option to the waypoint of its goal option (targetMap: an end of the goal's link, not the point on it):
-- links with their length, which is never below their straight line (0 of 1.44 million links in six zones), seams and parts of
-- links with their straight line, actions with 0. So what a route still walks from a position is at least the straight line to
-- the nearest goal waypoint when it takes no action, else the straight line to the nearest action start of the position's map
-- (no seam joins two maps) plus the straight line from the nearest action end on a goal waypoint's map to a goal waypoint. The
-- action ends of the whole data (WVN7ActionEnds) count, so a zone decoded during the search changes nothing; on foot no action
-- is taken. Returns fits(x, y, z, starts, budget) -> false when no route from the position walks at most `budget` yd more, and
-- startsOf(zone) -> the action starts of the zone's map (nil: none count). Without WVN7ActionEnds, and not on foot, only the
-- length walked so far counts.
local function LengthBound(targetMap, footOnly)
    local gx, gy, gz, goalMaps, n = {}, {}, {}, {}, 0
    for id in pairs(targetMap) do
        n = n + 1
        gx[n], gy[n], gz[n] = N.Position(id)
        local zone = id >= VIRT_BASE and N.virt[id] and N.virt[id].zone or ZoneOf(id)
        local entry = zone and N.index[zone.id]
        if goalMaps and entry and entry.mapId ~= nil then goalMaps[entry.mapId] = true else goalMaps = nil end
    end
    local anyStart, rest, startsByMap = false, math.huge, {}
    if not footOnly then
        local ends = _G.WVN7ActionEnds
        if type(ends) ~= "table" then
            return function(_, _, _, _, budget) return budget >= 0 end, function() return nil end
        end
        for _, action in ipairs(ends) do
            local list = startsByMap[action.fromMap] or {}
            list[#list + 1], list[#list + 2], list[#list + 3] = action.fx, action.fy, action.fz
            startsByMap[action.fromMap] = list
            anyStart = true
            if goalMaps == nil or goalMaps[action.toMap] then
                for i = 1, n do
                    local d = Distance3(action.tx, action.ty, action.tz, gx[i], gy[i], gz[i])
                    if d < rest then rest = d end
                end
            end
        end
    end
    local all
    local function startsOf(zone)
        if not anyStart or rest == math.huge then return nil end
        local entry = zone and N.index[zone.id]
        local map = entry and entry.mapId
        if map ~= nil then return startsByMap[map] end
        if not all then
            all = {}
            for _, list in pairs(startsByMap) do
                for i = 1, #list do all[#all + 1] = list[i] end
            end
        end
        return all
    end
    local function fits(x, y, z, starts, budget)
        if budget < 0 then return false end
        local b2 = budget * budget
        for i = 1, n do
            local dx, dy, dz = x - gx[i], y - gy[i], z - gz[i]
            if dx * dx + dy * dy + dz * dz <= b2 then return true end
        end
        if not starts then return false end
        local left = budget - rest
        if left < 0 then return false end
        local l2 = left * left
        for i = 1, #starts, 3 do
            local dx, dy, dz = x - starts[i], y - starts[i + 1], z - starts[i + 2]
            if dx * dx + dy * dy + dz * dz <= l2 then return true end
        end
        return false
    end
    return fits, startsOf
end

-- danger (optional, safety pass): { w = cost per yd of danger, excl = spawns of this route that do not count } adds w x danger of the link
-- to the cost of every land link (cost only grows: the straight-line heuristic stays admissible). WowVision (2026-11-26/27): limit = the
-- largest length the caller accepts (a link to a waypoint from which no route fits is not followed: LengthBound); cap = the cost of a
-- route the caller has already (the search stops above it).
-- WowVision, fewest zone changes (N.fewestZoneChanges): every step into another zone costs N.ZONE_CHANGE_COST more, and the
-- estimate adds that cost times the fewest zone changes left (ZoneChangeBound). The result's cost and total are those
-- without it; zoneChanges counts the changes.
local function Pass(starts, goals, road, penalties, footOnly, avoid, danger)
    local targetMap = {}
    for _, entry in ipairs(goals) do
        for _, option in ipairs(Options(entry.binding, road, false)) do
            local list = targetMap[option.id] or {}
            list[#list + 1] = { cost = option.cost + entry.extra, entry = entry }
            targetMap[option.id] = list
        end
    end
    local hmin = road and N.ROAD_FACTOR or 1.0
    -- WowVision, speed: the way a waypoint was reached in two flat tables instead of a new table per improvement (a
    -- search made up to a few hundred thousand of them, and the garbage collector then walked all decoded zones over
    -- and over): previous[id] = the waypoint before it (false at a start), via[id] = the link k of that waypoint's zone,
    -- -k for part of a link up to or from a seam point (4.37; the link lies in the zone of the waypoint before, or of
    -- that virtual point), the action, or false for a seam
    local g, previous, via, startEntry = {}, {}, {}, {}
    -- WowVision, speed (2026-11-26): a safety pass only counts when its route is at most danger.limit yd long (the
    -- caller drops a longer candidate), so it does not follow a link to a waypoint whose length so far plus what any
    -- route from there still walks (LengthBound, 2026-11-27) is longer. glen[id] = the length of the links walked to the
    -- waypoint (seams, actions and partial links count 0: a lower bound, so no candidate that fits is cut). Without a
    -- limit (every other pass) nothing changes. danger.cap: see the loop.
    local limit = danger and danger.limit or nil
    local cap = danger and danger.cap or nil
    local glen = limit and {} or nil
    local fits, startsOf
    if limit then fits, startsOf = LengthBound(targetMap, footOnly) end
    local heap = HeapNew()
    local useStraightLine = N.actionCount == 0   -- cheap teleports make the straight line inadmissible
    -- WowVision, speed: the goals' positions in plain arrays and the estimate from a position, so a waypoint of a zone
    -- is estimated from the zone's own arrays (no N.Position call); the same arithmetic as Distance3 over the goals
    local goalX, goalY, goalZ, goalCount = {}, {}, {}, #goals
    for i, entry in ipairs(goals) do
        local b = entry.binding
        goalX[i], goalY[i], goalZ[i] = b.x, b.y, b.z
    end
    local huge = math.huge
    -- WowVision: the estimate with actions (ActionBound). shortcutEnd: E (huge: no shortcut onto the goals' map);
    -- goalMap: the map of the goals (nil: his rule, no shortcut terms); startsByMap: the shortcut starts by map
    local shortcutEnd, goalMap, startsByMap = ActionBound(goals, hmin, footOnly)
    if goalMap ~= nil then useStraightLine = true end
    -- onGoal: the position lies on the goals' map; starts: the shortcut starts of its map (nil: none)
    local function estimateAt(x, y, z, onGoal, starts)
        local nearest = huge
        if onGoal then
            for i = 1, goalCount do
                local dx, dy, dz = x - goalX[i], y - goalY[i], z - goalZ[i]
                local d = sqrt(dx * dx + dy * dy + dz * dz)
                if d < nearest then nearest = d end
            end
        end
        if starts and shortcutEnd < huge then
            local first = huge
            for i = 1, #starts, 3 do
                local dx, dy, dz = x - starts[i], y - starts[i + 1], z - starts[i + 2]
                local d = sqrt(dx * dx + dy * dy + dz * dz)
                if d < first then first = d end
            end
            if first + shortcutEnd < nearest then nearest = first + shortcutEnd end
        end
        -- no way to the goals' map from here: nothing to estimate (the search still sees everything it reaches)
        if nearest == huge then return 0 end
        return nearest * hmin
    end
    -- per zone: on the goals' map, and the shortcut starts of its map
    local zoneOnGoal, zoneStarts = {}, {}
    local function zoneBound(zone)
        if goalMap == nil or zone == nil then return true, nil end
        local onGoal = zoneOnGoal[zone]
        if onGoal == nil then
            local entry = N.index[zone.id]
            local map = entry and entry.mapId
            onGoal = map == goalMap
            zoneOnGoal[zone], zoneStarts[zone] = onGoal, map ~= nil and startsByMap[map] or false
        end
        return onGoal, zoneStarts[zone] or nil
    end
    -- WowVision, fewest zone changes: the cost of a step into another zone (0 while off) and, per zone, that cost times
    -- the fewest zone changes left to the goals (0 without a bound)
    local zoneCost = N.fewestZoneChanges and N.ZONE_CHANGE_COST or 0
    local changesLeft = zoneCost > 0 and N.zoneChangeEstimate and ZoneChangeBound(goals, footOnly) or nil
    local zoneTerms = {}
    local function zoneTerm(zone)
        if not changesLeft or zone == nil then return 0 end
        local term = zoneTerms[zone]
        if term == nil then
            term = zoneCost * (changesLeft[zone.id] or 0)
            zoneTerms[zone] = term
        end
        return term
    end
    local function crossing(fromZoneId, toZoneId)
        if zoneCost == 0 or fromZoneId == nil or toZoneId == nil or fromZoneId == toZoneId then return 0 end
        return zoneCost
    end
    local function estimate(id)
        local zone
        if id >= VIRT_BASE then
            local point = N.virt[id]
            zone = point and point.zone
        else
            zone = ZoneOf(id)
        end
        local term = zoneTerm(zone)
        if not useStraightLine then return term end
        local onGoal, starts = zoneBound(zone)
        local x, y, z = N.Position(id)
        return estimateAt(x, y, z, onGoal, starts) + term
    end
    -- WowVision, speed: LinkFactor per flag once per pass (the same values, without a call per link)
    local hop = N.HOP_COST
    local factors = {}
    local function factorOf(flag)
        local factor = factors[flag + 1]
        if factor == nil then
            factor = LinkFactor(flag, road)
            factors[flag + 1] = factor
        end
        return factor
    end
    for _, entry in ipairs(starts) do
        for _, option in ipairs(Options(entry.binding, road, true)) do
            local cost = option.cost + entry.extra
            if cost < (g[option.id] or math.huge) then
                g[option.id] = cost
                previous[option.id], via[option.id] = false, false
                startEntry[option.id] = entry
                if glen then glen[option.id] = 0 end
                HeapPush(heap, cost + estimate(option.id), option.id, cost)
            end
        end
    end
    local function RootRank(id)
        while previous[id] do id = previous[id] end
        return startEntry[id].rank
    end
    local bestSum, bestEnd, bestGoal = math.huge, nil, nil
    local direct
    for _, s in ipairs(starts) do
        for _, t in ipairs(goals) do
            local cost, length, edge = DirectOnLink(s.binding, t.binding, road, penalties)
            if cost and cost + s.extra + t.extra < bestSum then
                bestSum = cost + s.extra + t.extra
                direct = { start = s, goal = t, cost = cost, length = length, edge = edge }
            end
        end
    end
    local expansions = 0
    local single = #starts == 1 and #goals == 1       -- one pair: nothing to compare, a tie ends the search
    local function relax(vid, new, from, edge)
        if new < (g[vid] or math.huge) then
            g[vid] = new
            previous[vid], via[vid] = from, edge
            if glen then glen[vid] = glen[from] or 0 end
            HeapPush(heap, new + estimate(vid), vid, new)
        end
    end
    -- 4.37: the virtual link point of a seam end on a link (created on demand, the virtual points are discarded per start)
    local function SeamPoint(zoneId, seamId)
        local other = N.zones[zoneId] or N.LoadZone(zoneId)
        local ok = other and other.seamLinkOk[seamId]
        if not ok then return nil end
        local point = N.LinkpointNode(other, ok.k, ok.t)
        local virtual = N.virt[point]
        if not virtual.seamNodes then
            virtual.seamNodes = {}
            for id, entry in pairs(other.seamLinkOk) do
                if entry.k == ok.k and entry.t == ok.t then
                    entry.seamId = id
                    virtual.seamNodes[#virtual.seamNodes + 1] = { gid = entry.partner, cost = entry.cost, seamId = id, water = entry.water }
                end
            end
        end
        return point
    end
    while true do
        local f, id, cost = HeapPop(heap)
        if not f then break end
        if f > bestSum or (f == bestSum and single) then break end
        -- WowVision (2026-11-27): with the length limit a safety pass whose cheapest route is too long goes on past that
        -- route's cost; the caller already has a route of cost `cap` in this pass's costs, and his pass without the limit
        -- never searched past it, so this one stops there too
        if cap and f > cap then break end
        if cost <= (g[id] or math.huge) then
            expansions = expansions + 1
            -- time slice (N.RouteJob): only inside a job's coroutine, never in a plain N.Route call
            if slicing and expansions % SLICE_CHECK == 0 and slicing.clock() >= slicing.deadline then
                coroutine.yield()
            end
            local atTarget = targetMap[id]
            if atTarget then
                for _, option in ipairs(atTarget) do
                    local total = cost + option.cost
                    -- equal cost: the pair that comes first in the pool order (field-mask choice, then nearest) wins
                    if total < bestSum or (total == bestSum and bestEnd
                        and (option.entry.rank < bestGoal.rank
                            or (option.entry.rank == bestGoal.rank and RootRank(id) < RootRank(bestEnd)))) then
                        bestSum, bestEnd, bestGoal, direct = total, id, option.entry, nil
                    end
                end
            end
            local zone = ZoneOf(id)
            if zone then
                local localId = id - zone.base
                local adj = zone.adj[localId + 1]
                -- WowVision, speed: the zone's arrays, the penalty row and the hostile table (Blocked) looked up once
                -- per waypoint instead of once per link; the same values and the same order
                local base, llen, lflag = zone.base, zone.llen, zone.lflag
                local zx, zy, zz = zone.x, zone.y, zone.z
                local row = penalties and penalties[id]
                local hostile = avoid and zone.hasFactions and HostileTable(zone, avoid.faction) or nil
                local open = avoid and avoid.open
                local lenHere = glen and (glen[id] or 0)
                local lengthStarts = fits and startsOf(zone)
                local onGoal, starts = zoneBound(zone)
                local term = zoneTerm(zone)       -- a link stays in its zone: the same zone term for every link
                -- safe routes (his /vn safety): the danger yards of the zone's links, only in a safety pass (nil otherwise,
                -- so a plain search pays one test per link)
                local zoneDanger = danger and DangerOf(zone) or nil
                local dangerLen = zoneDanger and zoneDanger.len
                for j = 1, #adj, 2 do
                    local v, k = adj[j], adj[j + 1]
                    local new = cost + (llen[k] + hop) * (factors[lflag[k] + 1] or factorOf(lflag[k]))
                    if dangerLen and dangerLen[k] then new = new + danger.w * EdgeDanger(zone, zoneDanger, k, danger.excl) end
                    local vid = base + v
                    if row and row[vid] then new = new + row[vid] end
                    if new < (g[vid] or huge) then
                        local group = hostile and hostile[v + 1]
                        if not (group ~= nil and not open[group]) then
                            local i = v + 1
                            local walked = lenHere and lenHere + llen[k]
                            if not walked or fits(zx[i], zy[i], zz[i], lengthStarts, limit - walked) then
                                g[vid] = new
                                previous[vid], via[vid] = id, k
                                if glen then glen[vid] = walked end
                                HeapPush(heap, new + (useStraightLine and estimateAt(zx[i], zy[i], zz[i], onGoal, starts) or 0)
                                    + term, vid, new)
                            end
                        end
                    end
                end
                local actions = (not footOnly) and zone.actionsFrom[localId] or nil
                if actions then
                    for _, action in ipairs(actions) do
                        local allowed = N.WalkingAction(action) and N.FactionAction(action) and (not N.ActionAllowed or N.ActionAllowed(action))
                        local otherZone = floor(action.toNode / ZONE_BASE)
                        if allowed and not N.zones[otherZone] then N.LoadZone(otherZone) end
                        if allowed and N.zones[otherZone] and not (avoid and Blocked(avoid, action.toNode)) then
                            local new = cost + action.cost + crossing(zone.id, otherZone)
                            if new < (g[action.toNode] or math.huge) then
                                g[action.toNode] = new
                                previous[action.toNode], via[action.toNode] = id, action
                                if glen then glen[action.toNode] = lenHere end
                                HeapPush(heap, new + estimate(action.toNode), action.toNode, new)
                            end
                        end
                    end
                end
                local seamLinks = zone.seamLinkEnds[localId]
                if seamLinks then
                    for _, entry in ipairs(seamLinks) do
                        local k, t = entry.k, entry.t
                        local direction = zone.ldir[k]
                        local length = zone.llen[k] * LinkFactor(zone.lflag[k], road)
                        local atU = zone.lu[k] == localId
                        if (atU and (direction == 0 or direction == 1)) or (not atU and (direction == 0 or direction == 2)) then
                            local point = SeamPoint(zone.id, entry.seamId)
                            if point then
                                relax(point, cost + length * (atU and t or 256 - t) / 256 + crossing(zone.id, ZoneIdOf(point)),
                                    id, -k)
                            end
                        end
                    end
                end
                local seams = zone.seam[localId]
                if seams then
                    for _, seam in ipairs(seams) do
                        if seam.link then
                            local point = SeamPoint(seam.zoneId, seam.seamId)
                            if point then
                                relax(point, cost + seam[2] * (seam.water and N.SWIM_COMFORT or 1)
                                    + crossing(zone.id, ZoneIdOf(point)), id, false)
                            end
                        else
                            local otherZone = floor(seam[1] / ZONE_BASE)
                            if not N.zones[otherZone] then N.LoadZone(otherZone) end
                            if N.zones[otherZone] and not (seam.seamId and N.zones[otherZone].seamBad[seam.seamId])
                                and not (avoid and Blocked(avoid, seam[1])) then
                                local new = cost + seam[2] * (seam.water and N.SWIM_COMFORT or 1) + crossing(zone.id, otherZone)
                                if new < (g[seam[1]] or math.huge) then
                                    g[seam[1]] = new
                                    previous[seam[1]], via[seam[1]] = id, false
                                    if glen then glen[seam[1]] = lenHere end
                                    HeapPush(heap, new + estimate(seam[1]), seam[1], new)
                                end
                            end
                        end
                    end
                end
            end
            local virtual = id >= VIRT_BASE and N.virt[id] or nil
            if virtual and virtual.seamNodes then
                -- a seam end on a link: across the seam, and (if the point was reached over the seam) along the link
                for _, partner in ipairs(virtual.seamNodes) do
                    local otherZone = floor(partner.gid / ZONE_BASE)
                    if not N.zones[otherZone] then N.LoadZone(otherZone) end
                    local oz = N.zones[otherZone]
                    if oz and not oz.seamBad[partner.seamId] and not (avoid and Blocked(avoid, partner.gid)) then
                        relax(partner.gid, cost + partner.cost * (partner.water and N.SWIM_COMFORT or 1)
                            + crossing(virtual.zone and virtual.zone.id, otherZone), id, false)
                    end
                end
                local came = via[id]
                if not (type(came) == "number" and came < 0) then
                    local zoneOfLink, k, t = virtual.zone, virtual.link, virtual.t
                    local direction = zoneOfLink.ldir[k]
                    local length = zoneOfLink.llen[k] * LinkFactor(zoneOfLink.lflag[k], road)
                    if direction == 0 or direction == 2 then      -- point -> u needs the direction v -> u
                        relax(zoneOfLink.base + zoneOfLink.lu[k], cost + length * t / 256, id, -k)
                    end
                    if direction == 0 or direction == 1 then      -- point -> v
                        relax(zoneOfLink.base + zoneOfLink.lv[k], cost + length * (256 - t) / 256, id, -k)
                    end
                end
            end
        end
    end
    if direct then
        return { path = {}, edges = direct.edge and { direct.edge } or {}, length = direct.length, cost = direct.cost,
            total = bestSum, direct = true, startBinding = direct.start.binding, targetBinding = direct.goal.binding,
            expansions = expansions, zoneChanges = 0 }
    end
    if not bestEnd then return nil, expansions, g end
    local path, edges, length = { bestEnd }, {}, 0
    local changes = 0
    local id = bestEnd
    while previous[id] do
        local from, edge = previous[id], via[id]
        local fromZone, toZone = ZoneIdOf(from), ZoneIdOf(id)
        if fromZone ~= nil and toZone ~= nil and fromZone ~= toZone then changes = changes + 1 end
        table.insert(path, 1, from)
        if type(edge) == "table" then
            table.insert(edges, 1, { action = edge })
            length = length + 0
        elseif edge and edge < 0 then
            -- part of a link up to or from a seam point (4.37): the link of the waypoint's zone, or of the virtual point
            local k = -edge
            local zone = ZoneOf(from) or N.virt[from].zone
            table.insert(edges, 1, { zone = zone, link = k, flag = zone.lflag[k], partial = true })
            local ax, ay, az = N.Position(from)
            local bx, by, bz = N.Position(id)
            length = length + Distance3(ax, ay, az, bx, by, bz)
        elseif edge then
            local zone, k = ZoneOf(from), edge
            table.insert(edges, 1, { zone = zone, link = k, flag = zone.lflag[k] })
            length = length + zone.llen[k]
        else
            table.insert(edges, 1, { seam = true })
            -- a seam link counts with the geometric distance of its two ends (its cost may carry the swimming factor)
            local ax, ay, az = N.Position(from)
            local bx, by, bz = N.Position(id)
            length = length + Distance3(ax, ay, az, bx, by, bz)
        end
        id = from
    end
    local first = startEntry[id]       -- the root of the chain is a start option
    -- the cost and total without the cost of the zone changes (the same as without the setting for the same route)
    local sum = bestSum - zoneCost * changes
    return { path = path, edges = edges, length = length, cost = sum - first.extra - bestGoal.extra, total = sum,
        startBinding = first.binding, targetBinding = bestGoal.binding, expansions = expansions, zoneChanges = changes }
end

N.SearchPass = Pass             -- WowVision: tests and measurements

-- Two passes: (a) comfort costs, (b) with the road factor 1/r; (b) wins when its geometric length is at most r x that
-- of (a) (r = 1 + comfort/100, default 1.5; comfort 0 has no pass (b)). Start and target are bindings from N.Bind.
-- The start or target side of a search: the binding alone, or (K) its checked attachments when `pool` (N.CertifiedBindings)
-- holds the binding and offers a choice. Each attachment carries its approach length (binding.airDistance) as extra cost.
local function SideEntries(binding, pool)
    if pool and #pool > 1 then
        for _, member in ipairs(pool) do
            if member.id == binding.id then
                local entries = {}
                for i, other in ipairs(pool) do entries[i] = { binding = other, extra = other.airDistance or 0, rank = i } end
                return entries
            end
        end
    end
    return { { binding = binding, extra = 0, rank = 1 } }
end

local function BindingsOf(entries)
    local list = {}
    for i, entry in ipairs(entries) do list[i] = entry.binding end
    return list
end

-- Two passes: (a) comfort costs, (b) with the road factor 1/r; (b) wins when its geometric length is at most r x that
-- of (a) (r = 1 + comfort/100, default 1.5; comfort 0 has no pass (b)). Start and target are bindings from N.Bind.
-- startPool/targetPool (optional, N.CertifiedBindings): the route runs between the pair of checked attachments with the lowest
-- sum of approach length + network cost + approach length (one search from all starts to all goals); the result names the pair
-- (startBinding, targetBinding). Start and target on one link: the piece of the link between them (B1).
-- WowVision: the key of a search for routeCache: the bindings by id, the pools by their members' ids and approach
-- lengths, the foot-only switch and the penalty table by identity (it is not changed while a job runs).
local function SearchKey(startBinding, targetBinding, penalties, footOnly, startPool, targetPool, points)
    local parts = { tostring(startBinding.id), tostring(targetBinding.id), footOnly and "foot" or "all",
        penalties and tostring(penalties) or "-" }
    for _, pool in ipairs({ startPool or false, targetPool or false }) do
        if pool then
            for _, member in ipairs(pool) do
                parts[#parts + 1] = string.format("%s/%.17g", tostring(member.id), member.airDistance or 0)
            end
        end
        parts[#parts + 1] = "|"
    end
    -- safe routes: the factor and the points whose spawns do not count change the answer (nothing added while off)
    if N.safety > 0 then
        parts[#parts + 1] = string.format("s%.17g", N.safety)
        for _, point in ipairs(points or {}) do
            parts[#parts + 1] = string.format("%.17g/%.17g/%s", point.x, point.y, tostring(point.z))
        end
    end
    -- fewest zone changes: another answer (nothing added while off)
    if N.fewestZoneChanges then parts[#parts + 1] = "z" end
    return table.concat(parts, ":")
end

-- A copy of an answer, so no caller changes what the cache holds.
local function CopyAnswer(result)
    local copy = {}
    for key, value in pairs(result) do copy[key] = value end
    local path, edges = {}, {}
    for i, id in ipairs(result.path) do path[i] = id end
    for i, edge in ipairs(result.edges or {}) do edges[i] = edge end
    copy.path, copy.edges = path, result.edges and edges or nil
    return copy
end

local RouteSearch

-- True when a start and a goal lie on one map (index mapId), or a map is unknown.
local function MapOfBinding(binding)
    local zone = binding.zone or ZoneOf(binding.id)
    local index = zone and N.index[zone.id]
    return index and index.mapId
end

local function SharesMap(starts, goals)
    for _, s in ipairs(starts) do
        local a = MapOfBinding(s.binding)
        for _, t in ipairs(goals) do
            local b = MapOfBinding(t.binding)
            if a == nil or b == nil or a == b then return true end
        end
    end
    return false
end

function N.Route(startBinding, targetBinding, penalties, footOnly, startPool, targetPool, points)
    if not routeCache then
        return RouteSearch(startBinding, targetBinding, penalties, footOnly, startPool, targetPool, points)
    end
    local key = SearchKey(startBinding, targetBinding, penalties, footOnly, startPool, targetPool, points)
    local known = routeCache[key]
    if known then
        N.repeatedSearches = N.repeatedSearches + 1
        if known.result then return CopyAnswer(known.result) end
        return nil, known.reason
    end
    local cache = routeCache
    local result, reason = RouteSearch(startBinding, targetBinding, penalties, footOnly, startPool, targetPool, points)
    cache[key] = { result = result and CopyAnswer(result), reason = reason }
    return result, reason
end

RouteSearch = function(startBinding, targetBinding, penalties, footOnly, startPool, targetPool, points)
    local starts, goals = SideEntries(startBinding, startPool), SideEntries(targetBinding, targetPool)
    -- WowVision: goals in closed water (N.ClosedWater) are never reached
    goals = OpenGoals(starts, goals)
    if #goals == 0 then return nil, "no_route" end
    -- WowVision: only an action changes the map (no seam joins two maps: 0 of 3,042 in data a9bf246); a route on foot
    -- from one map to another has no way, said at once instead of after a search of the whole continent
    if footOnly and not SharesMap(starts, goals) then return nil, "no_route" end
    -- WowVision: inside a job, a plain search that ran out without its target knows every waypoint it reaches; a later
    -- target outside that set, from a start inside it, has no route: the same answer without the whole search again
    -- (the floor check routes every candidate of a band, each a search of the whole continent)
    local sets
    if reachCache then
        local key = footOnly and "foot" or "all"
        sets = reachCache[key] or {}
        reachCache[key] = sets
        if KnownUnreachable(sets, starts, goals, penalties) then
            N.knownMissAnswers = N.knownMissAnswers + 1
            return nil, "no_route"
        end
    end
    local avoid = AvoidanceFor(BindingsOf(starts), BindingsOf(goals))
    local exhausted
    local function passes(avoidance)
        local a, _, reached = Pass(starts, goals, false, penalties, footOnly, avoidance)
        if not a then
            if not avoidance then exhausted = reached end
            return nil
        end
        return a, N.comfort > 0 and Pass(starts, goals, true, penalties, footOnly, avoidance) or nil
    end
    local a, b = passes(avoid)
    local passAvoid = avoid
    if not a and avoid then a, b = passes(nil); passAvoid = nil end    -- Z2: no route without a hostile outpost: through it, never no route
    -- WowVision, fewest zone changes: the rule above the outposts. When the way around them crosses more zone borders
    -- than a way through, the route leads through (and says so, as without a way around)
    if a and passAvoid and N.fewestZoneChanges and (a.zoneChanges or 0) > 0 then
        local through = Pass(starts, goals, false, penalties, footOnly, nil)
        if through and (through.zoneChanges or 0) < a.zoneChanges then
            a = through
            b = N.comfort > 0 and Pass(starts, goals, true, penalties, footOnly, nil) or nil
            passAvoid = nil
        end
    end
    if not a then
        if sets and exhausted then
            sets[#sets + 1] = exhausted
            N.wholeMisses = N.wholeMisses + 1
        end
        return nil, "no_route"
    end
    -- fewest zone changes: a candidate never crosses more zone borders than (a) (the cost already rules that out; the
    -- check keeps the rule above comfort and safety whatever the costs)
    local function fewerOrSameZones(candidate, than)
        return not N.fewestZoneChanges or (candidate.zoneChanges or 0) <= (than.zoneChanges or 0)
    end
    local chosen, pass = a, "a"
    if b and b.length <= N.ROAD_MAX_RATIO * a.length and fewerOrSameZones(b, a) then chosen, pass = b, "b" end
    -- his safe routes (/vn safety): after the choice between (a) and (b), safety passes with the cost of that pass + w x danger
    -- for the weights N.DANGER_WEIGHTS. A candidate counts when its length is at most N.SAFETY_RATIO x that of (a); of the
    -- candidates and the former choice the one with the least danger wins, the shorter on a tie (pass "s"). Never "no route"
    -- because of the safety. Off (0): nothing of this runs.
    local danger, dangerA
    if N.safety > 0 and not a.direct then
        local excl = ExcludedSpawns(starts, goals, points)
        dangerA = RouteDanger(a, excl)
        danger = RouteDanger(chosen, excl)
        if danger > 0 then
            local limit = N.SAFETY_RATIO * a.length
            local road = pass == "b"
            -- WowVision (2026-11-27): the cost of the chosen route without its danger (a safety pass's total holds w x danger)
            local plain = chosen.total
            local zoneCost = N.fewestZoneChanges and N.ZONE_CHANGE_COST or 0
            for _, weight in ipairs(N.DANGER_WEIGHTS) do
                -- the chosen route costs plain + weight x danger in this pass: the cheapest route costs no more (cap).
                -- With fewest zone changes on, the pass also counts the zone changes, which the totals leave out.
                local cap = (plain + weight * danger + zoneCost * (chosen.zoneChanges or 0)) * (1 + 1e-9) + 1e-6
                local candidate = Pass(starts, goals, road, penalties, footOnly, passAvoid,
                    { w = weight, excl = excl, limit = limit, cap = cap })
                if candidate and candidate.length <= limit and fewerOrSameZones(candidate, chosen) then
                    local d = RouteDanger(candidate, excl)
                    if d < danger - 1e-6 or (d <= danger + 1e-6 and candidate.length < chosen.length - 1e-6) then
                        chosen, pass, danger = candidate, "s", d
                        plain = candidate.total - weight * d
                    end
                end
                if danger <= 1e-6 then break end      -- nothing left to avoid
            end
        end
    end
    -- WowVision (2026-12-01): the yards each route really leads near monsters (RouteNearYards), for the player's message
    local near, nearA
    if dangerA ~= nil then
        local excl = ExcludedSpawns(starts, goals, points)
        near, nearA = RouteNearYards(chosen, excl), RouteNearYards(a, excl)
    end
    local from, to = chosen.startBinding, chosen.targetBinding
    local path = {}
    -- virtual link-point attachments at the start and end (steering targets, chapter 7 point 2)
    if from.type == "link" then path[#path + 1] = from.id end
    for _, id in ipairs(chosen.path) do path[#path + 1] = id end
    if to.type == "link" and not (chosen.direct and to.id == from.id) then path[#path + 1] = to.id end
    if avoid and (#starts > 1 or #goals > 1) then avoid = AvoidanceFor({ from }, { to }) or avoid end
    local outpost
    if avoid then
        for _, id in ipairs(path) do
            if Blocked(avoid, id) then outpost = "through"; break end
        end
        if not outpost and avoid.targetInside then outpost = "target" end
    end
    return { path = path, edges = chosen.edges, length = chosen.length, cost = chosen.cost, total = chosen.total, pass = pass,
        lengthA = a.length, lengthB = b and b.length or nil, expansions = chosen.expansions, outpost = outpost,
        danger = danger, dangerA = dangerA, near = near, nearA = nearA, zoneChanges = chosen.zoneChanges or 0,
        startBinding = from, targetBinding = to, direct = chosen.direct }
end

-- Any work that searches routes, in time slices (WowVision): fn runs inside a coroutine, and every N.Route /
-- N.RouteIds it calls yields when the budget of the frame is used up. The caller steps it once per frame:
--   local job = N.Job(fn, ...)
--   local done, a, b = job:Step(budget, clock)   -- clock() in the budget's unit (debugprofilestop: ms)
-- done is true once fn has returned; a and b are then its first two results (or nil, error text). While a job is
-- pending, do not drop zones or virtual points it may use (N.UnloadZone, N.KeepVirtual, N.DiscardVirtual, N.Reset).
function N.Job(fn, ...)
    local args, count = { ... }, select("#", ...)
    local job = { done = false, reach = {}, answers = {} }
    job.thread = coroutine.create(function()
        return fn(unpack(args, 1, count))
    end)
    function job:Step(budget, clock)
        if self.done then return true, self.result, self.reason end
        slicing, reachCache, routeCache = { clock = clock, deadline = clock() + budget }, self.reach, self.answers
        local ok, result, reason = coroutine.resume(self.thread)
        slicing, reachCache, routeCache = nil, nil, nil
        if not ok then
            self.done, self.result, self.reason = true, nil, tostring(result)
        elseif coroutine.status(self.thread) == "dead" then
            self.done, self.result, self.reason = true, result, reason
        end
        return self.done, self.result, self.reason
    end
    return job
end

-- N.Route in time slices (see N.Job).
function N.RouteJob(startBinding, targetBinding, penalties, footOnly)
    return N.Job(N.Route, startBinding, targetBinding, penalties, footOnly)
end

-- Steering targets of a route: the waypoints, except a pure BRANCH point that the route walks through over the
-- two halves of the same split link (chapter 7 point 5).
function N.SteeringTargets(path)
    local result = {}
    local n = #path
    for i = 1, n do
        local id = path[i]
        local skip = false
        if i > 1 and i < n and N.Bits(id) == BIT_BRANCH then
            local a, b = N.BranchPair(id)
            local before, after = path[i - 1], path[i + 1]
            if a and ((before == a and after == b) or (before == b and after == a)) then skip = true end
        end
        if not skip then result[#result + 1] = id end
    end
    return result
end

-- Geometric (3D) length of a waypoint sequence
function N.PathLength(path)
    local sum = 0
    for i = 2, #path do
        local ax, ay, az = N.Position(path[i - 1])
        local bx, by, bz = N.Position(path[i])
        sum = sum + Distance3(ax, ay, az, bx, by, bz)
    end
    return sum
end

-- "Still inside the attachment cell whose attachment is the next waypoint" (chapter 7 point 6): true when a cell above
-- (x, y) has an attachment to targetId (node or link point) whose bit is set for the field of the player. With
-- unknown height all stacked cells count.
function N.AttachmentAtPosition(x, y, z, targetId, opts)
    opts = opts or {}
    local virtual = targetId >= VIRT_BASE and N.virt[targetId] or nil
    if targetId >= VIRT_BASE and (not virtual or virtual.type ~= "linkpoint") then return false end
    local kinds = opts.swimming and { 2 } or { 1, 0 }
    for _, zoneId in ipairs(N.ZonesForPoint(x, y)) do
        local zone = N.zones[zoneId]
        if zone then
            for _, kind in ipairs(kinds) do
                for _, cell in ipairs(CellCandidates(zone, kind, x, y, z)) do
                    local size = zone.cellSize[cell]
                    local fx = min(FIELDS - 1, max(0, floor((x - zone.cellX[cell]) / (size / FIELDS))))
                    local fy = min(FIELDS - 1, max(0, floor((y - zone.cellY[cell]) / (size / FIELDS))))
                    local bit = FIELDS * fy + fx
                    for a = zone.cellStart[cell], zone.cellStart[cell] + zone.cellCount[cell] - 1 do
                        local matches
                        if virtual then
                            matches = virtual.zone == zone and zone.attLink[a] == virtual.link and zone.attT[a] == virtual.t
                        else
                            matches = zone.attNode[a] ~= nil and zone.base + zone.attNode[a] == targetId
                        end
                        if matches and BitSet(zone.attMask[a], bit) then return true, zone, cell end
                    end
                end
            end
        end
    end
    return false
end

-- All node attachments (global IDs) of the cell above (x, y) whose bit is set for the field of the player.
function N.AttachmentsAtPosition(x, y, z, opts)
    opts = opts or {}
    local hit = N.FindCell(x, y, z, { swimming = opts.swimming, radius = 0 })
    local result = {}
    if not hit then return result end
    local zone, cell = hit.zone, hit.cell
    local size = zone.cellSize[cell]
    local fx = min(FIELDS - 1, max(0, floor((x - zone.cellX[cell]) / (size / FIELDS))))
    local fy = min(FIELDS - 1, max(0, floor((y - zone.cellY[cell]) / (size / FIELDS))))
    local bit = FIELDS * fy + fx
    for a = zone.cellStart[cell], zone.cellStart[cell] + zone.cellCount[cell] - 1 do
        if zone.attNode[a] and BitSet(zone.attMask[a], bit) then
            result[#result + 1] = zone.base + zone.attNode[a]
        end
    end
    return result, zone, cell
end

-- G21 (report): memory in kB
function N.MemoryReport()
    return { current = Memory(), zones = N.memory.zones, login = N.memory.login }
end
