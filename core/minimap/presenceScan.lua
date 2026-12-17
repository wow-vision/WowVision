local Scan = WowVision.minimapScan
local Engine = Scan.engine
local module = WowVision.base.minimap
local L = module.L
local setFilters = Engine.setFilters
local logNote = module._logNote
local logRun, logRunGoing = module._logRun, module._logRunGoing
local dotAlert = module._dotAlert
local guardTracking = module._guardTracking
local storeEntry = module._storeEntry
local newTally = module._newTally
local summary = module._summary
local SWEEP = module._SWEEP
local REFINE = module._REFINE
local sweepPositions = module._sweepPositions
local offsetNow = module._offsetNow
local Presence = Scan.Presence
-- (defined below the scan's helpers)
local askUnderArrow

-- The minimap scanner where dot names are secret (Forever since 70938,
-- Retail 12.1.7): the scan and the walking rounds by presence (does a
-- point of the minimap answer at all), dots known by place.

-- ---- map of the scanner by presence ----
-- Where the code lives:
-- - engine.lua: the minimap itself (shrink, move, read what lies under the
--   cursor, tracking switches, restore everything afterwards);
-- - presence.lua: the pure rules, tested headless (descend, sortByKind,
--   addPlace, edgePlace, underArrow, the walking memory Presence.Memory);
-- - sweep.lua: sweepPositions, the grid sweep round heard spots with the
--   closer look at a merged patch;
-- - logic.lua: Store, the scanner's lists (F9), and its drop rules;
-- - this file: the scan and the walking round, built from those;
-- - tools/minimap-sim.lua: the same code on a fake minimap, with layouts
--   from tests and the database, and a check of every real dot.
--
-- The scan (module:presenceScanBody), in order:
-- 1. Every filter off: the dots shown whatever tracking is on (quest
--    givers; a gathering spell's nodes while it is on), by findGroup.
--    They, and heard spots that gave nothing new, are dots to ignore from
--    then on: they answer for every kind.
-- 2. Every kind at once, findGroup:
--    a. the known places (the lists) asked at their place; the ones that
--       answer are left out of the search;
--    b. findSpots: a coarse descent over the whole minimap, the only
--       search of the whole map (deaf right beside a dot to ignore);
--    c. round the heard spots: a lone dot placed by its edges
--       (edgePlace), the rest swept (sweepPositions), a merged patch
--       looked at closer;
--    d. each place's kind asked at the place with half the kinds on, and
--       so down (sortByKind);
--    e. a place that answered two kinds holds two touching dots: each kind
--       switched on alone, asked there and swept again (closer); a known
--       place's extra kinds explained by a neighbour place are dropped
--       (neighbourKinds);
--    f. a place no kind answered for, and a new place beside a dot to
--       ignore: a local check per half of the kinds.
-- 3. A ring round the player's arrow for a dot under it (underArrow).
-- 4. Every filter off again: a place that still answers is a dot shown
--    whatever tracking is on (confirmKinds).
-- 5. A rough place (put down by a walking round) found again: swept with
--    its kind alone and moved (settleRough).
-- 6. Into the lists: which places are one dot is decided by the same-dot
--    rules in presence.lua (samePlace in addPlace and confirmKinds,
--    kindReach against the entries, onSameSpot for an old entry under a
--    dot shown whatever tracking is on); storePlace merges; what
--    was not found again in range is dropped (Store:dropExcept; kinds that
--    stay put only near, nothing under the arrow).
--
-- The walking round (module:presenceWalk): the same findGroup for the
-- player's own tracking, sweeping at PRESENCE_WALK, empty answers kept 10
-- seconds (Presence.EmptyMemory); its places are matched with the walking
-- memory: a new one is spoken when the lists do not hold it, a dot is gone
-- after GONE_SWEEPS rounds missing it near enough to judge. Its new places
-- are rough; once the player stops a moment, one round places the rough
-- ones in view again (module:walkTick, settleRough).
--
-- History in short: until 2026-12-15 every kind was a pass of its own over
-- the whole minimap (Booty Bay 45 s: 19 s sweeps, 24 s checks). On
-- 2026-12-16 a prototype placing each kind alone round the spots (no
-- placing with every kind on) was faster only while it missed dots; with
-- the points needed to name every kind it cost as much (ee45aa3f).

-- The walking memory by place (Presence.Memory).
module.presenceMemory = Presence.Memory.new()
-- Dots the arrival check logged (presenceArrival), by id.
local arrivalNoted = {}

-- Pause after a presence walking round before the next (seconds walking).
local PRESENCE_PAUSE = 2
-- Frames after a tracking switch before its dots answer (the probe's
-- passes answered on the first frame; two to spare).
local SWITCH_FRAMES = 3
-- The walking round's sweep round a heard spot: as the scan's, two
-- halvings. It was a third-size sweep of the band ahead (every 24 units):
-- simulated 2026-12-15 in a city it placed dots 20 to 38 yards off, made
-- up a third dot shown whatever tracking is on and missed a mailbox 64
-- yards from one; at 0.8 size every dot came within a few yards.
local PRESENCE_WALK = { scale = 0.8, step = 10, halvings = 2 }
-- The scan's sweep round a heard spot: 0.8 size, every 10 units, three
-- halvings. A dot answers within 11 to 16 units there, so two dots merge
-- into one patch only within about 55 yards (half size: 88; Booty Bay's
-- dots shown whatever tracking is on merged there, the closer look was
-- too large to run and they were placed 16 and 26 yards off, simulated
-- 2026-12-15). Over the whole minimap that would be 400 questions; round
-- a spot it is about 50.
local SCAN_SWEEP = { scale = 0.8, step = 10, halvings = 3 }

local presenceFilters = Presence.kindFilters
-- (defined with the guidance helpers below)
local goalDot

-- The passes for the tracking now (Presence.kindPasses); the tracking
-- spells' names label their categories.
local function kindPasses(sortable, spells)
    local passes, labels = Presence.kindPasses(sortable, spells, Scan.gatheringNames, GetLocale(), L["quest giver"], L["Unsorted"])
    for category, label in pairs(labels) do
        module.spellLabels[category] = label
    end
    return passes
end

-- Inside a running task: true when the shrunk minimap under the cursor
-- shows anything now (each frame nudged, up to six).
local function anyInRange(cursorX, cursorY)
    Engine.shrink(cursorX, cursorY)
    Engine.wait(2)
    return #Engine.readFirst(6) > 0
end

-- Inside a running task: where the minimap shows a dot now apart from the
-- dots at the ignore offsets (full-size units; dots shown whatever
-- tracking is on, known dots that answered at their place): spots ({ x,
-- y } offsets, Presence.descend). Without dots to ignore, one shrunk read
-- first: when it hears nothing, nothing is there. memo (the walking
-- rounds, optional): { memory (Presence.EmptyMemory), key, toWorld(ox, oy)
-- -> wx, wy, yards a unit, slack (yards) }: squares answered empty a few
-- seconds ago are not asked again, and every empty answer is remembered.
-- within (optional): only that part of the minimap (Presence.squaresNear).
-- The old check stopped at the first point that heard and then swept the
-- whole minimap; the descent goes on to where it heard, so the sweep asks
-- only there (Presence.nearSpots).
local function findSpots(task, state, cursorX, cursorY, ignore, memo, within, scales)
    if (ignore == nil or #ignore == 0) and within == nil then
        if not anyInRange(cursorX, cursorY) then
            if memo ~= nil then
                -- The shrunk read hears the whole view: all of it empty.
                local wx, wy, ypu = memo.toWorld(0, 0)
                if wx ~= nil then
                    memo.memory:record(memo.key, wx, wy, state.width / 2 * ypu - memo.slack, GetTime())
                end
            end
            return {}
        end
    end
    local function ask(_, scale, x, y)
        task.stats.questions = task.stats.questions + 1
        return #Engine.reader(state, cursorX, cursorY, scale)(x, y) > 0
    end
    local opts = { within = within, scales = scales }
    if memo ~= nil then
        opts = {
            within = within,
            scales = scales,
            knownEmpty = function(cell)
                local points = {}
                for _, p in ipairs(Presence.squarePoints(cell)) do
                    local wx, wy = memo.toWorld(p[1], p[2])
                    if wx == nil then
                        return false
                    end
                    tinsert(points, { wx, wy })
                end
                return memo.memory:covers(memo.key, points, GetTime())
            end,
            -- An empty answer vouches only for what the minimap shows: its
            -- disc ends at the view's rim (beyond, nothing was shown yet;
            -- 2026-12-15 simulated road: a mailbox walking into view was
            -- not looked for, the rim's answers reached 100 yards past it).
            onEmpty = function(x, y, reach)
                local wx, wy, ypu = memo.toWorld(x, y)
                local inside = state.width / 2 - math.sqrt(x * x + y * y)
                if wx ~= nil and inside > 0 then
                    memo.memory:record(memo.key, wx, wy, math.min(reach, inside) * ypu - memo.slack, GetTime())
                end
            end,
        }
    end
    local spots, asked, skipped = Presence.descend(state.width / 2, ignore, ask, opts)
    task.stats.knownEmpty = (task.stats.knownEmpty or 0) + skipped
    if #spots > 0 then
        -- Where it heard, so a walk tells a new dot from a dot to ignore
        -- heard after all.
        local nearest = nil
        for _, p in ipairs(ignore or {}) do
            local d = Scan.distance(spots[1].x, spots[1].y, p.x, p.y)
            nearest = (nearest == nil or d < nearest) and d or nearest
        end
        -- Every spot (a few), so a dot never heard shows in a log.
        local at = {}
        for i = 1, math.min(#spots, 6) do
            tinsert(at, string.format("%.0f %.0f", spots[i].x, spots[i].y))
        end
        logNote(string.format(
            "presence check heard %d spots at %s%s (nearest dot to ignore %s); %d questions, %d squares known empty",
            #spots,
            table.concat(at, "; "),
            #spots > 6 and " ..." or "",
            nearest ~= nil and string.format("%.0f units away", nearest) or "none",
            asked,
            skipped
        ))
    end
    return spots
end

-- Inside a running task: places a filter pass found that still answer with
-- every filter off show whatever tracking is on: one that came into range
-- after the first pass (2026-12-14: a dot 90 yards out answered from the
-- reagent pass on, and the probe found it with every filter off). They
-- take the first pass's kind. ask(place) -> dots at it now (asked on the
-- double-size minimap: on the full-size one a place 17 units from a dot
-- shown whatever tracking is on heard it, 2026-12-15 Booty Bay walk, and
-- the auctioneer by the bank was renamed unsorted). One renamed that is
-- the same dot as a place of that kind (Presence.samePlace, match for its
-- distance from px, py) is that dot found again and is dropped (a kind's
-- own sweep hears the dots shown whatever tracking is on too: two such
-- dots 115 yards out came twice, simulated Booty Bay 2026-12-15).
-- Returns how many changed.
local function confirmKinds(places, filters, firstPass, px, py, ask)
    local toCheck = {}
    for _, place in ipairs(places) do
        -- A dot under the arrow had this check where it was found. A known
        -- place answered at its place with its own kind on; asked with
        -- every filter off it can hear a neighbour shown whatever tracking
        -- is on (the kinds' check keeps it apart from one within
        -- SORT_CLEAR on purpose), and would be renamed or dropped.
        if not place.baseline and not place.under and not place.known then
            tinsert(toCheck, place)
        end
    end
    if #toCheck == 0 then
        return 0
    end
    setFilters(filters, nil)
    Engine.wait(SWITCH_FRAMES)
    local changed, renamed, said = 0, {}, {}
    for _, place in ipairs(toCheck) do
        local heard = #ask(place) > 0
        tinsert(said, string.format("%s at %.0f %.0f %s", place.label or place.category, place.wx, place.wy, heard and "answers" or "quiet"))
        if heard then
            place.category, place.label, place.flag, place.baseline = firstPass.category, firstPass.label, nil, true
            changed = changed + 1
            renamed[place] = true
        end
    end
    -- Each new place's answer (answers: shown whatever tracking is on,
    -- now unsorted).
    logNote("presence every filter off again: " .. table.concat(said, "; "))
    if changed > 0 then
        local kept = {}
        for _, place in ipairs(places) do
            local again = false
            if renamed[place] then
                local match = Presence.MATCH
                for _, other in ipairs(kept) do
                    if other.baseline and Presence.samePlace(place, other, match) then
                        again = true
                        break
                    end
                end
            end
            if not again then
                tinsert(kept, place)
            end
        end
        for i = #places, 1, -1 do
            places[i] = nil
        end
        for i, place in ipairs(kept) do
            places[i] = place
        end
    end
    return changed
end

-- Inside a running task: these passes' filters on together, the rest off.
local function switchTo(filters, list)
    setFilters(filters, Presence.filtersOn(list))
    Engine.wait(SWITCH_FRAMES)
end

-- Inside a running task: the dots of a group of passes (their filters on
-- at once), each with its kind. The scan and the walking rounds share it;
-- ctx says how each asks:
-- - task, state, cx, cy (the resting cursor), filters;
-- - askAt(cand, scale?) -> dots at a place now (full size unless scale);
-- - offsetOf(cand) -> its offset now;
-- - ignoreNow() -> offsets of the dots shown whatever tracking is on;
-- - sweepNear(spots, skip, close?) -> new places swept around the heard
--   spots (close: CLOSE_SWEEP, the double-size sweep round a place),
--   reach: the units around a spot that sweep covers;
-- - memo(list) -> the walking rounds' empty answers (optional);
-- - likely(pass) -> true when that kind was found near before.
-- known: places of the group's kinds from the lists or the walking memory
-- ({ wx, wy, ox?, oy?, match?, known = true, pass, label?, flag? }): a
-- known place keeps its own name and flag (label, flag), since pass is
-- only the first pass of its kind (four vendor filters share a kind).
-- 1. The known places are asked at their place; the ones that answer
--    are left out of the check (2026-12-15 Stormwind: a pass whose only
--    dot was known swept 3 s to find it again).
-- 2. The check (findSpots) finds where else something shows; only there
--    is swept (sweepNear).
-- 3. Which kind each place is: asked at the place with half the group on,
--    and so down (Presence.sortByKind). One check per group instead of one
--    per kind (2026-12-15 Booty Bay: 24 s of a 45 s scan were checks).
-- 4. A place that answers for two kinds is swept again around it with
--    each kind alone (two dots of different kinds touch there: one kind at
--    a time stands them apart, 2026-12-14 Stormwind). Around a place that
--    answered with the group on and for no kind alone (a patch's middle
--    between dots, or a dot shown whatever tracking is on that the first
--    group placed a few units off), the check is asked again in that part
--    only, with half the kinds on and so down while it hears, and swept
--    with each kind that does (lostSearch). Asked point by point on the
--    half-size minimap instead, such a place heard the dot shown whatever
--    tracking is on in every kind: 18 kinds swept for nothing (simulated
--    Booty Bay, 2026-12-15).
-- Returns results ({ cand, pass, dots }), info (counts for the log) and the
-- heard spots whose sweep found nothing new (offsets: shown whatever
-- tracking is on, left out of later groups).
-- Sorting asks a place on the double-size minimap, the point and four
-- points SORT_RING units round: a dot answers within 4.7 to 6.5 units
-- there, so a neighbour 15 units away stays quiet (on the full-size
-- minimap, 2026-12-15 Booty Bay, places 14 units from a dot shown whatever
-- tracking is on answered for every kind and were called auctioneer and
-- banker). A place closer than SORT_CLEAR to such a dot (its own place a
-- few units off besides) would still hear it: it is not sorted by asking;
-- a new one is looked for by the local check (lostSearch), a known one
-- keeps its kind.
local SORT_SCALE = 2
local SORT_RING = 4
local SORT_CLEAR = Presence.HEAR_MAX / SORT_SCALE + SORT_RING + 4
-- The local check's scales: down to 1.6, where a dot to ignore blinds
-- only about 11 units round it (21 on the check's 0.8).
local LOCAL_SCALES = { 0.4, 0.8, 1.6 }
-- Units round a dot to ignore that the check on its finest scale leaves
-- unasked (Presence.descend), asked again on LOCAL_SCALES by findGroup.
local IGNORE_REACH = Presence.ignoreRadius(Presence.PROBE_SCALES[#Presence.PROBE_SCALES])
-- Units round a place beside such a dot that its local check covers: the
-- last scale's square that hears its dot lies within about 8 units of it,
-- the place a few units off besides.
local BESIDE_REACH = 12
-- A kind that answered alone at its place but whose sweep placed nothing
-- (the patch taken for a dot shown whatever tracking is on: 2026-12-15
-- 21:37 Booty Bay, the mailbox by the bank, 34 yards from such a dot the
-- first group had placed 19 yards off) is swept again close round the
-- place on the double-size minimap: a dot answers within about 6.5 units
-- there, so the two stand apart. near: the dot that answered lies within
-- SORT_CLEAR of the place, a cell hears it from HEAR_MAX / 2.
local CLOSE_SWEEP = { scale = 2, step = 5, halvings = 2, near = SORT_CLEAR + Presence.HEAR_MAX / 2 + 4 }

local function findGroup(ctx, list, known)
    local info = { known = #known, still = 0, spots = 0, fresh = 0, twoKinds = 0, lost = 0, beside = 0 }
    switchTo(ctx.filters, list)
    local items = {}
    local skip = ctx.ignoreNow()
    local ignored = ctx.ignoreNow()
    local results = {}
    -- New places beside a dot shown whatever tracking is on, for the local
    -- check (offsets).
    local besideAt = {}
    local function besideIgnored(cand)
        local ox, oy = ctx.offsetOf(cand)
        return ox ~= nil and Presence.nearAnyOffset(ox, oy, ignored, SORT_CLEAR), ox, oy
    end
    for _, k in ipairs(known) do
        local dots = ctx.askAt(k)
        if #dots > 0 then
            info.still = info.still + 1
            local beside, ox, oy = besideIgnored(k)
            if beside and #list > 1 then
                -- Sorting would hear the dot beside it: its kind as known.
                info.beside = info.beside + 1
                tinsert(results, { cand = k, pass = k.pass, dots = dots })
            else
                tinsert(items, { cand = k, dots = dots })
            end
            if ox ~= nil then
                tinsert(skip, { x = ox, y = oy })
            end
        end
    end
    local memo = ctx.memo ~= nil and ctx.memo(list) or nil
    local spots = findSpots(ctx.task, ctx.state, ctx.cx, ctx.cy, skip, memo)
    -- The check leaves IGNORE_REACH round a dot to ignore unasked: on its
    -- 0.8 minimap that dot answers there. 2026-12-16 Booty Bay, standing
    -- 16 yards from a quest giver dot, the bank 41 yards beyond it lay in
    -- that blind ring: a scan found nothing at all of the banker, the
    -- auctioneer and the mailbox. That ring is asked again on the local
    -- check's scales, where the dot blinds only about 11 units round it.
    -- Not while walking: the ring moves with the player and a dot in it is
    -- heard a few rounds later (asked every round, the rounds near quest
    -- givers took 15 to 20 percent longer, simulated).
    -- Standing, the ring stays where it is: asked in the standing rounds
    -- too (2026-12-17). A known dot that answered at its place is left out
    -- the same way and blinds the same ring: 2026-12-17 Stormwind, a scan
    -- beside a known mailbox never heard the second one 20 yards on (12
    -- units, inside its 21); asked round those too.
    if (ctx.memo == nil or ctx.task.standing) and not list[1].baseline and #skip > 0 then
        local near = findSpots(ctx.task, ctx.state, ctx.cx, ctx.cy, skip, memo,
            Presence.squaresNear(skip, IGNORE_REACH), LOCAL_SCALES)
        info.ringSpots = #near
        for _, s in ipairs(near) do
            if not Presence.nearAnyOffset(s.x, s.y, spots, ctx.reach) then
                tinsert(spots, s)
            end
        end
    end
    info.spots = #spots
    local fresh = #spots > 0 and ctx.sweepNear(spots, skip) or {}
    info.fresh = #fresh
    for _, c in ipairs(fresh) do
        local beside, ox, oy = besideIgnored(c)
        if beside and #list > 1 then
            info.beside = info.beside + 1
            tinsert(besideAt, { x = ox, y = oy, cand = c })
        else
            tinsert(items, { cand = c })
        end
    end
    -- Heard spots with no new place near them.
    local quiet = {}
    if #spots > 0 then
        local reach = ctx.reach
        for _, s in ipairs(spots) do
            local near = false
            for _, c in ipairs(fresh) do
                local ox, oy = ctx.offsetOf(c)
                if ox ~= nil and Scan.distance(ox, oy, s.x, s.y) <= reach then
                    near = true
                    break
                end
            end
            if not near then
                tinsert(quiet, s)
            end
        end
    end

    if #list == 1 then
        -- One kind: every place is that kind; the game's name read at it.
        -- A new one is put down by that kind's own sweep (exact: two dots
        -- of it 27 yards apart stay two; simulated 2026-12-16, two quest
        -- givers fell under the match for the distance).
        for _, it in ipairs(items) do
            if not it.cand.known then
                it.cand.exact = true
            end
            tinsert(results, { cand = it.cand, pass = list[1], dots = it.dots or ctx.askAt(it.cand) })
        end
        return results, info, quiet
    end
    local sorted, lost = Presence.sortByKind(list, items, function(g)
        switchTo(ctx.filters, g)
    end, function(cand)
        return ctx.askAt(cand, SORT_SCALE, SORT_RING)
    end, ctx.likely)

    -- Swept again around places with one kind on: its dots of that kind
    -- there (one sweep for all of that kind's places).
    -- Each place is asked first with this kind alone, as the sorting asked
    -- it: the sorting can name a kind it never asked alone (the other half
    -- was quiet), and a place that heard a neighbour of another kind gets
    -- a kind it does not have. Quiet there, no dot of it answered the
    -- sorting and its sweep is left out (2026-12-15 20:57 Booty Bay: a
    -- stable master, a repairer and a trainer swept by the flight master
    -- for nothing, about 1 s each).
    -- Per place of two kinds, what it answered (logged once all kinds
    -- were asked alone): which kind a place really is shows only here
    -- (2026-12-16 Booty Bay: a spot by the flight master answered the
    -- mailbox and the trainer each alone and became a mailbox).
    local twoKinds, twoKindOrder = {}, {}
    local function closer(pass, cands)
        switchTo(ctx.filters, { pass })
        local at = {}
        for _, cand in ipairs(cands) do
            local ox, oy = ctx.offsetOf(cand)
            local heard = ox ~= nil and #ctx.askAt(cand, SORT_SCALE, SORT_RING) > 0
            if heard then
                tinsert(at, { x = ox, y = oy })
            end
            if twoKinds[cand] ~= nil then
                tinsert(twoKinds[cand].alone, (pass.log or pass.label) .. (heard and " yes" or " no"))
            end
        end
        local stats = ctx.task.stats
        local cells0, heard0, ignored0 = stats.sweepCells or 0, stats.sweepHeard or 0, stats.ignored or 0
        local found = #at > 0 and ctx.sweepNear(at, ctx.ignoreNow()) or {}
        local close = nil
        local nearestIgnore = nil
        if #at > 0 and #found == 0 then
            found = ctx.sweepNear(at, ctx.ignoreNow(), CLOSE_SWEEP)
            close = #found
            -- How far the nearest dot to ignore lay (units): a patch is
            -- taken for one within a sweep step (2026-12-16 Booty Bay: the
            -- bank mailbox lost so, its dot to ignore not known).
            for _, a in ipairs(at) do
                for _, p in ipairs(ctx.ignoreNow()) do
                    local d = Scan.distance(a.x, a.y, p.x, p.y)
                    if nearestIgnore == nil or d < nearestIgnore then
                        nearestIgnore = d
                    end
                end
            end
        end
        logNote(string.format(
            "presence places of two kinds: %s alone round %d of them, %d answered alone, %d places swept%s",
            pass.log or pass.label,
            #cands,
            #at,
            #found,
            -- Answered alone, swept for nothing at first (the 2026-12-15
            -- Booty Bay mailbox by the bank, twice): what the sweeps heard.
            close ~= nil and string.format(
                " (first sweep nothing; sweeps: %d cells asked, %d heard, %d patches taken for a dot to ignore, nearest dot to ignore %s; %d placed close round at double size)",
                (stats.sweepCells or 0) - cells0,
                (stats.sweepHeard or 0) - heard0,
                (stats.ignored or 0) - ignored0,
                nearestIgnore ~= nil and string.format("%.0f units away", nearestIgnore) or "none",
                close
            ) or ""
        ))
        if #found == 0 then
            -- Nothing of this kind there after all: only a known place of
            -- this kind stays (2026-12-15 Booty Bay: places kept here took
            -- the kind of whatever was asked first).
            for _, cand in ipairs(cands) do
                if cand.known and cand.pass.category == pass.category then
                    tinsert(results, { cand = cand, pass = pass, dots = {} })
                end
            end
        end
        for _, c in ipairs(found) do
            -- Swept with this kind alone: placed to a few yards.
            c.exact = true
            tinsert(results, { cand = c, pass = pass, dots = ctx.askAt(c) })
        end
    end
    local byCand, order = {}, {}
    for _, s in ipairs(sorted) do
        if byCand[s.cand] == nil then
            byCand[s.cand] = {}
            tinsert(order, s.cand)
        end
        tinsert(byCand[s.cand], s)
    end
    -- A known place that answered for its own kind and for others, each
    -- with another place of that kind beside it (the full-size question
    -- hears about 20 units round): the others are the neighbours' (2026-12-
    -- 15 simulated city: an innkeeper and a food vendor 13 yards apart were
    -- swept again on every repeat scan). A known place whose own kind did
    -- not answer, every kind it answered for with such a neighbour: it only
    -- heard the neighbours, its own dot did not show (no entry; 2026-12-16
    -- Booty Bay: a repairer seen from the flight master answered through an
    -- auctioneer 15 yards away and was made an auctioneer).
    local function neighbourKinds(cand, entries)
        if not cand.known then
            return entries
        end
        local own = nil
        for _, s in ipairs(entries) do
            if s.pass.category == cand.pass.category then
                own = s
            end
        end
        local ox, oy = ctx.offsetOf(cand)
        if ox == nil then
            return entries
        end
        local reach = Presence.HEAR_MAX + Presence.PLACE_RING
        for _, s in ipairs(entries) do
            if s ~= own then
                local explained = false
                for _, other in ipairs(sorted) do
                    -- Only a place that is of that kind explains it: a
                    -- known one of that kind, or a new one that heard that
                    -- kind alone. Two known places that both heard a third
                    -- kind explained it to each other (2026-12-16 simulated
                    -- Booty Bay bank: the mailbox beside the auctioneer and
                    -- the banker was never swept).
                    local ofThatKind = other.cand.known and other.cand.pass.category == s.pass.category
                        or (not other.cand.known and #byCand[other.cand] == 1)
                    if other.cand ~= cand and other.pass.category == s.pass.category and ofThatKind then
                        local x, y = ctx.offsetOf(other.cand)
                        if x ~= nil and Scan.distance(x, y, ox, oy) <= reach then
                            explained = true
                            break
                        end
                    end
                end
                if not explained then
                    return entries
                end
            end
        end
        return { own }
    end
    local again, passOrder = {}, {}
    for _, cand in ipairs(order) do
        local entries = neighbourKinds(cand, byCand[cand])
        if #entries == 0 then
            info.neighbours = (info.neighbours or 0) + 1
        elseif #entries == 1 then
            tinsert(results, entries[1])
        else
            info.twoKinds = info.twoKinds + 1
            local together = {}
            for _, s in ipairs(entries) do
                tinsert(together, s.pass.log or s.pass.label)
            end
            twoKinds[cand] = { together = together, alone = {} }
            tinsert(twoKindOrder, cand)
            for _, s in ipairs(entries) do
                if again[s.pass] == nil then
                    again[s.pass] = {}
                    tinsert(passOrder, s.pass)
                end
                tinsert(again[s.pass], cand)
            end
        end
    end
    local lostAt = {}
    -- A known place's own kind first: when both kinds' sweeps find the one
    -- spot (two dots too close to tell apart, an auctioneer and a repairer
    -- 11 yards apart), the place keeps its kind instead of turning into the
    -- other on every repeat scan (simulated Booty Bay 2026-12-15).
    local function ownKindOf(pass)
        for _, cand in ipairs(again[pass]) do
            if cand.known and cand.pass.category == pass.category then
                return true
            end
        end
        return false
    end
    local ordered = {}
    for _, pass in ipairs(passOrder) do
        if ownKindOf(pass) then
            tinsert(ordered, pass)
        end
    end
    for _, pass in ipairs(passOrder) do
        if not ownKindOf(pass) then
            tinsert(ordered, pass)
        end
    end
    for _, pass in ipairs(ordered) do
        closer(pass, again[pass])
    end
    for _, cand in ipairs(twoKindOrder) do
        local t = twoKinds[cand]
        logNote(string.format(
            "presence place of two kinds at world %.1f %.1f (%s): with the group on %s; each alone: %s",
            cand.wx or 0,
            cand.wy or 0,
            cand.known and ("known " .. (cand.label or cand.pass.label)) or "new",
            table.concat(t.together, ", "),
            table.concat(t.alone, ", ")
        ))
    end
    -- Asked once more with the whole group on: a place that answers again
    -- holds dots no single kind reached (two merged, or one under the
    -- arrow); one that stays quiet now answered the group only by a
    -- stale read (the tracking switch not shown yet: SWITCH_FRAMES, under
    -- a city's load), which the log tells apart (2026-12-17).
    local lostNew = {}
    for _, l in ipairs(lost) do
        if not l.cand.known then
            tinsert(lostNew, l.cand)
        end
    end
    if #lostNew > 0 then
        switchTo(ctx.filters, list)
        info.lostAgain = 0
        for _, cand in ipairs(lostNew) do
            if #ctx.askAt(cand, SORT_SCALE, SORT_RING) > 0 then
                info.lostAgain = info.lostAgain + 1
            end
        end
    end
    for _, l in ipairs(lost) do
        info.lost = info.lost + 1
        if l.cand.known then
            -- It answered with the group on: still there, its kind as known.
            tinsert(results, { cand = l.cand, pass = l.cand.pass, dots = {} })
        else
            local ox, oy = ctx.offsetOf(l.cand)
            if ox ~= nil then
                tinsert(lostAt, { x = ox, y = oy })
            end
        end
    end
    if #lostAt > 0 or #besideAt > 0 then
        -- Left out: the dots to ignore and every place found so far.
        local leaveOut = ctx.ignoreNow()
        for _, p in ipairs(skip) do
            tinsert(leaveOut, p)
        end
        for _, r in ipairs(results) do
            local ox, oy = ctx.offsetOf(r.cand)
            if ox ~= nil then
                tinsert(leaveOut, { x = ox, y = oy })
            end
        end
        -- A place no single kind answered at is most often the middle of
        -- two dots the sweep took for one (a patch no larger than one
        -- dot's: two mailboxes 33 yards apart in Stormwind's small scale)
        -- or a dot under the player's arrow heard only round it. Swept
        -- close round it on the double-size minimap with the group on,
        -- where two dots stand apart, each new place sorted at its place
        -- as before. Only what that leaves goes to the local checks below,
        -- which hear every neighbour in a crowded square and so split
        -- down to single kinds: 2026-12-17 Stormwind, six such places
        -- took 30 checks and 40 of a scan's 77 seconds.
        if #lostAt > 0 then
            switchTo(ctx.filters, list)
            local again = ctx.sweepNear(lostAt, leaveOut, CLOSE_SWEEP)
            info.lostClose = #again
            if #again > 0 then
                local items2 = {}
                for _, c in ipairs(again) do
                    tinsert(items2, { cand = c })
                end
                local sorted2 = Presence.sortByKind(list, items2, function(g)
                    switchTo(ctx.filters, g)
                end, function(cand)
                    return ctx.askAt(cand, SORT_SCALE, SORT_RING)
                end, ctx.likely)
                local placedAt = {}
                for _, r in ipairs(sorted2) do
                    info.lostFound = (info.lostFound or 0) + 1
                    tinsert(results, r)
                    local ox, oy = ctx.offsetOf(r.cand)
                    if ox ~= nil then
                        tinsert(placedAt, { x = ox, y = oy })
                        tinsert(leaveOut, { x = ox, y = oy })
                    end
                end
                local still = {}
                for _, a in ipairs(lostAt) do
                    if not Presence.nearAnyOffset(a.x, a.y, placedAt, CLOSE_SWEEP.near) then
                        tinsert(still, a)
                    end
                end
                lostAt = still
            end
        end
        local function lostSearch(group, centers)
            switchTo(ctx.filters, group)
            info.lostChecks = (info.lostChecks or 0) + 1
            local heard = findSpots(ctx.task, ctx.state, ctx.cx, ctx.cy, leaveOut, nil, Presence.squaresNear(centers, ctx.reach), LOCAL_SCALES)
            if #heard == 0 then
                return
            end
            if #group == 1 then
                for _, c in ipairs(ctx.sweepNear(heard, leaveOut)) do
                    info.lostFound = (info.lostFound or 0) + 1
                    tinsert(results, { cand = c, pass = group[1], dots = ctx.askAt(c) })
                end
                return
            end
            local a, b = Presence.splitKinds(group, ctx.likely)
            lostSearch(a, heard)
            lostSearch(b, heard)
        end
        -- A new place beside a dot shown whatever tracking is on: its own
        -- place is good (the sweep left that dot out), only its kind is
        -- asked, by the local check close round it with half the kinds on
        -- and so down; nothing swept again (2026-12-15 Booty Bay: a
        -- walking round looked for one mailbox that way, check and sweep
        -- per half, 11.7 s).
        local function besideSearch(group, cands)
            switchTo(ctx.filters, group)
            info.lostChecks = (info.lostChecks or 0) + 1
            local at = {}
            for _, c in ipairs(cands) do
                tinsert(at, { x = c.x, y = c.y })
            end
            local heard = findSpots(ctx.task, ctx.state, ctx.cx, ctx.cy, leaveOut, nil, Presence.squaresNear(at, BESIDE_REACH), LOCAL_SCALES)
            local near = {}
            for _, c in ipairs(cands) do
                if Presence.nearAnyOffset(c.x, c.y, heard, BESIDE_REACH) then
                    tinsert(near, c)
                end
            end
            if #near == 0 then
                return
            end
            if #group == 1 then
                for _, c in ipairs(near) do
                    info.lostFound = (info.lostFound or 0) + 1
                    tinsert(results, { cand = c.cand, pass = group[1], dots = ctx.askAt(c.cand, SORT_SCALE, SORT_RING) })
                end
                return
            end
            local a, b = Presence.splitKinds(group, ctx.likely)
            besideSearch(a, near)
            besideSearch(b, near)
        end
        if #lostAt > 0 then
            lostSearch(list, lostAt)
        end
        if #besideAt > 0 then
            besideSearch(list, besideAt)
        end
    end
    return results, info, quiet
end

-- "18 kinds at once: 2 of 3 known, 1 spot heard, 2 new places swept" for
-- the scan's and the walking round's log.
local function groupLogText(label, info)
    return string.format(
        "%s: %d of %d known, %d spots heard, %d new places swept%s%s%s",
        label,
        info.still,
        info.known,
        info.spots,
        info.fresh,
        info.twoKinds > 0 and (", " .. info.twoKinds .. " places of two kinds looked at again") or "",
        (info.neighbours or 0) > 0
                and (", " .. info.neighbours .. " known places heard only their neighbours (not shown)")
            or "",
        (info.lost > 0 or info.beside > 0) and string.format(
            ", %d places no single kind answered for (%s answered the group again), %d beside a dot shown whatever tracking is on (%d placed close round them at double size, %d checks around them, %d places found there)",
            info.lost,
            info.lostAgain ~= nil and tostring(info.lostAgain) or "none asked",
            info.beside,
            info.lostClose or 0,
            info.lostChecks or 0,
            info.lostFound or 0
        ) or ""
    )
end

-- World places of the group members (raid or party), where the game gives
-- them.
local function groupPoints()
    local points = {}
    local inRaid = IsInRaid ~= nil and IsInRaid()
    for i = 1, inRaid and 40 or 4 do
        local unit = (inRaid and "raid" or "party") .. i
        if UnitExists(unit) and not UnitIsUnit(unit, "player") then
            local x, y = UnitPosition(unit)
            if not WowVision.isSecret(x) and not WowVision.isSecret(y) and x ~= nil and y ~= nil then
                tinsert(points, { wx = x, wy = y })
            end
        end
    end
    return points
end

-- ---- rough places placed again ----
-- A walking round places a new dot while the player moves: two halvings,
-- and the player drifts between questions. 2026-12-16 Booty Bay: the bank
-- mailbox, first found by a round 106 yards off, was put 15 yards east of
-- its place, and the scans at the bank only confirmed it there (a known
-- place is asked at its place, never placed again). Such a place is rough
-- until a standing check (the scan, or the walking round once the player
-- stops, module:walkTick) sweeps round it with its kind alone at the
-- scan's precision; the nearest dot within the match for its distance is
-- where it is. Nothing found: it stays as it was (whether it is still
-- there is the round's or the scan's own judgement).
local SETTLE_SWEEP = {
    scale = SCAN_SWEEP.scale,
    step = SCAN_SWEEP.step,
    halvings = SCAN_SWEEP.halvings,
    refine = true,
    near = Presence.localRadius(SCAN_SWEEP.scale, SCAN_SWEEP.step),
}

-- places: the scan's or round's places; passes: every pass asked (its
-- kind's filters switched on alone); px, py: the player. Moves each rough
-- known place found again (place.settled = yards moved); returns how
-- many moved.
local function settleRough(ctx, places, passes, px, py)
    local moved = 0
    for _, place in ipairs(places) do
        local ox, oy = ctx.offsetOf(place)
        if place.rough and place.known and not place.baseline and ox ~= nil then
            local group = {}
            for _, pass in ipairs(passes) do
                if pass.category == place.category and not pass.baseline then
                    tinsert(group, pass)
                end
            end
            if #group > 0 then
                switchTo(ctx.filters, group)
                local best, bestD = nil, place.match or Presence.MATCH
                for _, c in ipairs(ctx.sweepNear({ { x = ox, y = oy } }, ctx.ignoreNow(), SETTLE_SWEEP)) do
                    local d = Scan.distance(c.wx, c.wy, place.wx, place.wy)
                    if d <= bestD then
                        best, bestD = c, d
                    end
                end
                if best ~= nil then
                    logNote(string.format(
                        "presence placed again: %s moved %.1f yd to world %.1f %.1f",
                        place.label or place.category,
                        bestD,
                        best.wx,
                        best.wy
                    ))
                    place.wx, place.wy, place.ox, place.oy = best.wx, best.wy, best.ox, best.oy
                    place.settled = bestD
                    moved = moved + 1
                end
            end
        end
    end
    return moved
end

-- What a found dot is called in lists: its kind (the tracking type's own
-- name); the game's name of it is secret.
local function placeName(place)
    return place.label or module:categoryLabel(place.category)
end

-- A list entry as the same-dot rules see it (Presence.kindReach): a known
-- place.
local LIST_ENTRY = { known = true }

-- A found dot with a real place into the list, known by place (its kind
-- as the name, the game's secret name kept as text to speak). match:
-- yards within which an entry of its kind is this one. rough: placed by
-- a walking round (settleRough); a known place keeps the entry's mark.
-- taken: entry ids other places of the same scan or round hold, each
-- added to once stored (Store:upsert). Returns the entry and whether it
-- is new.
local function storePlace(place, continent, mapId, indoors, match, rough, taken)
    local fields = {
        name = placeName(place),
        byPlace = true,
        category = place.category,
        flag = place.flag,
        indoors = indoors or place.otherLevel == true,
        wx = place.wx,
        wy = place.wy,
        continent = continent,
        mapId = mapId,
    }
    if not place.known then
        fields.rough = rough == true
    end
    local entry, isNew = storeEntry(fields, match, taken)
    entry.text = place.text
    if taken ~= nil then
        taken[entry.id] = true
    end
    return entry, isNew
end

-- A list entry placed again (settleRough): moved, no longer rough.
local function moveEntry(entryId, wx, wy)
    local entry = module.store:byId(entryId)
    if entry ~= nil then
        entry.wx, entry.wy, entry.rough = wx, wy, false
        entry.x, entry.y = module._mapPosition(entry.mapId, entry.continent, wx, wy)
    end
end

-- The kind a dot's spoken name is followed by, nil where the game's name
-- says it already (a mailbox, a gathering node) or "unsorted" would say
-- nothing.
local function placeKind(place)
    if place.category == "mailboxes" or place.category == "unsorted" or place.category:sub(1, 6) == "spell:" then
        return nil
    end
    return placeName(place)
end

-- What the walking check says of a new dot: the game's name and its kind
-- where the name does not say it, no distance or direction (user
-- 2026-12-14: those belong in the scanner's lists, F9).
local function placeSpeech(place)
    local kind = placeKind(place)
    if place.text == nil then
        return kind or placeName(place)
    end
    return kind ~= nil and (place.text .. ", " .. kind) or place.text
end

-- "(name) Innkeeper, 120 yards, ahead left": a found dot for the log, the
-- secret name only marked; where it is (a rim dot: far and the direction).
local function placeLogText(place)
    local maps = WowVision.base.navigation and WowVision.base.navigation.maps
    local where = nil
    if maps ~= nil then
        if place.rim then
            local direction = maps:directionTo(place.wx, place.wy)
            where = L["far"] .. (direction ~= nil and (", " .. direction) or "")
        else
            where = maps:whereText(place.wx, place.wy)
        end
    end
    local text = (placeKind(place) or placeName(place)) .. (where ~= nil and (", " .. where) or "")
    return place.text ~= nil and ("(name) " .. text) or text
end

local nameAt, addPlace = Presence.nameAt, Presence.addPlace

-- Inside a running scan or standing walking round: a dot under the
-- player's arrow, which answers only round the arrow (Presence.UNDER_ARROW),
-- asked on a ring beside it (Presence.underArrow) and added to places at
-- the player. passes[1]: the pass of every filter off; rest: the kinds'
-- group. The scan's step until 2026-12-17; a walking round moves on and
-- soon hears such a dot, but standing beside a mailbox the rounds never
-- did (Stormwind, the mailbox the player stood at).
function askUnderArrow(ctx, places, passes, rest, group, px, py)
    local task = ctx.task
    local q0, t0 = task.stats.questions, GetTime()
    local read = Engine.reader(ctx.state, ctx.cx, ctx.cy, Presence.PLACE_SCALE)
    local placed = {}
    for _, place in ipairs(places) do
        local ox, oy = ctx.offsetOf(place)
        if ox ~= nil then
            tinsert(placed, { x = ox, y = oy, category = place.category })
        end
    end
    local under = Presence.underArrow({
        all = function()
            switchTo(ctx.filters, rest)
        end,
        none = function()
            switchTo(ctx.filters, { passes[1] })
        end,
        kinds = rest or {},
        switch = function(g)
            switchTo(ctx.filters, g)
        end,
        ask = function(x, y)
            task.stats.questions = task.stats.questions + 1
            return read(x, y)
        end,
        placed = placed,
        ignore = ctx.ignoreNow(),
    })
    local found, added = {}, 0
    for _, pass in ipairs(under.baseline and { passes[1] } or under.kinds) do
        local why = addPlace(places, {
            wx = px,
            wy = py,
            ox = 0,
            oy = 0,
            match = Presence.MATCH,
            category = pass.category,
            label = pass.label,
            flag = pass.flag,
            baseline = pass.baseline,
            under = true,
        }, group, px, py)
        if why == nil then
            added = added + 1
        end
        tinsert(found, (pass.log or pass.label) .. (why ~= nil and (" (" .. why .. ")") or ""))
    end
    -- The scan logs it always; the standing rounds, which ask it every
    -- round, only when it found something (else every round broke the
    -- quiet rounds' one line).
    if #found > 0 or ctx.memo == nil then
        logNote(string.format(
            "presence under the arrow: %d questions, the ring of %d points answered at %d with every filter off, at %d with every kind on; %s; %.1f s",
            task.stats.questions - q0,
            Presence.UNDER_DIRECTIONS,
            under.heardNone,
            under.heardAll,
            #found > 0 and ("found " .. table.concat(found, ", ")) or "nothing there",
            GetTime() - t0
        ))
    end
    return added
end

-- The kinds found near before (the lists' entries and the walking memory
-- within radius): checked apart from the rest when sorting, so the kinds
-- never seen here are cleared with one question a place.
local function likelyKinds(store, memory, px, py, continent, radius)
    local set = {}
    for _, near in ipairs(store:around(px, py, continent, radius)) do
        set[near.entry.category] = true
    end
    for _, dot in ipairs(memory.dots) do
        if dot.continent == continent and Scan.distance(dot.wx, dot.wy, px, py) <= radius then
            set[dot.category] = true
        end
    end
    return function(pass)
        return set[pass.category] == true
    end
end

function module:presenceScanBody(task, px, py, continent, mapId, viewRadius)
    local state = task.state
    local filters, spells = Scan.splitTracking(state.tracking)
    local passes = kindPasses(presenceFilters(filters, false), spells)
    -- Only the game's indoors: the minimap's small scale holds most of
    -- Stormwind while the player is outdoors (2026-12-14, said "indoors").
    local indoors = IsIndoors ~= nil and IsIndoors() == true
    local radius = state.width / 2
    local yardsPerUnit = viewRadius / radius
    local facing = task.rotating and task.facing or 0
    task.stats.method = string.format(
        "presence: every filter off, then every kind at once; swept at size %.2f, step %d, %d halvings only where the check heard; kinds asked at each place",
        SCAN_SWEEP.scale,
        SCAN_SWEEP.step,
        SCAN_SWEEP.halvings
    )
    local group = groupPoints()
    local store = self.store
    local places, passLog = {}, {}
    -- Offsets of the dots shown whatever tracking is on, left out of the
    -- kinds' check: the first group's, and a dot the kinds' group meets
    -- again where the first placed one (2026-12-15 Booty Bay: a quest
    -- giver the first pass merged with its neighbours answered in all 18
    -- kind passes, each swept for nothing, 74 s).
    local ignore = {}
    local function toCand(offset)
        local north, west = Scan.offsetToWorld(offset[1], offset[2], yardsPerUnit, facing)
        return { ox = offset[1], oy = offset[2], wx = px + north, wy = py + west, otherLevel = offset.otherLevel }
    end
    local ctx = {
        task = task,
        state = state,
        cx = task.cursorX,
        cy = task.cursorY,
        filters = filters,
        reach = Presence.localRadius(SCAN_SWEEP.scale, SCAN_SWEEP.step),
        -- A place's dots on the full-size minimap (Presence.askAround).
        askAt = function(cand, scale, ring)
            local read = Engine.reader(state, task.cursorX, task.cursorY, scale or Presence.PLACE_SCALE)
            return Presence.askAround(function(ox, oy)
                task.stats.questions = task.stats.questions + 1
                return read(ox, oy)
            end, cand.ox, cand.oy, ring)
        end,
        offsetOf = function(cand)
            return cand.ox, cand.oy
        end,
        ignoreNow = function()
            local out = {}
            for _, p in ipairs(ignore) do
                tinsert(out, p)
            end
            return out
        end,
        sweepNear = function(spots, skip, close)
            local how = close or SCAN_SWEEP
            -- A lone dot placed by its edges (Presence.edgePlace); the
            -- rest swept as before.
            local edgeOut = {}
            if close == nil and Presence.EDGE_PLACE then
                local scale = SCAN_SWEEP.scale
                local read = Engine.reader(state, task.cursorX, task.cursorY, scale)
                local function ask(x, y)
                    task.stats.questions = task.stats.questions + 1
                    return #read(x, y) > 0
                end
                local hmax = Presence.HEAR_MAX / scale
                local guard = 3 * hmax + 2
                local done, rest = {}, {}
                for _, s in ipairs(spots) do
                    local sx, sy = s.x or s[1], s.y or s[2]
                    if Presence.nearAnyOffset(sx, sy, done, hmax) then
                        -- the dot placed already
                    elseif Presence.nearAnyOffset(sx, sy, skip, guard) then
                        tinsert(rest, s)
                    else
                        local x, y, n = Presence.edgePlace(ask, sx, sy, scale)
                        task.stats.edgeQuestions = (task.stats.edgeQuestions or 0) + n
                        if x ~= nil then
                            task.stats.edgePlaced = (task.stats.edgePlaced or 0) + 1
                            tinsert(done, { x = x, y = y })
                            tinsert(edgeOut, toCand({ x, y }))
                        else
                            task.stats.edgeFallback = (task.stats.edgeFallback or 0) + 1
                            tinsert(rest, s)
                        end
                    end
                end
                if #rest == 0 then
                    return edgeOut
                end
                spots = rest
            end
            local opts = {
                scale = how.scale,
                step = how.step,
                halvings = how.halvings,
                refine = true,
                ignore = #skip > 0 and skip or nil,
                cellFilter = Presence.nearSpots(spots, close ~= nil and close.near or Presence.localRadius(SCAN_SWEEP.scale, SCAN_SWEEP.step)),
            }
            local found = sweepPositions(task, { { name = Scan.PRESENT } }, radius, opts) or {}
            local out = edgeOut
            for _, offset in ipairs(found[Scan.PRESENT] or {}) do
                tinsert(out, toCand(offset))
            end
            return out
        end,
        likely = likelyKinds(store, self.presenceMemory, px, py, continent, viewRadius),
    }
    -- The list's entries of a pass's kind in range, with their offsets;
    -- each once (several filters share a kind: four kinds of vendor).
    local knownTaken = {}
    local function knownOf(pass, into)
        for _, near in ipairs(store:around(px, py, continent, viewRadius * 0.9, pass.category)) do
            local e = near.entry
            -- One found the other way does not show now (Store:dropExcept).
            if ((e.indoors == true) == indoors or e.seenBoth == true) and not knownTaken[e] then
                knownTaken[e] = true
                local ox, oy = Scan.worldToOffset(e.wx - px, e.wy - py, yardsPerUnit, facing)
                tinsert(into, {
                    wx = e.wx,
                    wy = e.wy,
                    ox = ox,
                    oy = oy,
                    known = true,
                    pass = pass,
                    label = e.name,
                    flag = e.flag,
                    rough = e.rough,
                    entryId = e.id,
                })
            end
        end
        return into
    end
    -- A group's results into the scan's places; returns the places added
    -- by kind ("Mailbox 2").
    local function addResults(results)
        local counts, order = {}, {}
        for _, r in ipairs(results) do
            local c, pass = r.cand, r.pass
            local why = addPlace(places, {
                wx = c.wx,
                wy = c.wy,
                ox = c.ox,
                oy = c.oy,
                category = pass.category,
                label = c.label or pass.label,
                flag = c.known and c.flag or pass.flag,
                baseline = pass.baseline,
                otherLevel = c.otherLevel,
                known = c.known,
                exact = c.exact,
                rough = c.rough,
                entryId = c.entryId,
                text = nameAt(r.dots or {}),
            }, group, px, py)
            if (pass.baseline and why == nil) or why == "same" then
                tinsert(ignore, { x = c.ox, y = c.oy })
            end
            if why == nil then
                local label = pass.log or pass.label
                if counts[label] == nil then
                    counts[label] = 0
                    tinsert(order, label)
                end
                counts[label] = counts[label] + 1
            elseif why == "group" then
                task.stats.group = (task.stats.group or 0) + 1
            end
        end
        local parts = {}
        for _, label in ipairs(order) do
            tinsert(parts, label .. " " .. counts[label])
        end
        return #parts > 0 and table.concat(parts, ", ") or "nothing"
    end
    local started = GetTime()
    logNote(string.format("presence scan started: %d kinds, view radius %.0f", #passes, viewRadius))
    local function groupDone(label, info, added, questionsBefore, startedAt)
        local text = groupLogText(label, info) .. "; found " .. added
        tinsert(passLog, text)
        logNote(string.format(
            "presence scan %s; %d questions, %.1f s; scan %.1f s so far",
            text,
            task.stats.questions - questionsBefore,
            GetTime() - startedAt,
            GetTime() - started
        ))
    end

    -- Every filter off: the dots shown whatever tracking is on.
    local q0, t0 = task.stats.questions, GetTime()
    local results, info, quiet = findGroup(ctx, { passes[1] }, knownOf(passes[1], {}))
    groupDone(passes[1].log or passes[1].label, info, addResults(results), q0, t0)
    -- A heard spot whose sweep found nothing new is such a dot too (its
    -- place a few units off): left out of the kinds' check.
    for _, s in ipairs(quiet) do
        tinsert(ignore, s)
    end
    -- Every kind at once, sorted at each place.
    local rest = Presence.laterPasses(passes)
    if #rest > 0 then
        local known = {}
        for _, pass in ipairs(rest) do
            knownOf(pass, known)
        end
        q0, t0 = task.stats.questions, GetTime()
        results, info = findGroup(ctx, rest, known)
        groupDone(#rest .. " kinds at once", info, addResults(results), q0, t0)
    end
    -- Under the player's arrow: a ring beside it (askUnderArrow).
    askUnderArrow(ctx, places, passes, rest, group, px, py)
    local changed = confirmKinds(places, filters, passes[1], px, py, function(place)
        return ctx.askAt(place, SORT_SCALE, SORT_RING)
    end)
    if changed > 0 then
        tinsert(passLog, string.format("every filter off again: %d shown whatever tracking is on", changed))
    end
    local settled = settleRough(ctx, places, passes, px, py)
    if settled > 0 then
        tinsert(passLog, string.format("%d rough places placed again", settled))
    end
    task.stats.passes = passLog

    local tally, kept, far = newTally(), {}, {}
    for _, place in ipairs(places) do
        local d = Scan.distance(place.wx, place.wy, px, py)
        local match = Presence.MATCH
        place.rim = Presence.Memory.isRim(d, viewRadius)
        if place.rim then
            -- At the minimap's edge: where, not how far; counted as far,
            -- no list entry, not remembered.
            far[place.category] = (far[place.category] or 0) + 1
        else
            -- Rule 2 of the same-dot rules (Presence.kindReach) against the
            -- list's entries, which count as known places: a known place
            -- is its own entry only, a place a kind's own sweep put down
            -- takes over an entry of its kind within SAME_KIND_EXACT only.
            local own = Presence.kindReach(place, LIST_ENTRY, match)
            if place.settled then
                -- Placed again: its entry and remembered dot move with it.
                moveEntry(place.entryId, place.wx, place.wy)
                self.presenceMemory:moveEntry(place.entryId, place.wx, place.wy)
            end
            local entry, isNew = storePlace(place, continent, mapId, indoors, own, false, kept)
            if isNew then
                tally.add(place.category)
            end
            -- The walking check knows it from now on.
            local near, nearD = self.presenceMemory:nearest(place.wx, place.wy, continent, place.category)
            if near == nil or nearD > own then
                self.presenceMemory:add({ wx = place.wx, wy = place.wy, match = match }, continent, viewRadius, {
                    category = place.category,
                    name = placeName(place),
                    text = place.text,
                    entryId = entry.id,
                    indoors = entry.indoors,
                    seenBoth = entry.seenBoth,
                })
            else
                -- The remembered dot stands for this entry from now on, a
                -- new place at the scan's own place (a rough one moves).
                if not place.known then
                    near.wx, near.wy, near.rough = place.wx, place.wy, nil
                end
                near.entryId = entry.id
                near.indoors = entry.indoors
                near.seenBoth = entry.seenBoth
            end
        end
    end
    -- An entry of another kind on a dot this scan found showing whatever
    -- tracking is on is that dot, sorted wrongly once (2026-12-16 Booty
    -- Bay: a quest giver 114 yards off, not found by the every-filter-off
    -- pass, was swept as a banker; kept as a place that stays put, it
    -- stayed in the lists).
    local baselineDropped = 0
    for _, place in ipairs(places) do
        if place.baseline and not place.rim then
            for _, near in ipairs(store:around(place.wx, place.wy, continent, Presence.SAME_DOT)) do
                local e = near.entry
                if e.category ~= place.category and not kept[e.id] and Presence.onSameSpot(place, e) then
                    store:remove(e.id)
                    self.presenceMemory:forgetEntry(e.id)
                    baselineDropped = baselineDropped + 1
                end
            end
        end
    end
    if baselineDropped > 0 then
        logNote(string.format("presence scan: %d entries on a dot shown whatever tracking is on dropped", baselineDropped))
    end
    -- What the minimap shows in range and the scan did not find is gone,
    -- from the lists and the walking memory alike.
    -- Kinds that stay put: judged only near (Presence.staysPut); nothing
    -- under the player's arrow (Presence.UNDER_ARROW).
    local dropped = store:dropExcept(kept, px, py, continent, viewRadius * 0.9, indoors, {
        staysPut = Presence.staysPut,
        near = Presence.STAY_NEAR,
        scans = Presence.STAY_SCANS,
        under = Presence.UNDER_ARROW,
    })
    for _, entry in ipairs(dropped) do
        self.presenceMemory:forgetEntry(entry.id)
    end
    task.result = summary(tally, #dropped, indoors)
    local farParts = {}
    for _, pass in ipairs(passes) do
        if far[pass.category] ~= nil then
            tinsert(farParts, far[pass.category] .. " " .. module:categoryLabel(pass.category))
            far[pass.category] = nil
        end
    end
    if #farParts > 0 then
        task.result = task.result .. ", " .. L["far"] .. ": " .. table.concat(farParts, ", ")
    end
    logNote(string.format(
        "presence scan: view radius %.0f, game indoors %s, %d questions, %d sweep cells, placed by edges %d (%d questions, %d swept instead), %d places, %d at group members, %d merged patches looked at closer, %d new, %d dropped",
        viewRadius,
        tostring(indoors),
        task.stats.questions,
        task.stats.sweepCells or 0,
        task.stats.edgePlaced or 0,
        task.stats.edgeQuestions or 0,
        task.stats.edgeFallback or 0,
        #places,
        task.stats.group or 0,
        task.stats.refined or 0,
        tally.total,
        #dropped
    ))
    logNote("presence scan passes: " .. table.concat(passLog, "; "))
    for _, place in ipairs(places) do
        logNote(string.format(
            "presence scan place: %s, %s%s, world %.1f %.1f",
            placeName(place),
            Scan.fromPlayer(px, py, place.wx, place.wy),
            place.rim and ", at the rim" or "",
            place.wx,
            place.wy
        ))
    end
end

-- Yards an empty answer remembered while walking is trusted less than it
-- reached (the place under a question is taken a frame before the answer).
local EMPTY_SLACK = 2
-- Full-size units the walking round's sweep reaches further round a heard
-- spot: the check ran a second or two before the sweep, the player walking.
local WALK_DRIFT = 8
-- The walking rounds' empty answers (Presence.EmptyMemory).
module.presenceEmpty = Presence.EmptyMemory.new()

-- The key of a group's empty answers: its filters, the first group's kind
-- (a tracking spell's nodes show there) and the view radius.
local function emptyKey(list, viewRadius)
    local on = {}
    for index in pairs(Presence.filtersOn(list)) do
        tinsert(on, index)
    end
    table.sort(on)
    local first = list[1].baseline and list[1].category or ""
    return string.format("%s|%s|%.0f", first, table.concat(on, ","), viewRadius)
end

-- Inside the walking check (names secret): one round over the player's own
-- tracking while walking on: dots shown whatever tracking is on, then the
-- player's kinds at once, sorted at each place (findGroup); new dots
-- spoken, missing ones counted down.
function module:presenceWalk(task, state, cursorX, cursorY)
    task.pause = PRESENCE_PAUSE
    local px, py, _, continent = UnitPosition("player")
    if px == nil then
        logNote("presence: no player position")
        return
    end
    self:presenceArrival(px, py, continent)
    -- Only the game's indoors (inside a building the minimap shows just
    -- that building). The minimap's small scale is not indoors: it holds
    -- most of Stormwind outdoors (2026-12-14). Every question reads the
    -- view radius of its own frame (walkPositions).
    if IsIndoors ~= nil and IsIndoors() then
        logNote("presence: skip indoors")
        return
    end
    state.tracking = Engine.trackingTypes()
    guardTracking(state)
    local filters, spells = Scan.splitTracking(state.tracking)
    -- The player's own kinds, as their minimap shows them.
    local passes = kindPasses(presenceFilters(filters, true), spells)
    -- Which kinds the rounds ask, logged when that changes: the round line
    -- only counts them (2026-12-17 Stormwind: a mailbox 30 yards away
    -- never heard while standing, "2 kinds at once", which two unknown).
    local kindNames = {}
    for _, pass in ipairs(passes) do
        if not pass.baseline then
            tinsert(kindNames, pass.label or pass.category)
        end
    end
    local kindsText = table.concat(kindNames, ", ")
    if kindsText ~= self.walkKindsLogged then
        self.walkKindsLogged = kindsText
        logNote("presence walking kinds: " .. (kindsText ~= "" and kindsText or "none"))
    end
    Engine.trackingCost.calls, Engine.trackingCost.ms = 0, 0
    local memoryBefore = collectgarbage("count")
    local roundStart = GetTime()
    -- The whole UI's Lua memory grows between rounds too (every addon): the
    -- rate then is what a round's own growth is compared with.
    local between = nil
    local lastEnd = self.presenceLastEnd
    if lastEnd ~= nil and roundStart > lastEnd.at and memoryBefore >= lastEnd.memory then
        between = (memoryBefore - lastEnd.memory) / (roundStart - lastEnd.at)
    end
    -- Every pass reads the minimap under the resting cursor.
    task.locating = true
    task.cursorX, task.cursorY = cursorX, cursorY
    task.stats = { questions = 0, dots = 0, merged = 0 }
    local started = GetTime()
    local group = groupPoints()
    local places, passLog = {}, {}
    local rotating = GetCVar("rotateMinimap") == "1"
    local size = state.width / 2
    self.presenceEmpty:prune(roundStart)

    local viewRadius = Engine.viewRadius() or module.outdoorRadius
    -- The dots shown whatever tracking is on (world), left out of the
    -- kinds' check.
    local baselineDots = {}
    -- A world place's offset now, the player walking on.
    local function offsetOf(c)
        return offsetNow(c.wx, c.wy, size, viewRadius, rotating)
    end
    -- An offset now as a world place, and yards a unit.
    local function toWorld(ox, oy)
        local nx, ny = UnitPosition("player")
        if nx == nil then
            return nil
        end
        local ypu = (Engine.viewRadius() or viewRadius) / size
        local north, west = Scan.offsetToWorld(ox, oy, ypu, rotating and (GetPlayerFacing() or 0) or 0)
        return nx + north, ny + west, ypu
    end
    local reach = Presence.localRadius(PRESENCE_WALK.scale, PRESENCE_WALK.step) + WALK_DRIFT
    local ctx = {
        task = task,
        state = state,
        cx = cursorX,
        cy = cursorY,
        filters = filters,
        reach = reach,
        askAt = function(cand, scale, ring)
            local read = Engine.reader(state, cursorX, cursorY, scale or Presence.PLACE_SCALE)
            local x, y = offsetOf(cand)
            if x == nil then
                return {}
            end
            return Presence.askAround(function(ox, oy)
                task.stats.questions = task.stats.questions + 1
                return read(ox, oy)
            end, x, y, ring)
        end,
        offsetOf = offsetOf,
        ignoreNow = function()
            local out = {}
            for _, b in ipairs(baselineDots) do
                local x, y = offsetOf(b)
                if x ~= nil then
                    tinsert(out, { x = x, y = y })
                end
            end
            return out
        end,
        sweepNear = function(spots, skip, close)
            local how = close or PRESENCE_WALK
            local sweep = {
                scale = how.scale,
                step = how.step,
                halvings = how.halvings,
                -- The closer look at a merged patch as the scan's (standing
                -- only: SETTLE_SWEEP).
                refine = how.refine or task.standing,
                ignore = #skip > 0 and skip or nil,
                cellFilter = Presence.nearSpots(spots, close ~= nil and close.near + WALK_DRIFT or reach),
            }
            local byName, passContinent = self:walkPositions(task, state, cursorX, cursorY, { { name = Scan.PRESENT } }, sweep)
            continent = passContinent or continent
            viewRadius = task.stats.viewRadius or viewRadius
            return byName[Scan.PRESENT] or {}
        end,
        memo = function(list)
            return { memory = self.presenceEmpty, key = emptyKey(list, viewRadius), toWorld = toWorld, slack = EMPTY_SLACK }
        end,
        likely = likelyKinds(self.store, self.presenceMemory, px, py, continent, viewRadius),
    }
    -- Known dots of a pass's kind in view, each once (several filters
    -- share a kind).
    local knownTaken = {}
    local function knownOf(pass, into)
        for _, dot in ipairs(self.presenceMemory:placedWithin(px, py, continent, viewRadius - Presence.Memory.INNER, pass.category, false)) do
            if not knownTaken[dot] then
                knownTaken[dot] = true
                tinsert(into, {
                    wx = dot.wx,
                    wy = dot.wy,
                    match = dot.match,
                    known = true,
                    pass = pass,
                    label = dot.name,
                    flag = dot.flag,
                    rough = dot.rough,
                    memoryDot = dot,
                })
            end
        end
        return into
    end
    local function addResults(results)
        local added = 0
        for _, r in ipairs(results) do
            local c, pass = r.cand, r.pass
            local place = {
                wx = c.wx,
                wy = c.wy,
                match = c.match or Presence.MATCH,
                known = c.known,
                category = pass.category,
                label = c.label or pass.label,
                flag = c.known and c.flag or pass.flag,
                baseline = pass.baseline,
                rough = c.rough,
                memoryDot = c.memoryDot,
                text = nameAt(r.dots or {}),
            }
            local why = addPlace(places, place, group, px, py)
            if why == nil then
                added = added + 1
            end
            -- Shown whatever tracking is on, or met again by the kinds'
            -- group: left out of the kinds' check.
            if (pass.baseline and why == nil) or why == "same" then
                tinsert(baselineDots, place)
            end
        end
        return added
    end
    local function groupDone(label, info, added)
        tinsert(passLog, groupLogText(label, info) .. ", " .. added .. " places")
    end

    local results, info, quiet = findGroup(ctx, { passes[1] }, knownOf(passes[1], {}))
    groupDone(passes[1].log or passes[1].label, info, addResults(results))
    for _, s in ipairs(quiet) do
        local wx, wy = toWorld(s.x, s.y)
        if wx ~= nil then
            tinsert(baselineDots, { wx = wx, wy = wy })
        end
    end
    local rest = Presence.laterPasses(passes)
    if #rest > 0 then
        local known = {}
        for _, pass in ipairs(rest) do
            knownOf(pass, known)
        end
        results, info = findGroup(ctx, rest, known)
        groupDone(#rest == 1 and (rest[1].log or rest[1].label) or (#rest .. " kinds at once"), info, addResults(results))
    end
    px, py = UnitPosition("player")
    if px == nil or continent == nil then
        logNote("presence: lost the player position")
        return
    end
    -- Standing: a dot under the arrow, as the scan asks it.
    if task.standing and #rest > 0 then
        askUnderArrow(ctx, places, passes, rest, group, px, py)
    end
    local changed = confirmKinds(places, filters, passes[1], px, py, function(place)
        return ctx.askAt(place, SORT_SCALE, SORT_RING)
    end)
    if changed > 0 then
        tinsert(passLog, string.format("every filter off again: %d shown whatever tracking is on", changed))
    end
    -- Standing: the rough places placed again (settleRough).
    local settled = task.standing and settleRough(ctx, places, passes, px, py) or 0
    if settled > 0 then
        tinsert(passLog, "rough places placed again")
        -- Its remembered dot and list entry moved first: placed again it
        -- can lie beyond the match the update keeps a dot by (2026-12-17,
        -- simulated: a mailbox moved 10 yards stayed rough, its entry where
        -- it was).
        for _, place in ipairs(places) do
            local dot = place.memoryDot
            if place.settled and dot ~= nil then
                dot.wx, dot.wy, dot.rough = place.wx, place.wy, nil
                moveEntry(dot.entryId, dot.wx, dot.wy)
            end
        end
    end
    -- The kinds this round asked about, and whether the minimap is in its
    -- small scale (Engine.minimapIndoors), which hides parts of a city.
    local judged = {}
    for _, pass in ipairs(passes) do
        judged[pass.category] = true
    end
    local frozen = Scan.isSmallScale(viewRadius)
    -- The dot the player is led to, taken before the update drops it.
    local goal = goalDot(continent)
    local result = self.presenceMemory:update(places, px, py, continent, viewRadius, {
        judged = judged,
        frozen = frozen,
        -- The walking rounds skip while the game says indoors.
        indoors = false,
    })
    -- A rough dot met again by a place this standing round put down
    -- itself (not at its known spot, not under the arrow): placed so, its
    -- list entry moves too. The memory dot moved with the update, its
    -- entry stayed: 2026-12-17 Stormwind, a mailbox found under the arrow
    -- answered 7 yards off every round, and its entry stayed at the
    -- player, which a dot under the arrow never answers at.
    if task.standing then
        for _, m in ipairs(result.matched) do
            local dot, place = m.dot, m.place
            if dot.rough and not place.known and not place.under and not place.baseline then
                local entry = self.store:byId(dot.entryId)
                local moved = entry ~= nil and Scan.distance(entry.wx, entry.wy, place.wx, place.wy) or 0
                dot.rough = nil
                moveEntry(dot.entryId, place.wx, place.wy)
                settled = settled + 1
                logNote(string.format("presence placed again: %s moved %.1f yd to world %.1f %.1f",
                    dot.name or "?", moved, place.wx, place.wy))
            end
        end
    end
    for _, dot in ipairs(result.gone) do
        logNote(string.format("presence gone: %s, %s", dot.name or "?", Scan.fromPlayer(px, py, dot.wx, dot.wy)))
        self.store:remove(dot.entryId)
        if dot == goal then
            self:goalGone(dot, px, py)
        end
    end
    for _, dot in ipairs(result.left) do
        -- A kind that stays put keeps its list entry for the session: back
        -- in range, the walk finds it in the lists and stays quiet.
        local keepEntry = Presence.staysPut(dot.category)
        logNote(string.format(
            "presence left range: %s%s",
            dot.name or "?",
            keepEntry and ", list entry kept" or ""
        ))
        if not keepEntry then
            self.store:remove(dot.entryId)
        end
    end
    local mapId = C_Map.GetBestMapForUnit("player")
    -- A list entry for a dot with a real place; returns its id.
    -- A new place is rough when a walking round put it down moving: a
    -- standing round looks at merged patches closer, as the scan does
    -- (marked rough, each was placed again next round for nothing:
    -- moved 0.0 yards, 2.5 s each, simulated 2026-12-17). A dot under
    -- the arrow is put at the player but lies anywhere up to about 6 units
    -- off, and asked there it never answers (the arrow covers it): rough
    -- always, so it is placed again (2026-12-17 Stormwind, a mailbox 7
    -- yards off kept at the player, its neighbour 20 yards on lost).
    local function placedRough(place)
        return not place.baseline and (not task.standing or place.under == true)
    end
    -- The entries the dots met again this round hold: a new place beside
    -- one never takes it over.
    local taken = {}
    for _, m in ipairs(result.matched) do
        if m.dot.entryId ~= nil then
            taken[m.dot.entryId] = true
        end
    end
    local function storeDot(place)
        local entry, isNew = storePlace(place, continent, mapId, false, Presence.MATCH, placedRough(place), taken)
        return entry.id, isNew
    end
    -- Spoken is only a dot the scanner's lists (F9) do not hold yet, so a
    -- dot the memory dropped and found again (gone in a city's patchy
    -- minimap, back a minute later) stays quiet (2026-12-14: many mailbox
    -- announcements in Stormwind). A rim place is left out (Memory:update):
    -- only its direction is known, and in the city's small scale the
    -- minimap pins dots far out to its edge, so they come and go with the
    -- scale; the dot counts once it shows inside.
    -- Logged with a full round line only (a dot at the rim stays there for
    -- many rounds).
    local rimTexts = {}
    for _, place in ipairs(result.rim) do
        place.rim = true
        tinsert(rimTexts, placeLogText(place))
    end
    -- One utterance for the round: the game's speech does not queue, and
    -- 2026-12-16 Booty Bay the mailbox, fourth of four new dots in one
    -- round, was not heard. The sorted kinds first, Unsorted after.
    local speech, spokenLog = { {}, {} }, { {}, {} }
    for _, place in ipairs(result.new) do
        local entryId, isNew = storeDot(place)
        self.presenceMemory:add(place, continent, viewRadius, {
            category = place.category,
            name = placeName(place),
            flag = place.flag,
            text = place.text,
            entryId = entryId,
            -- Placed while walking (settleRough; a dot shown whatever
            -- tracking is on is never placed again, see there).
            rough = placedRough(place) or nil,
        })
        local logText = placeLogText(place)
        local why = not isNew and ", in the lists already, not spoken" or ""
        logNote(string.format("presence new: %s at world %.1f %.1f%s", logText, place.wx, place.wy, why))
        if isNew then
            local slot = place.category == "unsorted" and 2 or 1
            tinsert(speech[slot], placeSpeech(place))
            tinsert(spokenLog[slot], logText)
        end
    end
    local text, logText = nil, {}
    for slot = 1, 2 do
        for i, said in ipairs(speech[slot]) do
            -- A secret name joins as the game's own text (never compared).
            text = text == nil and said or (text .. ", " .. said)
            tinsert(logText, spokenLog[slot][i])
        end
    end
    if text ~= nil then
        dotAlert:fire({ text = text, logText = table.concat(logText, "; ") })
    end
    -- A dot sorted by a filter pass that turned out to show whatever
    -- tracking is on: its list entry moves to that kind, silently.
    for _, dot in ipairs(result.recategorized) do
        self.store:remove(dot.entryId)
        dot.entryId = storeDot({ wx = dot.wx, wy = dot.wy, category = dot.category, label = dot.name, text = dot.text })
        logNote(string.format("presence now %s: the dot at world %.1f %.1f", dot.name or "?", dot.wx, dot.wy))
    end
    -- A quiet round (nothing heard but the known dots, nothing new, gone
    -- or moved) joins one line for the run of them: the walking log held
    -- two long lines every 4 s of walking. The minimap's small scale (a
    -- city) is quiet the same: until 2026-12-17 it never was, and in
    -- Stormwind every round wrote its full lines.
    local seconds = GetTime() - started
    local changedAny = #result.new > 0 or #result.gone > 0 or #result.left > 0
        or #result.recategorized > 0 or changed > 0 or settled > 0
    if changedAny then
        -- Standing still, the rounds go on (module:walkTick).
        self:roundChanged()
    end
    if (task.stats.sweepCells or 0) == 0 and not changedAny then
        local run = self.quietRun
        if run == nil or not logRunGoing() then
            run = { since = date("%H:%M:%S"), rounds = 0 }
            self.quietRun = run
        end
        run.rounds = run.rounds + 1
        run.minS = math.min(run.minS or seconds, seconds)
        run.maxS = math.max(run.maxS or seconds, seconds)
        run.minQ = math.min(run.minQ or task.stats.questions, task.stats.questions)
        run.maxQ = math.max(run.maxQ or task.stats.questions, task.stats.questions)
        logRun(string.format(
            "presence quiet rounds%s since %s: %d (the last: %d known again, %d at the rim, %d remembered); %.1f to %.1f s, %d to %d questions each",
            frozen and " (small scale)" or "",
            run.since,
            run.rounds,
            #result.matched,
            #result.rim,
            #self.presenceMemory.dots,
            run.minS,
            run.maxS,
            run.minQ,
            run.maxQ
        ))
        self.presenceLastEnd = { at = GetTime(), memory = collectgarbage("count") }
        return
    end
    self.quietRun = nil
    if #rimTexts > 0 then
        logNote("presence at the rim, not kept: " .. table.concat(rimTexts, "; "))
    end
    logNote(string.format(
        "presence round%s: %d questions, %d squares known empty, %d sweep cells, %.2f s, view radius %.0f, passes: %s; %d found, %d known again, %d new, %d gone, %d left, %d remembered",
        frozen and " (small scale, missing not counted)" or "",
        task.stats.questions,
        task.stats.knownEmpty or 0,
        task.stats.sweepCells or 0,
        seconds,
        viewRadius,
        #passLog > 0 and table.concat(passLog, "; ") or "no tracking on",
        #places,
        #result.matched,
        #result.new,
        #result.gone,
        #result.left,
        #self.presenceMemory.dots
    ))
    -- The round's cost (the task's frames so far; the restore after it
    -- is not counted).
    local memoryAfter = collectgarbage("count")
    local roundSeconds = math.max(GetTime() - roundStart, 0.01)
    logNote(string.format(
        "presence cost: %s; %d tracking switches %.1f ms; Lua memory %+.0f KB (%+.0f KB/s, between rounds %s)",
        Engine.perfText(task.perf),
        Engine.trackingCost.calls,
        Engine.trackingCost.ms,
        memoryAfter - memoryBefore,
        (memoryAfter - memoryBefore) / roundSeconds,
        between ~= nil and string.format("%+.0f KB/s", between) or "not known"
    ))
    self.presenceLastEnd = { at = GetTime(), memory = memoryAfter }
end

-- ---- the dot the player is led to ----

-- Yards between a guidance's last waypoint and a remembered dot for that
-- dot to be where the player is led (an entry of the scanner's lists,
-- routed to from F9: the route ends on the entry's place).
local GOAL_YARDS = 15
-- Yards from the dot within which its going is the player's own doing
-- (gathered or looted there): nothing is said.
local AT_GOAL_YARDS = 10

-- The guidance's goal now, or nil (no guidance, no waypoints).
local function guidanceGoal()
    local maps = WowVision.base.navigation and WowVision.base.navigation.maps
    if maps == nil or maps.isGuiding == nil or not maps:isGuiding() then
        return nil
    end
    return Presence.pathGoal(maps.path ~= nil and maps.path.waypoints or nil)
end

-- The remembered dot the player is led to, or nil: the one nearest the
-- guidance's goal, within GOAL_YARDS of it (2026-12-15 Booty Bay: led to
-- the banker, a dot 11 yards from it went missing and "gone" was said).
-- Taken before the round's update, which drops a gone dot from the memory.
function goalDot(continent)
    local gx, gy = guidanceGoal()
    if gx == nil then
        return nil
    end
    local dot, yards = module.presenceMemory:nearest(gx, gy, continent)
    if dot == nil or yards > GOAL_YARDS then
        return nil
    end
    return dot
end

-- The dot the player was led to (goalDot), gone from the minimap while the
-- player is not there: someone else most likely gathered it. Its name and "gone" are
-- said (the game's name where known); the guidance goes on, the player
-- decides (user 2026-12-15).
function module:goalGone(dot, px, py)
    if Scan.distance(px, py, dot.wx, dot.wy) <= AT_GOAL_YARDS then
        return
    end
    logNote(string.format("presence gone: the guidance's goal, %s", dot.name or "?"))
    local name = dot.text or dot.name or ""
    dotAlert:fire({ text = name .. ", " .. L["gone"], logText = (dot.name or "?") .. ", " .. L["gone"] })
end

-- /wv mscan clear: the dots known by place and the walking rounds' state.
function module:resetPresence()
    self.presenceMemory:clear()
    self.presenceEmpty:clear()
    arrivalNoted = {}
end

-- The precision check: when the game offers a soft-interact target (the
-- player stands at an NPC or object), how far the nearest remembered dot
-- lies from the player, once per dot. A diagnostic, log only.
function module:presenceArrival(px, py, continent)
    if not UnitExists("softinteract") then
        return
    end
    local dot, d = self.presenceMemory:nearest(px, py, continent)
    if dot == nil or d > 60 or arrivalNoted[dot.id] then
        return
    end
    arrivalNoted[dot.id] = true
    logNote(string.format("presence arrival: soft target here, nearest remembered dot %s %.1f yd away", dot.name or "?", d))
end
