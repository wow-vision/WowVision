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
            -- Secret first: a secret is never compared, not even with nil.
            if isSecret(line.leftText) then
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

-- A patch is also counted by its length: one dot lights cells over at
-- most DOT_ALONE / scale units (the largest single dot measured, a
-- trainer 22.6 units, 2026-12-15), and each dot more in a row adds about
-- DOT_SMALL (18.8, quest giver, mailbox and most kinds): 2026-12-15
-- Booty Bay, three quest givers in a row made one patch 55 by 19 units at
-- full size, counted one dot by its area.
Presence.DOT_ALONE = 22.6
Presence.DOT_SMALL = 18.8

function Presence.dotsInLength(comp, scale, step)
    if comp.minX == nil then
        return 1
    end
    local span = math.max(comp.maxX - comp.minX, comp.maxY - comp.minY) * step
    local one = math.floor(Presence.DOT_ALONE / scale / step) * step
    if span <= one then
        return 1
    end
    return 1 + math.ceil((span - one) / Presence.DOT_SMALL)
end

function Presence.dotsInPatch(comp, scale, step)
    local byLength = Presence.dotsInLength(comp, scale, step)
    local one = Presence.expectedCells(scale, step)
    if comp.size < Presence.SPLIT_FACTOR * one then
        return byLength
    end
    return math.max(2, math.floor(comp.size / one + 0.5), byLength)
end

local distanceSq = Scan.distanceSq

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

-- Full-size units around a dot to ignore that the presence check
-- (anyBeyond) leaves unasked on a minimap at scale. The dot answers
-- within HEAR_MAX / scale there; IGNORE_SLACK more covers a place a few
-- units off and an icon larger than the ones measured, both grown with
-- the scale like the dot. The margin was a fixed 2 units, a fraction of
-- a pixel on the small scales: 2026-12-15 the check heard the dot to
-- ignore in nearly every pass (Booty Bay, a quest giver 15 yards away;
-- a 73 s scan, every kind swept).
Presence.IGNORE_SLACK = 4

function Presence.ignoreRadius(scale)
    return (Presence.HEAR_MAX + Presence.IGNORE_SLACK) / scale
end

-- A known place asked on the full-size minimap (PLACE_SCALE): a dot
-- answers within HEAR_MIN to HEAR_MAX units there, so a neighbour 20 units
-- away stays quiet (2026-12-15 Booty Bay: asked on the half-size minimap,
-- where a dot answers twice as far, a banker and an auctioneer heard the
-- quest giver beside them and were taken for quest givers). A place a few
-- units off is asked again PLACE_RING units to each side when the point
-- itself is empty.
Presence.PLACE_SCALE = 1
Presence.PLACE_RING = 6

-- ask(ox, oy) -> dots there; the dots at (x, y), else at the first of the
-- four points around it that answers ({} when none does). ring: units to
-- each side (PLACE_RING when nil).
function Presence.askAround(ask, x, y, ring)
    local dots = ask(x, y)
    if #dots > 0 then
        return dots
    end
    local r = ring or Presence.PLACE_RING
    for _, d in ipairs({ { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } }) do
        dots = ask(x + d[1], y + d[2])
        if #dots > 0 then
            return dots
        end
    end
    return dots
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
-- place of the same kind within the match distance (Scan.matchFor:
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
--
-- Kinds that stay put (staysPut: mailboxes and the town NPCs, not quest
-- givers, gathering nodes or the dots shown whatever tracking is on) are
-- judged missing only within STAY_NEAR yards of the player, and a scan
-- drops one only after STAY_SCANS scans in a row near it that did not
-- find it. Far away such a dot often does not answer (levels, stacked
-- floors: 2026-12-15 Booty Bay, the north-east auctioneer from the bank)
-- and the user keeps it for the session (2026-12-16); nothing is kept
-- beyond a reload. Left by distance or continent, its list entry stays.

-- Yards: a remembered place of a kind that stays put is judged only this
-- close.
Presence.STAY_NEAR = 50
-- Scans in a row near it that must miss a place that stays put.
Presence.STAY_SCANS = 2
-- Yards: a dot this close to the player does not answer (under the
-- player's arrow: 2026-12-16 Booty Bay, the bank mailbox 0.6 yards off
-- and the flight master 1.6 and 2.6 yards off were not found, the flight
-- master 4 yards off was). Such a remembered place is not judged.
Presence.UNDER_ARROW = 4

-- True for a kind whose places do not move (mailboxes, bankers,
-- trainers...): kept while far, see above.
function Presence.staysPut(category)
    return type(category) == "string"
        and category ~= "questGiver"
        and category ~= "unsorted"
        and category ~= "poi"
        and category:sub(1, 6) ~= "spell:"
end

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
-- - indoors: the round ran indoors (the game's IsIndoors); a dot found
--   the other way (dot.indoors) is not judged: the minimap shows a dot
--   only while the player is indoors or outdoors as the dot is (2026-12-15
--   Stormwind, see Store:dropExcept), unless it was seen both ways
--   (dot.seenBoth, Store:upsert);
-- - watch(dot): true for a dot asked at its place this round whatever
--   the round swept (the one the player is led to): it counts as missing
--   in a band round too, so a node someone else gathered goes gone in
--   GONE_SWEEPS rounds, not GONE_SWEEPS whole ones;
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
                    local match = math.max(place.match or Scan.MATCH, dot.match or 0)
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
        local asked = (judged == nil or judged[dot.category] == true)
            and ((dot.indoors == true) == (opts.indoors == true) or dot.seenBoth == true)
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
                elseif d <= radius * Memory.JUDGE_SHARE and asked and not frozen
                    and d > Presence.UNDER_ARROW
                    and (not Presence.staysPut(dot.category) or d <= Presence.STAY_NEAR)
                    and (not partial or (opts.watch ~= nil and opts.watch(dot)))
                then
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
-- the continent within radius yards of (px, py); with indoors given, only
-- the ones found that way or seen both ways (the others do not show now).
function Memory:placedWithin(px, py, continent, radius, category, indoors)
    local out = {}
    for _, dot in ipairs(self.dots) do
        if dot.continent == continent and not dot.rim and dot.category == category
            and (indoors == nil or (dot.indoors == true) == indoors or dot.seenBoth == true)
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

-- ---- the walking round's whole rounds ----
-- Every round checks the whole minimap and sweeps only where it heard a
-- dot (Presence.descend, Presence.nearSpots). Missing dots still count
-- only in whole rounds: every FULL_EVERY rounds, after a turn or without
-- a walking direction (the city's minimap drops dots now and then; a
-- shorter count announced them gone and new again, 2026-12-14).
Presence.FULL_EVERY = 4
Presence.TURN_DEGREES = 45

-- Whether this round counts missing dots: round number (1 on), walking
-- heading now and at the last whole round (degrees, nil unknown).
function Presence.fullRound(round, heading, lastFullHeading)
    if heading == nil or lastFullHeading == nil then
        return true
    end
    if (round - 1) % Presence.FULL_EVERY == 0 then
        return true
    end
    return angleBetween(heading, lastFullHeading) > Presence.TURN_DEGREES
end

-- The world place a guidance leads to: the last of its waypoints ({ x, y }
-- list, the navigation's path), nil without any.
function Presence.pathGoal(waypoints)
    local last = waypoints ~= nil and waypoints[#waypoints] or nil
    if last == nil or last.x == nil or last.y == nil then
        return nil
    end
    return last.x, last.y
end

-- ---- the passes and their places ----

-- Yards around a group member whose own dot answers like any other.
Presence.GROUP_RADIUS = 12
-- Yards: a dot found again by a later pass (an NPC under two types, a
-- vendor who repairs) is the one already found. A sweep places most dots
-- within about 3 yards; at 8 an auctioneer 7.6 yards from a banker was
-- taken for the banker and the banker never kept (simulated from the
-- 2026-12-15 20:56 Booty Bay test, where the two stood 8.1 yards apart).
Presence.SAME_DOT = 5

-- True when two places of different kinds are two dots however close:
-- each put down by its own kind's sweep (exact: only that kind showed),
-- or one of them a mailbox (an object is never also an NPC). Both are
-- placed up to about 3 yards off, so a mailbox and an auctioneer 7.4
-- yards apart came out 3.7 yards apart and the mailbox was dropped
-- (simulated from WowNav's Booty Bay positions, 2026-12-16).
function Presence.twoDots(a, b)
    if a.category == nil or b.category == nil or a.category == b.category then
        return false
    end
    if a.baseline or b.baseline then
        return false
    end
    return (a.exact and b.exact) or a.category == "mailboxes" or b.category == "mailboxes"
end
-- Yards: a place one kind's own sweep put down (place.exact: only that
-- kind shows, each dot placed to a few yards) is the same as another of
-- its kind this close only. With the match for the distance (25 to 60
-- yards) a repairer 30 yards from another was dropped (2026-12-15 21:27
-- Booty Bay, simulated the same).
Presence.SAME_KIND_EXACT = 10
-- Yards: a place this close to a dot shown whatever tracking is on is
-- that dot. It was the match for the distance (25 to 60 yards) while such
-- dots were placed up to 26 yards off (merged on the half-size sweep);
-- since the scan sweeps round heard spots at 0.8 size they land within 5
-- yards, and the wide match hid a repairer 55 yards from one (simulated
-- Booty Bay, 2026-12-15).
Presence.BASELINE_SAME = 20

-- The kinds a pass can sort: the sorted filters (Scan.FILTER_CATEGORY,
-- Scan.QUEST_FILTER_FLAG) without town arrows (POI: they ride the rim at a
-- fixed distance and their names are secret now). Quest areas stay off:
-- they answered 275 of 593 points (2026-11-13). activeOnly: only the ones
-- the player has on.
function Presence.kindFilters(filters, activeOnly)
    local sortable = {}
    for _, t in ipairs(filters) do
        if (Scan.FILTER_CATEGORY[t.filter] ~= nil and t.filter ~= "POI") or Scan.QUEST_FILTER_FLAG[t.filter] ~= nil then
            if not activeOnly or t.active then
                tinsert(sortable, t)
            end
        end
    end
    return sortable
end

-- The passes, one kind each: every filter off first, then each filter
-- alone. Some dots show whatever tracking is on (2026-12-14 Stormwind: one
-- answered in all 18 passes of a scan, and the walking check called it an
-- innkeeper): quest givers, and others such as the ley lines a Skyborne
-- character always sees (2026-12-15: called quest givers on a flight);
-- with a tracking spell on, its dots too. The first pass finds them
-- (baseline): the active tracking spell's kind (the others then stand
-- among its dots; no name can split them), else unsorted: presence cannot
-- tell a quest giver from a ley line, the game's own name, spoken, says
-- what each is (user 2026-12-15). The filter passes leave them out. A
-- pass: { category, label (what lists and speech call its dots), log?
-- (the filter's name), flag?, baseline?, on? (filter index -> true) }.
-- Second result: category -> label of the tracking spells.
function Presence.kindPasses(sortable, spells, gatheringNames, locale, questGiverLabel, unsortedLabel)
    local kinds = Scan.gatheringKinds(spells, gatheringNames, locale)
    local labels = {}
    for _, kind in ipairs(kinds) do
        labels[kind.category] = kind.label
    end
    -- Another tracking spell on (hunter tracking): its dots show in the
    -- first pass too, so they are that spell's kind, named by the game.
    local other = nil
    for _, t in ipairs(spells) do
        if t.active and t.spellID ~= nil then
            other = t
            break
        end
    end
    local passes = {}
    if kinds[1] ~= nil then
        tinsert(passes, { category = kinds[1].category, label = kinds[1].label, baseline = true })
    elseif other ~= nil then
        local category = "spell:" .. tostring(other.spellID)
        labels[category] = other.name
        tinsert(passes, { category = category, label = other.name, baseline = true })
    else
        tinsert(passes, { category = "unsorted", label = unsortedLabel, baseline = true })
    end
    for _, t in ipairs(sortable) do
        local category = Scan.FILTER_CATEGORY[t.filter] or "questGiver"
        -- Quest filters (low level quests) find quest givers, flagged.
        tinsert(passes, {
            category = category,
            label = category == "questGiver" and questGiverLabel or t.name,
            log = t.name,
            flag = Scan.QUEST_FILTER_FLAG[t.filter],
            on = { [t.index] = true },
        })
    end
    return passes, labels
end

-- The filter indexes a list of passes switches on together (index -> true).
function Presence.filtersOn(list)
    local on = {}
    for _, pass in ipairs(list) do
        for index in pairs(pass.on or {}) do
            on[index] = true
        end
    end
    return on
end

-- The passes after the first (the baseline).
function Presence.laterPasses(passes)
    local out = {}
    for i = 2, #passes do
        tinsert(out, passes[i])
    end
    return out
end

-- A list in two halves, the first the larger, for checking kinds in
-- groups: a group that shows nothing is done with one check, one that does
-- is halved again down to single kinds (2026-12-15 Booty Bay: 13 empty
-- kinds took 1.3 s each).
function Presence.halves(list)
    local a, b = {}, {}
    local cut = math.ceil(#list / 2)
    for i, item in ipairs(list) do
        tinsert(i <= cut and a or b, item)
    end
    return a, b
end

-- The presence check's first points (anyBeyond): squares of size units
-- covering the minimap (radius, full-size units), { x, y, size }.
function Presence.probeCells(radius, size)
    local cells = {}
    local n = math.ceil(radius / size)
    for iy = -n, n do
        for ix = -n, n do
            local x, y = ix * size, iy * size
            if math.sqrt(x * x + y * y) <= radius + size * 0.71 then
                tinsert(cells, { x = x, y = y, size = size })
            end
        end
    end
    return cells
end

-- A probe square's four quarters, asked at twice the scale next.
function Presence.quarters(cell)
    local h = cell.size / 4
    local out = {}
    for _, d in ipairs({ { -h, -h }, { h, -h }, { -h, h }, { h, h } }) do
        tinsert(out, { x = cell.x + d[1], y = cell.y + d[2], size = cell.size / 2 })
    end
    return out
end

-- ---- where the minimap shows a dot: the descent ----
-- A point asked on a minimap at scale hears every dot within HEAR_MIN /
-- scale units of it (more for the larger icons, up to HEAR_MAX / scale).
-- The descent asks squares of the minimap on a small scale and goes down,
-- at twice the scale each level, only into the quarters of squares that
-- heard something; the squares that heard on the last level are the
-- spots where dots are. A square is sized so its farthest corner is still
-- heard (half its diagonal within HEAR_MIN / scale), so a dot's own square
-- hears it on every level and is never left out.
-- What a square near a dot to ignore hears is that dot: such a square is
-- not asked but split, and on the last level left out (a new dot right
-- beside a dot every pass shows is not heard; a known one is asked at its
-- place). A square whose every point lies within an empty answer's reach
-- (of this descent, or of a fresh one remembered, EmptyMemory) holds no
-- dot: not asked.
-- Measured 2026-12-15 (model of the old check, radius 100): asking every
-- square that was not near a dot to ignore cost 98 questions with 3 such
-- dots and 126 with 6, even when nothing was there.
Presence.PROBE_SCALES = { 0.2, 0.4, 0.8 }
-- Share of HEAR_MIN an empty answer vouches for (a margin for a dot a
-- little smaller than the ones measured).
Presence.EMPTY_SHARE = 0.9

-- Units an empty answer at this scale vouches for.
function Presence.emptyReach(scale)
    return Presence.HEAR_MIN / scale * Presence.EMPTY_SHARE
end

-- The nine points of a square ({ x, y, size }) that must lie in empty
-- reach for the square to hold no dot: middle, corners, edge middles.
function Presence.squarePoints(cell)
    local h = cell.size / 2
    local points = {}
    for _, dy in ipairs({ -h, 0, h }) do
        for _, dx in ipairs({ -h, 0, h }) do
            tinsert(points, { cell.x + dx, cell.y + dy })
        end
    end
    return points
end

-- True when every point of the square lies within one of the empty discs
-- ({ x, y, r } list).
function Presence.squareCovered(cell, empties)
    if #empties == 0 then
        return false
    end
    for _, p in ipairs(Presence.squarePoints(cell)) do
        local inside = false
        for _, e in ipairs(empties) do
            if distanceSq(p[1], p[2], e.x, e.y) <= e.r * e.r then
                inside = true
                break
            end
        end
        if not inside then
            return false
        end
    end
    return true
end

-- radius: the minimap's (full-size units); ignore: offsets of dots to
-- leave out; ask(level, scale, x, y) -> true when that point hears a dot.
-- opts (optional): knownEmpty(cell, scale) -> true when a remembered
-- empty answer covers the square; onEmpty(x, y, reach, scale) for each
-- empty answer; within(cell) -> false for a square outside the part of
-- the minimap to search (not asked, not split); scales (PROBE_SCALES when
-- nil: the minimap scale of each level, a scale may repeat for squares
-- half as large on the same minimap); cells: the first level's squares
-- (probeCells over the minimap when nil). Returns the spots ({ x, y }, last level's squares that
-- heard), how many points were asked and how many squares were left
-- unasked as known empty.
function Presence.descend(radius, ignore, ask, opts)
    opts = opts or {}
    local scales = opts.scales or Presence.PROBE_SCALES
    local cells = opts.cells or Presence.probeCells(radius, Presence.HEAR_MIN / scales[1] * 1.38)
    local spots, asked, skipped = {}, 0, 0
    local empties = {}
    for level, scale in ipairs(scales) do
        local last = level == #scales
        local nextCells = {}
        local function split(c)
            if not last then
                for _, q in ipairs(Presence.quarters(c)) do
                    tinsert(nextCells, q)
                end
            end
        end
        for _, c in ipairs(cells) do
            if opts.within ~= nil and not opts.within(c) then
                -- outside the part searched
            elseif Presence.nearAnyOffset(c.x, c.y, ignore, Presence.ignoreRadius(scale)) then
                split(c)
            elseif Presence.squareCovered(c, empties) or (opts.knownEmpty ~= nil and opts.knownEmpty(c, scale)) then
                skipped = skipped + 1
            else
                asked = asked + 1
                if ask(level, scale, c.x, c.y) then
                    if last then
                        tinsert(spots, { x = c.x, y = c.y })
                    else
                        split(c)
                    end
                else
                    local reach = Presence.emptyReach(scale)
                    tinsert(empties, { x = c.x, y = c.y, r = reach })
                    if opts.onEmpty ~= nil then
                        opts.onEmpty(c.x, c.y, reach, scale)
                    end
                end
            end
        end
        cells = nextCells
        if #cells == 0 then
            break
        end
    end
    return spots, asked, skipped
end

-- Full-size units around a heard spot that its dot's patch can cover on a
-- sweep at this scale and step: the dot lies within HEAR_MAX of the last
-- probe scale from the spot, its patch within HEAR_MAX / scale of the dot,
-- and a cell more so the patch has its empty edge.
function Presence.localRadius(scale, step)
    local finest = Presence.PROBE_SCALES[#Presence.PROBE_SCALES]
    return Presence.HEAR_MAX / finest + Presence.HEAR_MAX / scale + step
end

-- A sweep's cell filter: cells within radius of one of the spots.
function Presence.nearSpots(spots, radius)
    return function(x, y)
        return Presence.nearAnyOffset(x, y, spots, radius)
    end
end

-- The descent's within for the part of the minimap within radius of one
-- of the spots: a square that reaches into it.
function Presence.squaresNear(spots, radius)
    return function(cell)
        return Presence.nearAnyOffset(cell.x, cell.y, spots, radius + cell.size * 0.71)
    end
end

-- ---- empty answers remembered while walking ----
-- A walking round asks the same parts of the minimap round after round.
-- An empty answer (a world disc where no dot of that tracking showed) is
-- trusted for MAX_AGE seconds (user 2026-12-15: about 10 seconds is fine
-- for something new to show), per key (the filters on and the view
-- radius). Discs sit in a grid of CELL yards for quick lookup.
local EmptyMemory = {}
EmptyMemory.__index = EmptyMemory
Presence.EmptyMemory = EmptyMemory
EmptyMemory.MAX_AGE = 10
EmptyMemory.CELL = 50

function EmptyMemory.new()
    return setmetatable({ byKey = {} }, EmptyMemory)
end

local function gridKey(gx, gy)
    return gx .. ":" .. gy
end

-- An empty answer: no dot within r yards of (wx, wy) at time now.
function EmptyMemory:record(key, wx, wy, r, now)
    if r <= 0 then
        return
    end
    local grid = self.byKey[key]
    if grid == nil then
        grid = { cells = {}, count = 0 }
        self.byKey[key] = grid
    end
    local disc = { wx = wx, wy = wy, r = r, at = now }
    local size = EmptyMemory.CELL
    for gx = math.floor((wx - r) / size), math.floor((wx + r) / size) do
        for gy = math.floor((wy - r) / size), math.floor((wy + r) / size) do
            local k = gridKey(gx, gy)
            local list = grid.cells[k]
            if list == nil then
                list = {}
                grid.cells[k] = list
            end
            tinsert(list, disc)
        end
    end
    grid.count = grid.count + 1
end

-- True when every world point ({ wx, wy } list) lies in a disc of the key
-- younger than MAX_AGE.
function EmptyMemory:covers(key, points, now)
    local grid = self.byKey[key]
    if grid == nil then
        return false
    end
    local size = EmptyMemory.CELL
    for _, p in ipairs(points) do
        local list = grid.cells[gridKey(math.floor(p[1] / size), math.floor(p[2] / size))]
        local inside = false
        for _, d in ipairs(list or {}) do
            if now - d.at <= EmptyMemory.MAX_AGE and distanceSq(p[1], p[2], d.wx, d.wy) <= d.r * d.r then
                inside = true
                break
            end
        end
        if not inside then
            return false
        end
    end
    return true
end

-- Drops the discs older than MAX_AGE (and every key but the given one,
-- whose filters or view radius are no longer on).
function EmptyMemory:prune(now, keep)
    for key, grid in pairs(self.byKey) do
        if keep ~= nil and keep[key] == nil then
            self.byKey[key] = nil
        else
            local cells, count = {}, 0
            for k, list in pairs(grid.cells) do
                local fresh = {}
                for _, d in ipairs(list) do
                    if now - d.at <= EmptyMemory.MAX_AGE then
                        tinsert(fresh, d)
                    end
                end
                if #fresh > 0 then
                    cells[k] = fresh
                    count = count + #fresh
                end
            end
            grid.cells, grid.count = cells, count
        end
    end
end

function EmptyMemory:clear()
    self.byKey = {}
end

-- ---- sorting found places by kind, asked at the place ----
-- With a group of kinds on at once the minimap shows where their dots
-- are; which kind each is comes from asking at its place with half the
-- group on, then half of that half, down to single kinds. One question a
-- place per step instead of a check of the whole minimap per kind
-- (2026-12-15 Booty Bay: 24 s of a 45 s scan went into such checks).

-- A group in two: the kinds likely here (likely(pass) true: found near
-- before) apart from the rest when both are there, else in halves.
function Presence.splitKinds(list, likely)
    if likely ~= nil then
        local a, b = {}, {}
        for _, pass in ipairs(list) do
            tinsert(likely(pass) and a or b, pass)
        end
        if #a > 0 and #b > 0 then
            return a, b
        end
    end
    return Presence.halves(list)
end

-- list: the passes of the group; items: { cand, dots? } places that show
-- with the whole group on (dots: what that question read, kept for a
-- group of one kind). switch(group) turns that group's filters on; ask(cand)
-- -> dots at its place now. A place that does not answer with one half on
-- belongs to the other half and is not asked there; one that answers is
-- asked with the other half too (two dots merged into one place, an NPC
-- under two kinds). Returns sorted: { cand, pass, dots } (a place may come
-- with several kinds), lost: { cand, group } places no single kind
-- answered for (group: the last group that did).
function Presence.sortByKind(list, items, switch, ask, likely)
    local sorted, lost = {}, {}
    local current = nil
    local function on(group)
        if current ~= group then
            switch(group)
            current = group
        end
    end
    local function sort(group, its)
        if #its == 0 then
            return
        end
        if #group == 1 then
            local pass = group[1]
            for _, it in ipairs(its) do
                local dots = it.askedPass == pass and it.dots or nil
                if dots == nil then
                    on(group)
                    dots = ask(it.cand)
                end
                if #dots > 0 then
                    tinsert(sorted, { cand = it.cand, pass = pass, dots = dots })
                else
                    tinsert(lost, { cand = it.cand, group = it.group })
                end
            end
            return
        end
        local a, b = Presence.splitKinds(group, likely)
        local inA, inB = {}, {}
        on(a)
        for _, it in ipairs(its) do
            local dots = ask(it.cand)
            if #dots > 0 then
                tinsert(inA, { cand = it.cand, group = a, dots = dots, askedPass = #a == 1 and a[1] or nil })
            else
                tinsert(inB, { cand = it.cand, group = it.group })
            end
        end
        if #inA > 0 then
            on(b)
            for _, it in ipairs(inA) do
                local dots = ask(it.cand)
                if #dots > 0 then
                    tinsert(inB, { cand = it.cand, group = b, dots = dots, askedPass = #b == 1 and b[1] or nil })
                end
            end
        end
        -- The half whose filters are on now first (one switch fewer).
        if current == b then
            sort(b, inB)
            sort(a, inA)
        else
            sort(a, inA)
            sort(b, inB)
        end
    end
    local start = {}
    for _, it in ipairs(items) do
        tinsert(start, {
            cand = it.cand,
            group = list,
            dots = it.dots,
            askedPass = #list == 1 and it.dots ~= nil and list[1] or nil,
        })
    end
    sort(list, start)
    return sorted, lost
end

-- ---- one dot placed by its edges ----
-- A dot answers in a shape symmetric round its middle (a square or a disc
-- HEAR_MIN to HEAR_MAX units across each way at full size, / scale): a
-- line through the shape is cut in half by the middle's perpendicular.
-- From a point that hears, halving towards the edge east and west gives
-- the middle's x; halving north and south through that x gives its y. The
-- textbook search for one shape with a yes/no question (binary search on
-- its edges): about 7 questions an edge, where a sweep round it asks some
-- dozens. Only for a lone dot: an edge's far point that answers (another
-- dot within reach) or a width no single dot has means two dots merged,
-- and the caller sweeps as before.
Presence.EDGE_PRECISION = 0.5
-- On: the scan places a lone dot by its edges before sweeping.
Presence.EDGE_PLACE = true

-- ask(x, y) -> true when that point (full-size offset units) hears on the
-- minimap at scale. Returns x, y of the middle and the questions asked, or
-- nil, nil, questions when the shape is no lone dot.
function Presence.edgePlace(ask, x0, y0, scale)
    local hmin, hmax = Presence.HEAR_MIN / scale, Presence.HEAR_MAX / scale
    local far = 2 * hmax + 2
    local asked = 0
    local function hears(x, y)
        asked = asked + 1
        return ask(x, y)
    end
    -- A lone dot first: the far points straight out and on the diagonals
    -- stay quiet (another dot within reach: swept instead, after 8
    -- questions, not halfway through the halving).
    local d = far * 0.75
    for _, s in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { d / far, d / far }, { d / far, -d / far }, { -d / far, d / far }, { -d / far, -d / far } }) do
        if hears(x0 + s[1] * far, y0 + s[2] * far) then
            return nil, nil, asked
        end
    end
    -- Units from (x, y) along (dx, dy) to where answers stop (the far
    -- point is quiet).
    local function edge(x, y, dx, dy)
        local inside, outside = 0, far
        while outside - inside > Presence.EDGE_PRECISION do
            local mid = (inside + outside) / 2
            if hears(x + dx * mid, y + dy * mid) then
                inside = mid
            else
                outside = mid
            end
        end
        return (inside + outside) / 2
    end
    local lo, hi = 2 * hmin * 0.85, 2 * hmax * 1.15
    local east, west = edge(x0, y0, 1, 0), edge(x0, y0, -1, 0)
    -- The chord through a point off the middle is shorter: only its upper
    -- bound tells a merged shape.
    if east + west > hi then
        return nil, nil, asked
    end
    local cx = x0 + (east - west) / 2
    local north, south = edge(cx, y0, 0, 1), edge(cx, y0, 0, -1)
    if north + south > hi or north + south < lo then
        return nil, nil, asked
    end
    local cy = y0 + (north - south) / 2
    -- One dot is as wide as it is high through its middle: east and west
    -- answer just inside that half width and not just outside it. Two
    -- dots side by side are wider (simulated 2026-12-16: two quest givers
    -- 27 yards apart passed the width bound and came out as one place
    -- between them).
    local half = (north + south) / 2
    if not hears(cx + half - 1, cy) or not hears(cx - half + 1, cy)
        or hears(cx + half + 1, cy) or hears(cx - half - 1, cy)
    then
        return nil, nil, asked
    end
    return cx, cy, asked
end

-- ---- under the player's arrow ----
-- The minimap does not report a dot within about 3 yards of the player
-- (2026-12-16 Booty Bay: the bank mailbox 0.6 yards off and the flight
-- master 1.6 to 2.9 yards off were never found, the flight master 4 yards
-- off was). A dot answers 9 to 13 units round its middle, far past the
-- arrow, so points beside the arrow may hear it: a ring of points
-- UNDER_RING units from the middle on the full-size minimap. Such a dot
-- answers at every point of the ring, so a ring with a quiet point holds
-- none. Otherwise its kind is asked at the ring point farthest from the
-- places found, as sortByKind does, and a kind with no found place of it
-- within HEAR_MAX + 1 units of that point is the dot under the arrow (by
-- kind: at the bank every point heard the auctioneer and banker beside the
-- mailbox, simulated). Every filter off first: a ring that answers all
-- round then, with no dot to ignore or unsorted place near, is a dot shown
-- whatever tracking is on.
Presence.UNDER_RING = 7
Presence.UNDER_DIRECTIONS = 8

-- how: { all(), none(), switch(group), kinds = passes, ask(x, y) -> dots,
-- placed = { x, y, category } offsets of the places found,
-- ignore = offsets of the dots to ignore }. all() turns every kind on,
-- none() every filter off. Returns { asked, heardNone, heardAll, kinds =
-- passes of the dots under the arrow, baseline = true for one shown
-- whatever tracking is on }.
function Presence.underArrow(how)
    local out = { asked = 0, heardNone = 0, heardAll = 0, kinds = {} }
    local reach = Presence.HEAR_MAX + 1
    local points = {}
    for i = 0, Presence.UNDER_DIRECTIONS - 1 do
        local a = 2 * math.pi * i / Presence.UNDER_DIRECTIONS
        tinsert(points, { x = Presence.UNDER_RING * math.cos(a), y = Presence.UNDER_RING * math.sin(a) })
    end
    local function explained(p, category)
        for _, q in ipairs(how.placed or {}) do
            if q.category == category and distanceSq(p.x, p.y, q.x, q.y) <= reach * reach then
                return true
            end
        end
        return false
    end
    -- The point of a list farthest from every place found and dot to
    -- ignore.
    local function farthest(list)
        local best, bestD = nil, -1
        for _, p in ipairs(list) do
            local d = math.huge
            for _, q in ipairs(how.placed or {}) do
                d = math.min(d, distanceSq(p.x, p.y, q.x, q.y))
            end
            for _, q in ipairs(how.ignore or {}) do
                d = math.min(d, distanceSq(p.x, p.y, q.x, q.y))
            end
            if d > bestD then
                best, bestD = p, d
            end
        end
        return best
    end
    -- Every filter off: the points that stay quiet. A point that answers
    -- hears a dot shown whatever tracking is on, which answers for every
    -- kind: no kind can be told there (simulated: 8 yards from such dots
    -- every kind came out as under the arrow).
    how.none()
    local quiet = {}
    for _, p in ipairs(points) do
        out.asked = out.asked + 1
        if #how.ask(p.x, p.y) > 0 then
            out.heardNone = out.heardNone + 1
        else
            tinsert(quiet, p)
        end
    end
    if #quiet == 0 then
        local best = farthest(points)
        if not Presence.nearAnyOffset(best.x, best.y, how.ignore, reach) and not explained(best, "unsorted") then
            out.baseline = true
        end
        return out
    end
    if #how.kinds == 0 then
        return out
    end
    how.all()
    for _, p in ipairs(points) do
        out.asked = out.asked + 1
        if #how.ask(p.x, p.y) == 0 then
            -- A dot under the arrow answers all round.
            return out
        end
        out.heardAll = out.heardAll + 1
    end
    local best = farthest(quiet)
    local sorted = Presence.sortByKind(how.kinds, { { cand = best } }, how.switch, function(cand)
        out.asked = out.asked + 1
        return how.ask(cand.x, cand.y)
    end)
    for _, s in ipairs(sorted) do
        if not explained(best, s.pass.category) then
            tinsert(out.kinds, s.pass)
        end
    end
    return out
end

-- The game's name of the dot at a place: the first dot's text (secret)
-- or name (plain), nil when the place does not answer.
function Presence.nameAt(dots)
    local dot = dots[1]
    if dot == nil then
        return nil
    end
    return dot.text or (dot.name ~= Scan.PRESENT and dot.name or nil)
end

-- Adds a pass's place unless it lies at a group member (group: { wx, wy }
-- list) or on a dot found already: of any kind within SAME_DOT yards, of
-- its own kind within the match for its distance from (px, py) (a known
-- dot asked at its place and found again by the sweep), a dot shown
-- whatever tracking is on within BASELINE_SAME; two known places
-- (place.known) only within SAME_DOT, a place one kind's own sweep put
-- down (place.exact) its kind within SAME_KIND_EXACT. readName
-- (optional) is asked only for a place kept: the game's name there.
-- Returns why it was left out ("group", "same"), or nil.
function Presence.addPlace(places, place, group, px, py, readName)
    if Presence.nearAny(place.wx, place.wy, group, Presence.GROUP_RADIUS) then
        return "group"
    end
    local sameKind = Scan.matchFor(px ~= nil and Scan.distance(place.wx, place.wy, px, py) or 0)
    for _, other in ipairs(places) do
        local gap = Scan.distance(place.wx, place.wy, other.wx, other.wy)
        -- Two known places that both answered at their own place are two
        -- dots: the wide matches are for a dot swept anew (2026-12-15 21:14
        -- Booty Bay: two known quest givers 41 and 48 yards from a third,
        -- about 100 yards off, fell under the match for that distance and
        -- were dropped from the lists).
        local bothKnown = place.known and other.known
        local kindReach = place.exact and math.min(sameKind, Presence.SAME_KIND_EXACT) or sameKind
        if (gap <= Presence.SAME_DOT and not Presence.twoDots(place, other))
            or (not bothKnown and other.category == place.category and gap <= kindReach)
            or (not bothKnown and other.baseline and not place.baseline and gap <= Presence.BASELINE_SAME)
        then
            return "same"
        end
    end
    if readName ~= nil then
        place.text = readName(place)
    end
    tinsert(places, place)
    return nil
end

-- Known dots of a pass's kind, each asked at its place (one question),
-- whatever the presence check said: that check cannot hear right beside a
-- dot every pass shows (anyBeyond), and a known dot there would count as
-- missing and drop out of the lists. known: { wx, wy, ox?, oy?, match? }
-- list; ask(k) -> dots there now. Each known dot that answered goes to
-- onAnswer(place, added) (added: kept as a new place of this scan), so
-- the presence check and the sweep of this pass can leave it out. Returns
-- how many were asked and how many still answered.
function Presence.askKnown(places, pass, known, ask, group, px, py, onAnswer)
    local still = 0
    for _, k in ipairs(known) do
        local dots = ask(k)
        if #dots > 0 then
            still = still + 1
            local place = {
                wx = k.wx,
                wy = k.wy,
                ox = k.ox,
                oy = k.oy,
                match = k.match,
                category = pass.category,
                label = pass.label,
                flag = pass.flag,
                baseline = pass.baseline,
                text = Presence.nameAt(dots),
            }
            local added = Presence.addPlace(places, place, group, px, py) == nil
            if onAnswer ~= nil then
                onAnswer(place, added)
            end
        end
    end
    return #known, still
end
