local Scan = WowVision.minimapScan
local Engine = Scan.engine
local module = WowVision.base.minimap
local L = module.L
local setFilters = Engine.setFilters
local FILTER_CATEGORY, QUEST_FILTER_FLAG = Scan.FILTER_CATEGORY, Scan.QUEST_FILTER_FLAG
local logNote = module._logNote
local dotAlert = module._dotAlert
local guardTracking = module._guardTracking
local storeEntry = module._storeEntry
local newTally = module._newTally
local summary = module._summary
local SWEEP = module._SWEEP
local REFINE = module._REFINE
local sweepPositions = module._sweepPositions
local offsetNow = module._offsetNow

-- The minimap scanner where dot names are secret (Forever since 70938,
-- Retail 12.1.7): the scan and the walking rounds by presence, one
-- tracking type at a time, dots known by place (presence.lua).

-- ---- presence: the scan and the walking check on secret names ----
-- (see presence.lua for what the game still answers)
--
-- One kind at a time: with every tracking type on, Stormwind's dots
-- touch on the half-size minimap and merge into a few large patches
-- whose middles hit no dot (2026-12-14: 2 places, no kind answered).
-- With one type on they stand apart (the same spot, /wv mscan sku: 3
-- mailboxes, a trainer and a repairer). So each pass switches one type
-- on, asks the shrunk minimap whether it shows anything at all (a few
-- frames), and only then sweeps; every dot that pass finds is that kind.
-- While a gathering spell is on, the pass with every filter off shows
-- its nodes.

-- The walking memory by place (Scan.Presence.Memory).
module.presenceMemory = Scan.Presence.Memory.new()
-- Dots the arrival check logged (presenceArrival), by id.
local arrivalNoted = {}

-- Pause after a presence walking round before the next (seconds walking).
local PRESENCE_PAUSE = 2
-- Yards around a group member whose own dot answers like any other.
local GROUP_RADIUS = 12
-- Frames after a tracking switch before its dots answer (the probe's
-- passes answered on the first frame; two to spare).
local SWITCH_FRAMES = 3
-- Yards: a dot found again by a later pass (an NPC under two types, a
-- vendor who repairs) is the one already found.
local SAME_DOT = 8
-- The walking round's sweep: a third-size minimap (2026-11-10: up to 4
-- yards off a full-size sweep, enough while walking; half the questions of
-- half size), every 24 units with two halvings.
local PRESENCE_WALK = { scale = 1 / 3, step = 24, halvings = 2 }

-- The kinds a presence pass can sort: the sorted filters without town
-- arrows (POI: they ride the rim at a fixed distance and their names are
-- secret now). Quest areas stay off: they answered 275 of 593 points
-- (2026-11-13). activeOnly: only the ones the player has on.
local function presenceFilters(filters, activeOnly)
    local sortable = {}
    for _, t in ipairs(filters) do
        if (FILTER_CATEGORY[t.filter] ~= nil and t.filter ~= "POI") or QUEST_FILTER_FLAG[t.filter] ~= nil then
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
-- innkeeper), quest givers among them; with a tracking spell on, its dots
-- too. The first pass finds them (baseline): the active tracking spell's
-- kind (quest givers then stand among its dots; no name can split them),
-- else quest givers; the game's own name, spoken, says what each is. The
-- filter passes leave them out.
local function kindPasses(sortable, spells)
    local kinds = Scan.gatheringKinds(spells, Scan.gatheringNames, GetLocale())
    for _, kind in ipairs(kinds) do
        module.spellLabels[kind.category] = kind.label
    end
    local passes = {}
    -- Another tracking spell on (a race's own tracking, such as ley lines,
    -- 2026-12-14; hunter tracking): its dots show in the first pass too,
    -- so they are that spell's kind, named by the game.
    local other = nil
    for _, t in ipairs(spells) do
        if t.active and t.spellID ~= nil then
            other = t
            break
        end
    end
    if kinds[1] ~= nil then
        tinsert(passes, { category = kinds[1].category, label = kinds[1].label, baseline = true })
    elseif other ~= nil then
        local category = "spell:" .. tostring(other.spellID)
        module.spellLabels[category] = other.name
        tinsert(passes, { category = category, label = other.name, baseline = true })
    else
        -- No tracking spell on: what shows with every filter off is the
        -- quest givers (they show whatever tracking is on, logic.lua), the
        -- name path's own rule (Scan.classify's baseline).
        tinsert(passes, { category = "questGiver", label = L["quest giver"], baseline = true })
    end
    for _, t in ipairs(sortable) do
        local category = FILTER_CATEGORY[t.filter] or "questGiver"
        -- label: what lists and speech call its dots; log: the filter.
        -- Quest filters (low level quests) find quest givers, flagged.
        tinsert(passes, {
            category = category,
            label = category == "questGiver" and L["quest giver"] or t.name,
            log = t.name,
            flag = QUEST_FILTER_FLAG[t.filter],
            on = { [t.index] = true },
        })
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

-- Inside a running task: true when the minimap shows anything now apart
-- from the dots at the ignore offsets (full-size units; the baseline's
-- dots). Without any, one shrunk read. Otherwise the minimap is asked at
-- a few points on a very small scale, where one point hears every dot
-- within DOT_REACH / scale units: points that would hear a dot to ignore
-- are asked again in four quarters at twice the scale, three times; what
-- lies right beside such a dot goes unasked.
-- Points are spaced for the smallest dot (HEAR_MIN) and kept away from a
-- dot to ignore by the largest (HEAR_MAX): a probe at 19:38 swept every
-- kind because a trainer-sized dot to ignore reached further than 9.
local DOT_REACH = Scan.Presence.HEAR_MIN
local IGNORE_HEAR = Scan.Presence.HEAR_MAX
local PRESENCE_SCALES = { 0.1, 0.2, 0.4, 0.8 }
local function anyBeyond(task, state, cursorX, cursorY, ignore)
    if ignore == nil or #ignore == 0 then
        return anyInRange(cursorX, cursorY)
    end
    local radius = state.width / 2
    local cells = {}
    local size = DOT_REACH / PRESENCE_SCALES[1] * 1.38
    local n = math.ceil(radius / size)
    for iy = -n, n do
        for ix = -n, n do
            local x, y = ix * size, iy * size
            if math.sqrt(x * x + y * y) <= radius + size * 0.71 then
                tinsert(cells, { x = x, y = y, size = size })
            end
        end
    end
    for level, scale in ipairs(PRESENCE_SCALES) do
        local reach = DOT_REACH / scale
        local read = Engine.pointReader(state, cursorX, cursorY, scale)
        local nextCells = {}
        for _, c in ipairs(cells) do
            if Scan.Presence.nearAnyOffset(c.x, c.y, ignore, IGNORE_HEAR / scale + 2) then
                if level < #PRESENCE_SCALES then
                    local h = c.size / 4
                    for _, d in ipairs({ { -h, -h }, { h, -h }, { -h, h }, { h, h } }) do
                        tinsert(nextCells, { x = c.x + d[1], y = c.y + d[2], size = c.size / 2 })
                    end
                end
            else
                task.stats.questions = task.stats.questions + 1
                if #read(c.x, c.y) > 0 then
                    return true
                end
            end
        end
        cells = nextCells
        if #cells == 0 then
            break
        end
    end
    return false
end

-- Inside a running task: places a filter pass found that still answer with
-- every filter off show whatever tracking is on: one that came into range
-- after the first pass (2026-12-14: a dot 90 yards out answered from the
-- reagent pass on, and the probe found it with every filter off). They
-- take the first pass's kind. ask(place) -> dots at it now. Returns how
-- many changed.
local function confirmKinds(places, filters, firstPass, ask)
    local toCheck = {}
    for _, place in ipairs(places) do
        if not place.baseline then
            tinsert(toCheck, place)
        end
    end
    if #toCheck == 0 then
        return 0
    end
    setFilters(filters, nil)
    Engine.wait(SWITCH_FRAMES)
    local changed = 0
    for _, place in ipairs(toCheck) do
        if #ask(place) > 0 then
            place.category, place.label, place.flag, place.baseline = firstPass.category, firstPass.label, nil, true
            changed = changed + 1
        end
    end
    return changed
end

-- Inside a running task, after the first pass: true when, with every
-- filter of the later passes on at once, the minimap shows anything apart
-- from the dots to ignore. When not, none of those passes would (one check
-- instead of one per kind: a scan with a dot shown whatever tracking is on
-- spent 1.3 s on each empty kind, 2026-12-14).
local function anyKind(task, state, cursorX, cursorY, filters, passes, ignore)
    local on = {}
    for i = 2, #passes do
        for index in pairs(passes[i].on or {}) do
            on[index] = true
        end
    end
    setFilters(filters, on)
    Engine.wait(SWITCH_FRAMES)
    return anyBeyond(task, state, cursorX, cursorY, ignore)
end

-- World places of the group members (raid or party), where the game gives
-- them.
local function groupPoints()
    local points = {}
    local inRaid = IsInRaid ~= nil and IsInRaid()
    for i = 1, inRaid and 40 or 4 do
        local unit = (inRaid and "raid" or "party") .. i
        if UnitExists(unit) and not UnitIsUnit(unit, "player") then
            local ok, x, y = pcall(UnitPosition, unit)
            if ok and x ~= nil and not WowVision.isSecret(x) and not WowVision.isSecret(y) then
                tinsert(points, { wx = x, wy = y })
            end
        end
    end
    return points
end

-- The game's name of the dot at a place: the first dot's text (secret)
-- or name (plain), nil when the place does not answer.
local function nameAt(dots)
    local dot = dots[1]
    if dot == nil then
        return nil
    end
    return dot.text or (dot.name ~= Scan.PRESENT and dot.name or nil)
end

-- What a found dot is called in lists: its kind (the tracking type's own
-- name); the game's name of it is secret.
local function placeName(place)
    return place.label or module:categoryLabel(place.category)
end

-- A found dot with a real place into the list, known by place (its kind
-- as the name, the game's secret name kept as text to speak). match:
-- yards within which an entry of its kind is this one. Returns the entry
-- and whether it is new.
local function storePlace(place, continent, mapId, indoors, match)
    local entry, isNew = storeEntry({
        name = placeName(place),
        byPlace = true,
        category = place.category,
        flag = place.flag,
        indoors = indoors or place.otherLevel == true,
        wx = place.wx,
        wy = place.wy,
        continent = continent,
        mapId = mapId,
    }, match)
    entry.text = place.text
    return entry, isNew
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

-- Adds a pass's place unless it lies at a group member or on a dot found
-- already: of any kind within SAME_DOT yards, of its own kind within the
-- walking match for its distance from (px, py) (a known dot asked at its
-- place and found again by the sweep). readName (optional) is asked only
-- for a place kept: the game's name there. Returns why it was left out,
-- or nil.
local function addPlace(places, place, group, px, py, readName)
    if Scan.Presence.nearAny(place.wx, place.wy, group, GROUP_RADIUS) then
        return "group"
    end
    local d = px ~= nil and Scan.distance(place.wx, place.wy, px, py) or 0
    local sameKind = Scan.matchFor(d)
    for _, other in ipairs(places) do
        local gap = Scan.distance(place.wx, place.wy, other.wx, other.wy)
        if gap <= SAME_DOT or ((other.category == place.category or other.baseline) and gap <= sameKind) then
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
-- list; ask(k) -> dots there now. A kept place of the first pass goes to
-- onBaseline. Returns how many were asked and how many still answered.
local function askKnown(places, pass, known, ask, group, px, py, onBaseline)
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
                text = nameAt(dots),
            }
            if addPlace(places, place, group, px, py) == nil and pass.baseline and onBaseline ~= nil then
                onBaseline(place)
            end
        end
    end
    return #known, still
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
        "presence sweep per kind at size %.2f, step %d, %d halvings, merged patches looked at again at size %d",
        SWEEP.scale,
        SWEEP.step,
        SWEEP.halvings,
        REFINE.scale
    )
    local opts = { scale = SWEEP.scale, step = SWEEP.step, halvings = SWEEP.halvings, refine = true }
    local group = groupPoints()
    local store = self.store
    local places, passLog = {}, {}
    local started = GetTime()
    -- Offsets of the baseline's dots, left out of every later pass.
    local ignore = {}
    -- The list's entries of the pass's kind in range, asked at their place.
    local function askKnownOf(pass)
        local known = {}
        for _, near in ipairs(store:around(px, py, continent, viewRadius * 0.9, pass.category)) do
            local e = near.entry
            local ox, oy = Scan.worldToOffset(e.wx - px, e.wy - py, yardsPerUnit, facing)
            tinsert(known, { wx = e.wx, wy = e.wy, ox = ox, oy = oy })
        end
        if #known == 0 then
            return 0, 0
        end
        local read = Engine.pointReader(state, task.cursorX, task.cursorY, SWEEP.scale)
        return askKnown(places, pass, known, function(k)
            task.stats.questions = task.stats.questions + 1
            return read(k.ox, k.oy)
        end, group, px, py, function(place)
            tinsert(ignore, { x = place.ox, y = place.oy })
        end)
    end
    logNote(string.format("presence scan started: %d passes, view radius %.0f", #passes, viewRadius))
    for i, pass in ipairs(passes) do
        if i == 2 and #passes > 2 and not anyKind(task, state, task.cursorX, task.cursorY, filters, passes, ignore) then
            -- Every later kind on at once: their known dots are still asked.
            local still = 0
            for j = 2, #passes do
                local _, s = askKnownOf(passes[j])
                still = still + s
            end
            tinsert(passLog, string.format("every other kind at once none, %d known still there", still))
            break
        end
        setFilters(filters, pass.on)
        Engine.wait(SWITCH_FRAMES)
        local known, still = askKnownOf(pass)
        opts.ignore = not pass.baseline and ignore or nil
        if not anyBeyond(task, state, task.cursorX, task.cursorY, opts.ignore) then
            tinsert(passLog, string.format("%s none, %d of %d known", pass.log or pass.label, still, known))
        else
            local passStart, passQuestions = GetTime(), task.stats.questions
            local found = sweepPositions(task, { { name = Scan.PRESENT } }, radius, opts) or {}
            local read = Engine.pointReader(state, task.cursorX, task.cursorY, SWEEP.scale)
            local added, skipped = 0, 0
            for _, offset in ipairs(found[Scan.PRESENT] or {}) do
                local north, west = Scan.offsetToWorld(offset[1], offset[2], yardsPerUnit, facing)
                task.stats.questions = task.stats.questions + 1
                local why = addPlace(places, {
                    wx = px + north,
                    wy = py + west,
                    category = pass.category,
                    label = pass.label,
                    flag = pass.flag,
                    baseline = pass.baseline,
                    otherLevel = offset.otherLevel,
                    ox = offset[1],
                    oy = offset[2],
                }, group, px, py, function()
                    return nameAt(read(offset[1], offset[2]))
                end)
                if pass.baseline then
                    tinsert(ignore, { x = offset[1], y = offset[2] })
                end
                if why == nil then
                    added = added + 1
                else
                    skipped = skipped + 1
                    if why == "group" then
                        task.stats.group = (task.stats.group or 0) + 1
                    end
                end
            end
            tinsert(passLog, string.format(
                "%s %d of %d known, %d more%s",
                pass.log or pass.label,
                still,
                known,
                added,
                skipped > 0 and (" (" .. skipped .. " skipped)") or ""
            ))
            -- As it goes, so a scan stopped by hand still tells where the time went.
            logNote(string.format(
                "presence scan pass %s: %d places, %d questions, %.1f s; scan %.1f s so far",
                pass.log or pass.label,
                added,
                task.stats.questions - passQuestions,
                GetTime() - passStart,
                GetTime() - started
            ))
        end
    end
    local confirmRead = Engine.pointReader(state, task.cursorX, task.cursorY, SWEEP.scale)
    local changed = confirmKinds(places, filters, passes[1], function(place)
        task.stats.questions = task.stats.questions + 1
        return confirmRead(place.ox, place.oy)
    end)
    if changed > 0 then
        tinsert(passLog, string.format("every filter off again: %d shown whatever tracking is on", changed))
    end
    task.stats.passes = passLog

    local tally, kept, far = newTally(), {}, {}
    for _, place in ipairs(places) do
        local d = Scan.distance(place.wx, place.wy, px, py)
        local match = Scan.matchFor(d)
        place.rim = Scan.Presence.Memory.isRim(d, viewRadius)
        if place.rim then
            -- At the minimap's edge: where, not how far; no list entry.
            far[place.category] = (far[place.category] or 0) + 1
            if not self.presenceMemory:rimToward(px, py, continent, place.wx, place.wy, place.category) then
                self.presenceMemory:add({ wx = place.wx, wy = place.wy, match = match, rim = true }, continent, viewRadius, {
                    category = place.category,
                    name = placeName(place),
                    text = place.text,
                })
            end
        else
            local entry, isNew = storePlace(place, continent, mapId, indoors, match)
            kept[entry.id] = true
            if isNew then
                tally.add(place.category)
            end
            -- The walking check knows it from now on.
            local near, nearD = self.presenceMemory:nearest(place.wx, place.wy, continent, place.category)
            if near == nil or nearD > match then
                self.presenceMemory:add({ wx = place.wx, wy = place.wy, match = match }, continent, viewRadius, {
                    category = place.category,
                    name = placeName(place),
                    text = place.text,
                    entryId = entry.id,
                })
            else
                -- The remembered dot stands for this entry from now on.
                near.entryId = entry.id
            end
        end
    end
    -- What the minimap shows in range and the scan did not find is gone,
    -- from the lists and the walking memory alike.
    local dropped = store:dropExcept(kept, px, py, continent, viewRadius * 0.9, indoors)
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
        "presence scan: view radius %.0f, game indoors %s, %d questions, %d places, %d at group members, %d merged patches looked at closer, %d new, %d dropped",
        viewRadius,
        tostring(indoors),
        task.stats.questions,
        #places,
        task.stats.group or 0,
        task.stats.refined or 0,
        tally.total,
        #dropped
    ))
    logNote("presence scan passes: " .. table.concat(passLog, ", "))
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

-- Inside the walking check (names secret): one round of passes over the
-- player's own tracking while walking on, each kind swept alone when the
-- minimap shows it (corrected for the walk); new dots spoken, missing ones
-- counted down.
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
    local Presence = Scan.Presence

    -- The walking direction since the last round (world: x north, y west).
    local heading, dirN, dirW = nil, 0, 0
    local last = self.presenceLast
    if last ~= nil and last.continent == continent then
        dirN, dirW = px - last.px, py - last.py
        if dirN * dirN + dirW * dirW >= 4 then
            heading = math.deg(math.atan2(dirW, dirN))
        else
            dirN, dirW = 0, 0
        end
    end
    self.presenceLast = { px = px, py = py, continent = continent }
    self.presenceRound = (self.presenceRound or 0) + 1
    local full = Presence.fullRound(self.presenceRound, heading, self.presenceFullHeading)
    if full then
        self.presenceRound = 1
        self.presenceFullHeading = heading
    end
    local sweep = { scale = PRESENCE_WALK.scale, step = PRESENCE_WALK.step, halvings = PRESENCE_WALK.halvings }
    if not full then
        local facing = rotating and (GetPlayerFacing() or 0) or 0
        local dirX, dirY = Scan.worldToOffset(dirN, dirW, 1, facing)
        sweep.cellFilter = function(x, y)
            return Presence.inBand(x, y, size, dirX, dirY)
        end
    end

    local viewRadius = Engine.viewRadius() or module.outdoorRadius
    -- The baseline's dots (world), left out of every later pass.
    local baselineDots = {}
    -- Their offsets from the player now, for a check or a sweep.
    local function ignoreNow()
        if #baselineDots == 0 then
            return nil
        end
        local out = {}
        for _, b in ipairs(baselineDots) do
            local x, y = offsetNow(b.wx, b.wy, size, viewRadius, rotating)
            if x ~= nil then
                tinsert(out, { x = x, y = y })
            end
        end
        return out
    end
    -- A world point asked where it lies now, the player walking on (read:
    -- a reader at the walking sweep's size, made after the minimap last
    -- changed size).
    local read = nil
    local function askWorld(wx, wy, reader)
        task.stats.questions = task.stats.questions + 1
        local x, y = offsetNow(wx, wy, size, viewRadius, rotating)
        if x == nil then
            return {}
        end
        return (reader or read)(x, y)
    end
    local function readName(place)
        return nameAt(askWorld(place.wx, place.wy))
    end
    -- Known dots of the pass's kind in view, asked at their place.
    local function askKnownOf(pass)
        local known = self.presenceMemory:placedWithin(px, py, continent, viewRadius - Presence.Memory.INNER, pass.category)
        if #known == 0 then
            return 0, 0
        end
        read = Engine.pointReader(state, cursorX, cursorY, PRESENCE_WALK.scale)
        return askKnown(places, pass, known, function(dot)
            return askWorld(dot.wx, dot.wy)
        end, group, px, py, function(place)
            tinsert(baselineDots, place)
        end)
    end
    for i, pass in ipairs(passes) do
        if i == 2 and #passes > 2 and not anyKind(task, state, cursorX, cursorY, filters, passes, ignoreNow()) then
            -- Every later kind on at once: their known dots are still asked.
            local still = 0
            for j = 2, #passes do
                local _, s = askKnownOf(passes[j])
                still = still + s
            end
            tinsert(passLog, string.format("every other kind at once none, %d known still there", still))
            break
        end
        setFilters(filters, pass.on)
        Engine.wait(SWITCH_FRAMES)
        local known, still = askKnownOf(pass)
        sweep.ignore = not pass.baseline and ignoreNow() or nil
        if not anyBeyond(task, state, cursorX, cursorY, sweep.ignore) then
            tinsert(passLog, string.format("%s none, %d of %d known", pass.log or pass.label, still, known))
        else
            read = Engine.pointReader(state, cursorX, cursorY, PRESENCE_WALK.scale)
            local added = 0
            -- New ones: the band ahead, or the whole minimap.
            local byName, passContinent = self:walkPositions(task, state, cursorX, cursorY, { { name = Scan.PRESENT } }, sweep)
            continent = passContinent or continent
            viewRadius = task.stats.viewRadius or viewRadius
            for _, place in ipairs(byName[Scan.PRESENT] or {}) do
                place.category, place.label, place.flag, place.baseline = pass.category, pass.label, pass.flag, pass.baseline
                if addPlace(places, place, group, px, py, readName) == nil then
                    added = added + 1
                    if pass.baseline then
                        tinsert(baselineDots, place)
                    end
                end
            end
            tinsert(passLog, string.format("%s %d of %d known, %d more", pass.log or pass.label, still, known, added))
        end
    end
    px, py = UnitPosition("player")
    if px == nil or continent == nil then
        logNote("presence: lost the player position")
        return
    end
    local confirmRead = Engine.pointReader(state, cursorX, cursorY, PRESENCE_WALK.scale)
    local changed = confirmKinds(places, filters, passes[1], function(place)
        return askWorld(place.wx, place.wy, confirmRead)
    end)
    if changed > 0 then
        tinsert(passLog, string.format("every filter off again: %d shown whatever tracking is on", changed))
    end
    -- The kinds this round asked about, and whether the minimap is in its
    -- small scale (Engine.minimapIndoors), which hides parts of a city.
    local judged = {}
    for _, pass in ipairs(passes) do
        judged[pass.category] = true
    end
    local frozen = Scan.isSmallScale(viewRadius)
    local result = self.presenceMemory:update(places, px, py, continent, viewRadius, {
        partial = not full,
        judged = judged,
        frozen = frozen,
    })
    for _, dot in ipairs(result.gone) do
        logNote(string.format("presence gone: %s, %s", dot.name or "?", Scan.fromPlayer(px, py, dot.wx, dot.wy)))
        self.store:remove(dot.entryId)
    end
    for _, dot in ipairs(result.left) do
        logNote(string.format("presence left range: %s%s", dot.name or "?", dot.rim and " (at the rim)" or ""))
        self.store:remove(dot.entryId)
    end
    local mapId = C_Map.GetBestMapForUnit("player")
    -- A list entry for a dot with a real place; returns its id.
    local function storeDot(place)
        local entry, isNew = storePlace(place, continent, mapId, false, Scan.matchFor(Scan.distance(place.wx, place.wy, px, py)))
        return entry.id, isNew
    end
    -- Spoken is only a dot the scanner's lists (F9) do not hold yet, so a
    -- dot the memory dropped and found again (gone in a city's patchy
    -- minimap, back a minute later) stays quiet (2026-12-14: many mailbox
    -- announcements in Stormwind). A rim
    -- dot is never spoken: only its direction is known, and in the city's
    -- small scale the minimap pins dots far out to its edge, so they come
    -- and go with the scale.
    for _, place in ipairs(result.new) do
        local entryId, isNew = nil, false
        if not place.rim then
            entryId, isNew = storeDot(place)
        end
        self.presenceMemory:add(place, continent, viewRadius, {
            category = place.category,
            name = placeName(place),
            text = place.text,
            entryId = entryId,
        })
        local logText = placeLogText(place)
        local why = place.rim and ", at the rim, not spoken" or (not isNew and ", in the lists already, not spoken") or ""
        logNote(string.format("presence new: %s at world %.1f %.1f%s", logText, place.wx, place.wy, why))
        if isNew then
            dotAlert:fire({ text = placeSpeech(place), logText = logText })
        end
    end
    -- A dot sorted by a filter pass that turned out to show whatever
    -- tracking is on: its list entry moves to that kind, silently.
    for _, dot in ipairs(result.recategorized) do
        self.store:remove(dot.entryId)
        if not dot.rim then
            dot.entryId = storeDot({ wx = dot.wx, wy = dot.wy, category = dot.category, label = dot.name, text = dot.text })
        end
        logNote(string.format("presence now %s: the dot at world %.1f %.1f", dot.name or "?", dot.wx, dot.wy))
    end
    -- A dot first seen at the rim, now inside the view: its real place.
    for _, dot in ipairs(result.inRange) do
        local place = { wx = dot.wx, wy = dot.wy, category = dot.category, label = dot.name, text = dot.text }
        dot.entryId = storeDot(place)
        local logText = placeLogText(place)
        logNote(string.format("presence in range: %s at world %.1f %.1f", logText, dot.wx, dot.wy))
    end
    logNote(string.format(
        "presence round (%s): %d questions, %.2f s, view radius %.0f, passes: %s; %d found, %d known again, %d new, %d gone, %d left, %d remembered",
        full and "whole minimap" or "band ahead",
        task.stats.questions,
        GetTime() - started,
        viewRadius,
        #passLog > 0 and table.concat(passLog, ", ") or "no tracking on",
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
    local seconds = math.max(GetTime() - roundStart, 0.01)
    logNote(string.format(
        "presence cost: %s; %d tracking switches %.1f ms; Lua memory %+.0f KB (%+.0f KB/s, between rounds %s)",
        Engine.perfText(task.perf),
        Engine.trackingCost.calls,
        Engine.trackingCost.ms,
        memoryAfter - memoryBefore,
        (memoryAfter - memoryBefore) / seconds,
        between ~= nil and string.format("%+.0f KB/s", between) or "not known"
    ))
    self.presenceLastEnd = { at = GetTime(), memory = memoryAfter }
end

-- /wv mscan clear: the dots known by place and the walking rounds' state.
function module:resetPresence()
    self.presenceMemory:clear()
    self.presenceLast, self.presenceRound, self.presenceFullHeading = nil, nil, nil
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

-- Shared with the scanner's other files (loaded after this one).
module._SWITCH_FRAMES = SWITCH_FRAMES
module._presenceFilters = presenceFilters
module._kindPasses = kindPasses
module._anyBeyond = anyBeyond
