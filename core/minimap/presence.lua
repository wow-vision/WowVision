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
-- four points around it that answers ({} when none does).
function Presence.askAround(ask, x, y)
    local dots = ask(x, y)
    if #dots > 0 then
        return dots
    end
    local r = Presence.PLACE_RING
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
--   Stormwind, see Store:dropExcept);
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
            and (dot.indoors == true) == (opts.indoors == true)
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
-- the ones found that way (the others do not show now).
function Memory:placedWithin(px, py, continent, radius, category, indoors)
    local out = {}
    for _, dot in ipairs(self.dots) do
        if dot.continent == continent and not dot.rim and dot.category == category
            and (indoors == nil or (dot.indoors == true) == indoors)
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
-- vendor who repairs) is the one already found.
Presence.SAME_DOT = 8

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
-- dot asked at its place and found again by the sweep). readName
-- (optional) is asked only for a place kept: the game's name there.
-- Returns why it was left out ("group", "same"), or nil.
function Presence.addPlace(places, place, group, px, py, readName)
    if Presence.nearAny(place.wx, place.wy, group, Presence.GROUP_RADIUS) then
        return "group"
    end
    local sameKind = Scan.matchFor(px ~= nil and Scan.distance(place.wx, place.wy, px, py) or 0)
    for _, other in ipairs(places) do
        local gap = Scan.distance(place.wx, place.wy, other.wx, other.wy)
        if gap <= Presence.SAME_DOT or ((other.category == place.category or other.baseline) and gap <= sameKind) then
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
