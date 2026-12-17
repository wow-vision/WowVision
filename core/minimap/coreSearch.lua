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

-- opts: explain = { { wx, wy, err } } exactly placed dots known to answer
-- now (Search.check): a square that would hear one is split unasked, and
-- on the finest level counts as that dot (unseen: an area about one icon
-- wide). Returns { spots = { wx, wy, side, size } squares where a dot
-- answers, asked, skipped (remembered empty), unseen }.
-- A square that answered while none of its quarters did (a dot heard only
-- from further: under the arrow, or a stale read) is a spot itself, at
-- its own size.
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
    local heardParents = {}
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
                if c.parent ~= nil then
                    c.parent.childHeard = true
                end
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
                    if c.parent ~= nil then
                        c.parent.childHeard = true
                    end
                    if last then
                        tinsert(out.spots, { wx = c.wx, wy = c.wy, side = c.side, size = size })
                    else
                        tinsert(heardParents, c)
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
                        -- and not remembered for later rounds.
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
    local ring = (Model.ARROW / finest + 1) * v2.ypu
    local reachYards = Model.reach(finest) * v2.ypu
    local heardRing = 0
    for i = 0, Search.ARROW_POINTS - 1 do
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
            if heard(probe.ask(x, y, finest)) then
                heardRing = heardRing + 1
            end
        end
    end
    if heardRing > 0 then
        tinsert(out.spots, { wx = v2.px, wy = v2.py, side = 2 * Model.ARROW_YARDS, size = finest, arrow = true })
    end
    -- A coarser square hears further than its quarters: one beside a dot
    -- found on the finest level heard that dot. Only one with no such dot
    -- within both reaches stands for a dot of its own.
    local fine = {}
    for _, s in ipairs(out.spots) do
        tinsert(fine, s)
    end
    for _, c in ipairs(heardParents) do
        if not c.childHeard then
            local explained = false
            for _, s in ipairs(fine) do
                local extra = s.arrow and Model.ARROW_YARDS or 0
                if distance(c.wx, c.wy, s.wx, s.wy) <= (Model.reach(c.size) + Model.reach(s.size)) * ypu + extra then
                    explained = true
                    break
                end
            end
            for _, e in ipairs(explain) do
                if distance(c.wx, c.wy, e.wx, e.wy) <= Model.reach(c.size) * ypu + (e.err or 0) then
                    explained = true
                    break
                end
            end
            if not explained then
                tinsert(out.spots, { wx = c.wx, wy = c.wy, side = c.side, size = c.size })
            end
        end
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
        })
    end
    return places
end

-- ---- 4. the kinds of each place ----

-- A place asked at its own size: the middle, then four points round it.
local function askPlace(probe, place)
    local dots = probe.ask(place.wx, place.wy, place.size)
    if heard(dots) then
        return dots
    end
    local v = probe.view()
    local r = math.min(place.err, Model.emptyReach(place.size) * v.ypu)
    if Model.underArrow(distance(place.wx, place.wy, v.px, v.py) - place.err) then
        -- At the player: the points just outside what the arrow covers.
        r = math.max(r, (Model.ARROW / place.size + 0.5) * v.ypu)
    end
    for _, d in ipairs({ { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } }) do
        dots = probe.ask(place.wx + d[1], place.wy + d[2], place.size)
        if heard(dots) then
            return dots
        end
    end
    return dots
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
function Search.classify(probe, places, baseline, kinds)
    local results, unresolved = {}, {}
    if #places == 0 then
        return results, unresolved
    end
    probe.switch({})
    local rest = {}
    for _, place in ipairs(places) do
        local dots = askPlace(probe, place)
        if heard(dots) then
            tinsert(results, { place = place, pass = baseline, text = dots[1].text })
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
                    local dots = askPlace(probe, place)
                    if heard(dots) then
                        tinsert(hit, place)
                        if #half == 1 then
                            found[place] = true
                            tinsert(results, { place = place, pass = half[1], text = dots[1].text })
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

-- ---- the round: the steps in order, the world store updated ----

-- Yards round a group member whose own dot answers like any other.
Search.GROUP_YARDS = 12

-- world: Core.World; how: {
--   baseline: the pass of the dots shown whatever tracking is on;
--   kinds: the filter passes to detect with (the likely ones first);
--   isScan, indoors (the game's), frozen (walking on the small scale),
--   continent, mapId, group ({ wx, wy } of group members) }.
-- Returns { new = dots added, seen = dots found again, moved = dots placed
-- anew, gone = dots dropped as missing, rim = places at the rim (not
-- kept), unresolved = places no kind answered for, stats }.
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
            -- A dot placed roughly is not explained: the descent finds
            -- it and places it anew.
            if dot.err <= exactYards then
                tinsert(explain, dot)
            end
        end
    end
    local det = Search.detect(probe, { explain = explain })
    stats.asked, stats.skipped, stats.unseen, stats.spots = det.asked, det.skipped, det.unseen, #det.spots
    local places = Search.place(det.spots, v.ypu)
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
        elseif d > now.radius * Model.RIM_SHARE then
            tinsert(out.rim, place)
        else
            tinsert(kept, place)
        end
    end
    stats.places = #kept
    local results, unresolved = Search.classify(probe, kept, how.baseline, how.kinds)
    out.unresolved = unresolved
    local found = {}
    for _, r in ipairs(results) do
        tinsert(found, {
            wx = r.place.wx,
            wy = r.place.wy,
            err = r.place.err,
            category = r.pass.category,
            label = r.pass.label,
            flag = r.pass.flag,
            baseline = r.pass.baseline,
            text = r.text,
        })
    end
    -- Known dots that answered at their place count as seen.
    local seenNow = {}
    for dot, dots in pairs(verified) do
        seenNow[dot] = true
        world:seen(dot, { text = dots[1] ~= nil and dots[1].text or nil }, how.indoors)
    end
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
    local after = probe.view()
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
            if world:miss(dot, Model.missWeight(dot.category, how.isScan)) then
                tinsert(out.gone, dot)
            end
        end
    end
    return out
end
