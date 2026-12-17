-- The minimap scanner on a fake minimap, offline: the game's answers
-- modelled from measured facts (one frame a question, the dots keep their
-- pixel size when the minimap is resized, a dot answers within its hit
-- radius, tracking filters), driving presenceScanBody and presenceWalk on
-- a made-up layout. It counts frames and questions and compares the
-- places with the truth, so a change to the scanner can be measured
-- before a walk (2026-12-15: old against new code on the same layout).
-- Not a stand-in for the game: hit sizes, the rim and timing are models.
--
-- usage (from the addon repo): luajit tools/minimap-sim.lua [root] [layout] [mode] [n]
--   root: folder holding core/minimap (default "."; an export of another
--         commit to compare);
--   layout: bootybay, bootyrows, bootymail, bootyreal (Booty Bay's bank
--         from WowNav's positions), stormwind, city, field, road (see
--         LAYOUTS);
--   mode scan (n scans in a row at one spot) or walk (n rounds walking
--   north at 7 yards a second, mailbox and profession trainer tracked).
-- Environment (optional): SIM_VIEW (the minimap's view radius, 233.3;
--   150 for a city's small scale), SPEED (walk, yards a second; 0 stands still),
--   START_X / START_Y (the player's first spot), MOVE_X / MOVE_Y (scan:
--   the spot of the second and later scans), SPOTS="x,y;x,y" (scan: the
--   spot of each scan in turn), SIM_ARROW=middle and SIM_ARROW_PX (how a
--   dot under the player's arrow answers, see computeMouseover), STOP=1
--   or STOP=scan (walk: the player stops after the rounds and one standing
--   round or a scan places the rough places again; each entry before and
--   after against the nearest real dot of its kind).
-- Each scan ends with every entry against the nearest real dot and every
-- real dot in range that no entry found (MISSED).
local root, layoutName, mode = arg[1] or ".", arg[2] or "bootybay", arg[3] or "scan"

tinsert = table.insert
date = date or os.date
unpack = unpack or table.unpack
local SECRET = "<secret name>"

-- ---- the fake game ----
local frame = 0
local FPS = 60
function GetTime() return frame / FPS end
function debugprofilestop() return os.clock() * 1000 end
local queue = {}
C_Timer = { After = function(_, fn) tinsert(queue, fn) end }
function GetCVar(name) if name == "rotateMinimap" then return "0" end return "0" end
function GetPlayerFacing() return 0 end
function GetLocale() return "deDE" end
function IsIndoors() return false end
function IsInRaid() return false end
function UnitExists() return false end
function UnitIsUnit() return false end
function GetCursorPosition() return 500, 400 end
function LibStub() return nil end
local player = { x = tonumber(os.getenv("START_X") or "0"), y = tonumber(os.getenv("START_Y") or "0"), speed = 0, heading = 0 }
function UnitPosition(unit)
    if unit ~= "player" then return nil end
    return player.x, player.y, 0, 1
end
C_Map = { GetBestMapForUnit = function() return 1 end }
local VIEW = tonumber(os.getenv("SIM_VIEW") or "233.3")
local WIDTH = tonumber(os.getenv("SIM_WIDTH") or "198")

UIParent = {}
local function frameObj(t)
    t.GetFrameStrata = function() return "LOW" end
    t.GetFrameLevel = function() return 1 end
    t.SetFrameStrata = function() end
    t.SetFrameLevel = function() end
    t.GetAlpha = function(self) return self.alpha or 1 end
    t.SetAlpha = function(self, a) self.alpha = a end
    return t
end
MinimapCluster = frameObj({})
GameTooltip = frameObj({})
Minimap = frameObj({ w = WIDTH, h = WIDTH, points = { { "TOPRIGHT", UIParent, "TOPRIGHT", -10, -10 } }, zoom = 0 })
function Minimap:GetNumPoints() return #self.points end
function Minimap:GetPoint(i) return unpack(self.points[i or 1] or {}) end
function Minimap:GetSize() return self.w, self.h end
function Minimap:SetSize(w, h) self.w, self.h = w, h end
function Minimap:GetZoom() return self.zoom end
function Minimap:SetZoom(z) self.zoom = z end
function Minimap:ClearAllPoints() self.points = {} end
function Minimap:SetPoint(...) tinsert(self.points, { ... }) end
function Minimap:GetEffectiveScale() return 1 end
function Minimap:IsMouseClickEnabled() return true end
function Minimap:SetMouseClickEnabled() end
function Minimap:GetChildren() return end

-- tracking filters (German names as in the log)
local FILTERS = {
    { "Auktionator", "Auctioneer" }, { "Bankier", "Banker" }, { "Bankier", "AccountBanker" },
    { "Barbier", "Barber" }, { "Kampfmeister", "Battlemaster" }, { "Flugmeister", "TaxiNode" },
    { "Speis & Trank", "VenderFood" }, { "Gastwirt", "Innkeeper" }, { "Gegenstandsaufwertung", "ItemUpgrade" },
    { "Briefkasten", "Mailbox" }, { "Lehrer für eine Klasse", "TrainerClass" }, { "Berufsausbilder", "TrainerProfession" },
    { "Reagenzien", "VendorReagent" }, { "Reparieren", "Repair" }, { "Stallmeister", "Stablemaster" },
    { "Transmogrifizierer", "Transmogrifier" }, { "Niedrigstufige Quests", "TrivialQuests" },
    { "Mit Account abgeschlossene Quests", "AccountCompletedQuests" },
}
Enum = { MinimapTrackingFilter = {} }
local active, indexOf = {}, {}
for i, f in ipairs(FILTERS) do
    Enum.MinimapTrackingFilter[f[2]] = i
    indexOf[f[2]] = i
end
local switches = 0
C_Minimap = {
    GetViewRadius = function() return VIEW end,
    GetNumTrackingTypes = function() return #FILTERS end,
    GetTrackingInfo = function(i) return { name = FILTERS[i][1], active = active[i] == true, type = "filter" } end,
    GetTrackingFilter = function(i) return { filterID = i } end,
    SetTracking = function(i, on) switches = switches + 1 active[i] = on end,
}

-- ---- layouts: world places (x north, y west, yards), kind, hit radius (pixels) ----
local function ne(d) return d * 0.7071, -d * 0.7071 end
local function sw(d) return -d * 0.7071, d * 0.7071 end
local function se(d) return -d * 0.7071, -d * 0.7071 end
local LAYOUTS = {}
-- Booty Bay 2026-12-15 16:24 (the scan's places), plus a banker and a
-- flight master: three always-shown dots, an auctioneer and a repairer 11
-- yards apart, a mailbox far out.
LAYOUTS.bootybay = function()
    local d = {}
    local function add(x, y, kind, hear) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4 }) end
    add(0, 60, "always")
    local x, y = ne(55) add(x, y, "always")
    x, y = se(42) add(x, y, "always")
    x, y = ne(103) add(x, y, "Auctioneer", 10)
    x, y = ne(110) add(x + 3, y + 5, "Repair", 12)
    x, y = sw(200) add(x, y, "Mailbox")
    add(-90, -60, "Banker", 10)
    add(150, 80, "TaxiNode", 10)
    return d
end
-- Booty Bay with the dots shown whatever tracking is on in short rows
-- (2026-12-14 probe: three quest givers in a row made one patch 55 by 19
-- units), the auctioneer and repairer where the 2026-12-15 size probe put
-- them, no banker in range.
LAYOUTS.bootyrows = function()
    local d = {}
    local function add(x, y, kind, hear) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4 }) end
    add(19, 57, "always") add(-20, 57, "always") add(58, 57, "always")
    add(28, -47, "always") add(10, -60, "always")
    add(-19, -38, "always") add(-19, -10, "always")
    add(83, -60, "Auctioneer", 10)
    add(94, -57, "Repair", 12)
    add(-141, 141, "Mailbox")
    add(150, 80, "TaxiNode", 10)
    return d
end
-- Booty Bay from the 2026-12-15 17:16-17:19 test, seen from the testing
-- spot (world -14468, 464): the banker (indoor scan, soft target 4 yards
-- off), the mailbox by the bank (walk and rescan), the auctioneer and
-- repairer north-east (size probe), dots shown whatever tracking is on
-- where two scans from two spots agreed.
LAYOUTS.bootybank = function()
    local d = {}
    local function add(x, y, kind, hear) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4 }) end
    add(16, 31, "always") add(18, -14, "always") add(0, -50, "always")
    add(44, 64, "Banker", 10)
    add(76, 79, "Mailbox")
    add(83, -60, "Auctioneer", 10)
    add(94, -57, "Repair", 12)
    return d
end
-- Booty Bay from the 2026-12-15 20:56-20:58 test (same origin, the
-- testing spot): the auctioneer right by the banker (the user: mailbox,
-- auctioneer and banker very close), the mailbox where the walk placed it,
-- the flight master, the auctioneer north-east and a repairer 11 yards
-- from it (not confirmed), dots shown whatever tracking is on where the
-- scans placed them (three repairers north-east from the 21:14 and 21:27
-- scans). START_X/START_Y: 51 54 = the spot by the mailbox,
-- -12 0 = by the flight master, 60 -57 = by the north-east auctioneer.
LAYOUTS.bootymail = function()
    local d = {}
    local function add(x, y, kind, hear) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4 }) end
    add(15, 34, "always") add(18, -18, "always") add(-21, -45, "always") add(5, -55, "always")
    add(44, 64, "Banker", 10)
    add(51, 61, "Auctioneer", 10)
    add(61, 51, "Mailbox")
    add(71, -60, "Auctioneer", 10) add(90, -103, "Repair", 12) add(118, -47, "Repair", 12)
    add(87, -56, "Repair", 12)
    add(-8, 0, "TaxiNode", 10)
    return d
end
-- Booty Bay from WowNav's database (Forever StranglethornVale
-- logical_targets.lua), same origin (world -14468, 464): the outdoor
-- auctioneers, bankers, bank mailbox and flight master; the repairers the
-- 2026-12-16 scans placed by Haren Kanmae, Zarena Cromwind and Fargon
-- Mortalak; Auctioneer Kresky on the ground below a quest giver; the
-- quest givers that showed in those scans as dots shown whatever tracking
-- is on. Indoor NPCs (inn, upstairs mailbox) left out. The spots of the
-- 2026-12-16 12:55-12:57 scans (worked out from the scan distances):
-- SPOTS="38.5,45;47.5,-38.5;-11.5,0" = in front of the bank, midway, at
-- the flight master (1.6 yards from it). The north-east auctioneer and
-- the repairers show only within 100 yards: that fits what those scans
-- missed (no repairer and no north-east auctioneer from the bank, 102 to
-- 160 yards; no repairer from the flight master, 99 to 156 yards; the
-- auctioneer found from there at 99 yards).
LAYOUTS.bootyreal = function()
    local d = {}
    local function add(x, y, kind, hear, upTo) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4, upTo = upTo }) end
    add(18.4, -15.5, "always") add(14.8, 32.1, "always") add(0.1, -48.9, "always")
    add(51.2, 60.1, "Auctioneer", 10) add(69.5, -57.1, "Auctioneer", 10, 100) add(21.5, -15.6, "Auctioneer", 10)
    add(46.1, 64.9, "Banker", 10) add(41.8, 63.3, "Banker", 10)
    add(50.6, 53.0, "Mailbox")
    add(-9.9, 0.1, "TaxiNode", 10)
    add(127.4, -49.4, "Repair", 12, 100) add(86.2, -54.8, "Repair", 12, 100) add(108.9, -96.5, "Repair", 12, 100)
    return d
end
-- A city street: many kinds spread out, a few touching.
LAYOUTS.city = function()
    local d = {}
    local function add(x, y, kind, hear) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4 }) end
    add(20, 10, "always") add(-70, 120, "always")
    add(60, 60, "Mailbox") add(-120, -40, "Mailbox") add(170, -90, "Mailbox")
    add(90, -20, "Innkeeper", 10) add(95, -32, "VenderFood", 10)
    add(-40, -150, "Banker", 10) add(-48, -140, "Auctioneer", 10)
    add(130, 100, "TrainerProfession", 12) add(140, 120, "TrainerProfession", 12)
    add(-150, 60, "Repair", 12) add(-10, 180, "Stablemaster", 10)
    add(30, -100, "TrainerClass", 12)
    return d
end
-- Open country: lone dots 90 yards and more apart (a farm with a
-- mailbox, a trainer, a repairer, a quest giver, a flight master).
LAYOUTS.field = function()
    local d = {}
    local function add(x, y, kind, hear) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4 }) end
    add(100, 50, "Mailbox") add(-80, 120, "TrainerProfession", 12) add(60, -90, "always")
    add(-120, -60, "Repair", 12) add(170, -40, "TaxiNode", 10) add(-30, -170, "Innkeeper", 10)
    return d
end
-- The open world on a path: nothing but a mailbox ahead and a trainer.
LAYOUTS.road = function()
    local d = {}
    local function add(x, y, kind, hear) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4 }) end
    add(400, 20, "Mailbox") add(700, -60, "TrainerProfession", 12) add(250, 150, "always")
    return d
end
-- Stormwind's trade district from the 2026-12-17 08:01 scan's 13 places
-- (the scan's own places, not checked against a database), origin the
-- mailbox the user stood by at 08:10 (world -8881.4, 653.7); the other
-- mailbox 33 yards north-east. The minimap is on its small scale there:
-- SIM_VIEW=150.
LAYOUTS.stormwind = function()
    local d = {}
    local function add(x, y, kind, hear) tinsert(d, { x = x, y = y, kind = kind, hear = hear or 9.4 }) end
    add(72.0, -12.0, "always")
    add(92.6, -45.7, "Repair", 12)
    add(15.0, 17.8, "Innkeeper", 10)
    add(29.1, -64.5, "Battlemaster", 10)
    add(-56.0, -37.8, "Banker", 10)
    add(0.0, 0.0, "Mailbox")
    add(26.1, -20.1, "Mailbox")
    add(31.2, -39.1, "TrivialQuests", 10)
    add(97.0, -13.3, "TrivialQuests", 10)
    add(87.2, 52.9, "Repair", 12)
    add(101.5, -7.5, "Repair", 12)
    add(62.9, 9.0, "Auctioneer", 10)
    add(41.6, -0.5, "Battlemaster", 10)
    return d
end
local dots = LAYOUTS[layoutName]()

-- ---- the mouseover: computed at the end of each frame ----
-- The game works out what lies under the cursor only when the minimap
-- moves or changes size (a tracking switch alone changes nothing until
-- then; the scanner's nudge, 2026-11-10).
local mouseover = { lines = {} }
local placedKey = nil
local function shown(dot)
    -- upTo: shown only while the player is this close (levels: a dot
    -- the game's minimap left out from further away).
    if dot.upTo ~= nil and (dot.x - player.x) ^ 2 + (dot.y - player.y) ^ 2 > dot.upTo ^ 2 then return false end
    if dot.kind == "always" then return true end
    return active[indexOf[dot.kind]] == true
end
local function computeMouseover()
    local p = Minimap.points[1]
    if p == nil or p[1] ~= "CENTER" then
        mouseover = { lines = {} }
        return
    end
    local cx, cy = p[4], p[5]
    local key = cx .. ":" .. cy .. ":" .. Minimap.w
    if key == placedKey then
        return
    end
    placedKey = key
    local scale = Minimap.w / WIDTH
    local ypu = VIEW / (WIDTH / 2)
    local hit = false
    for _, dot in ipairs(dots) do
        -- A dot under the player's arrow does not answer (2026-12-16
        -- Booty Bay: none found within 3 yards, one at 4 yards was).
        -- SIM_ARROW=middle: such a dot answers except within SIM_ARROW_PX
        -- pixels (3) of the middle (the arrow on top), not at all
        -- otherwise.
        local under = (dot.x - player.x) ^ 2 + (dot.y - player.y) ^ 2 < 3 ^ 2
        if under and os.getenv("SIM_ARROW") == "middle" then
            -- the arrow keeps its size in pixels, like the dots
            local mx, my = 500 - cx, 400 - cy
            under = mx * mx + my * my <= tonumber(os.getenv("SIM_ARROW_PX") or "3") ^ 2
        end
        if shown(dot) and not under then
            local north, west = dot.x - player.x, dot.y - player.y
            -- Scan.worldToOffset with facing 0
            local ox, oy = -west / ypu, north / ypu
            if ox * ox + oy * oy <= (WIDTH / 2) ^ 2 then
                local sx, sy = cx + ox * scale, cy + oy * scale
                if (sx - 500) ^ 2 + (sy - 400) ^ 2 <= dot.hear ^ 2 then
                    hit = true
                end
            end
        end
    end
    mouseover = hit and { lines = { { leftText = SECRET } } } or { lines = {} }
end
C_TooltipInfo = { GetMinimapMouseover = function() return mouseover end }

-- ---- the addon files ----
local logLines = {}
local L = setmetatable({}, { __index = function(_, k) return k end })
local M = {
    L = L,
    spellLabels = {},
    outdoorRadius = VIEW,
}
WowVision = { base = { minimap = M }, minimapScan = {} }
function WowVision.isSecret(v) return v == SECRET end
function M:categoryLabel(c) return c end
M._logNote = function(text) tinsert(logLines, string.format("%6.1f %s", GetTime(), text)) end
-- One line for a run of quiet rounds, as module.lua's logRun.
local runLine = nil
M._logRunGoing = function() return runLine ~= nil and logLines[#logLines] == runLine end
M._logRun = function(text)
    if M._logRunGoing() then table.remove(logLines) end
    M._logNote(text)
    runLine = logLines[#logLines]
end
M._dotAlert = { fire = function(_, a) tinsert(logLines, "SPOKEN: " .. tostring(a.logText or a.text)) end }
-- As the module: the tracking comes back however the task ends.
M._guardTracking = function(state)
    local Engine = WowVision.minimapScan.engine
    Engine.onCleanup(function()
        Engine.restoreTracking(state)
    end)
end
M._newTally = function()
    local tally = { counts = {}, order = {}, total = 0 }
    function tally.add(c) tally.total = tally.total + 1 end
    return tally
end
M._summary = function(tally, dropped) return tally.total .. " new, " .. dropped .. " gone" end
for _, f in ipairs({ "logic", "presence", "gatheringNames", "engine" }) do
    dofile(root .. "/core/minimap/" .. f .. ".lua")
end
local Scan = WowVision.minimapScan
M.store = Scan.Store.new()
M._storeEntry = function(fields, match, taken) return M.store:upsert(fields, match, taken) end
M._mapPosition = function() return nil end
M.roundChanged = function() end
M.registerEvent = function() end
M._speak = function() end
M._standingCheck = function() return nil end
M._saveDump = function() end
WowVisionDump = {}
dofile(root .. "/core/minimap/sweep.lua")
dofile(root .. "/core/minimap/presenceScan.lua")
-- CORE=1: the new core (coreModel, coreSearch, coreRound) instead of the
-- old presence path.
local CORE = os.getenv("CORE") == "1"
if CORE then
    dofile(root .. "/core/minimap/coreModel.lua")
    dofile(root .. "/core/minimap/coreSearch.lua")
    dofile(root .. "/core/minimap/coreRound.lua")
    -- SIM_SIZES=0.2,0.4,0.8,1.6,4: the descent's sizes to try.
    if os.getenv("SIM_SIZES") ~= nil then
        local sizes = {}
        for v in os.getenv("SIM_SIZES"):gmatch("[^,]+") do
            sizes[#sizes + 1] = tonumber(v)
        end
        Scan.Core.Model.SIZES = sizes
    end
end
local function scanBody(task)
    if CORE then
        return M:coreScanBody(task, player.x, player.y, 1, 1, VIEW)
    end
    return M:presenceScanBody(task, player.x, player.y, 1, 1, VIEW)
end
local function walkRound(task, state)
    if CORE then
        return M:coreWalk(task, state, 500, 400)
    end
    return M:presenceWalk(task, state, 500, 400)
end
local Engine = Scan.engine

local function runTask(body)
    local task = { stats = { started = 0, method = "", questions = 0, dots = 0, merged = 0 }, cursorX = 500, cursorY = 400, rotating = false, facing = 0 }
    local result
    task.body = function() body(task) end
    task.check = function() return nil end
    task.finish = function(ok, reason, err) result = { ok = ok, reason = reason, err = err } end
    local startFrame = frame
    Engine.run(task)
    while #queue > 0 do
        frame = frame + 1
        player.x = player.x + player.speed / FPS * math.cos(player.heading)
        player.y = player.y + player.speed / FPS * math.sin(player.heading)
        computeMouseover()
        local q = queue
        queue = {}
        for _, fn in ipairs(q) do fn() end
    end
    if not result.ok then
        print("TASK FAILED", result.reason, result.err)
    end
    return frame - startFrame, task
end

if mode == "scan" then
  for n = 1, tonumber(arg[4] or "1") do
    logLines = {}
    -- MOVE_X/MOVE_Y: the spot of the second and later scans.
    if n > 1 and os.getenv("MOVE_X") ~= nil then
        player.x, player.y = tonumber(os.getenv("MOVE_X")), tonumber(os.getenv("MOVE_Y") or "0")
    end
    -- SPOTS="x,y;x,y;...": the spot of each scan in turn (overrides the
    -- others while it has one for this scan).
    local spots = os.getenv("SPOTS")
    if spots ~= nil then
        local i = 0
        for sx, sy in spots:gmatch("([%-%d%.]+),([%-%d%.]+)") do
            i = i + 1
            if i == n then
                player.x, player.y = tonumber(sx), tonumber(sy)
            end
        end
    end
    print(string.format("== scan %d at %.1f %.1f", n, player.x, player.y))
    switches = 0
    local frames, task = runTask(function(task)
        task.state = Engine.capture()
        Engine.guardFrame(task.state)
        Minimap:SetZoom(0)
        Engine.shrink(500, 400)
        Engine.wait()
        Engine.readFirst(6)
        scanBody(task)
    end)
    for _, l in ipairs(logLines) do print(l) end
    print(string.format("SCAN: %d frames = %.1f s at 60 fps, %d questions, %d tracking switches, result: %s",
        frames, frames / FPS, task.stats.questions, switches, tostring(task.result)))
    -- what was placed vs the truth
    for _, e in ipairs(M.store.entries) do
        local best, bestD = nil, math.huge
        for _, dot in ipairs(dots) do
            local d = math.sqrt((dot.x - e.wx) ^ 2 + (dot.y - e.wy) ^ 2)
            if d < bestD then best, bestD = dot, d end
        end
        print(string.format("  entry %-14s nearest truth %-18s %.1f yd off", e.category, best.kind, bestD))
    end
    -- every real dot the minimap could show: found as its kind within 8
    -- yards, or missed (a dot under the arrow or past the view left out)
    local KIND_CATEGORY = { always = "unsorted", TrivialQuests = "questGiver", AccountCompletedQuests = "questGiver" }
    for _, f in ipairs(FILTERS) do
        KIND_CATEGORY[f[2]] = Scan.FILTER_CATEGORY[f[2]] or KIND_CATEGORY[f[2]]
    end
    local missed = {}
    for _, dot in ipairs(dots) do
        local dd = math.sqrt((dot.x - player.x) ^ 2 + (dot.y - player.y) ^ 2)
        local visible = dd <= VIEW * 0.9 and (dot.upTo == nil or dd <= dot.upTo)
        if visible then
            local hit = false
            for _, e in ipairs(M.store.entries) do
                if e.category == KIND_CATEGORY[dot.kind] and math.sqrt((dot.x - e.wx) ^ 2 + (dot.y - e.wy) ^ 2) <= 8 then
                    hit = true
                end
            end
            if not hit then
                tinsert(missed, string.format("%s at %.0f %.0f", dot.kind, dot.x, dot.y))
            end
        end
    end
    print("  MISSED: " .. (#missed > 0 and table.concat(missed, "; ") or "none"))
  end
  -- PROBE=1 (CORE=1): /wv mscan probe after the scans, its lines printed.
  if os.getenv("PROBE") == "1" then
    -- The player tracks mailboxes, as in the game walks.
    active[indexOf.Mailbox] = true
    M.canStart = function() return true end
    WowVision.testing = WowVision.testing or {}
    WowVision.testing.showResults = function(text) print(text) end
    M:coreProbe()
    while #queue > 0 do
        frame = frame + 1
        computeMouseover()
        local q = queue
        queue = {}
        for _, fn in ipairs(q) do fn() end
    end
  end
else
    -- walking: the player's tracking (mailbox, profession trainer) on,
    -- walking north at 7 yd/s for rounds rounds.
    active[indexOf.Mailbox] = true
    active[indexOf.TrainerProfession] = true
    player.speed, player.heading = tonumber(os.getenv("SPEED") or "7"), 0
    local rounds = tonumber(arg[4] or "12")
    local total = 0
    for r = 1, rounds do
        local frames = runTask(function(task)
            local state = Engine.capture(false)
            -- SPEED=0: standing rounds, as module:walkTick starts them.
            task.standing = player.speed == 0
            Engine.guardFrame(state)
            walkRound(task, state)
        end)
        total = total + frames
        -- the pause between rounds (2 s), walking on
        for _ = 1, 120 do
            frame = frame + 1
            player.x = player.x + player.speed / FPS
        end
        print(string.format("ROUND %d: %d frames (%.2f s), player at %.0f yd", r, frames, frames / FPS, player.x))
    end
    -- STOP=1: the player stops and one standing round places the rough
    -- places again (module:walkTick, settleRough); STOP=scan: a scan
    -- there does.
    if os.getenv("STOP") == "1" or os.getenv("STOP") == "scan" then
        local function offs(label)
            for _, e in ipairs(M.store.entries) do
                local best = nil
                for _, dot in ipairs(dots) do
                    if Scan.FILTER_CATEGORY[dot.kind] == e.category then
                        local d = math.sqrt((dot.x - e.wx) ^ 2 + (dot.y - e.wy) ^ 2)
                        best = (best == nil or d < best) and d or best
                    end
                end
                print(string.format("  %s: %s %s, %s yd off the nearest real dot of its kind", label, e.category,
                    e.rough and "rough" or "placed", best and string.format("%.1f", best) or "?"))
            end
        end
        offs("before stopping")
        player.speed = 0
        if os.getenv("STOP") == "scan" then
            runTask(function(task)
                task.state = Engine.capture()
                Engine.guardFrame(task.state)
                Minimap:SetZoom(0)
                Engine.shrink(500, 400)
                Engine.wait()
                Engine.readFirst(6)
                scanBody(task)
            end)
        else
            runTask(function(task)
                local state = Engine.capture(false)
                task.standing = true
                Engine.guardFrame(state)
                walkRound(task, state)
            end)
        end
        offs("after the standing " .. (os.getenv("STOP") == "scan" and "scan" or "round"))
    end
    for _, l in ipairs(logLines) do
        if os.getenv("SIM_FULLLOG") or l:find("presence round") or l:find("core round") or l:find("core quiet") or l:find("core new") or l:find("quiet rounds") or l:find("SPOKEN") or l:find("presence new") or l:find("gone") or l:find("placed again") or l:find("walking kinds") then print(l) end
    end
    print(string.format("WALK: %d rounds, %d frames in rounds = %.1f s, mean %.2f s a round", rounds, total, total / FPS, total / FPS / rounds))
end
