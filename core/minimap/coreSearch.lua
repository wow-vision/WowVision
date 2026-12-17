local Scan = WowVision.minimapScan
local Core = Scan.Core
local Model = Core.Model
local distance = Scan.distance

-- The new core's search (pure, tested headless): check the known dots,
-- find where else the minimap answers, place each dot, ask its kinds.
-- The scan and the walking rounds run the same steps; only the kinds,
-- the remembered empty answers and the judging differ (coreRound.lua).
--
-- Everything is in world yards: a question goes to where a world point
-- lies on the minimap at the moment it is asked, so a walking player and
-- a view radius that jumps (a city's two scales) need nothing extra.
--
-- probe, the only way to the minimap:
-- - view() -> { px, py, continent, ypu (yards a full-size unit), radius
--   (the view radius, yards) } now;
-- - ask(wx, wy, size) -> the dots there ({} when silent), one question;
-- - switch(passes): these passes' filters on, every other off ({}: all
--   off);
-- - knownEmpty(points) -> true when remembered silent answers cover
--   every { wx, wy } point (optional, the walking rounds);
-- - onEmpty(wx, wy, r) for each silent answer (optional).
local Search = {}
Core.Search = Search

local function heard(dots)
    return dots ~= nil and #dots > 0
end

-- ---- 1. the known dots, each asked at its place ----

-- known: world dots ({ wx, wy, err }). A dot under the arrow is not asked
-- (it does not answer at its middle). Returns verified (dot -> its dots)
-- and asked (dot -> true): only an asked dot's silence can count against
-- it.
function Search.check(probe, known)
    local verified, asked = {}, {}
    local size = Model.finest()
    for _, dot in ipairs(known) do
        local v = probe.view()
        if not Model.underArrow(distance(dot.wx, dot.wy, v.px, v.py)) then
            asked[dot] = true
            local dots = probe.ask(dot.wx, dot.wy, size)
            -- Placed further off than the middle's silent answer reaches:
            -- four points round it.
            local reachYards = Model.emptyReach(size) * v.ypu
            if not heard(dots) and (dot.err or 0) > reachYards then
                local r = dot.err
                for _, d in ipairs({ { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } }) do
                    dots = probe.ask(dot.wx + d[1], dot.wy + d[2], size)
                    if heard(dots) then
                        break
                    end
                end
            end
            if heard(dots) then
                verified[dot] = dots
            end
        end
    end
    return verified, asked
end

-- ---- 2. where the minimap answers: the descent ----

local function squarePoints(cell)
    local h = cell.side / 2
    local points = {}
    for _, dy in ipairs({ -h, 0, h }) do
        for _, dx in ipairs({ -h, 0, h }) do
            tinsert(points, { cell.wx + dx, cell.wy + dy })
        end
    end
    return points
end

-- True when every point lies in a silent answer's reach. A point under
-- the player's arrow (within ARROW_YARDS of `player`) never does: there a
-- silent answer says nothing (the arrow covers a dot there, and at the
-- small sizes the arrow, the same size on screen, covers a wide area).
local function covered(points, empties, player)
    for _, p in ipairs(points) do
        if player ~= nil and distance(p[1], p[2], player.px, player.py) <= Model.ARROW_YARDS then
            return false
        end
        local inside = false
        for _, e in ipairs(empties) do
            if (p[1] - e.wx) ^ 2 + (p[2] - e.wy) ^ 2 <= e.r * e.r then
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

-- Points of the ring round the arrow.
Search.ARROW_POINTS = 8

-- True when a square reaches under the player's arrow.
function Search.atArrow(cell, view)
    return distance(cell.wx, cell.wy, view.px, view.py) <= Model.ARROW_YARDS + cell.side * 0.71
end

local function quarters(cell, level)
    local q = cell.side / 4
    local out = {}
    for _, d in ipairs({ { -q, -q }, { q, -q }, { -q, q }, { q, q } }) do
        tinsert(out, { wx = cell.wx + d[1], wy = cell.wy + d[2], side = cell.side / 2, level = level, parent = cell })
    end
    return out
end

-- opts: arrowKnown = true when a known dot lies under the arrow (the ring
-- is not asked); explain = { { wx, wy, err } } exactly placed dots known to answer
-- now (Search.check): a square that would hear one is split unasked, and
-- on the finest level counts as that dot (unseen: an area about one icon
-- wide). Returns { spots = { wx, wy, side, size } squares where a dot
-- answers, asked, skipped (remembered empty), unseen }.
-- A square that answered while none of its quarters did is no spot: the
-- dot it heard lies beyond what the quarters cover (the player walked on,
-- a dot at the rim; the dot under the arrow has the ring below).
function Search.detect(probe, opts)
    opts = opts or {}
    local explain = opts.explain or {}
    local v = probe.view()
    local ypu, R = v.ypu, v.radius
    local out = { spots = {}, asked = 0, skipped = 0, unseen = 0 }
    local empties = {}
    local cells = {}
    local side1 = Model.side(1) * ypu
    local n = math.ceil(R / side1)
    for iy = -n, n do
        for ix = -n, n do
            local x, y = ix * side1, iy * side1
            if math.sqrt(x * x + y * y) <= R + side1 * 0.71 then
                tinsert(cells, { wx = v.px + x, wy = v.py + y, side = side1, level = 1 })
            end
        end
    end
    for level, size in ipairs(Model.SIZES) do
        local last = level == #Model.SIZES
        local nextCells = {}
        for _, c in ipairs(cells) do
            local points = squarePoints(c)
            local near = false
            for _, e in ipairs(explain) do
                if distance(c.wx, c.wy, e.wx, e.wy) <= Model.reach(size) * ypu + (e.err or 0) then
                    near = true
                    break
                end
            end
            local now = probe.view()
            if last and Search.atArrow(c, now) then
                -- Under the arrow the finest square stays silent (its
                -- middle is covered): the ring below asks round it.
                out.unseen = out.unseen + 1
            elseif covered(points, empties, now) or (probe.knownEmpty ~= nil and not Search.atArrow(c, now) and probe.knownEmpty(points)) then
                out.skipped = out.skipped + 1
            elseif near then
                if last then
                    out.unseen = out.unseen + 1
                else
                    for _, q in ipairs(quarters(c, level + 1)) do
                        tinsert(nextCells, q)
                    end
                end
            else
                out.asked = out.asked + 1
                c.size = size
                if heard(probe.ask(c.wx, c.wy, size)) then
                    if last then
                        tinsert(out.spots, { wx = c.wx, wy = c.wy, side = c.side, size = size })
                    else
                        for _, q in ipairs(quarters(c, level + 1)) do
                            tinsert(nextCells, q)
                        end
                    end
                else
                    -- The reach in yards of this very moment (the view
                    -- radius may have changed since the round began).
                    local r = Model.emptyReach(size) * now.ypu
                    tinsert(empties, { wx = c.wx, wy = c.wy, r = r })
                    if Search.atArrow(c, now) then
                        -- Silent says nothing under the arrow: split on,
                        -- and not remembered for later rounds (this
                        -- round's covered() never covers a point under
                        -- the arrow; quarters beside it are vouched for:
                        -- not vouching them placed a dot 2 yards from the
                        -- player by its uncovered side, 7 yards off).
                        if not last then
                            for _, q in ipairs(quarters(c, level + 1)) do
                                tinsert(nextCells, q)
                            end
                        end
                    elseif probe.onEmpty ~= nil then
                        probe.onEmpty(c.wx, c.wy, r)
                    end
                end
            end
        end
        cells = nextCells
        if #cells == 0 then
            break
        end
    end
    -- Under the arrow: a ring of points just outside what the arrow
    -- covers. A point that answers with no dot found or known within its
    -- reach heard a dot under the arrow: a spot at the player, as rough
    -- as the arrow is wide (placed exactly once the player moves on).
    local v2 = probe.view()
    local finest = Model.finest()
    -- At the ring's own size (not the finest: from further out than
    -- HEAR_MIN the smallest dots under the arrow are not heard).
    local ringSize = math.min(finest, Model.RING_SIZE)
    local ring = (Model.ARROW / ringSize + 1) * v2.ypu
    local reachYards = Model.reach(ringSize) * v2.ypu
    local heardRing = 0
    -- A known dot under the arrow is what the ring would hear: not asked
    -- (that dot is neither judged nor placed anew while there).
    for i = 0, opts.arrowKnown and -1 or Search.ARROW_POINTS - 1 do
        local a = 2 * math.pi * i / Search.ARROW_POINTS
        local x, y = v2.px + ring * math.cos(a), v2.py + ring * math.sin(a)
        local explained = false
        for _, s in ipairs(out.spots) do
            if distance(x, y, s.wx, s.wy) <= reachYards + s.side then
                explained = true
            end
        end
        for _, e in ipairs(explain) do
            if distance(x, y, e.wx, e.wy) <= reachYards + (e.err or 0) then
                explained = true
            end
        end
        if not explained then
            out.asked = out.asked + 1
            if heard(probe.ask(x, y, ringSize)) then
                heardRing = heardRing + 1
            end
        end
    end
    if heardRing > 0 then
        tinsert(out.spots, { wx = v2.px, wy = v2.py, side = 2 * Model.ARROW_YARDS, size = finest, arrow = true })
    end
    out.arrowRing = heardRing
    return out
end

-- ---- 3. one place a dot ----

local function box(group)
    local minX, maxX, minY, maxY, side = math.huge, -math.huge, math.huge, -math.huge, 0
    for _, s in ipairs(group) do
        minX, maxX = math.min(minX, s.wx), math.max(maxX, s.wx)
        minY, maxY = math.min(minY, s.wy), math.max(maxY, s.wy)
        side = math.max(side, s.side)
    end
    return minX, maxX, minY, maxY, side
end

local function span(group)
    local minX, maxX, minY, maxY, side = box(group)
    return math.max(maxX - minX, maxY - minY) + side
end

-- A group larger than one dot in two round its two farthest squares
-- (2-means), and so on until each part fits one dot.
local function split(group, oneSpan, out)
    if #group < 2 or span(group) <= oneSpan then
        tinsert(out, group)
        return
    end
    local a, b, best = group[1], group[2], -1
    for i = 1, #group do
        for j = i + 1, #group do
            local d = distance(group[i].wx, group[i].wy, group[j].wx, group[j].wy)
            if d > best then
                a, b, best = group[i], group[j], d
            end
        end
    end
    local ca, cb = { wx = a.wx, wy = a.wy }, { wx = b.wx, wy = b.wy }
    local partA, partB
    for _ = 1, 4 do
        partA, partB = {}, {}
        for _, s in ipairs(group) do
            if distance(s.wx, s.wy, ca.wx, ca.wy) <= distance(s.wx, s.wy, cb.wx, cb.wy) then
                tinsert(partA, s)
            else
                tinsert(partB, s)
            end
        end
        if #partA == 0 or #partB == 0 then
            tinsert(out, group)
            return
        end
        for _, pair in ipairs({ { ca, partA }, { cb, partB } }) do
            local sx, sy = 0, 0
            for _, s in ipairs(pair[2]) do
                sx, sy = sx + s.wx, sy + s.wy
            end
            pair[1].wx, pair[1].wy = sx / #pair[2], sy / #pair[2]
        end
    end
    split(partA, oneSpan, out)
    split(partB, oneSpan, out)
end

-- spots (Search.detect) -> places { wx, wy, err (yards), size (the size
-- the dot answered at), squares }: touching squares are one group, a
-- group larger than one dot is split, each dot sits in the middle of its
-- group's box. The box works for a dot under the arrow too: it answers in
-- a ring round the arrow, and the ring's box is centred on it. ypu: yards
-- a full-size unit.
function Search.place(spots, ypu)
    local groups, seen = {}, {}
    for i, s in ipairs(spots) do
        if s.arrow then
            -- The dot under the arrow is its own place.
            seen[i] = true
            tinsert(groups, { s })
        end
    end
    for i, s in ipairs(spots) do
        if not seen[i] then
            seen[i] = true
            local group, queue = { s }, { s }
            while #queue > 0 do
                local cur = table.remove(queue)
                for j, o in ipairs(spots) do
                    if not seen[j] and not o.arrow and distance(cur.wx, cur.wy, o.wx, o.wy) <= math.max(cur.side, o.side) * 1.5 then
                        seen[j] = true
                        tinsert(group, o)
                        tinsert(queue, o)
                    end
                end
            end
            tinsert(groups, group)
        end
    end
    local oneSpan = Model.oneDotSpan() * ypu
    local parts, wasSplit = {}, {}
    for _, g in ipairs(groups) do
        local mine = {}
        split(g, oneSpan, mine)
        for _, part in ipairs(mine) do
            tinsert(parts, part)
            wasSplit[part] = #mine > 1
        end
    end
    local places = {}
    for _, g in ipairs(parts) do
        local minX, maxX, minY, maxY, side = box(g)
        local size = math.huge
        for _, s in ipairs(g) do
            size = math.min(size, s.size)
        end
        tinsert(places, {
            wx = (minX + maxX) / 2,
            wy = (minY + maxY) / 2,
            err = side / 2,
            size = size,
            squares = #g,
            split = wasSplit[g] or nil,
            arrow = g[1].arrow,
            box = { minX = minX, maxX = maxX, minY = minY, maxY = maxY, side = side },
        })
    end
    return places
end

-- Halvings of each edge (Search.refine).
Search.EDGE_HALVINGS = 6

-- Each place's edges found to a fraction of a square: along the lines
-- through its middle, from the middle (it answers) out to past the
-- farthest edge one dot can have (silent, else a neighbour answers there
-- and the edge is left), halving finds where the answer stops. The middle
-- of two opposite edges is the dot's middle, whatever its icon size (the
-- hit area is the same both ways). Asked with the detecting kinds still
-- on. Not for a dot under the arrow or one heard only from further.
function Search.refine(probe, places)
    local asked = 0
    local out = {}
    local function hears(x, y, size)
        asked = asked + 1
        return heard(probe.ask(x, y, size))
    end
    for _, place in ipairs(places) do
        if place.box ~= nil and not place.arrow and place.size == Model.finest() then
            local size = place.size
            local view = probe.view()
            local reach = Model.reach(size) * view.ypu + place.box.side
            -- Yards round the player the arrow covers at this size: an
            -- edge found there may be the arrow's, not the dot's.
            local covers = Model.ARROW / size * view.ypu
            local cut = false
            -- Yards out from (x0, y0) along (dx, dy) where the answer stops.
            local function edge(x0, y0, dx, dy)
                if hears(x0 + dx * reach, y0 + dy * reach, size) then
                    return nil
                end
                local lo, hi = 0, reach
                for _ = 1, Search.EDGE_HALVINGS do
                    local mid = (lo + hi) / 2
                    if hears(x0 + dx * mid, y0 + dy * mid, size) then
                        lo = mid
                    else
                        hi = mid
                    end
                end
                if distance(x0 + dx * hi, y0 + dy * hi, view.px, view.py) <= covers then
                    cut = true
                end
                return (lo + hi) / 2
            end
            local boxX, boxY = place.wx, place.wy
            -- The middle, or (a place of several kinds, one kind on) the
            -- first of four points round it that answers.
            local x0, y0 = nil, nil
            local r = place.err
            for _, d in ipairs({ { 0, 0 }, { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } }) do
                if x0 == nil and hears(place.wx + d[1], place.wy + d[2], size) then
                    x0, y0 = place.wx + d[1], place.wy + d[2]
                end
            end
            if x0 ~= nil then
                place.wx, place.wy = x0, y0
                local east, west = edge(x0, y0, 1, 0), edge(x0, y0, -1, 0)
                if east ~= nil and west ~= nil then
                    place.wx = x0 + (east - west) / 2
                end
                local north, south = edge(place.wx, y0, 0, 1), edge(place.wx, y0, 0, -1)
                if north ~= nil and south ~= nil then
                    place.wy = y0 + (north - south) / 2
                end
                if cut then
                    -- An edge met the arrow (a dot beside or under it):
                    -- the box's middle, rough, placed again once the player
                    -- moved on (2026-12-17 review: a dot 2 yards from the
                    -- player came out 5 yards off and counted exact).
                    place.wx, place.wy, place.arrow = boxX, boxY, true
                elseif east ~= nil and west ~= nil and north ~= nil and south ~= nil then
                    place.err = math.max(reach / 2 ^ Search.EDGE_HALVINGS, Model.PLACED_ERR)
                    place.refined = true
                    local ypu = probe.view().ypu
                    local widest = 2 * Model.HEAR_MAX / size * ypu * 1.05
                    if east + west > widest or north + south > widest then
                        -- Wider than one dot: several in a row (below).
                        local row = Search.row(place, size, ypu, edge)
                        if row ~= nil then
                            for _, p in ipairs(row) do
                                tinsert(out, p)
                            end
                            place = nil
                        end
                    end
                end
            end
        end
        if place ~= nil then
            tinsert(out, place)
        end
    end
    return asked, out
end

-- A refined place wider than any one dot: dots touching even at the
-- finest size (2026-12-14 Booty Bay: three quest givers in a row made one
-- patch). No question tells them apart, but the shape does: along its
-- longest direction (of four, the diagonals too) the row is as long as
-- its dots' spacing plus one dot. Its dots are spaced by the smallest
-- icon (most kinds) from end to end, as rough as half an icon. edge(x0,
-- y0, dx, dy): yards out to where the answer stops (Search.refine).
-- Returns the places, or nil when no end is found.
function Search.row(place, size, ypu, edge)
    local h = Model.HEAR_MIN / size * ypu
    local s = math.sqrt(0.5)
    local best = nil
    for _, d in ipairs({ { 1, 0 }, { 0, 1 }, { s, s }, { s, -s } }) do
        local a, b = edge(place.wx, place.wy, d[1], d[2]), edge(place.wx, place.wy, -d[1], -d[2])
        if a ~= nil and b ~= nil and (best == nil or a + b > best.a + best.b) then
            best = { a = a, b = b, d = d }
        end
    end
    if best == nil then
        return nil
    end
    local length = best.a + best.b
    local count = math.max(2, math.floor((length - 2 * h) / (2 * h) + 0.5) + 1)
    local out = {}
    for i = 0, count - 1 do
        -- From one end (b side) to the other, one icon's half in.
        local t = -best.b + h + (length - 2 * h) * i / (count - 1)
        local p = {}
        for k, v in pairs(place) do
            p[k] = v
        end
        p.wx, p.wy = place.wx + best.d[1] * t, place.wy + best.d[2] * t
        p.err = h / 2
        p.row = count
        tinsert(out, p)
    end
    return out
end

-- ---- 4. the kinds of each place ----

-- A place asked at its own size: the middle, then four points round it,
-- each but one another dot could answer at (neighbours: { wx, wy, err },
-- the known dots and the round's other places; 2026-12-17 Stormwind, the
-- mailbox under the arrow was named after a quest giver 11 yards off: a
-- point round the arrow lay within that one's reach). Second result: true
-- when the middle itself answered.
local function askPlace(probe, place, neighbours)
    local dots = probe.ask(place.wx, place.wy, place.size)
    if heard(dots) then
        return dots, true
    end
    local v = probe.view()
    local size = place.size
    local r = math.min(place.err, Model.emptyReach(size) * v.ypu)
    if Model.underArrow(distance(place.wx, place.wy, v.px, v.py) - place.err) then
        -- At the player: the points just outside what the arrow covers,
        -- at the ring's size (Model.RING_SIZE).
        size = math.min(size, Model.RING_SIZE)
        r = math.max(r, (Model.ARROW / size + 0.5) * v.ypu)
    end
    local reach = Model.reach(size) * v.ypu
    for _, d in ipairs({ { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } }) do
        local x, y = place.wx + d[1], place.wy + d[2]
        local other = false
        for _, n in ipairs(neighbours or {}) do
            -- (Not one that may be this very dot.)
            local same = distance(place.wx, place.wy, n.wx, n.wy) <= (place.err or 0) + (n.err or 0) + Model.SLACK
            if n ~= place and not same and distance(x, y, n.wx, n.wy) <= reach + (n.err or 0) then
                other = true
                break
            end
        end
        if not other then
            dots = probe.ask(x, y, size)
            if heard(dots) then
                return dots
            end
        end
    end
    return {}
end

local function halves(list)
    local a, b = {}, {}
    local cut = math.ceil(#list / 2)
    for i, item in ipairs(list) do
        tinsert(i <= cut and a or b, item)
    end
    return a, b
end

-- places: new places (Search.place); baseline: the pass of the dots shown
-- whatever tracking is on; kinds: the filter passes switched on while
-- detecting, the likely ones first. Every filter off first: a place that
-- answers is a dot shown whatever tracking is on. The rest: the kinds
-- halved, BOTH halves asked (one place can hold several kinds: a vendor
-- who repairs, two NPCs on one spot), down to single kinds; asked with a
-- single kind on, the game's name there belongs to that kind's dot.
-- Returns results ({ place, pass, text }) and unresolved (places that
-- answered no kind: a stale read or dots no single kind showed).
function Search.classify(probe, places, baseline, kinds, neighbours)
    local results, unresolved = {}, {}
    if #places == 0 then
        return results, unresolved
    end
    probe.switch({})
    local rest = {}
    for _, place in ipairs(places) do
        local dots, direct = askPlace(probe, place, neighbours)
        if heard(dots) then
            tinsert(results, { place = place, pass = baseline, text = dots[1].text, direct = direct })
        else
            tinsert(rest, place)
        end
    end
    local found = {}
    local function down(list, group)
        local a, b = halves(group)
        for _, half in ipairs({ a, b }) do
            if #half > 0 then
                probe.switch(half)
                local hit = {}
                for _, place in ipairs(list) do
                    local dots, direct = askPlace(probe, place, neighbours)
                    if heard(dots) then
                        tinsert(hit, place)
                        if #half == 1 then
                            found[place] = true
                            tinsert(results, { place = place, pass = half[1], text = dots[1].text, direct = direct })
                        end
                    end
                end
                if #hit > 0 and #half > 1 then
                    down(hit, half)
                end
            end
        end
    end
    if #rest > 0 and #kinds > 0 then
        -- (One kind: its half is that kind alone, still asked alone.)
        down(rest, kinds)
    end
    for _, place in ipairs(rest) do
        if not found[place] then
            tinsert(unresolved, place)
        end
    end
    return results, unresolved
end

-- ---- 5. a place of several kinds: each kind placed alone ----

-- Two dots of different kinds closer than the finest size tells apart
-- (a banker and an auctioneer 13 yards apart) are one place that answered
-- both kinds; with one kind on, only its dot answers, and its edges place
-- it (Search.refine). A dot shown whatever tracking is on is placed with
-- every filter off. A kind whose dot does not answer alone keeps the
-- shared place. Returns the results, each with a place of its own.
function Search.apart(probe, results)
    local byPlace, order = {}, {}
    for _, r in ipairs(results) do
        if byPlace[r.place] == nil then
            byPlace[r.place] = {}
            tinsert(order, r.place)
        end
        tinsert(byPlace[r.place], r)
    end
    local out = {}
    for _, place in ipairs(order) do
        local list = byPlace[place]
        if #list == 1 or place.arrow or place.box == nil then
            for _, r in ipairs(list) do
                tinsert(out, r)
            end
        else
            for _, r in ipairs(list) do
                local own = {}
                for k, v in pairs(place) do
                    own[k] = v
                end
                own.err = math.max(place.err, place.box.side / 2)
                probe.switch(r.pass.baseline and {} or { r.pass })
                local _, mine = Search.refine(probe, { own })
                for _, p in ipairs(mine) do
                    if not p.refined then
                        p.wx, p.wy, p.err = place.wx, place.wy, place.err
                    end
                    tinsert(out, { place = p, pass = r.pass, text = r.text, direct = r.direct })
                end
            end
        end
    end
    return out
end

-- ---- the round: the steps in order, the world store updated ----

-- Yards round a group member whose own dot answers like any other.
Search.GROUP_YARDS = 12

-- world: Core.World; how: {
--   baseline: the pass of the dots shown whatever tracking is on;
--   kinds: the filter passes to detect with (the likely ones first);
--   isScan, indoors (the game's), frozen (walking on the small scale),
--   continent, mapId, group ({ wx, wy } of group members) }.
-- Returns { new = dots added, seen = dots found again, moved = dots placed
-- anew, gone = dots dropped as missing, rim = places at the rim with
-- their kind ({ wx, wy, category, label }, not kept), unresolved = places no kind answered for, stats }.
function Search.round(probe, world, how)
    local v = probe.view()
    local out = { new = {}, seen = {}, moved = {}, gone = {}, rim = {}, unresolved = {}, stats = {} }
    local stats = out.stats
    local judgeKinds = { [how.baseline.category] = true }
    for _, pass in ipairs(how.kinds) do
        judgeKinds[pass.category] = true
    end
    -- The known dots the minimap can show now.
    local known = {}
    for _, dot in ipairs(world:within(v.px, v.py, how.continent, v.radius * Model.RIM_SHARE)) do
        if (judgeKinds[dot.category] or dot.baseline)
            and ((dot.indoors == true) == (how.indoors == true) or dot.seenBoth)
        then
            tinsert(known, dot)
        end
    end
    probe.switch(how.kinds)
    local verified, asked = Search.check(probe, known)
    local exactYards = Model.side(#Model.SIZES) * v.ypu
    local explain = {}
    stats.known, stats.verified = #known, 0
    for _, dot in ipairs(known) do
        if verified[dot] ~= nil then
            stats.verified = stats.verified + 1
            -- A dot placed roughly (under the arrow too) is not
            -- explained: the descent finds it and places it anew. In a
            -- scan only one a scan searched round before (every kind on):
            -- beside one a walking round placed, an answer may be another
            -- kind's dot (a banker 8 yards from such a mailbox was never
            -- found, review 2026-12-17).
            if dot.err <= exactYards and not dot.arrow and (not how.isScan or dot.scanned) then
                tinsert(explain, dot)
            end
        end
    end
    local arrowKnown = false
    for _, dot in ipairs(known) do
        if Model.underArrow(distance(dot.wx, dot.wy, v.px, v.py) - (dot.err or 0)) then
            arrowKnown = true
        end
    end
    local det = Search.detect(probe, { explain = explain, arrowKnown = arrowKnown })
    stats.asked, stats.skipped, stats.unseen, stats.spots = det.asked, det.skipped, det.unseen, #det.spots
    local places = Search.place(det.spots, v.ypu)
    stats.refineAsked, places = Search.refine(probe, places)
    local kept = {}
    local now = probe.view()
    for _, place in ipairs(places) do
        local d = distance(place.wx, place.wy, now.px, now.py)
        local atMember = false
        for _, m in ipairs(how.group or {}) do
            if distance(place.wx, place.wy, m.wx, m.wy) <= Search.GROUP_YARDS then
                atMember = true
            end
        end
        if atMember then
            stats.atGroup = (stats.atGroup or 0) + 1
        else
            -- At the rim only the direction is real: its kinds are asked
            -- (the scan says how many far), it is not kept.
            place.rim = d > now.radius * Model.RIM_SHARE or nil
            tinsert(kept, place)
        end
    end
    stats.places = #kept
    local neighbours = {}
    for _, list in ipairs({ known, kept }) do
        for _, n in ipairs(list) do
            tinsert(neighbours, n)
        end
    end
    local results, unresolved = Search.classify(probe, kept, how.baseline, how.kinds, neighbours)
    -- (One at the rim that went quiet left the view while walking.)
    for _, place in ipairs(unresolved) do
        if not place.rim then
            tinsert(out.unresolved, place)
        end
    end
    results = Search.apart(probe, results)
    local found = {}
    for _, r in ipairs(results) do
      if r.place.rim then
        tinsert(out.rim, { wx = r.place.wx, wy = r.place.wy, category = r.pass.category, label = r.pass.label })
      else
        tinsert(found, {
            wx = r.place.wx,
            wy = r.place.wy,
            err = r.place.err,
            category = r.pass.category,
            label = r.pass.label,
            flag = r.pass.flag,
            baseline = r.pass.baseline,
            text = r.text,
            refined = r.place.refined,
            arrow = r.place.arrow,
            direct = r.direct,
        })
      end
    end
    -- One dot found twice this round (two parts of a split patch each
    -- heard it): the one rule again, the more exact place kept. And a
    -- place its edges did not place, lying within hearing of a better
    -- placed dot of its kind, heard that dot and is none (2026-12-17
    -- simulated Booty Bay: an auctioneer and two repairers in a chain made
    -- one patch, cut into one part too many; that part and the
    -- auctioneer's place each heard a repairer). Better: placed by its
    -- edges, then answered at its own middle, then the smaller error.
    local function rank(f)
        return (f.refined and 0 or 2) + (f.direct and 0 or 1)
    end
    table.sort(found, function(a, b)
        if rank(a) ~= rank(b) then
            return rank(a) < rank(b)
        end
        return a.err < b.err
    end)
    local hearing = Model.reach(Model.finest()) * v.ypu
    local unique = {}
    for _, f in ipairs(found) do
        local twice = false
        for _, u in ipairs(unique) do
            if Model.sameDot(f, u) then
                twice = true
                break
            end
            local sameKind = f.category == u.category or (f.baseline and u.baseline)
            if sameKind and not f.refined and distance(f.wx, f.wy, u.wx, u.wy) <= hearing + f.err then
                twice = true
                break
            end
        end
        if not twice then
            tinsert(unique, f)
        end
    end
    stats.twice = #found - #unique
    found = unique
    -- Known dots that answered at their place count as seen.
    local seenNow = {}
    for dot, dots in pairs(verified) do
        seenNow[dot] = true
        world:seen(dot, { text = dots[1] and dots[1].text }, how.indoors)
    end
    -- Where the player is for judging what went missing: read before the
    -- world changes (the read may end the task; nothing half-stored).
    local after = probe.view()
    local pairs_, fresh = world:match(found, how.continent)
    for _, p in ipairs(pairs_) do
        seenNow[p.dot] = true
        if world:seen(p.dot, p.place, how.indoors) then
            tinsert(out.moved, p.dot)
        end
    end
    for dot in pairs(seenNow) do
        tinsert(out.seen, dot)
    end
    for _, place in ipairs(fresh) do
        tinsert(out.new, world:add(place, how.continent, how.mapId, how.indoors))
    end
    -- Missing: asked at its place, silent, not found by the descent, and
    -- where the minimap shows it.
    local judge = {
        px = after.px,
        py = after.py,
        viewRadius = after.radius,
        kinds = judgeKinds,
        indoors = how.indoors,
        frozen = how.frozen,
    }
    for _, dot in ipairs(known) do
        if asked[dot] and not seenNow[dot] and Model.judged(dot, judge) then
            if world:miss(dot, Model.missWeight(how.isScan)) then
                tinsert(out.gone, dot)
            end
        end
    end
    if how.isScan then
        -- Searched round with every kind on: later scans may explain them.
        for _, dot in ipairs(world:within(v.px, v.py, how.continent, v.radius * Model.RIM_SHARE)) do
            dot.scanned = true
        end
    end
    return out
end
