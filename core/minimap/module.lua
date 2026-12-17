local Scan = WowVision.minimapScan
local Engine = Scan.engine

local module = WowVision.base:createModule("minimap")
local L = module.L
module:setLabel(L["Minimap Scanner"])
local settings = module:hasSettings()

-- The minimap scanner: every dot on the minimap within its range (233
-- yards outdoors, 150 in the minimap's small scale), sorted by kind and
-- placed to a few yards, listed in the scanner (F9) tagged "seen". Two
-- parts, each in two ways, chosen by the first read of a session:
--
-- - The scan (Ctrl+Shift+F, standing still). Moving, turning, the mouse
--   moving, mouselook and combat abort it; everything half-measured is
--   dropped.
--   - Name path (dot names readable: Classic clients): sorting passes on
--     the shrunk minimap, every tracking type at once, then one at a time
--     when that showed anything; names still to place are swept on a
--     half-size minimap every 16 units, each dot's edges found by halving.
--   - Presence path (names secret: Forever since 70938, Retail 12.1.7;
--     the map of it at the top of presenceScan.lua): every filter off,
--     then every kind at once; the list's known dots asked at their
--     place, a coarse search where else the minimap shows something, a
--     sweep only there, each place's kind found by halving the kinds
--     switched on; the game's own (secret) name is spoken, never
--     compared.
-- - The walking check (a setting), while moving and standing still until
--   a minute passed without a change (STANDING_IDLE):
--   - Name path: twice a second one read of the shrunk minimap with the
--     player's own tracking; a name that comes into range is announced
--     once, with its kind when a scan sorted it, and gets a place while
--     walking on, only to tell dots of one name apart (Scan.Walk).
--   - Presence path: a round over the player's own tracking every couple
--     of seconds, built the same way as the scan (known dots asked at
--     their place, a sweep only round what else is heard), dots known by
--     place for the session (Scan.Presence.Memory); a dot new to the
--     lists is spoken by its game name and kind.
--
-- Until the presence path the scanner was switched off on Forever
-- (module.BLOCKED, 2026-11-13): the names went secret and the name path
-- found nothing. The presence path needs no readable name, so the switch
-- is gone; parity holds because a point only answers what the minimap
-- draws there now, a kind is what its icon shows, and the game's name is
-- only spoken (see presence.lua).
--
-- Entries live for the session. Quest givers go to the quest system's
-- seen givers (Quests > Nearby, NPCs > Quest Givers), other NPCs to the
-- NPC categories, gathering nodes (the scan never switches spells) to
-- Gathering; a database entry of the same name wins over a seen one.

settings:add({
    key = "announceWalking",
    type = "Bool",
    label = L["Announce Tracked Dots While Walking"],
    -- On while it is being tried out: addon settings still reset often.
    default = true,
})
settings:add({
    key = "centreCursor",
    type = "Bool",
    label = L["Centre Mouse Cursor Before Scanning"],
    default = true,
})

-- The scanner's log (/wv mscan log): each scan's passes and places, what
-- each walking read or round showed, every decision of the walking
-- memory, and why a check did not run, repeats of the same line folded
-- into one. Kept in the WowVisionDump saved variable (key minimapWalk,
-- its name from when it held the walking check only), so after /reload or
-- logout it can be read from the SavedVariables file.
local LOG_SIZE = 2000
local lastLogNote = nil
local sessionMarked = false

local function logLines()
    WowVisionDump = WowVisionDump or {}
    if type(WowVisionDump.minimapWalk) ~= "table" then
        WowVisionDump.minimapWalk = {}
    end
    return WowVisionDump.minimapWalk
end

local function logNote(text)
    if text == lastLogNote then
        return
    end
    lastLogNote = text
    local lines = logLines()
    if not sessionMarked then
        sessionMarked = true
        tinsert(lines, "---- session " .. date("%Y-%m-%d %H:%M:%S") .. " ----")
    end
    tinsert(lines, date("%H:%M:%S") .. " " .. text)
    while #lines > LOG_SIZE do
        tremove(lines, 1)
    end
end

-- A run of like events (quiet walking rounds) on one line: while that
-- line is still the log's last, the next one replaces it.
local runLine = nil

local function logRunGoing()
    local lines = logLines()
    return runLine ~= nil and lines[#lines] == runLine
end

local function logRun(text)
    local lines = logLines()
    if logRunGoing() then
        tremove(lines)
        lastLogNote = nil
    end
    logNote(text)
    runLine = lines[#lines]
end

local dotAlert = module:addAlert({
    key = "newDot",
    label = L["New Minimap Dot Alert"],
})
-- The walking announcements speak with a game voice (voice 0 unless the
-- alert's Voice setting picks another), not the player's speech voice:
-- with an NVDA SAPI voice there they were cut off by the screen reader's
-- own speech.
dotAlert:addOutput({
    type = "TTS",
    key = "tts",
    label = L["TTS Alert"],
    voice = 0,
    buildMessage = function(self, message)
        -- A secret name rides in the text; the log gets the plain logText.
        if message.logText ~= nil then
            logNote("spoken: " .. message.logText)
        elseif message.text and not WowVision.isSecret(message.text) then
            logNote("spoken: " .. message.text)
        end
        return message.text
    end,
})
dotAlert:addOutput({
    type = "Sound",
    key = "sound",
    label = L["Sound Alert"],
    enabled = false,
})
settings:addRef("newDotAlert", dotAlert.parameters)

module.store = Scan.Store.new()
-- Points of interest (tracking type POI) the last outdoor scan saw, names
-- only. The minimap draws them as an arrow at a fixed distance in the
-- place's direction and drops the arrow once you are there (Warcraft
-- Wiki, Minimap), so a scan knows that a place is near, not where. Names
-- could later lead somewhere through a zone-based route.
module.places = {}

local WALK_INTERVAL = 0.5

-- What each name was sorted as this session, for the walking check's
-- announcement ("Olivia Burnside, Banker").
module.kinds = {}
-- Category -> label, for the spell categories (the tracking spell's name).
module.spellLabels = {}

local CATEGORY_LABELS = {
    questGiver = L["Quest Givers"],
    vendor = L["Vendors"],
    repair = L["Repair"],
    trainer = L["Trainers"],
    classTrainers = L["Class Trainers"],
    flightMaster = L["Flight Masters"],
    innkeeper = L["Innkeepers"],
    banker = L["Bankers"],
    auctioneer = L["Auctioneers"],
    stableMaster = L["Stable Masters"],
    battlemaster = L["Battlemasters"],
    mailboxes = L["Mailboxes"],
    other = L["Other NPCs"],
    poi = L["Points of Interest"],
    unsorted = L["Unsorted"],
}

function module:categoryLabel(category)
    return CATEGORY_LABELS[category] or self.spellLabels[category] or category
end

-- A quest of the log shows on the minimap under its title: its area as a
-- patch inside the minimap, or an arrow at the rim toward an area further
-- away (2026-11-10 Stormwind: "Bingles' verschwundene Werkzeuge", a Loch
-- Modan quest beyond a mountain, at 126 of 150 yards). The quest system
-- already has both from the game: the quest's map points with distance
-- (Quests > In Progress) and entering or leaving its area (Quest Area
-- Alert, PLAYER_INSIDE_QUEST_BLOB_STATE_CHANGED). So the scanner leaves
-- these names out: no quest giver, no place, no announcement. (Arrows at
-- the rim were already names only for towns, 2026-09-24.)
local function questLogTitles()
    local titles = {}
    if C_QuestLog == nil or C_QuestLog.GetNumQuestLogEntries == nil or C_QuestLog.GetInfo == nil then
        return titles
    end
    for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
        local info = C_QuestLog.GetInfo(i)
        if info ~= nil and not info.isHeader and type(info.title) == "string" and not WowVision.isSecret(info.title) then
            titles[info.title] = true
        end
    end
    return titles
end

-- The names that are quest titles of the log, left out (see above).
function module:withoutQuestTitles(list)
    local titles = questLogTitles()
    local out = {}
    for _, item in ipairs(list) do
        if not titles[item.name] then
            tinsert(out, item)
        end
    end
    return out
end

local function speak(text)
    WowVision:notify(text)
end

-- "Scan canceled, moved": the reason in one word.
local function canceled(reason)
    return L["Scan canceled"] .. ", " .. reason
end

-- The cancel word for Engine.cursorBusy's reasons.
local function busyWord(reason)
    return reason == "targeting" and L["targeting"] or L["mouse"]
end

-- Speed is a secret value in combat on the modern engine; comparing it
-- throws, so an unreadable speed counts as standing (the walking check
-- skips combat right after).
local function moving()
    local speed = GetUnitSpeed("player")
    if WowVision.isSecret(speed) or speed == nil then
        return false
    end
    return speed > 0
end

-- ---- task helpers ----

-- The checks every standing task (the scan, the diagnostic reads) starts
-- with; speaks why not and returns false. standing: refuse while moving.
function module:canStart(standing)
    if self.task ~= nil or self.walkTask ~= nil then
        speak(L["Scan already running"])
        return false
    end
    if not Engine.available() then
        speak(L["Minimap scanner not available on this client"])
        return false
    end
    if InCombatLockdown() then
        speak(L["Not in combat"])
        return false
    end
    if standing and moving() then
        speak(L["Stand still to scan"])
        return false
    end
    return true
end

-- A standing task's check after each frame: combat, moving, the cursor
-- busy, and once the task took the cursor (task.cursorX) mouselook, the
-- mouse moved and, on a rotating minimap (task.rotating), a turn. The
-- cancel words, or nil.
local function standingCheck(task)
    if InCombatLockdown() then
        return canceled(L["combat"])
    end
    if moving() then
        return canceled(L["moved"])
    end
    local busy = Engine.cursorBusy()
    if busy ~= nil then
        return canceled(busyWord(busy))
    end
    if task.cursorX ~= nil then
        if IsMouselooking ~= nil and IsMouselooking() then
            return canceled(L["mouselook"])
        end
        if Engine.cursorMoved(task.cursorX, task.cursorY) then
            return canceled(L["mouse"])
        end
        if task.rotating and math.abs((GetPlayerFacing() or 0) - task.facing) > 0.02 then
            return canceled(L["turned"])
        end
    end
    return nil
end

-- Inside a running task that switches tracking filters: they come back
-- however it ends, and the quest area alerts stay silent until they have
-- (switching quest objective tracking reads as leaving and entering quest
-- areas; cleanups run newest first).
local function guardTracking(state)
    local quests = WowVision.base.quests
    quests:muteAreaAlerts(true)
    Engine.onCleanup(function()
        quests:muteAreaAlerts(false)
    end)
    Engine.onCleanup(function()
        Engine.restoreTracking(state)
    end)
end

-- A diagnostic's report into the WowVisionDump saved variable, dated, so
-- a player can send the SavedVariables file instead of copying the window.
local function saveDump(key, lines)
    WowVisionDump = WowVisionDump or {}
    WowVisionDump[key] = { date("%Y-%m-%d %H:%M:%S"), unpack(lines) }
end

-- ---- the scan ----

local function mapPosition(mapId, continent, wx, wy)
    if mapId == nil or C_Map.GetMapPosFromWorldPos == nil then
        return nil
    end
    local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, CreateVector2D(wx, wy), mapId)
    if ok and pos ~= nil then
        return pos.x * 100, pos.y * 100
    end
    return nil
end

-- Into the list (module.store): an entry's fields with its map position
-- added; returns the entry and whether it is new. taken (optional): entry
-- ids held by other dots of the same scan or round (Store:upsert).
local function storeEntry(fields, match, taken)
    fields.x, fields.y = mapPosition(fields.mapId, fields.continent, fields.wx, fields.wy)
    return module.store:upsert(fields, match, taken)
end

-- New entries per category, in the order first met, for the summary.
local function newTally()
    local tally = { counts = {}, order = {}, total = 0 }
    function tally.add(category)
        if tally.counts[category] == nil then
            tally.counts[category] = 0
            tinsert(tally.order, category)
        end
        tally.counts[category] = tally.counts[category] + 1
        tally.total = tally.total + 1
    end
    return tally
end

local function summary(tally, dropped, indoors)
    local parts = {}
    for _, category in ipairs(tally.order) do
        tinsert(parts, tally.counts[category] .. " " .. module:categoryLabel(category))
    end
    local text
    if tally.total == 0 then
        text = L["Nothing new nearby"]
    else
        text = string.format("%s, %d %s: %s", L["Scan done"], tally.total, L["new"], table.concat(parts, ", "))
    end
    if dropped > 0 then
        text = text .. ", " .. dropped .. " " .. L["gone"]
    end
    if indoors then
        text = text .. ", " .. L["indoors, this building only"]
    end
    return text
end

function module:scanBody(task)
    if module.settings.centreCursor then
        Engine.centreCursor()
    end
    Engine.wait()
    local overWorld, blocker = Engine.cursorOverWorld()
    if not overWorld then
        task.stats.blocker = blocker
        Engine.abort(canceled(L["window"]) .. ": " .. blocker)
    end
    task.cursorX, task.cursorY = GetCursorPosition()
    task.rotating = GetCVar("rotateMinimap") == "1"
    task.facing = GetPlayerFacing() or 0
    local state = Engine.capture()
    task.state = state
    Engine.guardFrame(state)
    guardTracking(state)

    local px, py, _, continent = UnitPosition("player")
    local mapId = C_Map.GetBestMapForUnit("player")
    Minimap:SetZoom(0)
    Engine.shrink(task.cursorX, task.cursorY)
    Engine.wait()
    local viewRadius = Engine.viewRadius()
    if viewRadius == nil then
        Engine.abort(L["Minimap scan failed"])
    end
    -- One read first: a secret name switches to the presence scan.
    if not Scan.namesSecret then
        Engine.readFirst(6)
    end
    if Scan.namesSecret then
        if self:coreOn() then
            return self:coreScanBody(task, px, py, continent, mapId, viewRadius)
        end
        return self:presenceScanBody(task, px, py, continent, mapId, viewRadius)
    end

    return self:nameScanBody(task, px, py, continent, mapId, viewRadius)
end

function module:scan()
    if self.task == nil and self.walkTask ~= nil then
        -- A walking round (a second or two); go right after it.
        C_Timer.After(0.1, function()
            self:scan()
        end)
        return
    end
    if not self:canStart(true) then
        return
    end
    if IsMouselooking ~= nil and IsMouselooking() then
        speak(L["Stop mouselook to scan"])
        return
    end
    local busy = Engine.cursorBusy()
    if busy ~= nil then
        speak(canceled(busyWord(busy)))
        return
    end
    if UnitPosition("player") == nil or C_Map.GetBestMapForUnit("player") == nil then
        speak(L["No position here"])
        return
    end
    local task = {
        -- What the scan did, for /wv mscan log.
        stats = {
            started = GetTime(),
            method = "none (nothing new to place)",
            questions = 0,
            dots = 0,
            merged = 0,
        },
    }
    self.task = task
    speak(L["Scanning minimap"])
    task.body = function()
        module:scanBody(task)
    end
    -- A scan by kinds can take 15 s and more: every 10 s it says it is
    -- still going, so a long one is not taken for a hang.
    task.noticeAt = task.stats.started + 10
    task.check = function()
        if task.stopped then
            return task.stopped
        end
        if GetTime() >= task.noticeAt then
            task.noticeAt = task.noticeAt + 10
            speak(L["Scanning minimap"])
        end
        return standingCheck(task)
    end
    task.finish = function(ok, reason, err)
        self.task = nil
        task.stats.seconds = GetTime() - task.stats.started
        task.stats.outcome = ok and "done" or tostring(reason or "error")
        self.lastStats = task.stats
        logNote(string.format("scan finished after %.1f s: %s", task.stats.seconds, task.stats.outcome))
        -- Give the filters a second, then check they came back; no
        -- walking round starts before that. A round reads the tracking it
        -- finds as the player's own and puts it back so when it ends:
        -- 2026-12-16 a round started right after a scan in Booty Bay, and
        -- the player's mailbox tracking stayed off until we looked (the
        -- check used to be skipped while a round ran).
        if task.state ~= nil and task.state.tracking ~= nil and #task.state.tracking > 0 then
            self.walkPauseUntil = math.max(self.walkPauseUntil or 0, GetTime() + 1.5)
            C_Timer.After(1, function()
                local restored, name = Engine.trackingRestored(task.state)
                if not restored then
                    -- Once more, then say so if it still did not come back.
                    Engine.restoreTracking(task.state)
                    restored, name = Engine.trackingRestored(task.state)
                    logNote("tracking restored again after the scan: " .. (restored and "now right" or ("still not: " .. tostring(name))))
                end
                if not restored then
                    speak(L["Tracking not restored"] .. ": " .. tostring(name))
                end
            end)
        end
        if ok then
            speak(task.result)
        elseif reason ~= nil then
            speak(reason)
        else
            speak(L["Minimap scan failed"])
            geterrorhandler()(err)
        end
    end
    Engine.run(task)
end

-- ---- the walking check ----

module.centredOnce = false

function module:walkCheck(standing)
    local task = { standing = standing }
    self.walkTask = task
    task.body = function()
        if module.settings.centreCursor and not module.centredOnce then
            module.centredOnce = true
            Engine.centreCursor()
            Engine.wait()
        end
        local overWorld, blocker = Engine.cursorOverWorld()
        if not overWorld then
            logNote("skip: cursor over " .. tostring(blocker))
            return
        end
        local x, y = GetCursorPosition()
        local state = Engine.capture(false)
        Engine.guardFrame(state)
        Minimap:SetZoom(0)
        Engine.shrink(x, y)
        local dots = module:withoutQuestTitles(Engine.readFirst(6))
        if Scan.namesSecret == nil and #dots == 0 then
            -- No read named anything yet this session: whether names are
            -- secret is not known, so neither path judges an empty read (the
            -- name path ran once after each /reload on Forever).
            logNote("skip: nothing read yet, the minimap's names not known")
            return
        end
        if Scan.namesSecret then
            if module:coreOn() then
                module:coreWalk(task, state, x, y)
            else
                module:presenceWalk(task, state, x, y)
            end
            return
        end
        module:nameWalk(task, state, x, y, dots)
    end
    task.check = function()
        if task.stopped then
            return task.stopped
        end
        if InCombatLockdown() then
            return "combat"
        end
        local busy = Engine.cursorBusy()
        if busy ~= nil then
            return "cursor busy (" .. busy .. ")"
        end
        if task.locating then
            -- The sweep asks points of the minimap under the resting cursor.
            if IsMouselooking ~= nil and IsMouselooking() then
                return "mouselook"
            end
            if Engine.cursorMoved(task.cursorX, task.cursorY) then
                return "mouse"
            end
        end
        return nil
    end
    task.finish = function(ok, reason, err)
        self.walkTask = nil
        if task.pause ~= nil then
            self.walkPauseUntil = GetTime() + task.pause
        end
        if not ok then
            logNote(
                (task.locating and "locating stopped, new dots stay on the name rule: " or "check stopped: ")
                    .. tostring(reason or "error")
            )
            if err ~= nil then
                geterrorhandler()(err)
            end
        end
    end
    Engine.run(task)
end

local nextWalk = 0
-- Standing still, the rounds go on (the same round as walking, with the
-- standing extras: rough places placed again, merged patches looked at
-- closer) until this many seconds passed without a change; moving or a
-- change starts them again. Until 2026-12-17 a stop got one round, and
-- only with a rough place in view: standing a while at a crossing or
-- a vendor heard nothing new around it.
local STANDING_IDLE = 60
local standingSince, idleLogged = nil, false

-- A walking round changed something (a dot new, gone, moved or placed
-- again): the rounds standing still go on another STANDING_IDLE.
function module:roundChanged()
    self.lastRoundChange = GetTime()
end

function module:walkTick()
    local now = GetTime()
    if now < nextWalk or now < (self.walkPauseUntil or 0) then
        return
    end
    nextWalk = now + WALK_INTERVAL
    if not self.settings.announceWalking then
        logNote("skip: switched off")
        return
    end
    if self.task ~= nil or self.walkTask ~= nil then
        -- A walking round running is the usual case, not a skip.
        if self.task ~= nil then
            logNote("skip: scan running")
        end
        return
    end
    local standing = not moving()
    if not standing then
        standingSince, idleLogged = nil, false
    else
        standingSince = standingSince or now
        if now - math.max(standingSince, self.lastRoundChange or 0) >= STANDING_IDLE then
            if not idleLogged then
                logNote("skip: standing, nothing changed for " .. STANDING_IDLE .. " s")
                idleLogged = true
            end
            return
        end
        idleLogged = false
    end
    if InCombatLockdown() then
        logNote("skip: combat")
        return
    end
    if IsMouselooking ~= nil and IsMouselooking() then
        logNote("skip: mouselook")
        return
    end
    local busy = Engine.cursorBusy()
    if busy ~= nil then
        logNote("skip: cursor busy (" .. busy .. ")")
        return
    end
    local ok, err = pcall(self.walkCheck, self, standing)
    if not ok then
        self.walkTask = nil
        geterrorhandler()(err)
    end
end

-- After a login, reload or loading screen the minimap shows no dots for
-- a second or two: a round then hears nothing, even the dots shown
-- whatever tracking is on (2026-12-17 Stormwind: the first round right at
-- the login found only the mailbox under the arrow, placed 7 yards off).
local LOAD_SETTLE = 5
module:registerEvent("event", "PLAYER_ENTERING_WORLD")

function module:onEvent(event)
    if self:truthEvent(event) then
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then
        self.walkPauseUntil = math.max(self.walkPauseUntil or 0, GetTime() + LOAD_SETTLE)
    end
end

function module:onEnable()
    if Engine.available() then
        self:hasUpdate(function(self)
            self:walkTick()
        end)
    end
end

-- ---- commands ----

local COMMANDS = {
    sku = function()
        module:skuTest()
    end,
    list = function()
        WowVision.testing.showResults(module:listText())
    end,
    clear = function()
        module.store:clear()
        module.places = {}
        module.walk = Scan.Walk.new()
        module:resetPresence()
        module.coreWorld:clear()
        module.coreEmpty:clear()
        logNote("cleared: seen entries and walking memory")
        speak(L["Seen entries cleared"])
    end,
    log = function()
        WowVision.testing.showResults(module:logText())
    end,
    walk = function()
        WowVision.testing.showResults(module:coreOn() and module:coreText() or module:walkText())
    end,
    -- Trial switch between the old presence path and the new core.
    core = function()
        local on = not module:coreOn()
        module:setCore(on)
        speak(on and "New scanner core on, lists cleared" or "Old scanner core on, lists cleared")
    end,
    probe = function()
        module:coreProbe()
    end,
    raw = function()
        module:rawRead()
    end,
}

module:registerCommand({
    name = "mscan",
    scope = "WowVision",
    description = "Minimap scanner: scan now; 'list' shows every seen entry, 'clear' forgets them and the walking memory, 'log' shows how the last scan and the walking check went, 'walk' what the walking check remembers, 'raw' one unparsed minimap read, 'sku' the sweep test (the scan's and the walking check's sweeps against a full-size one), 'core' switches between the old and the new scanner core (trial), 'probe' measures the nearest exactly placed dot at least 8 yards away at minimap sizes 1 to 16",
    func = function(args)
        local word = (args or ""):lower():match("^%s*(%S+)")
        local command = word ~= nil and COMMANDS[word] or nil
        if command ~= nil then
            command()
        else
            module:scan()
        end
    end,
})

module:registerBinding({
    type = "Function",
    key = "minimap/scan",
    label = L["Scan Minimap"],
    inputs = { "CTRL-SHIFT-F" },
    func = function()
        module:scan()
    end,
})

-- Shared with the scanner's other files (loaded after this one).
module._logNote = logNote
module._logRun = logRun
module._logRunGoing = logRunGoing
module._dotAlert = dotAlert
module._storeEntry = storeEntry
module._mapPosition = mapPosition
module._newTally = newTally
module._summary = summary
module._guardTracking = guardTracking
module._speak = speak
module._logLines = logLines
module._canceled = canceled
module._busyWord = busyWord
module._standingCheck = standingCheck
module._saveDump = saveDump
