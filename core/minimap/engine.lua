local Scan = WowVision.minimapScan

-- The minimap scanner's game half: moving Blizzard's minimap under the
-- resting mouse cursor and reading what the game names there.
--
-- No API lists minimap dots, but C_TooltipInfo.GetMinimapMouseover names
-- the ones under the cursor. Two ways to use that:
-- - shrunk: the minimap squeezed to a few pixels with its centre on the
--   cursor puts every dot in range under it, so one read names them all
--   (the walking check, and the sorting passes);
-- - at a point: the minimap (at a scale of its size, the dots keep theirs)
--   moved so that point lies under the cursor; the game names what is
--   there one frame later (Sku's grid scan). The points where a dot
--   answers give its offset from the player. Never call
--   Minimap:UpdateMouseoverAtPoint: a no-op since Forever build 70862;
--   moving the minimap under the resting cursor still answers (measured
--   2026-11-10, /wv mscan sku: 1 frame a point, 0 frames gives the last
--   frame's names).
-- Tracking types switched one at a time tell each dot's kind: by name on
-- the name path (logic.lua), by place where names are secret
-- (presence.lua).
--
-- Everything the scan changes (points, size, alpha, zoom, tracking, the
-- minimap cluster's strata and level, hidden minimap children, the
-- minimap's clicks, the game tooltip's alpha, the cursor CVars) is
-- captured first and restored at the end, on abort and on error. The
-- minimap is not a protected frame; the scanner still keeps out of
-- combat.

local Engine = {}
Scan.engine = Engine

local SHRUNK_SIZE = 15

-- The running task (Engine.run), nil between frames.
local current = nil

function Engine.available()
    return C_TooltipInfo ~= nil
        and C_TooltipInfo.GetMinimapMouseover ~= nil
        and C_Minimap ~= nil
        and C_Minimap.GetViewRadius ~= nil
        and C_Minimap.GetTrackingInfo ~= nil
        and C_Minimap.GetTrackingFilter ~= nil
        and Minimap ~= nil
end

-- The dots the minimap's mouseover holds right now (give it a frame after
-- placing the minimap); a dot with an arrow gets level "above" or "below".
local function readMouseover()
    local ok, data = pcall(C_TooltipInfo.GetMinimapMouseover)
    if not ok then
        return {}
    end
    local dots, secret = Scan.presenceDots(data, WowVision.isSecret)
    if secret then
        -- The client keeps dot names secret: the scan and the walking check
        -- go by presence from now on (presence.lua).
        Scan.namesSecret = true
    elseif #dots > 0 and Scan.namesSecret == nil then
        -- A plain name: the name path, until a secret one shows (a client
        -- may name some dots plainly and keep others secret).
        Scan.namesSecret = false
    end
    for _, dot in ipairs(dots) do
        if dot.arrow ~= nil then
            dot.level = Scan.arrowLevel(dot.arrow)
        end
    end
    return dots
end

-- Every tracking type: index, name, active, spell or filter, filter id
-- and name (Enum.MinimapTrackingFilter).
local filterNames = nil
function Engine.trackingTypes()
    if filterNames == nil then
        filterNames = {}
        for name, value in pairs(Enum.MinimapTrackingFilter or {}) do
            filterNames[value] = name
        end
    end
    local types = {}
    for index = 1, C_Minimap.GetNumTrackingTypes() do
        local info = C_Minimap.GetTrackingInfo(index)
        if info ~= nil then
            local filter = C_Minimap.GetTrackingFilter(index)
            tinsert(types, {
                index = index,
                name = tostring(info.name),
                active = info.active and true or false,
                isSpell = info.type == "spell",
                spellID = info.spellID,
                filterID = filter ~= nil and filter.filterID or nil,
                filter = filter ~= nil and filter.filterID ~= nil and filterNames[filter.filterID] or nil,
            })
        end
    end
    return types
end

-- withTracking false skips the tracking list (the walking check reads it
-- only when a presence round switches filters).
function Engine.capture(withTracking)
    local points = {}
    for i = 1, Minimap:GetNumPoints() do
        points[i] = { Minimap:GetPoint(i) }
    end
    local width, height = Minimap:GetSize()
    return {
        points = points,
        width = width,
        height = height,
        alpha = Minimap:GetAlpha(),
        zoom = Minimap:GetZoom(),
        tracking = withTracking ~= false and Engine.trackingTypes() or {},
    }
end

-- Frame state only; tracking is restored separately (restoreTracking).
function Engine.restoreFrame(state)
    pcall(Minimap.SetSize, Minimap, state.width, state.height)
    pcall(Minimap.SetAlpha, Minimap, state.alpha)
    pcall(Minimap.ClearAllPoints, Minimap)
    for _, point in ipairs(state.points) do
        pcall(Minimap.SetPoint, Minimap, unpack(point))
    end
    pcall(Minimap.SetZoom, Minimap, state.zoom)
end

-- Inside a running task: the frame state comes back however it ends.
function Engine.guardFrame(state)
    Engine.onCleanup(function()
        Engine.restoreFrame(state)
    end)
end

-- Filters only: tracking spells are never switched (turning one on casts
-- it, see Scan.gatheringKinds).
function Engine.restoreTracking(state)
    for _, t in ipairs(state.tracking) do
        if not t.isSpell then
            local info = C_Minimap.GetTrackingInfo(t.index)
            if info ~= nil and (info.active and true or false) ~= t.active then
                pcall(C_Minimap.SetTracking, t.index, t.active)
            end
        end
    end
end

-- Tracking switches and their time, for the presence round's cost log.
Engine.trackingCost = { calls = 0, ms = 0 }

-- Sets every filter in `filters` on when `on` holds its index, the rest
-- off.
function Engine.setFilters(filters, on)
    local cost = Engine.trackingCost
    for _, t in ipairs(filters) do
        local want = on ~= nil and on[t.index] == true
        local info = C_Minimap.GetTrackingInfo(t.index)
        if info ~= nil and (info.active and true or false) ~= want then
            local t0 = Engine.clock()
            C_Minimap.SetTracking(t.index, want)
            cost.calls = cost.calls + 1
            cost.ms = cost.ms + (Engine.clock() - t0)
        end
    end
end

-- Returns true when every type matches the captured state again.
function Engine.trackingRestored(state)
    for _, t in ipairs(state.tracking) do
        local info = C_Minimap.GetTrackingInfo(t.index)
        if info == nil or (info.active and true or false) ~= t.active then
            return false, t.name
        end
    end
    return true
end

-- Inside a running task, once: as in Sku, the minimap's cluster on top
-- of every other frame and the minimap's own mouse-taking children
-- (other addons' icons, Questie's for one) hidden, so the cursor meets
-- the minimap itself (2026-11-09 a Questie icon held the mouse focus).
-- Both come back when the task ends. Returns how many children it hid.
-- Lying on top under the cursor, the minimap would take a click meant for
-- the world: Blizzard's OnClick pings the spot for the group, and a
-- ground spell placed in that moment would miss. So it takes no clicks
-- (the mouseover, which the reads need, stays). And the game shows its
-- minimap tooltip at the cursor while the minimap lies there (measured
-- 2026-11-10): invisible until a tenth of a second after the task, when
-- the minimap has left the cursor and Blizzard's OnLeave has hidden it.
local tooltipHolds = 0
local tooltipAlpha = 1

function Engine.clearWay()
    if current.wayCleared then
        return current.hiddenChildren
    end
    current.wayCleared = true
    local strata, level = MinimapCluster:GetFrameStrata(), MinimapCluster:GetFrameLevel()
    local clicks = Minimap.IsMouseClickEnabled ~= nil and Minimap:IsMouseClickEnabled() or nil
    local hidden = {}
    if tooltipHolds == 0 then
        tooltipAlpha = GameTooltip:GetAlpha()
    end
    tooltipHolds = tooltipHolds + 1
    Engine.onCleanup(function()
        for _, child in ipairs(hidden) do
            pcall(child.Show, child)
        end
        pcall(MinimapCluster.SetFrameStrata, MinimapCluster, strata)
        pcall(MinimapCluster.SetFrameLevel, MinimapCluster, level)
        if clicks ~= nil then
            pcall(Minimap.SetMouseClickEnabled, Minimap, clicks)
        end
        C_Timer.After(0.1, function()
            tooltipHolds = tooltipHolds - 1
            if tooltipHolds == 0 then
                GameTooltip:SetAlpha(tooltipAlpha)
            end
        end)
    end)
    GameTooltip:SetAlpha(0)
    pcall(Minimap.SetMouseClickEnabled, Minimap, false)
    MinimapCluster:SetFrameStrata("HIGH")
    MinimapCluster:SetFrameLevel(9002)
    -- A protected child is left alone: shown again in a fight (a round
    -- ended by combat) it would be a blocked action.
    for _, child in ipairs({ Minimap:GetChildren() }) do
        if child:IsShown() and child:IsMouseEnabled() and not (child.IsProtected ~= nil and child:IsProtected()) then
            tinsert(hidden, child)
            child:Hide()
        end
    end
    current.hiddenChildren = #hidden
    return #hidden
end

function Engine.shrink(cursorX, cursorY)
    Engine.clearWay()
    current.lastReader = nil
    current.placedAt = nil
    local scale = Minimap:GetEffectiveScale()
    Minimap:SetAlpha(0)
    Minimap:SetSize(SHRUNK_SIZE, SHRUNK_SIZE)
    Minimap:ClearAllPoints()
    Minimap:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cursorX / scale, cursorY / scale)
end

-- The game works out the cursor's minimap mouseover when something moves
-- under it. Each shrunk read shifts the minimap by one unit, back and
-- forth (it stays under the cursor), so a switched tracking filter or a
-- dot that came into range is named.
local nudged = false

function Engine.nudge()
    local point, relativeTo, relativePoint, x, y = Minimap:GetPoint(1)
    if point == nil then
        return
    end
    nudged = not nudged
    Minimap:ClearAllPoints()
    Minimap:SetPoint(point, relativeTo, relativePoint, x + (nudged and 1 or -1), y)
end

-- Inside a running task, the shrunk minimap under the cursor: up to
-- maxFrames frames, each nudged, until a read names something; the last
-- read (empty when nothing is in range).
function Engine.readFirst(maxFrames)
    local dots = {}
    for _ = 1, maxFrames or 6 do
        Engine.nudge()
        Engine.wait()
        dots = readMouseover()
        if #dots > 0 then
            return dots
        end
    end
    return dots
end

-- ---- asking at a point ----
-- The game works out what lies under the cursor once a frame: the
-- minimap moved so a point lies under the resting cursor names that
-- point's dots the next frame (several moves in one frame read the last
-- frame's names, measured 2026-11-10).

-- Inside a running task: the minimap at scale times its captured size
-- (state), a reader offset (full-size units from its centre) -> dots
-- there, the point laid under the cursor (cursorX, cursorY as
-- GetCursorPosition gave them). The dots keep their size at any scale.
-- Each question takes one frame; two frames first for the new size (the
-- first frame after the minimap arrives reads empty).
function Engine.pointReader(state, cursorX, cursorY, scale)
    scale = scale or 1
    Engine.clearWay()
    local s = Minimap:GetEffectiveScale()
    local cx, cy = cursorX / s, cursorY / s
    Minimap:SetSize(state.width * scale, state.height * scale)
    Minimap:ClearAllPoints()
    Minimap:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx, cy)
    current.placedAt = { x = cx, y = cy, w = state.width * scale }
    Engine.wait(2)
    local read = function(ox, oy)
        local x, y = cx - ox * scale, cy - oy * scale
        local at = current.placedAt
        if at ~= nil and at.x == x and at.y == y and at.w == state.width * scale then
            -- The same point as the question before: the game works out
            -- what lies under the cursor only when the minimap moves, so
            -- after a tracking switch it would hand back the answer from
            -- before (2026-12-15 Booty Bay: places asked again with other
            -- kinds on got kinds that were not there). One unit aside.
            nudged = not nudged
            x = x + (nudged and 1 or -1)
        end
        Minimap:ClearAllPoints()
        Minimap:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
        current.placedAt = { x = x, y = y, w = state.width * scale }
        Engine.wait()
        return readMouseover()
    end
    current.lastReader = { scale = scale, x = cursorX, y = cursorY, width = state.width, read = read }
    return read
end

-- Inside a running task: Engine.pointReader, or the last one made while
-- the minimap still has that size (no new size, no frames to wait).
function Engine.reader(state, cursorX, cursorY, scale)
    scale = scale or 1
    local last = current.lastReader
    if last ~= nil and last.scale == scale and last.x == cursorX and last.y == cursorY and last.width == state.width then
        return last.read
    end
    return Engine.pointReader(state, cursorX, cursorY, scale)
end

-- The minimap has an indoor scale besides the outdoor one; the game
-- switches between them going in and out of buildings (MINIMAP_UPDATE_ZOOM;
-- Warcraft Wiki). Indoors its map shows only that building; which dots
-- show depends on the player being indoors or outdoors the way the dot is
-- (measured 2026-12-15 Stormwind, see Store:dropExcept; the wiki's
-- "outside dots greyed" did not hold for the street's mailboxes). IsIndoors()
-- does not tell (it is about mounting): large parts of Stormwind read
-- outdoors there while the minimap is in its indoor scale (2026-11-10: at
-- zoom 0 the view radius is 233.3 yards outdoors, 150 in that scale).
-- The view radius in yards, nil when the game gives none (or a secret).
function Engine.viewRadius()
    local radius = C_Minimap.GetViewRadius()
    if type(radius) ~= "number" or WowVision.isSecret(radius) or radius <= 0 then
        return nil
    end
    return radius
end

-- Inside a scan or walking check (zoom 0): true in the indoor scale.
function Engine.minimapIndoors()
    local radius = Engine.viewRadius()
    return radius ~= nil and Scan.isSmallScale(radius)
end

-- Why the cursor is busy for the player, or nil: a spell waiting to be
-- placed (ground targeting), something held on the cursor, a mouse button
-- down. No minimap goes under the cursor then.
function Engine.cursorBusy()
    if SpellIsTargeting ~= nil and SpellIsTargeting() then
        return "targeting"
    end
    if GetCursorInfo ~= nil and GetCursorInfo() ~= nil then
        return "holding"
    end
    if IsMouseButtonDown ~= nil and IsMouseButtonDown() then
        return "button"
    end
    return nil
end

-- True when the cursor rests over the game world (nothing else would let
-- the minimap receive it); otherwise false and the name of the frame in
-- the way, so the cancel message can say what it was.
-- A frame's name for messages and the log.
local function frameName(frame)
    local ok, name = pcall(function()
        if frame.GetDebugName ~= nil then
            return frame:GetDebugName()
        end
        return frame:GetName()
    end)
    if not ok or name == nil or name == "" then
        return "unnamed frame"
    end
    return tostring(name)
end

function Engine.cursorOverWorld()
    if GetMouseFoci == nil then
        return true
    end
    for _, focus in ipairs(GetMouseFoci()) do
        if focus ~= WorldFrame then
            return false, frameName(focus)
        end
    end
    return true
end

-- The frames under the cursor, by name (the diagnostic reads).
function Engine.mouseFocusText()
    local foci = {}
    for _, focus in ipairs(GetMouseFoci ~= nil and GetMouseFoci() or {}) do
        tinsert(foci, frameName(focus))
    end
    return #foci > 0 and table.concat(foci, ", ") or "none"
end

-- True when the cursor left the spot a task took (x, y as
-- GetCursorPosition gave them): the minimap under it is no longer read.
function Engine.cursorMoved(x, y)
    local cx, cy = GetCursorPosition()
    return math.abs(cx - x) > 2 or math.abs(cy - y) > 2
end

-- ---- frame runner ----
-- A scan is written as straight code in a coroutine; Engine.wait() hands
-- one frame back to the game. Abort checks run after every frame and end
-- the coroutine through an error carrying the reason.

local ABORT = {}

function Engine.abort(reason)
    error({ [ABORT] = true, reason = reason }, 0)
end

function Engine.isAbort(err)
    return type(err) == "table" and err[ABORT] == true
end

-- task.body(), task.check() -> reason or nil after each frame,
-- task.finish(ok, abortReason, err). Cleanups registered with
-- Engine.onCleanup run first, newest first, however the task ends (WoW's
-- Lua cannot yield inside pcall, so a task cannot guard its own waits).
-- (current, the running task, is declared at the top.)

function Engine.onCleanup(fn)
    tinsert(current.cleanups, fn)
end

function Engine.run(task)
    local co = coroutine.create(task.body)
    task.cleanups = {}
    local function finish(ok, reason, err)
        for i = #task.cleanups, 1, -1 do
            pcall(task.cleanups[i])
        end
        task.cleanups = {}
        task.finish(ok, reason, err)
    end
    -- What the task costs the game, for the log: our Lua per frame (each
    -- resume), and the time between two of our frames (the game's whole
    -- frame: a long one is a stutter the player feels).
    local perf = { frames = 0, luaMs = 0, luaMax = 0, gapMax = 0, gaps = {} }
    task.perf = perf
    local lastAt = nil
    local function step()
        local t0 = Engine.clock()
        if lastAt ~= nil then
            local gap = t0 - lastAt
            perf.gapMax = math.max(perf.gapMax, gap)
            perf.gaps[#perf.gaps + 1] = gap
        end
        current = task
        local ok, err = coroutine.resume(co)
        current = nil
        local t1 = Engine.clock()
        lastAt = t1
        perf.frames = perf.frames + 1
        perf.luaMs = perf.luaMs + (t1 - t0)
        perf.luaMax = math.max(perf.luaMax, t1 - t0)
        if not ok then
            if Engine.isAbort(err) then
                finish(false, err.reason)
            else
                finish(false, nil, err)
            end
            return
        end
        if coroutine.status(co) == "dead" then
            finish(true)
            return
        end
        C_Timer.After(0, function()
            local okCheck, reason = pcall(task.check or function() end)
            if not okCheck then
                finish(false, nil, reason)
                return
            end
            if reason ~= nil then
                finish(false, reason)
                return
            end
            step()
        end)
    end
    step()
end

-- Milliseconds, for the cost log (debugprofilestop in the game).
function Engine.clock()
    if debugprofilestop ~= nil then
        return debugprofilestop()
    end
    return os.clock() * 1000
end

-- "120 frames, our Lua 0.05 ms a frame (most 0.40), frames 16.7 ms (median),
-- longest 33.1": a task's cost.
function Engine.perfText(perf)
    if perf == nil or perf.frames == 0 then
        return "no frames"
    end
    return string.format(
        "%d frames, our Lua %.2f ms a frame (most %.2f), frames %.1f ms (median), longest %.1f",
        perf.frames,
        perf.luaMs / perf.frames,
        perf.luaMax,
        Scan.median(perf.gaps) or 0,
        perf.gapMax
    )
end

-- Inside a running task: give the game one frame.
function Engine.wait(frames)
    for _ = 1, frames or 1 do
        coroutine.yield()
    end
end

-- Inside a running task: read each frame (nudged) until two reads in a
-- row agree and name something (the dots settle one or two frames after a
-- tracking switch; two empty reads in a row are not trusted, the names
-- can come a few frames late), at most maxFrames frames.
function Engine.readSettled(maxFrames)
    local last, lastSig = nil, nil
    for frame = 1, maxFrames or 6 do
        Engine.nudge()
        Engine.wait()
        local dots = readMouseover()
        local sig = Scan.signature(dots)
        if frame >= 2 and sig == lastSig and #dots > 0 then
            return dots
        end
        last, lastSig = dots, sig
    end
    return last or {}
end

-- ---- cursor centring ----
-- A resting keyboard player's cursor can sit anywhere. The game centres
-- it when mouselook starts with these CVars set; a mouselook of a tenth
-- of a second moves nothing else. The CVars are saved ones, so they go
-- back afterwards.
local CENTRE_CVARS = {
    CursorCenteredYPos = "0.5",
    CursorFreelookCentering = "1",
    CursorStickyCentering = "1",
}

-- Inside a running task.
function Engine.centreCursor()
    if MouselookStart == nil or IsMouselooking == nil or IsMouselooking() then
        return
    end
    local saved = {}
    for name, value in pairs(CENTRE_CVARS) do
        local ok, was = pcall(GetCVar, name)
        if ok and was ~= nil then
            saved[name] = was
            pcall(SetCVar, name, value)
        end
    end
    local done = false
    local function undo()
        if done then
            return
        end
        done = true
        MouselookStop()
        for name, value in pairs(saved) do
            pcall(SetCVar, name, value)
        end
    end
    Engine.onCleanup(undo)
    MouselookStart()
    local started = GetTime()
    while GetTime() - started < 0.1 do
        Engine.wait()
    end
    undo()
end

-- ---- nearby NPCs, for real names ----

local rangeCheck = LibStub("LibRangeCheck-3.0", true)
local NEARBY_UNITS = { "softinteract", "target", "mouseover" }
for i = 1, 40 do
    tinsert(NEARBY_UNITS, "nameplate" .. i)
end

-- Friendly NPC nameplates are off by default; without them only the
-- target, soft interact and mouseover can be read.
function Engine.friendlyPlatesShown()
    local getBool = C_CVar ~= nil and C_CVar.GetCVarBool or GetCVarBool
    if getBool == nil then
        return false
    end
    local ok, shown = pcall(getBool, "nameplateShowFriendlyNpcs")
    return ok and shown == true
end

-- The NPCs around the player as Scan.pickName candidates: name, the
-- unit tooltip's lines below it, the unit token it was read from, and
-- range when LibRangeCheck can tell.
-- Secret values (restricted clients) are skipped.
function Engine.nearbyNpcs()
    local isSecret = WowVision.isSecret
    local out, seen = {}, {}
    for _, unit in ipairs(NEARBY_UNITS) do
        if UnitExists(unit) and not UnitIsPlayer(unit) then
            local guid = UnitGUID(unit)
            local name = UnitName(unit)
            if not isSecret(guid) and not isSecret(name) and guid ~= nil and name ~= nil and not seen[guid] then
                seen[guid] = true
                local lines = {}
                local ok, data = pcall(C_TooltipInfo.GetUnit, unit)
                if ok and type(data) == "table" and type(data.lines) == "table" then
                    for i = 2, #data.lines do
                        local text = data.lines[i].leftText
                        if not isSecret(text) and text ~= nil then
                            tinsert(lines, text)
                        end
                    end
                end
                local candidate = { name = name, lines = lines, unit = unit }
                if rangeCheck ~= nil then
                    local okRange, minRange, maxRange = pcall(rangeCheck.GetRange, rangeCheck, unit)
                    if okRange then
                        candidate.minRange, candidate.maxRange = minRange, maxRange
                    end
                end
                tinsert(out, candidate)
            end
        end
    end
    return out
end
