local Scan = WowVision.minimapScan

-- The minimap scanner when the game keeps dot names secret: the pure half.
--
-- Since WoW: Forever 1.60.1.70938 (2026-11-13; Retail 12.1.7 the same) the
-- minimap mouseover's text is a secret value: "Minimap mouseover tooltip
-- text for objects such as gathering nodes is now a secret value" (12.1.7
-- PTR notes). Measured 2026-11-13 (/wv mscan sku) and by NodeRadar on
-- 71139: an empty point still reads no line, a point with dots one line
-- (every name under it joined in one secret string). So a point answers
-- "something is here", nothing more: no name to compare, no count. The
-- secret itself can still be spoken (the speech API takes it), which is
-- what a sighted player reads when hovering the dot.
--
-- What the scanner rebuilds from that:
-- - where: the sweep (module.lua) finds each dot's patch by presence alone;
-- - what kind: the sweep runs with one tracking type on at a time (the
--   icon a sighted player sees tells the same); while a gathering spell is
--   on, what shows with every other type off is its node;
-- - which one: a dot is known by its place (Memory below), not its name.

local Presence = {}
Scan.Presence = Presence

-- The name every present dot carries in a secret read, so the sweep's
-- per-name bookkeeping works unchanged. Never shown or spoken.
Scan.PRESENT = "\1present"

-- Tooltip data -> dots, and whether the read was secret. A read with a
-- secret line is one dot named Scan.PRESENT carrying that line's text
-- (secret, to be spoken only); a plain read parses as ever.
function Scan.presenceDots(data, isSecret)
    if type(data) ~= "table" or type(data.lines) ~= "table" then
        return {}, false
    end
    if isSecret ~= nil then
        for _, line in ipairs(data.lines) do
            if line.leftText ~= nil and isSecret(line.leftText) then
                return { { name = Scan.PRESENT, text = line.leftText } }, true
            end
        end
    end
    return Scan.parseMouseover(data, isSecret), false
end

-- Dot sizes are fixed by kind of icon, in minimap units at full size
-- (the dots keep their size when the minimap shrinks). Measured with /wv
-- mscan sizes, 2026-12-14 Stormwind, Forever 71346: two mailboxes and a
-- dot shown whatever tracking is on 18.8 by 18.8 units each, a trainer
-- 24.1 by 24.8; Minimap:SetIconScale (1, 0.5, 0.25) changed none of them.
-- (2026-11-10: about 9 units each way.) A dot answers within HEAR_MIN to
-- HEAR_MAX units of its middle.
Presence.HEAR_MIN = 9
Presence.HEAR_MAX = 13
-- The largest one dot measured, across.
Presence.DOT_ACROSS = 25

-- Cells of a sweep (minimap at scale, a question every step full-size
-- units) that one dot of the largest size lights.
function Presence.expectedCells(scale, step)
    local r = Presence.DOT_ACROSS / (2 * scale) + step / 2
    return math.pi * r * r / (step * step)
end

-- How many dots one patch holds when no read can count them: one until it
-- is clearly larger than the largest single dot (SPLIT_FACTOR times), else
-- its size over one dot's. No learning: an estimate from the patches of
-- one sweep split 2 mailboxes into 4 (2026-11-10) and a repair group into
-- 6 (2026-12-14). A patch of 30 to 36 points of the half-size sweep
-- (repair, 2026-12-14) is several dots: no answer at its middle.
Presence.SPLIT_FACTOR = 1.8

function Presence.dotsInPatch(comp, scale, step)
    local one = Presence.expectedCells(scale, step)
    if comp.size < Presence.SPLIT_FACTOR * one then
        return 1
    end
    return math.max(2, math.floor(comp.size / one + 0.5))
end

local function distanceSq(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return dx * dx + dy * dy
end

-- True when the offset (x, y) lies within radius of one of the points
-- ({ x, y } list, minimap units).
function Presence.nearAnyOffset(x, y, points, radius)
    for _, p in ipairs(points or {}) do
        if distanceSq(x, y, p.x, p.y) <= radius * radius then
            return true
        end
    end
    return false
end

-- A patch of a sweep (cells every step units) beside the dots to ignore
-- (offsets { x, y }, the ones every pass shows): the ignore points that
-- lie in it (a cell within one step), and whether it also answers further
-- out than one such dot could (reach, plus half a step): then another dot
-- touches it and the two merged (2026-12-14: a mailbox beside a dot every
-- pass showed was dropped with it).
function Presence.ignoredIn(comp, step, ignore, reach)
    local inside = {}
    for _, p in ipairs(ignore or {}) do
        for _, c in ipairs(comp.cells) do
            if distanceSq(c.ix * step, c.iy * step, p.x, p.y) <= step * step then
                tinsert(inside, p)
                break
            end
        end
    end
    if #inside == 0 then
        return inside, false
    end
    local limit = reach + step / 2
    for _, c in ipairs(comp.cells) do
        if not Presence.nearAnyOffset(c.ix * step, c.iy * step, inside, limit) then
            return inside, true
        end
    end
    return inside, false
end

-- Spots ({ x, y } lists) without the one nearest each ignore point, when
-- that one lies within maxDistance (it is the dot to ignore).
function Presence.withoutIgnored(spots, ignore, maxDistance)
    local dropped = {}
    for _, p in ipairs(ignore or {}) do
        local best, bestD = nil, maxDistance * maxDistance
        for i, s in ipairs(spots) do
            local d = distanceSq(s[1], s[2], p.x, p.y)
            if not dropped[i] and d <= bestD then
                best, bestD = i, d
            end
        end
        if best ~= nil then
            dropped[best] = true
        end
    end
    local out = {}
    for i, s in ipairs(spots) do
        if not dropped[i] then
            tinsert(out, s)
        end
    end
    return out
end

-- True when (wx, wy) lies within radius yards of one of the points
-- ({ wx, wy } list): a group member's own dot answers like any other.
function Presence.nearAny(wx, wy, points, radius)
    for _, p in ipairs(points or {}) do
        if distanceSq(wx, wy, p.wx, p.wy) <= radius * radius then
            return true
        end
    end
    return false
end

-- ---- the walking memory by place ----
-- Each dot the walking rounds found, kept by its world place. A found
-- place of the same kind within the match distance (Scan.Walk.matchFor:
-- wider far out, where places are less sure) of a remembered dot is that
-- dot; pairs are taken closest first, each dot and each place once. A
-- place matching none is new. A remembered dot is gone after GONE_SWEEPS
-- rounds in a row that did not find it while it lay well inside the view
-- (a herb picked). A dot the player walked away from stays remembered for
-- the session (user 2026-12-14: walking a herb route in and out of range,
-- a known herb must stay known and only a new one be spoken): it is not
-- judged while beyond MARGIN yards past the largest view radius it was
-- seen with (reach), and is asked at its place again once back in view.
-- Only a dot more than FORGET yards away, or on another continent, is left
-- (forgotten). The view radius jumping in a city (150 and 233 yards) thus
-- neither forgets a dot nor announces it again.
--
-- The rim: the minimap pins some dots to its edge while the real one lies
-- further out (2026-12-14 Stormwind: a mailbox read 171 and 172 yards
-- south-west from two spots 75 yards apart). Such a place says where, not
-- how far. A place beyond RIM_SHARE of the view radius is a rim place: it
-- matches a rim dot of its kind by direction (within RIM_ANGLE degrees),
-- and so does a remembered dot that is leaving view (beyond LEAVING_SHARE)
-- and stays drawn at the edge. A rim dot found again inside the view
-- (beyond ARRIVING_SHARE, in its direction) has arrived: it gets its real
-- place (inRange). A rim dot missing GONE_SWEEPS rounds is dropped
-- silently (left): its distance was never known.

local Memory = {}
Memory.__index = Memory
Presence.Memory = Memory

Memory.GONE_SWEEPS = 3
Memory.INNER = 15
Memory.MARGIN = 25
Memory.FORGET = 1500
-- A dot is judged missing only this far in (share of the view radius):
-- out to the rim the city's minimap drops dots now and then (2026-12-14:
-- mailboxes 210 yards out went "gone" and were announced again).
Memory.JUDGE_SHARE = 0.75
Memory.RIM_SHARE = 0.9
Memory.RIM_ANGLE = 20
Memory.LEAVING_SHARE = 0.8
Memory.ARRIVING_SHARE = 0.6
-- Direction matches sort after every place match.
local DIRECTION_COST = 100000

function Memory.new()
    return setmetatable({ dots = {}, nextId = 1 }, Memory)
end

-- Degrees from the player to a point (any fixed frame; only differences
-- count).
local function bearing(px, py, wx, wy)
    return math.deg(math.atan2(wy - py, wx - px))
end

local function angleBetween(a, b)
    local d = (a - b) % 360
    if d > 180 then
        d = 360 - d
    end
    return d
end
Presence.angleBetween = angleBetween

-- True when a place this far lies at the minimap's rim.
function Memory.isRim(distance, radius)
    return distance > radius * Memory.RIM_SHARE
end

-- found: list of { wx, wy, match, category? } (match: yards); player px,
-- py, continent; radius: the view radius of this round. Each place gets
-- distance and rim. opts (optional):
-- - partial: the round swept only the band; nothing counts as missing in
--   it (a known dot behind is only asked at its place, and the city's
--   minimap drops dots now and then: missing counts in whole rounds);
-- - judged: set of the kinds this round asked about (nil: every kind). A
--   dot of another kind (a scan sorts every kind, a walking round only the
--   player's own tracking) is neither missing nor left by distance: 2026-
--   12-14 a repairer the scan found was "gone" while repair tracking was
--   off;
-- - frozen: nothing counts as missing this round (the minimap's small
--   scale hides parts of a city: a trainer went "gone" in Stormwind and
--   came back "new" at the same place two minutes later).
-- Returns { new = found places matching no dot, matched = { { dot, place } },
-- inRange = rim dots found inside the view now, gone = dots dropped as
-- missing, left = dots dropped as out of range (rim dots too) }.
function Memory:update(found, px, py, continent, radius, opts)
    opts = opts or {}
    local partial, judged, frozen = opts.partial, opts.judged, opts.frozen
    local out = { new = {}, matched = {}, inRange = {}, gone = {}, left = {}, recategorized = {} }
    for _, place in ipairs(found) do
        place.distance = math.sqrt(distanceSq(place.wx, place.wy, px, py))
        place.rim = Memory.isRim(place.distance, radius)
        place.bearing = bearing(px, py, place.wx, place.wy)
    end
    for _, dot in ipairs(self.dots) do
        dot.distance = math.sqrt(distanceSq(dot.wx, dot.wy, px, py))
        dot.bearing = bearing(px, py, dot.wx, dot.wy)
    end
    local candidates = {}
    for pi, place in ipairs(found) do
        for di, dot in ipairs(self.dots) do
            -- A place shown whatever tracking is on (baseline) is the dot at
            -- its spot whatever kind that was sorted as: a dot that came into
            -- range mid-round was sorted by the pass that met it first.
            if dot.continent == continent
                and (place.category == nil or dot.category == nil or place.category == dot.category or place.baseline)
            then
                local cost = nil
                local angle = angleBetween(place.bearing, dot.bearing)
                if not place.rim and not dot.rim then
                    local match = math.max(place.match or Scan.Walk.MATCH, dot.match or 0)
                    local d = distanceSq(place.wx, place.wy, dot.wx, dot.wy)
                    if d <= match * match then
                        cost = math.sqrt(d)
                    end
                elseif place.rim then
                    if (dot.rim or dot.distance >= radius * Memory.LEAVING_SHARE) and angle <= Memory.RIM_ANGLE then
                        cost = DIRECTION_COST + angle
                    end
                elseif place.distance >= radius * Memory.ARRIVING_SHARE and angle <= Memory.RIM_ANGLE then
                    cost = DIRECTION_COST + angle
                end
                if cost ~= nil then
                    tinsert(candidates, { pi = pi, di = di, cost = cost })
                end
            end
        end
    end
    table.sort(candidates, function(a, b)
        if a.cost ~= b.cost then
            return a.cost < b.cost
        end
        if a.pi ~= b.pi then
            return a.pi < b.pi
        end
        return a.di < b.di
    end)
    local placeTaken, dotTaken = {}, {}
    for _, c in ipairs(candidates) do
        if not placeTaken[c.pi] and not dotTaken[c.di] then
            placeTaken[c.pi], dotTaken[c.di] = true, true
            local dot, place = self.dots[c.di], found[c.pi]
            dot.missing = 0
            if place.category ~= nil and dot.category ~= place.category then
                dot.category = place.category
                dot.name = place.label or dot.name
                tinsert(out.recategorized, dot)
            end
            if not place.rim then
                if dot.rim then
                    dot.rim = false
                    tinsert(out.inRange, dot)
                end
                dot.wx, dot.wy, dot.match = place.wx, place.wy, place.match
                dot.reach = math.max(dot.reach or radius, radius)
            elseif dot.rim or dot.distance > (dot.reach or radius) + Memory.MARGIN then
                -- Pinned to the edge: only its direction is known.
                dot.rim = true
                dot.wx, dot.wy, dot.match = place.wx, place.wy, place.match
            end
            tinsert(out.matched, { dot = dot, place = place })
        end
    end
    for pi, place in ipairs(found) do
        if not placeTaken[pi] then
            tinsert(out.new, place)
        end
    end
    local kept = {}
    for di, dot in ipairs(self.dots) do
        local keep = true
        local asked = judged == nil or judged[dot.category] == true
        if not dotTaken[di] then
            if dot.continent ~= continent then
                keep = false
                tinsert(out.left, dot)
            elseif dot.rim then
                dot.missing = (dot.missing or 0) + ((partial or frozen or not asked) and 0 or 1)
                if dot.missing >= Memory.GONE_SWEEPS then
                    keep = false
                    tinsert(out.left, dot)
                end
            else
                local d = dot.distance
                dot.reach = math.max(dot.reach or radius, radius)
                if d > Memory.FORGET then
                    keep = false
                    tinsert(out.left, dot)
                elseif d > dot.reach + Memory.MARGIN then
                    -- Out of range: kept, not judged.
                    dot.missing = 0
                elseif d <= radius * Memory.JUDGE_SHARE and asked and not frozen and not partial then
                    dot.missing = (dot.missing or 0) + 1
                    if dot.missing >= Memory.GONE_SWEEPS then
                        keep = false
                        tinsert(out.gone, dot)
                    end
                end
            end
        end
        if keep then
            tinsert(kept, dot)
        end
    end
    self.dots = kept
    return out
end

-- Remembers a new dot at place (a rim place stays a rim dot) with its
-- kind; returns it.
function Memory:add(place, continent, radius, fields)
    local dot = {
        id = self.nextId,
        wx = place.wx,
        wy = place.wy,
        match = place.match,
        continent = continent,
        reach = radius,
        missing = 0,
        rim = place.rim == true,
    }
    self.nextId = self.nextId + 1
    for key, value in pairs(fields or {}) do
        dot[key] = value
    end
    tinsert(self.dots, dot)
    return dot
end

-- The remembered dots of one kind with a real place (not at the rim) on
-- the continent within radius yards of (px, py).
function Memory:placedWithin(px, py, continent, radius, category)
    local out = {}
    for _, dot in ipairs(self.dots) do
        if dot.continent == continent and not dot.rim and dot.category == category
            and distanceSq(dot.wx, dot.wy, px, py) <= radius * radius
        then
            tinsert(out, dot)
        end
    end
    return out
end

-- True when a rim dot of the kind lies toward (wx, wy) as seen from the
-- player (within RIM_ANGLE degrees).
function Memory:rimToward(px, py, continent, wx, wy, category)
    local want = bearing(px, py, wx, wy)
    for _, dot in ipairs(self.dots) do
        if dot.rim and dot.continent == continent and dot.category == category
            and angleBetween(bearing(px, py, dot.wx, dot.wy), want) <= Memory.RIM_ANGLE
        then
            return true
        end
    end
    return false
end

-- The remembered dot nearest (wx, wy) on the continent, of one kind
-- (nil: any): dot, distance.
function Memory:nearest(wx, wy, continent, category)
    local best, bestD = nil, nil
    for _, dot in ipairs(self.dots) do
        if dot.continent == continent and (category == nil or dot.category == category) then
            local d = math.sqrt(distanceSq(dot.wx, dot.wy, wx, wy))
            if bestD == nil or d < bestD then
                best, bestD = dot, d
            end
        end
    end
    return best, bestD
end

-- Forgets the dots that stand for the list entry with this id (a scan
-- found it gone).
function Memory:forgetEntry(entryId)
    if entryId == nil then
        return
    end
    local kept = {}
    for _, dot in ipairs(self.dots) do
        if dot.entryId ~= entryId then
            tinsert(kept, dot)
        end
    end
    self.dots = kept
end

-- One line per remembered dot, nearest first, for /wv mscan walk: its
-- kind, where it is (a rim dot: only the direction), rounds missing and
-- the largest view radius it was seen with.
function Memory:describe(px, py, continent)
    local list = {}
    for _, dot in ipairs(self.dots) do
        local d = px ~= nil and dot.continent == continent and math.sqrt(distanceSq(dot.wx, dot.wy, px, py)) or nil
        tinsert(list, { dot = dot, d = d })
    end
    table.sort(list, function(a, b)
        return (a.d or math.huge) < (b.d or math.huge)
    end)
    local lines = {}
    for _, item in ipairs(list) do
        local dot = item.dot
        local where
        if item.d == nil then
            where = "elsewhere"
        elseif dot.rim then
            where = "at the rim, " .. Scan.fromPlayer(px, py, dot.wx, dot.wy):match("%S+ yd (.*)") .. " (distance not known)"
        else
            where = Scan.fromPlayer(px, py, dot.wx, dot.wy)
        end
        tinsert(lines, string.format(
            "%s: %s; missing %d rounds, reach %.0f yd%s",
            tostring(dot.name or dot.category),
            where,
            dot.missing or 0,
            dot.reach or 0,
            dot.entryId ~= nil and "" or ", no list entry"
        ))
    end
    return lines
end

function Memory:clear()
    self.dots = {}
end

-- ---- the walking round's band ----
-- Things come into view at the rim, mostly where the player walks. A
-- round sweeps the outer band of the minimap on that side; known dots are
-- asked at their place instead (one question each), and every FULL_EVERY
-- rounds, after a turn or without a walking direction, the whole minimap
-- is swept (a herb respawning inside the view, an NPC walking in).
Presence.BAND_SHARE = 0.35
Presence.FULL_EVERY = 4
Presence.TURN_DEGREES = 45
-- Cells behind the walking direction down to this cosine still count.
Presence.FRONT_COS = -0.3

-- True when an offset cell (x, y, full-size units) lies in the band:
-- beyond (1 - BAND_SHARE) of the radius and toward dirX, dirY (offset
-- frame, any length).
function Presence.inBand(x, y, radius, dirX, dirY)
    local r = math.sqrt(x * x + y * y)
    if r < radius * (1 - Presence.BAND_SHARE) then
        return false
    end
    local len = math.sqrt(dirX * dirX + dirY * dirY)
    if len == 0 or r == 0 then
        return true
    end
    return (x * dirX + y * dirY) / (r * len) >= Presence.FRONT_COS
end

-- Whether this round sweeps the whole minimap: round number (1 on),
-- walking heading now and at the last full sweep (degrees, nil unknown).
function Presence.fullRound(round, heading, lastFullHeading)
    if heading == nil or lastFullHeading == nil then
        return true
    end
    if (round - 1) % Presence.FULL_EVERY == 0 then
        return true
    end
    return angleBetween(heading, lastFullHeading) > Presence.TURN_DEGREES
end
