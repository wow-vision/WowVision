local Scan = WowVision.minimapScan
local Engine = Scan.engine
local Presence = Scan.Presence
local Core = Scan.Core
local Model, World, Search = Core.Model, Core.World, Core.Search
local module = WowVision.base.minimap
local L = module.L
local logNote = module._logNote
local logRun, logRunGoing = module._logRun, module._logRunGoing
local dotAlert = module._dotAlert
local guardTracking = module._guardTracking
local mapPosition = module._mapPosition
local newTally = module._newTally
local summary = module._summary
local speak = module._speak

-- The new core in the game: the probe on the real minimap (every question
-- traced), the scan and the walking round through Search.round, the
-- world store mirrored into the scanner's list (F9). Switched on with
-- /wv mscan core; the old presence path stays until the new one is
-- walked (see coreModel.lua).

module.coreWorld = World.new()
-- The walking rounds' silent answers, a few seconds (Presence.EmptyMemory).
module.coreEmpty = Presence.EmptyMemory.new()

-- Frames after a tracking switch before its dots answer (as the old path).
local SWITCH_FRAMES = 3
-- Pause after a walking round (seconds).
local ROUND_PAUSE = 2
-- Yards a remembered silent answer is trusted less than it reached (the
-- player moves a frame between placing the minimap and the answer).
local EMPTY_SLACK = 2
-- The trace of every question, kept in WowVisionDump.minimapTrace (about
-- ten minutes of walking rounds, 55 bytes a line).
local TRACE_SIZE = 30000

-- True when UnitPosition's values can be used (secret checked first).
local function usablePosition(px, py, continent)
    return not WowVision.isSecret(px) and not WowVision.isSecret(py) and not WowVision.isSecret(continent)
        and type(px) ~= "nil" and type(py) ~= "nil"
end

-- ---- on or off ----

-- The new core runs unless the old one is switched on (kept over a
-- reload in the dump saved variable: a trial switch, no setting; the new
-- core is the default since its first walk, 2026-12-17).
function module:coreOn()
    return type(WowVisionDump) ~= "table" or WowVisionDump.minimapCore ~= 1
end

function module:setCore(on)
    WowVisionDump = WowVisionDump or {}
    WowVisionDump.minimapCore = on and 2 or 1
    -- A round or scan running now ends at its next frame: it belongs to
    -- the other core (2026-12-17 a round of the old one finished after
    -- the switch and announced three dots into the cleared list).
    for _, task in ipairs({ self.task or false, self.walkTask or false }) do
        if task then
            task.stopped = "core switched"
        end
    end
    -- One core at a time feeds the list: what the other found goes.
    self.store:clear()
    self.places = {}
    self.walk = Scan.Walk.new()
    self:resetPresence()
    self.coreWorld:clear()
    self.coreEmpty:clear()
    logNote("core switched " .. (on and "to the new one" or "to the old one") .. "; lists cleared")
end

-- ---- the trace ----

local function traceLines()
    WowVisionDump = WowVisionDump or {}
    if type(WowVisionDump.minimapTrace) ~= "table" then
        WowVisionDump.minimapTrace = {}
    end
    return WowVisionDump.minimapTrace
end

local function trace(text)
    local lines = traceLines()
    tinsert(lines, text)
    if #lines > TRACE_SIZE + 2000 then
        -- Cut in one go (table.remove from the front is slow).
        local keep = {}
        for i = #lines - TRACE_SIZE + 1, #lines do
            tinsert(keep, lines[i])
        end
        WowVisionDump.minimapTrace = keep
    end
end

-- ---- the probe on the real minimap ----

-- task: the running task (stats); state: Engine.capture; cx, cy: the
-- resting cursor; filters: the tracking filters (Scan.splitTracking);
-- memo (optional, walking): the EmptyMemory key of this round's filters.
local function makeProbe(task, state, cx, cy, filters, memo)
    local units = state.width / 2
    local rotating = GetCVar("rotateMinimap") == "1"
    local onKey = "none"
    local probe = {}
    function probe.view()
        local px, py, _, continent = UnitPosition("player")
        -- No position (an instance, a loading screen): the task ends
        -- (Engine.abort), nothing half done is kept.
        if not usablePosition(px, py, continent) then
            Engine.abort("no player position")
        end
        local radius = Engine.viewRadius() or module.outdoorRadius
        return { px = px, py = py, continent = continent, ypu = radius / units, radius = radius }
    end
    function probe.ask(wx, wy, size)
        local v = probe.view()
        local facing = rotating and (GetPlayerFacing() or 0) or 0
        local ox, oy = Scan.worldToOffset(wx - v.px, wy - v.py, v.ypu, facing)
        task.stats.questions = task.stats.questions + 1
        local dots = Engine.reader(state, cx, cy, size)(ox, oy)
        trace(string.format("%.2f %.1f %.1f r%.0f s%.2f %.1f %.1f %s %d", GetTime(), v.px, v.py, v.radius, size, wx, wy, onKey, #dots))
        return dots
    end
    function probe.switch(passes)
        local on = Presence.filtersOn(passes)
        local keys = {}
        for index in pairs(on) do
            tinsert(keys, index)
        end
        table.sort(keys)
        onKey = #keys > 0 and table.concat(keys, ",") or "none"
        Engine.setFilters(filters, on)
        task.stats.switches = (task.stats.switches or 0) + 1
        Engine.wait(SWITCH_FRAMES)
    end
    if memo ~= nil then
        function probe.knownEmpty(points)
            return module.coreEmpty:covers(memo, points, GetTime())
        end
        function probe.onEmpty(wx, wy, r)
            -- A silent answer vouches only for what the minimap shows: its
            -- disc ends at the view's rim.
            local v = probe.view()
            local inside = v.radius - Scan.distance(wx, wy, v.px, v.py)
            local reach = math.min(r, inside) - EMPTY_SLACK
            if reach > 0 then
                module.coreEmpty:record(memo, wx, wy, reach, GetTime())
            end
        end
    end
    return probe
end

-- ---- the passes ----

-- The passes for the tracking now: the baseline (shown whatever tracking
-- is on) and the kinds, the ones with a known dot near first (likely).
local function passesFor(filters, spells, activeOnly, px, py, continent, radius)
    local sortable = Presence.kindFilters(filters, activeOnly)
    local passes, labels = Presence.kindPasses(sortable, spells, Scan.gatheringNames, GetLocale(), L["quest giver"], L["Unsorted"])
    for category, label in pairs(labels) do
        module.spellLabels[category] = label
    end
    local near = {}
    for _, dot in ipairs(module.coreWorld:within(px, py, continent, radius)) do
        near[dot.category] = true
    end
    local likely, rest = {}, {}
    for i = 2, #passes do
        tinsert(near[passes[i].category] and likely or rest, passes[i])
    end
    for _, pass in ipairs(rest) do
        tinsert(likely, pass)
    end
    return passes[1], likely
end

local function kindNames(kinds)
    local names = {}
    for _, pass in ipairs(kinds) do
        tinsert(names, pass.log or pass.label or pass.category)
    end
    return #names > 0 and table.concat(names, ", ") or "none"
end

-- World places of the group members.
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

-- ---- the list (F9) mirrors the world store ----

local function dotName(dot)
    return dot.label or module:categoryLabel(dot.category)
end

-- The dot's list entry, made or brought up to date.
local function publish(dot)
    local store = module.store
    local entry = dot.entry ~= nil and store:byId(dot.entry.id) or nil
    if entry == nil then
        entry = store:add({ byPlace = true })
        dot.entry = entry
    end
    entry.name = dotName(dot)
    entry.byPlace = true
    entry.category = dot.category
    entry.flag = dot.flag
    entry.indoors = dot.indoors
    entry.seenBoth = dot.seenBoth
    entry.wx, entry.wy = dot.wx, dot.wy
    entry.continent, entry.mapId = dot.continent, dot.mapId
    entry.x, entry.y = mapPosition(dot.mapId, dot.continent, dot.wx, dot.wy)
    entry.text = dot.text
    return entry
end

local function unpublish(dot)
    if dot.entry ~= nil then
        module.store:remove(dot.entry.id)
        dot.entry = nil
    end
end

-- ---- speech and log texts ----

-- The kind said after a dot's game name; nil where the name says it.
local function kindWord(dot)
    if dot.category == "mailboxes" or dot.category == "unsorted" or dot.category:sub(1, 6) == "spell:" then
        return nil
    end
    return dotName(dot)
end

-- What a walking round says of a new dot: the game's name and its kind
-- where the name does not say it (user 2026-12-14: no distance).
local function speech(dot)
    local kind = kindWord(dot)
    -- The game's name may be secret: only tested for being there (no
    -- comparison, not even with nil: core/secrets.lua's check order).
    if not dot.text then
        return kind or dotName(dot)
    end
    return kind ~= nil and (dot.text .. ", " .. kind) or dot.text
end

local function logText(dot, px, py)
    return string.format("%s%s, %s, world %.1f %.1f, %.1f yd exact",
        dot.text and "(name) " or "", dotName(dot), Scan.fromPlayer(px, py, dot.wx, dot.wy), dot.wx, dot.wy, dot.err or 0)
end

local function roundLine(label, r, seconds, task, kinds)
    local s = r.stats
    return string.format(
        "core %s: kinds %s; %d known, %d answered; %d questions (%d squares remembered empty, %d unseen beside known dots, arrow ring %d), %d switches; %d places; %d new, %d placed again, %d gone, %d at the rim, %d no kind answered; %.1f s",
        label, kindNames(kinds), s.known or 0, s.verified or 0, task.stats.questions, s.skipped or 0, s.unseen or 0,
        s.arrowRing or 0, task.stats.switches or 0, s.places or 0, #r.new, #r.moved, #r.gone, #r.rim, #r.unresolved, seconds)
end

-- ---- the round, scan or walking ----

-- how: { isScan, activeOnly, memo (walking) }. Returns the round's result
-- (Search.round), the kinds asked and the player's place after it.
local function runRound(task, state, cx, cy, how)
    local filters, spells = Scan.splitTracking(state.tracking)
    local px, py, _, continent = UnitPosition("player")
    local radius = Engine.viewRadius() or module.outdoorRadius
    local indoors = IsIndoors ~= nil and IsIndoors() == true
    local baseline, kinds = passesFor(filters, spells, how.activeOnly, px, py, continent, radius)
    local memo = nil
    if how.walking then
        local on = {}
        for index in pairs(Presence.filtersOn(kinds)) do
            tinsert(on, index)
        end
        table.sort(on)
        memo = string.format("%s|%s|%.0f", baseline.category, table.concat(on, ","), radius)
    end
    local probe = makeProbe(task, state, cx, cy, filters, memo)
    trace(string.format("round %s at %.1f %.1f, view %.0f yd, width %.0f, kinds %s", how.isScan and "scan" or "walk", px, py, radius, state.width, kindNames(kinds)))
    -- Forgotten first (far kinds that move, another continent).
    for _, dot in ipairs(module.coreWorld:forget(px, py, continent)) do
        unpublish(dot)
    end
    local r = Search.round(probe, module.coreWorld, {
        baseline = baseline,
        kinds = kinds,
        isScan = how.isScan,
        indoors = indoors,
        frozen = how.walking and Scan.isSmallScale(radius),
        continent = continent,
        mapId = C_Map.GetBestMapForUnit("player"),
        group = groupPoints(),
    })
    for _, dot in ipairs(r.new) do
        publish(dot)
    end
    for _, dot in ipairs(r.moved) do
        publish(dot)
    end
    for _, dot in ipairs(r.seen) do
        if dot.entry ~= nil then
            dot.entry.text = dot.text
            dot.entry.seenBoth = dot.seenBoth
        end
    end
    for _, dot in ipairs(r.gone) do
        unpublish(dot)
    end
    local ax, ay = UnitPosition("player")
    return r, kinds, ax or px, ay or py, indoors, continent
end

-- ---- the scan ----

function module:coreScanBody(task, px, py, continent, mapId, viewRadius)
    local started = GetTime()
    task.stats.method = "new core: check known dots, one descent with every kind on, places by their squares, kinds by halving"
    logNote(string.format("core scan started: view radius %.0f", viewRadius))
    local r, kinds, ax, ay, indoors = runRound(task, task.state, task.cursorX, task.cursorY, { isScan = true, activeOnly = false })
    local tally = newTally()
    for _, dot in ipairs(r.new) do
        tally.add(dot.category)
        logNote("core new: " .. logText(dot, ax, ay))
    end
    for _, dot in ipairs(r.moved) do
        logNote("core placed again: " .. logText(dot, ax, ay))
    end
    for _, dot in ipairs(r.gone) do
        logNote("core gone: " .. logText(dot, ax, ay))
    end
    task.result = summary(tally, #r.gone, indoors)
    local far, order = {}, {}
    for _, p in ipairs(r.rim) do
        if far[p.category] == nil then
            far[p.category] = 0
            tinsert(order, p.category)
        end
        far[p.category] = far[p.category] + 1
    end
    if #order > 0 then
        local parts = {}
        for _, category in ipairs(order) do
            tinsert(parts, far[category] .. " " .. module:categoryLabel(category))
        end
        task.result = task.result .. ", " .. L["far"] .. ": " .. table.concat(parts, ", ")
    end
    logNote(roundLine("scan", r, GetTime() - started, task, kinds))
    for _, dot in ipairs(module.coreWorld:within(ax, ay, continent, viewRadius)) do
        logNote("core known: " .. logText(dot, ax, ay))
    end
end

-- ---- the walking round ----

-- The guidance's goal (F9 route), for "gone" of the dot led to.
local GOAL_YARDS = 15
local AT_GOAL_YARDS = 10

local function goalDot(continent)
    local maps = WowVision.base.navigation and WowVision.base.navigation.maps
    if maps == nil or maps.isGuiding == nil or not maps:isGuiding() then
        return nil
    end
    local gx, gy = Presence.pathGoal(maps.path ~= nil and maps.path.waypoints or nil)
    if gx == nil then
        return nil
    end
    local dot, yards = module.coreWorld:nearest(gx, gy, continent)
    if dot == nil or yards > GOAL_YARDS then
        return nil
    end
    return dot
end

function module:coreWalk(task, state, cx, cy)
    task.pause = ROUND_PAUSE
    if IsIndoors ~= nil and IsIndoors() then
        logNote("core: skip indoors")
        return
    end
    local px, py, _, continent = UnitPosition("player")
    if not usablePosition(px, py, continent) then
        logNote("core: no player position")
        return
    end
    state.tracking = Engine.trackingTypes()
    guardTracking(state)
    task.locating = true
    task.cursorX, task.cursorY = cx, cy
    task.stats = { questions = 0 }
    self.coreEmpty:prune(GetTime())
    local started = GetTime()
    local goal = goalDot(continent)
    local r, kinds, ax, ay = runRound(task, state, cx, cy, { walking = true, activeOnly = true, isScan = false })
    local seconds = GetTime() - started
    local said, saidLog = { {}, {} }, { {}, {} }
    for _, dot in ipairs(r.new) do
        logNote("core new: " .. logText(dot, ax, ay))
        local slot = dot.category == "unsorted" and 2 or 1
        tinsert(said[slot], speech(dot))
        tinsert(saidLog[slot], logText(dot, ax, ay))
    end
    -- One utterance a round (the game's speech does not queue), sorted
    -- kinds first.
    local text, texts = nil, {}
    for slot = 1, 2 do
        for i, s in ipairs(said[slot]) do
            text = text == nil and s or (text .. ", " .. s)
            tinsert(texts, saidLog[slot][i])
        end
    end
    if text ~= nil then
        dotAlert:fire({ text = text, logText = table.concat(texts, "; ") })
    end
    for _, dot in ipairs(r.moved) do
        logNote("core placed again: " .. logText(dot, ax, ay))
    end
    for _, dot in ipairs(r.gone) do
        logNote("core gone: " .. logText(dot, ax, ay))
        if dot == goal and Scan.distance(ax, ay, dot.wx, dot.wy) > AT_GOAL_YARDS then
            local name = dot.text or dotName(dot)
            dotAlert:fire({ text = name .. ", " .. L["gone"], logText = dotName(dot) .. ", " .. L["gone"] })
        end
    end
    local changed = #r.new > 0 or #r.gone > 0 or #r.moved > 0
    if changed then
        self:roundChanged()
    end
    if not changed and #r.unresolved == 0 then
        -- Quiet rounds on one line.
        local run = self.coreQuiet
        if run == nil or not logRunGoing() then
            run = { since = date("%H:%M:%S"), rounds = 0 }
            self.coreQuiet = run
        end
        run.rounds = run.rounds + 1
        run.minS = math.min(run.minS or seconds, seconds)
        run.maxS = math.max(run.maxS or seconds, seconds)
        run.maxQ = math.max(run.maxQ or 0, task.stats.questions)
        logRun(string.format("core quiet rounds since %s: %d, %.1f to %.1f s, up to %d questions; the last: %s",
            run.since, run.rounds, run.minS, run.maxS, run.maxQ, roundLine("round", r, seconds, task, kinds)))
        return
    end
    self.coreQuiet = nil
    logNote(roundLine("round", r, seconds, task, kinds))
end

-- ---- what the core knows (/wv mscan walk) ----

function module:coreText()
    local px, py, _, continent = UnitPosition("player")
    local lines = { string.format("New core: %d dots known", #self.coreWorld.dots) }
    local list = {}
    for _, dot in ipairs(self.coreWorld.dots) do
        tinsert(list, { dot = dot, d = dot.continent == continent and Scan.distance(dot.wx, dot.wy, px, py) or math.huge })
    end
    table.sort(list, function(a, b)
        return a.d < b.d
    end)
    for _, item in ipairs(list) do
        local dot = item.dot
        tinsert(lines, string.format("%s: %s; misses %.2f%s", dotName(dot),
            item.d < math.huge and logText(dot, px, py) or "elsewhere", dot.misses or 0, dot.entry ~= nil and "" or ", no list entry"))
    end
    return table.concat(lines, "\n")
end

-- ---- truth: where the game says the player stands at something ----
-- Opening a mailbox, a merchant, the bank, the auction house, a trainer,
-- the flight map or a gossip window happens within a few yards of it: the
-- player's place then is a true place to score the scanner against. Log
-- only (what the screen shows anyway).
local TRUTH_EVENTS = {
    MAIL_SHOW = "mailbox",
    MERCHANT_SHOW = "merchant",
    BANKFRAME_OPENED = "bank",
    AUCTION_HOUSE_SHOW = "auction house",
    TRAINER_SHOW = "trainer",
    TAXIMAP_OPENED = "flight master",
    GOSSIP_SHOW = "gossip",
}

for event in pairs(TRUTH_EVENTS) do
    module:registerEvent("event", event)
end

function module:truthEvent(event)
    local what = TRUTH_EVENTS[event]
    if what == nil then
        return false
    end
    local px, py, _, continent = UnitPosition("player")
    if not usablePosition(px, py, continent) then
        return true
    end
    local dot, d = self.coreWorld:nearest(px, py, continent)
    logNote(string.format("truth: %s opened at world %.1f %.1f; nearest new-core dot %s", what, px, py,
        dot ~= nil and string.format("%s %.1f yd away", dotName(dot), d) or "none"))
    return true
end

-- ---- /wv mscan probe: the dot's hearing width at sizes 1, 2, 4, 8 ----
-- Asked round the nearest known dot (new core, else the list), with the
-- tracking as it is (the dot's kind must be on). The width times the
-- size stays the same while the dot keeps its size on screen; a size
-- where the dot no longer answers is past the largest the game serves.
-- Standing at the dot (within 4 yards), it tells whether the arrow keeps
-- its size on screen too: then the dot answers at its middle from some
-- size on.
-- 1 to 8 measured 2026-12-17 (the dots keep their screen size); 12.8 and
-- 16: whether a finer scan ladder would still be answered.
local PROBE_SIZES = { 1, 2, 4, 8, 12.8, 16 }
-- Yards: the probe's dot lies clear of the arrow, and is placed exactly
-- (2026-12-17 a dot placed roughly under the player told nothing).
local PROBE_CLEAR = 8
local PROBE_EXACT = 1
-- A dot of a kind the player tracks may be rougher: asked at sizes 1.6
-- and 2 it still answers a few yards off its middle.
local PROBE_TRACKED_EXACT = 3.5
-- The dot's kind alone against every kind on, at the scan's last two
-- sizes, the middle asked this often: 2026-12-17 Stormwind two scans
-- (every kind on) heard two mailboxes at size 1.6 but not at size 2, 1 to
-- 2 yards from them, while a walking round (mailboxes only) heard both
-- at size 2 from the same spot seconds later.
local PROBE_KIND_SIZES = { 1.6, 2 }
local PROBE_REPEAT = 5

function module:coreProbe()
    if not self:canStart(true) then
        return
    end
    local px, py, _, continent = UnitPosition("player")
    -- The nearest exactly placed dot clear of the arrow: one of a kind the
    -- player tracks (their mailboxes) first, then another sorted kind,
    -- then one shown whatever tracking is on.
    local tracked = {}
    local ownFilters, ownSpells = Scan.splitTracking(Engine.trackingTypes())
    local _, ownKinds = passesFor(ownFilters, ownSpells, true, px, py, continent, module.outdoorRadius)
    for _, pass in ipairs(ownKinds) do
        tracked[pass.category] = true
    end
    local target, d, rank = nil, nil, nil
    for _, dot in ipairs(self.coreWorld.dots) do
        local dd = Scan.distance(dot.wx, dot.wy, px, py)
        local r = dot.baseline and 2 or (tracked[dot.category] and 0 or 1)
        if dot.continent == continent and dd >= PROBE_CLEAR and (dot.err or 0) <= (r == 0 and PROBE_TRACKED_EXACT or PROBE_EXACT)
            and (d == nil or r < rank or (r == rank and dd < d))
        then
            target, d, rank = dot, dd, r
        end
    end
    if target == nil then
        for _, near in ipairs(self.store:around(px, py, continent, 200)) do
            target, d = near.entry, near.distance
            break
        end
    end
    if target == nil then
        speak("Probe: no known dot near; scan first")
        return
    end
    local lines = { string.format("Probe at %s, %.1f yd away (world %.1f %.1f)", target.name or dotName(target), d, target.wx, target.wy) }
    local task = { stats = { questions = 0 } }
    self.task = task
    task.body = function()
        Engine.centreCursor()
        Engine.wait()
        task.cursorX, task.cursorY = GetCursorPosition()
        local state = Engine.capture(false)
        task.state = state
        Engine.guardFrame(state)
        state.tracking = Engine.trackingTypes()
        guardTracking(state)
        local filters, spells = Scan.splitTracking(state.tracking)
        Minimap:SetZoom(0)
        Engine.shrink(task.cursorX, task.cursorY)
        Engine.wait(2)
        local probe = makeProbe(task, state, task.cursorX, task.cursorY, filters)
        -- Whether the middle answers, and the edges east and west by
        -- halving (full-size units; nil: silent beside it).
        local function measure(size)
            local v = probe.view()
            local function hears(dx)
                return #probe.ask(target.wx, target.wy + dx * v.ypu, size) > 0
            end
            local function edge(sign)
                local inside, outside = 0, 2 * Model.HEAR_MAX / size + 4
                if not hears(sign * 0.5) then
                    return nil
                end
                for _ = 1, 10 do
                    local mid = (inside + outside) / 2
                    if hears(sign * mid) then
                        inside = mid
                    else
                        outside = mid
                    end
                end
                return (inside + outside) / 2
            end
            return hears(0), edge(1), edge(-1)
        end
        local function widthText(e, w, size)
            if e ~= nil and w ~= nil then
                return string.format("width %.1f units, times size %.1f", e + w, (e + w) * size)
            end
            return "no width (silent beside it)"
        end
        -- 1. With the player's own tracking: the dot's width by size.
        for _, size in ipairs(PROBE_SIZES) do
            local atMiddle, e, w = measure(size)
            tinsert(lines, string.format("size %g: middle %s, %s", size, atMiddle and "answers" or "silent", widthText(e, w, size)))
        end
        -- 2. The dot's kind alone, then every kind on.
        local v = probe.view()
        local _, kinds = passesFor(filters, spells, false, v.px, v.py, continent, v.radius)
        local own = nil
        for _, pass in ipairs(kinds) do
            if pass.category == target.category then
                own = pass
            end
        end
        local setups = {
            { name = own ~= nil and ("only " .. (own.log or own.label or own.category)) or "every filter off", passes = own ~= nil and { own } or {} },
            { name = string.format("every kind on (%d)", #kinds), passes = kinds },
        }
        for _, setup in ipairs(setups) do
            probe.switch(setup.passes)
            for _, size in ipairs(PROBE_KIND_SIZES) do
                local hits = 0
                for _ = 1, PROBE_REPEAT do
                    if #probe.ask(target.wx, target.wy, size) > 0 then
                        hits = hits + 1
                    end
                end
                local _, e, w = measure(size)
                tinsert(lines, string.format("%s, size %g: middle answered %d of %d, %s", setup.name, size, hits, PROBE_REPEAT, widthText(e, w, size)))
            end
        end
    end
    task.check = function()
        return module._standingCheck(task)
    end
    task.finish = function(ok, reason, err)
        self.task = nil
        if not ok then
            tinsert(lines, "stopped: " .. tostring(reason or err))
        end
        for _, line in ipairs(lines) do
            logNote("probe: " .. line)
        end
        module._saveDump("minimapProbe", lines)
        WowVision.testing.showResults(table.concat(lines, "\n"))
        speak(ok and "Probe done" or tostring(reason or "Probe failed"))
        if err ~= nil then
            geterrorhandler()(err)
        end
    end
    Engine.run(task)
end
