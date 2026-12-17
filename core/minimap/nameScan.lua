local Scan = WowVision.minimapScan
local Engine = Scan.engine
local module = WowVision.base.minimap
local L = module.L
local setFilters = Engine.setFilters
local FILTER_CATEGORY, QUEST_FILTER_FLAG = Scan.FILTER_CATEGORY, Scan.QUEST_FILTER_FLAG
local logNote = module._logNote
local dotAlert = module._dotAlert
local storeEntry = module._storeEntry
local newTally = module._newTally
local summary = module._summary
local SWEEP = module._SWEEP
local sweepPositions = module._sweepPositions

-- The minimap scanner where dot names are readable (Classic clients): the
-- scan's sorting passes by name, and the walking check that counts names
-- (Scan.Walk) and places new dots while walking on.

-- Yards: a scan's find replaces the entry of its name this close.
local MATCH_RADIUS = 15

-- The filters the sorting passes switch: the ones with a category.
local function sortableFilters(filters)
    local sortable, on = {}, {}
    for _, t in ipairs(filters) do
        if FILTER_CATEGORY[t.filter] ~= nil or QUEST_FILTER_FLAG[t.filter] ~= nil then
            tinsert(sortable, t)
            on[t.index] = true
        end
    end
    return sortable, on
end

-- The sorting passes, on the shrunk minimap. Returns the classified
-- names. Tracking spells are never switched (see Scan.gatheringKinds):
-- with every filter off the baseline holds quest givers and, while a
-- gathering spell is on, its nodes, sorted by name.
local function sortingPasses(task, filters, spells)
    local passes = { filters = {} }
    setFilters(filters, nil)
    passes.baseline = Engine.readSettled()
    -- One pass with every sorted filter on first: when it shows nothing
    -- beyond the baseline, no single pass would (measured 2026-09-24: a
    -- group of filters shows exactly its single passes' names).
    local sortable, everyOn = sortableFilters(filters)
    setFilters(filters, everyOn)
    local allOn = Engine.readSettled()
    -- How many dots each name has with every filter on, the sweep's own
    -- setup (one name can stand in several classified entries).
    task.allOnCounts = Scan.counts(allOn)
    task.stats.anyFiltered = Scan.hasExtras(passes.baseline, allOn)
    if task.stats.anyFiltered then
        for _, t in ipairs(sortable) do
            setFilters(filters, { [t.index] = true })
            tinsert(passes.filters, {
                category = FILTER_CATEGORY[t.filter] or "questGiver",
                flag = QUEST_FILTER_FLAG[t.filter],
                label = t.name,
                dots = Engine.readSettled(),
            })
        end
    end
    setFilters(filters, nil)
    local otherSpell
    passes.gathering, otherSpell = Scan.gatheringKinds(spells, Scan.gatheringNames, GetLocale())
    if otherSpell then
        -- Hunter tracking and the like: their dots stay mixed in with the
        -- quest givers.
        passes.baselineCategory = "unsorted"
    end
    for _, kind in ipairs(passes.gathering) do
        module.spellLabels[kind.category] = kind.label
    end
    local classified = Scan.classify(passes)
    -- The walking check's names for each kind.
    local labels = {}
    for _, pass in ipairs(passes.filters) do
        labels[pass.category] = labels[pass.category] or pass.label
    end
    for _, kind in ipairs(passes.gathering) do
        labels[kind.category] = kind.label
    end
    for _, item in ipairs(classified) do
        module.kinds[item.name] = item.category == "questGiver" and L["quest giver"] or labels[item.category]
    end
    return classified
end

-- Inside a running scan, the name path (names readable): sorting passes
-- on the shrunk minimap, then the names still to place swept.
function module:nameScanBody(task, px, py, continent, mapId, viewRadius)
    local state = task.state
    local filters, spells = Scan.splitTracking(state.tracking)
    local sorted = sortingPasses(task, filters, spells)
    if Scan.namesSecret then
        -- Nothing was in range with the player's own tracking, and the
        -- first dot the passes met was secret.
        Engine.restoreTracking(state)
        return self:presenceScanBody(task, px, py, continent, mapId, viewRadius)
    end
    local classified, places = Scan.splitCategory(sorted, "poi")
    -- Indoors (the game's, or the minimap's indoor scale, see
    -- Engine.minimapIndoors) the range is shorter: what it cannot see
    -- outside is not gone, and what it finds counts as indoors.
    local indoors = (IsIndoors ~= nil and IsIndoors()) or Engine.minimapIndoors()
    classified = self:withoutQuestTitles(classified)

    local store = self.store
    local dropped = store:dropMissing(Scan.presentByCategory(classified), px, py, continent, viewRadius * 0.9, indoors)
    local work = Scan.missingWork(classified, store, px, py, continent, viewRadius)
    local tally = newTally()
    -- Indoors the town arrows are not read; keep the last list.
    if not indoors then
        local known = {}
        for _, name in ipairs(self.places) do
            known[name] = true
        end
        for _, name in ipairs(places) do
            if not known[name] then
                tally.add("poi")
            end
        end
        self.places = places
    end
    if #work > 0 then
        -- Every kind on, so every name answers in the sweep.
        local _, on = sortableFilters(filters)
        setFilters(filters, on)
        local radius = state.width / 2
        local yardsPerUnit = viewRadius / radius
        local facing = task.rotating and task.facing or 0
        task.stats.method = string.format("sweep at size %.2f, step %d, %d halvings", SWEEP.scale, SWEEP.step, SWEEP.halvings)
        local found = sweepPositions(task, work, radius)
        if found == nil then
            task.stats.method = "sweep, named none of the new names"
            found = {}
        end
        for _, item in ipairs(work) do
            for _, offset in ipairs(found[item.name] or {}) do
                local north, west = Scan.offsetToWorld(offset[1], offset[2], yardsPerUnit, facing)
                local wx, wy = px + north, py + west
                local _, isNew = storeEntry({
                    name = item.name,
                    category = item.category,
                    subtitle = item.subtitle,
                    flag = item.flag,
                    indoors = indoors or offset.otherLevel == true,
                    wx = wx,
                    wy = wy,
                    continent = continent,
                    mapId = mapId,
                }, MATCH_RADIUS)
                if isNew then
                    tally.add(item.category)
                end
            end
        end
    end
    task.result = summary(tally, dropped, indoors)
end

-- ---- the walking check ----

-- What the walking check announced (Scan.Walk): a placed dot is spoken
-- again only after the player walked out of its range, one without a
-- place after 30 seconds of walking outdoors out of view.
module.walk = Scan.Walk.new()
local lastReadText = nil

-- "Mailbox x2, Peacebloom below, Copper Vein grey": a read's names with
-- their counts, arrows and grey (inside a building or underground),
-- sorted. An arrow Scan.arrowLevel does not explain shows its texture
-- escape, to be looked at.
local function readText(dots)
    local counts, keys = {}, {}
    for _, dot in ipairs(dots) do
        local key = dot.name
        if dot.level ~= nil then
            key = key .. " " .. dot.level
        elseif dot.arrow ~= nil then
            key = key .. " arrow " .. dot.arrow.spec
        end
        if dot.otherLevel then
            key = key .. " grey"
        end
        if counts[key] == nil then
            counts[key] = 0
            tinsert(keys, key)
        end
        counts[key] = counts[key] + 1
    end
    table.sort(keys)
    local parts = {}
    for _, key in ipairs(keys) do
        tinsert(parts, counts[key] > 1 and (key .. " x" .. counts[key]) or key)
    end
    return #parts > 0 and table.concat(parts, ", ") or "no names"
end

-- True when every dot of the name in the read is grey: inside a building
-- or underground while the player is not (Warcraft Wiki, Minimap).
local function nameIndoors(dots, name)
    local any = false
    for _, dot in ipairs(dots) do
        if dot.name == name then
            if not dot.otherLevel then
                return false
            end
            any = true
        end
    end
    return any
end

-- "above" or "below" when every dot of the name in the read has that
-- arrow; nil otherwise (no arrow, or the new one cannot be told apart).
local function nameLevel(dots, name)
    local level = nil
    for _, dot in ipairs(dots) do
        if dot.name == name then
            if dot.level == nil or (level ~= nil and level ~= dot.level) then
                return nil
            end
            level = dot.level
        end
    end
    return level
end

local function eventText(e)
    if e.kind == "new" then
        return string.format("new: %s, read %d, remembered %d", e.name, e.count, e.remembered)
    elseif e.kind == "fewer" then
        return string.format("fewer: %s, read %d of %d remembered", e.name, e.count, e.remembered)
    elseif e.kind == "back" then
        return string.format("back after %.1f s missing, silent: %s", e.missing, e.name)
    elseif e.kind == "gone" then
        return string.format("gone after %.1f s missing: %s, %d dropped", e.missing, e.name, e.dropped)
    elseif e.kind == "left" then
        return string.format("left range, %.0f yd from its place: %s", e.distance, e.name)
    elseif e.kind == "follows" then
        return string.format(
            "still in view %.0f yd from its place: %s, a town arrow or a walking NPC; name rule from now",
            e.distance,
            e.name
        )
    elseif e.kind == "jump" then
        return e.distance ~= nil and string.format("jumped %.0f yd: no follow check this read", e.distance)
            or "other continent: no follow check this read"
    elseif e.kind == "indoors" then
        return "indoors: missing clock stopped"
    elseif e.kind == "outdoors" then
        return "outdoors: missing clock runs"
    end
    return e.kind .. (e.name ~= nil and (": " .. e.name) or "")
end

-- The outdoor view radius at zoom 0, read on each outdoor walking check.
module.outdoorRadius = Scan.VIEW_RADIUS

-- "Olivia Burnside, above, Banker": a new dot of the walking check.
function module:announceDot(name, dots)
    local text = name
    local level = nameLevel(dots, name)
    if level ~= nil then
        text = text .. ", " .. L[level]
    end
    if nameIndoors(dots, name) then
        text = text .. ", " .. L["indoors"]
    end
    local kind = self.kinds[name]
    if kind ~= nil then
        text = text .. ", " .. kind
    end
    dotAlert:fire({ text = text })
    module:roundChanged()
end

-- A walking read: into the memory, the new names spoken. Returns the
-- names whose dots want a place, and the set of those back in view
-- (Walk:update's verify).
function module:walkJudge(dots, indoors)
    local counts = Scan.counts(dots)
    local text = readText(dots)
    local where = indoors and "indoors" or "outdoors"
    if text .. where ~= lastReadText then
        lastReadText = text .. where
        logNote("read " .. where .. ": " .. text)
    end
    -- Town arrows from the last scan: never placed.
    for _, name in ipairs(self.places) do
        self.walk.nameOnly[name] = true
    end
    local px, py, _, continent = UnitPosition("player")
    local events, locate, verify = self.walk:update({
        counts = counts,
        now = GetTime(),
        indoors = indoors,
        px = px,
        py = py,
        continent = continent,
        radius = self.outdoorRadius,
    })
    for _, e in ipairs(events) do
        logNote(eventText(e))
        if e.kind == "new" then
            self:announceDot(e.name, dots)
        end
    end
    return locate, verify
end

-- Inside the walking check: places for the names with new dots or back in
-- view (verify), while the player walks on. dots: the read, for the
-- announcement of a dot the place shows to be new.
function module:walkLocate(task, state, cursorX, cursorY, names, dots, verify)
    task.locating = true
    task.cursorX, task.cursorY = cursorX, cursorY
    task.stats = { questions = 0, dots = 0, merged = 0 }
    local counts = Scan.counts(dots)
    local work = {}
    for _, name in ipairs(names) do
        tinsert(work, { name = name, count = counts[name] })
    end
    local startX, startY = UnitPosition("player")
    local started = GetTime()
    local found, continent = self:walkPositions(task, state, cursorX, cursorY, work)
    local px, py = UnitPosition("player")
    if px == nil or startX == nil then
        logNote("located nothing: no player position, new dots stay on the name rule")
        return
    end
    logNote(
        string.format(
            "located %s: %d questions, %.2f s, walked %.0f yd meanwhile%s; view radius %s at the start, %s now (each question scaled by its own), the walking memory's %s",
            table.concat(names, ", "),
            task.stats.questions,
            GetTime() - started,
            Scan.distance(px, py, startX, startY),
            task.stats.pulledIn ~= nil and string.format(", %d pulled in from beyond the rim", task.stats.pulledIn) or "",
            tostring(task.stats.viewRadius),
            tostring(C_Minimap.GetViewRadius()),
            tostring(self.outdoorRadius)
        )
    )
    for _, name in ipairs(names) do
        local check = verify[name] and { px = px, py = py, radius = task.stats.viewRadius } or nil
        local result = self.walk:placed(name, found[name] or {}, continent, check)
        -- World points too, to compare one standing NPC's place across
        -- view radius modes (2026-11-10 Stormwind: places from the
        -- 233-yard mode matched none from the 150-yard mode).
        local parts, world = {}, {}
        for _, dot in ipairs(result.placed) do
            tinsert(parts, Scan.fromPlayer(px, py, dot.wx, dot.wy))
        end
        for _, place in ipairs(found[name] or {}) do
            tinsert(world, string.format("%.1f %.1f", place.wx, place.wy))
        end
        local line = "placed " .. name .. ": " .. (#parts > 0 and table.concat(parts, ", ") or "none")
        if result.refreshed > 0 then
            line = line .. string.format("; %d known found again", result.refreshed)
        end
        if result.unplaced > 0 then
            line = line .. string.format("; %d not found, name rule for them", result.unplaced)
        end
        if result.extra > 0 then
            line = line .. string.format("; %d more found than new", result.extra)
        end
        if check ~= nil then
            line = line .. string.format("; back in view: %d new, %d gone", result.new, result.dropped)
        end
        line = line .. string.format(
            "; found at world %s; player %.1f %.1f, radius %s",
            #world > 0 and table.concat(world, ", ") or "none",
            px,
            py,
            tostring(task.stats.viewRadius)
        )
        logNote(line)
        if result.new > 0 then
            self:announceDot(name, dots)
        end
    end
end

-- Inside the walking check, the name path: the read into the walking
-- memory, new names spoken, their dots placed while walking on.
function module:nameWalk(task, state, x, y, dots)
    local indoors = (IsIndoors ~= nil and IsIndoors()) or Engine.minimapIndoors()
    if not indoors then
        local radius = C_Minimap.GetViewRadius()
        if type(radius) == "number" and not WowVision.isSecret(radius) and radius > 0 then
            module.outdoorRadius = radius
        end
    end
    local locate, verify = module:walkJudge(dots, indoors)
    if #locate > 0 then
        module:walkLocate(task, state, x, y, locate, dots, verify)
    end
end
