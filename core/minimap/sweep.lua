local Scan = WowVision.minimapScan
local Engine = Scan.engine
local module = WowVision.base.minimap
local logNote = module._logNote

-- The minimap scanner's sweep: every cell of the minimap asked in one
-- pass (Engine.pointReader), each dot's edges found by halving, merged
-- patches split; the scan's on a half-size minimap, the walking check's
-- with each question corrected for the player's walk. Both paths use it.

-- The sweep (Engine.pointReader): every cell of the minimap asked in one
-- pass, then each dot's edges found by halving. Returns name -> list of
-- { x, y, otherLevel } offsets (minimap units), one per dot found;
-- otherLevel when its name read grey. Nil when it named none of the
-- work's names.
--
-- Each question takes a frame (the minimap moved under the cursor). At
-- full size a dot answers about 9 units each way (2 to 9 cells of 8,
-- measured 2026-11-10, 476 cells in 8 s at 60 frames a second). The dots
-- keep their size when the minimap shrinks, so on a half-size minimap a
-- dot answers over twice as many full-size units and cells of 16 are as
-- safe. How many dots a name has comes from the shrunk read (the scan's
-- every-filter-on read, else the work item's count), not from patch
-- sizes. Measured 2026-11-10 01:51 in
-- Stormwind (/wv mscan sku, 13 dots, no two of one name): full size 840
-- questions 14.0 s; half size 340 questions 5.7 s, 12 dots within 2.3
-- yards of full size (mean 1.3), the 13th an arrow at the rim; third
-- size 4.4 s, up to 4 yards off.
-- opts: { scale, step, halvings, reader?, refine?, cellFilter?, ignore? }
-- (ignore: offsets of dots that show in every pass); all offsets in full-size
-- units. reader: a function () -> ask(ox, oy), instead of the plain
-- Engine.pointReader (the walking check corrects for walking).
local SWEEP = { scale = 0.5, step = 16, halvings = 3 }
local refineMerged

-- Secret dots cannot be counted, so a patch clearly larger than one dot
-- is asked again closer: the minimap at twice its size (the dots keep
-- their size, so each covers a quarter of the full-size units it did at
-- half size), every REFINE.step units over the patch and a cell beyond.
-- Each patch of that look is one dot, placed at its middle. A merged
-- patch of the half-size sweep (16-unit cells, a dot about 18 units each
-- way) splits into dots more than about 9 units apart; a look of 3 by 3
-- cells asks about 300 points (5 s), and no look asks more: a larger patch
-- is split by its size instead (2026-12-14: a scan ran 30 s and was
-- stopped by hand; a coarser step made 6 dots of one repairer).
local REFINE = { scale = 2, step = 4, maxQuestions = 300 }
-- Full-size units within which a dot answers (Scan.Presence.HEAR_MAX, the
-- largest measured); a patch this far over scale from a dot to ignore is
-- that dot.
local IGNORE_REACH = 13

-- Inside a running scan: offsets (full-size units) of the dots one merged
-- patch holds, or {} when the closer look found none.
function refineMerged(task, comp, sweepStep)
    local x0, x1 = (comp.minX - 1) * sweepStep, (comp.maxX + 1) * sweepStep
    local y0, y1 = (comp.minY - 1) * sweepStep, (comp.maxY + 1) * sweepStep
    -- A coarser step would fall between dots (2026-12-14: step 8 made 6
    -- dots of one repairer): too large a patch is split by its size instead.
    local step = REFINE.step
    if ((x1 - x0) / step + 1) * ((y1 - y0) / step + 1) > REFINE.maxQuestions then
        logNote("closer look skipped: patch too large")
        return {}
    end
    local read = Engine.pointReader(task.state, task.cursorX, task.cursorY, REFINE.scale)
    local hits = {}
    for iy = math.floor(y0 / step), math.ceil(y1 / step) do
        for ix = math.floor(x0 / step), math.ceil(x1 / step) do
            task.stats.questions = task.stats.questions + 1
            for _, dot in ipairs(read(ix * step, iy * step)) do
                if dot.name == Scan.PRESENT then
                    hits[Scan.cellKey(ix, iy)] = { ix = ix, iy = iy, n = 1 }
                    break
                end
            end
        end
    end
    local spots = {}
    for _, c in ipairs(Scan.components(hits)) do
        tinsert(spots, { (c.minX + c.maxX) / 2 * step, (c.minY + c.maxY) / 2 * step })
    end
    task.stats.refined = (task.stats.refined or 0) + 1
    logNote(string.format("closer look at a merged patch: step %d, %d dots", step, #spots))
    return spots
end

local function sweepPositions(task, work, radius, opts)
    opts = opts or SWEEP
    local SWEEP_STEP, EDGE_HALVINGS = opts.step, opts.halvings
    local stats = task.stats
    local expected, counts = {}, {}
    for _, item in ipairs(work) do
        expected[item.name] = true
        counts[item.name] = task.allOnCounts ~= nil and task.allOnCounts[item.name] or item.count
    end
    local read = opts.reader ~= nil and opts.reader() or Engine.pointReader(task.state, task.cursorX, task.cursorY, opts.scale)
    -- Every question goes through here; each one is a frame.
    local function ask(ox, oy)
        stats.questions = stats.questions + 1
        return read(ox, oy)
    end
    local function has(dots, name)
        for _, dot in ipairs(dots) do
            if dot.name == name then
                return true
            end
        end
        return false
    end

    -- The pass: a margin of a dot's reach past the rim, for dots there
    -- (in full-size units the reach grows as the minimap shrinks).
    local hits, any = {}, false
    for _, cell in ipairs(Scan.sweepCells(radius + 10 / opts.scale, SWEEP_STEP)) do
        local x, y = cell[1] * SWEEP_STEP, cell[2] * SWEEP_STEP
        local dots = (opts.cellFilter == nil or opts.cellFilter(x, y)) and ask(x, y) or {}
        for _, dot in ipairs(dots) do
            if expected[dot.name] then
                any = true
                local byName = hits[dot.name]
                if byName == nil then
                    byName = {}
                    hits[dot.name] = byName
                end
                local key = Scan.cellKey(cell[1], cell[2])
                local c = byName[key]
                if c == nil then
                    c = { ix = cell[1], iy = cell[2], n = 0 }
                    byName[key] = c
                end
                c.n = c.n + 1
                c.grey = c.grey or dot.otherLevel
            end
        end
    end
    if not any then
        return nil
    end

    local components, all = {}, {}
    for name, byName in pairs(hits) do
        components[name] = Scan.components(byName)
        for _, comp in ipairs(components[name]) do
            tinsert(all, comp)
        end
    end
    -- Dots that show whatever tracking is on (the every-filter-off pass)
    -- answer in every kind's sweep: a patch that is only such a dot is left
    -- out. One that answers further out than that dot could holds another
    -- dot as well: it is split like any merged patch, and the spot at the
    -- dot to ignore dropped (comp.ignored).
    local ignoreReach = IGNORE_REACH / opts.scale
    if opts.ignore ~= nil and #opts.ignore > 0 then
        all = {}
        for name, list in pairs(components) do
            local kept = {}
            for _, comp in ipairs(list) do
                local inside, more = Scan.Presence.ignoredIn(comp, SWEEP_STEP, opts.ignore, ignoreReach)
                if #inside > 0 and not more then
                    stats.ignored = (stats.ignored or 0) + 1
                else
                    comp.ignored = #inside > 0 and inside or nil
                    tinsert(kept, comp)
                    tinsert(all, comp)
                end
            end
            components[name] = kept
        end
    end
    local singleSize = Scan.singleSize(all)

    -- Halving between a point that answers and one that does not.
    local function edge(name, inX, inY, outX, outY)
        for _ = 1, EDGE_HALVINGS do
            local mx, my = (inX + outX) / 2, (inY + outY) / 2
            if has(ask(mx, my), name) then
                inX, inY = mx, my
            else
                outX, outY = mx, my
            end
        end
        return (inX + outX) / 2, (inY + outY) / 2
    end
    -- One dot alone in its group: its four edges. Across on the middle
    -- row between its last cell and the empty one beside it, then up and
    -- down through that middle (a round patch is widest there).
    local function edges(name, comp)
        local S = SWEEP_STEP
        local iy, minX, maxX = Scan.middleRow(comp)
        local y = iy * S
        local left = edge(name, minX * S, y, (minX - 1) * S, y)
        local right = edge(name, maxX * S, y, (maxX + 1) * S, y)
        local x = (left + right) / 2
        if not has(ask(x, y), name) then
            return nil
        end
        local minY, maxY = Scan.column(comp, math.floor(x / S + 0.5))
        minY, maxY = minY or comp.minY, maxY or comp.maxY
        local function outside(from, dir)
            for extra = 1, 3 do
                local oy = (from + dir * extra) * S
                if not has(ask(x, oy), name) then
                    return oy
                end
            end
            return nil
        end
        local downOut, upOut = outside(minY, -1), outside(maxY, 1)
        if downOut == nil or upOut == nil then
            return nil
        end
        local _, bottom = edge(name, x, y, x, downOut)
        local _, top = edge(name, x, y, x, upOut)
        return { left = left, right = right, bottom = bottom, top = top }
    end

    local found, measured, halves, toRefine = {}, {}, {}, {}
    for name, list in pairs(components) do
        found[name] = {}
        local ks
        if name == Scan.PRESENT then
            -- No read counts secret dots: one per patch unless clearly larger
            -- or holding a dot to ignore besides.
            ks = {}
            for index, comp in ipairs(list) do
                ks[index] = Scan.Presence.dotsInPatch(comp, opts.scale, SWEEP_STEP)
                if comp.ignored ~= nil then
                    ks[index] = math.max(ks[index], #comp.ignored + 1)
                end
            end
        else
            ks = Scan.dotsByCount(list, counts[name], singleSize)
        end
        for index, comp in ipairs(list) do
            local grey = false
            for _, c in ipairs(comp.cells) do
                grey = grey or c.grey == true
            end
            local k = ks[index]
            local e = k == 1 and edges(name, comp) or nil
            if e ~= nil then
                tinsert(halves, (e.right - e.left) / 2)
                tinsert(halves, (e.top - e.bottom) / 2)
                local spot = { otherLevel = grey }
                tinsert(found[name], spot)
                tinsert(measured, { spot = spot, e = e })
            elseif k == 1 then
                -- The edges did not behave: the middle of the patch.
                tinsert(found[name], {
                    (comp.minX + comp.maxX) / 2 * SWEEP_STEP,
                    (comp.minY + comp.maxY) / 2 * SWEEP_STEP,
                    otherLevel = grey,
                })
            elseif k > 1 and opts.refine and name == Scan.PRESENT then
                -- Looked at closer once every other question is asked.
                tinsert(toRefine, { name = name, comp = comp, k = k, grey = grey })
            elseif k > 1 then
                local spots = Scan.splitComponent(comp, k, SWEEP_STEP)
                if comp.ignored ~= nil then
                    spots = Scan.Presence.withoutIgnored(spots, comp.ignored, ignoreReach + SWEEP_STEP)
                end
                k = #spots
                stats.merged = stats.merged + k
                for _, centre in ipairs(spots) do
                    tinsert(found[name], { centre[1], centre[2], otherLevel = grey })
                end
            end
            stats.dots = stats.dots + k
        end
    end
    -- One dot's half size, from all measured: rim dots' short patches
    -- are rare enough not to move the median.
    local half = #halves >= 4 and Scan.median(halves) or nil
    stats.half = half
    for _, m in ipairs(measured) do
        m.spot[1] = Scan.edgeCentre(m.e.left, m.e.right, half)
        m.spot[2] = Scan.edgeCentre(m.e.bottom, m.e.top, half)
    end
    for _, r in ipairs(toRefine) do
        local spots = refineMerged(task, r.comp, SWEEP_STEP)
        if #spots > 0 and r.comp.ignored ~= nil then
            -- The closer look places each dot to a few units.
            spots = Scan.Presence.withoutIgnored(spots, r.comp.ignored, Scan.Presence.HEAR_MAX)
        elseif #spots == 0 then
            spots = Scan.splitComponent(r.comp, r.k, SWEEP_STEP)
            if r.comp.ignored ~= nil then
                spots = Scan.Presence.withoutIgnored(spots, r.comp.ignored, ignoreReach + SWEEP_STEP)
            end
        end
        stats.merged = stats.merged + #spots
        stats.dots = stats.dots - r.k + #spots
        for _, spot in ipairs(spots) do
            tinsert(found[r.name], { spot[1], spot[2], otherLevel = r.grey })
        end
    end
    return found
end

-- The walking check's sweep: the scan's own (sweepPositions) on a
-- half-size minimap every 16 units with two halvings. Without halvings
-- each dot answered in one cell only (third size: up to 18 yards off in
-- Stormwind, /wv mscan sku 2026-11-10 03:00); at third size with them,
-- nine mailboxes 100 to 230 yards out still came out 30 to 90 yards apart
-- in two sweeps (several dots of one name overlap there and are split by
-- count). Half size overlaps over half the distance. The player walks
-- meanwhile: every question is asked where its point of the world lies
-- now (the offsets are taken at the sweep's start, then moved by the
-- player's walk and turn since, and scaled by the view radius of that
-- frame: it jumps between 150 and 233 yards in Stormwind), so the dots
-- stand still for the sweep.
-- The places only tell dots apart (Scan.MATCH), they are never spoken.
local SWEEP_WALK = { scale = 0.5, step = 16, halvings = 2 }
-- Places further out than this share of the view radius are pulled in to
-- it (see walkPositions): just inside the rim, where a dot may or may not
-- show.
local RIM_PLACE = 0.97

-- Where a world point lies on the minimap now (offset, full-size units),
-- the player walking on: this frame's position, facing (rotating minimap)
-- and view radius (fallbackRadius when none is read; it jumps between 150
-- and 233 yards in Stormwind). size: the minimap's half width. Nil without
-- a player position.
local function offsetNow(wx, wy, size, fallbackRadius, rotating)
    local px, py = UnitPosition("player")
    if px == nil then
        return nil
    end
    local facing = rotating and (GetPlayerFacing() or 0) or 0
    return Scan.worldToOffset(wx - px, wy - py, (Engine.viewRadius() or fallbackRadius) / size, facing)
end

-- Inside a running task: name -> list of { wx, wy } for the work items
-- ({ name, count }), and the continent.
-- sweep (optional): { scale, step, halvings, cellFilter? } instead of
-- SWEEP_WALK (the presence round's third size and band).
function module:walkPositions(task, state, cursorX, cursorY, work, sweep)
    sweep = sweep or SWEEP_WALK
    local radius = state.width / 2
    local viewRadius = Engine.viewRadius()
    task.stats.viewRadius = viewRadius
    if viewRadius == nil then
        return {}, nil
    end
    local yardsPerUnit = viewRadius / radius
    local rotating = GetCVar("rotateMinimap") == "1"
    local startX, startY, _, continent = UnitPosition("player")
    if startX == nil then
        return {}, nil
    end
    local startFacing = rotating and (GetPlayerFacing() or 0) or 0
    local opts = {
        scale = sweep.scale,
        step = sweep.step,
        halvings = sweep.halvings,
        cellFilter = sweep.cellFilter,
        ignore = sweep.ignore,
        reader = function()
            local read = Engine.pointReader(state, cursorX, cursorY, sweep.scale)
            return function(ox, oy)
                local north, west = Scan.offsetToWorld(ox, oy, yardsPerUnit, startFacing)
                local nowRadius = Engine.viewRadius()
                if nowRadius ~= nil and nowRadius ~= viewRadius then
                    task.stats.radiusChanged = nowRadius
                end
                local x, y = offsetNow(startX + north, startY + west, radius, viewRadius, rotating)
                if x == nil then
                    return read(ox, oy)
                end
                return read(x, y)
            end
        end,
    }
    local offsets = sweepPositions(task, work, radius, opts) or {}
    -- A dot at the rim answers mostly from cells beyond it, so its middle
    -- can land too far out. No dot shows beyond the view radius: such a
    -- place is pulled in to just inside it, in its direction from the
    -- player (the larger radius, when it changed during the sweep).
    local rim = math.max(viewRadius, task.stats.radiusChanged or 0) * RIM_PLACE
    local px, py = UnitPosition("player")
    px, py = px or startX, py or startY
    local found = {}
    for name, list in pairs(offsets) do
        found[name] = {}
        for _, offset in ipairs(list) do
            local north, west = Scan.offsetToWorld(offset[1], offset[2], yardsPerUnit, startFacing)
            local wx, wy = startX + north, startY + west
            local dx, dy = wx - px, wy - py
            local d = math.sqrt(dx * dx + dy * dy)
            if d > rim then
                wx, wy = px + dx * rim / d, py + dy * rim / d
                task.stats.pulledIn = (task.stats.pulledIn or 0) + 1
                d = rim
            end
            tinsert(found[name], { wx = wx, wy = wy, match = Scan.matchFor(d) })
        end
    end
    return found, continent
end

-- Shared with the scanner's other files (loaded after this one).
module._SWEEP = SWEEP
module._sweepPositions = sweepPositions
module._REFINE = REFINE
module._offsetNow = offsetNow
module._SWEEP_WALK = SWEEP_WALK
