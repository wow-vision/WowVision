local Scan = WowVision.minimapScan
local Engine = Scan.engine
local module = WowVision.base.minimap
local L = module.L
local setFilters = Engine.setFilters
local logLines = module._logLines
local logNote = module._logNote
local speak = module._speak
local canceled = module._canceled
local busyWord = module._busyWord
local standingCheck = module._standingCheck
local guardTracking = module._guardTracking
local saveDump = module._saveDump
local SWEEP = module._SWEEP
local sweepPositions = module._sweepPositions
local SWEEP_WALK = module._SWEEP_WALK
local SWITCH_FRAMES = module._SWITCH_FRAMES
local presenceFilters = module._presenceFilters
local kindPasses = module._kindPasses
local anyBeyond = module._anyBeyond
local displayName = module._displayName
local displayTitle = module._displayTitle
local TURN_IN_RADIUS = module._TURN_IN_RADIUS
local turnInPoints = module._turnInPoints

-- The minimap scanner's reports and probes: /wv mscan list, log, walk,
-- raw, sku and sizes.

-- Lines of the log /wv mscan log shows (all of them stay in the saved variable).
local LOG_SHOWN = 300

function module:listText()
    local px, py = UnitPosition("player")
    local lines = { "WowVision minimap scanner, " .. #self.store.entries .. " seen entries" }
    local points = turnInPoints()
    local statusText = { available = L["quest available"], turnIn = L["turn in"] }
    for _, entry in ipairs(self.store.entries) do
        local distance = px ~= nil and Scan.distance(entry.wx, entry.wy, px, py) or 0
        local status = ""
        if entry.category == "questGiver" then
            status = ", " .. statusText[Scan.giverStatus(entry.wx, entry.wy, points, TURN_IN_RADIUS)]
        end
        if entry.indoors then
            status = status .. ", " .. L["indoors"]
        end
        tinsert(
            lines,
            string.format(
                "%s: %s%s, %.0f yards, world %.1f %.1f, map %s %.1f %.1f%s%s",
                self:categoryLabel(entry.category),
                displayName(entry),
                displayTitle(entry) ~= nil and (" <" .. displayTitle(entry) .. ">") or "",
                distance,
                entry.wx,
                entry.wy,
                tostring(entry.mapId),
                entry.x or 0,
                entry.y or 0,
                status,
                entry.flag ~= nil and (", " .. entry.flag) or ""
            )
        )
    end
    if #self.places > 0 then
        tinsert(lines, self:categoryLabel("poi") .. ": " .. table.concat(self.places, ", "))
    end
    return table.concat(lines, "\n")
end

-- /wv mscan log: how the last scan went, then the walking check's log.
function module:logText()
    local lines = {}
    local s = self.lastStats
    if s == nil then
        tinsert(lines, "WowVision minimap scanner: no scan yet this session")
    else
        tinsert(lines, "WowVision minimap scanner, last scan")
        local line = string.format("%s after %.1f s", s.outcome, s.seconds or 0)
        if s.anyFiltered ~= nil then
            line = line .. "; tracking filters with anything here: " .. tostring(s.anyFiltered)
        end
        tinsert(lines, line)
        tinsert(lines, "positions by: " .. s.method)
        if s.passes ~= nil then
            tinsert(lines, "kinds by pass (dots that answered first there): " .. table.concat(s.passes, ", "))
        end
        if s.group ~= nil or s.refined ~= nil then
            tinsert(lines, string.format("skipped at group members: %d; merged patches looked at closer: %d", s.group or 0, s.refined or 0))
        end
        if s.questions > 0 then
            tinsert(lines, string.format("sweep: %d questions, one frame each", s.questions))
            tinsert(
                lines,
                string.format(
                    "dots placed %d, %d of them split from touching dots of one name; one dot's half size %s units",
                    s.dots,
                    s.merged,
                    s.half and string.format("%.2f", s.half) or "not measured"
                )
            )
        end
    end
    tinsert(lines, "")
    local walkLines = logLines()
    local first = math.max(1, #walkLines - LOG_SHOWN + 1)
    tinsert(
        lines,
        string.format(
            "Walking check, newest last, lines %d to %d of %d; all of them in WowVisionDump minimapWalk after /reload",
            first,
            #walkLines,
            #walkLines
        )
    )
    for i = first, #walkLines do
        tinsert(lines, walkLines[i])
    end
    return table.concat(lines, "\n")
end

-- /wv mscan walk: what the walking memory holds now.
function module:walkText()
    local lines = {
        string.format(
            "WowVision minimap walking memory; outdoor view radius %.0f yd, in view within %.0f, out of range past %.0f",
            self.outdoorRadius,
            self.outdoorRadius - Scan.Walk.INNER,
            self.outdoorRadius + Scan.Walk.MARGIN
        ),
    }
    local px, py, _, continent = UnitPosition("player")
    local described = self.walk:describe(px, py, continent)
    if #described == 0 then
        tinsert(lines, "nothing remembered")
    end
    for _, line in ipairs(described) do
        tinsert(lines, line)
    end
    -- Where the names are secret: the dots known by place.
    local byPlace = self.presenceMemory:describe(px, py, continent)
    tinsert(lines, string.format("Known by place (secret names): %d dots", #byPlace))
    for _, line in ipairs(byPlace) do
        tinsert(lines, line)
    end
    return table.concat(lines, "\n")
end

local RAW_READ_FRAMES = 30

-- /wv mscan raw: reads of the shrunk minimap exactly as the game sends
-- them (each line's colour, escapes visible), read the way the scan and
-- the walking check read (nudged, the cursor's own mouseover), then every
-- tracking type. For the day the tooltip layout changes and the scanner
-- reads nothing. The last read is also kept in WowVisionDump (key
-- minimapRaw), so a player can send the SavedVariables file instead of
-- copying the window.
function module:rawRead()
    if not self:canStart(false) then
        return
    end
    local task = {}
    self.task = task
    task.body = function()
        -- The scan's own start: cursor centred, then the minimap under it.
        if module.settings.centreCursor then
            Engine.centreCursor()
        end
        Engine.wait()
        local x, y = GetCursorPosition()
        task.overWorld = Engine.cursorOverWorld()
        local state = Engine.capture()
        task.state = state
        Engine.guardFrame(state)
        guardTracking(state)
        Minimap:SetZoom(0)
        task.hiddenChildren = Engine.clearWay()
        Engine.shrink(x, y)
        -- Half a second of reads; every read that differs from the one
        -- before is kept, so late dots show up.
        task.reads = {}
        local function readFrames(title)
            local lastSig = nil
            for frame = 1, RAW_READ_FRAMES do
                Engine.nudge()
                Engine.wait()
                local ok, data = pcall(C_TooltipInfo.GetMinimapMouseover)
                data = ok and data or nil
                local sig = Scan.signature(Scan.parseMouseover(data, WowVision.isSecret))
                if sig ~= lastSig then
                    lastSig = sig
                    tinsert(task.reads, { label = string.format("%s, frame %d of %d", title, frame, RAW_READ_FRAMES), data = data })
                end
            end
        end
        readFrames("Your tracking")
        -- What the client says about the mouse while the shrunk minimap
        -- sits under the parked cursor.
        local function flag(fn)
            if fn == nil then
                return "unknown"
            end
            local ok, value = pcall(fn)
            return ok and tostring(value) or "error"
        end
        task.facts = string.format(
            "Mouse over the minimap %s, minimap mouse enabled %s, using mouse %s, cursor visible %s, hybrid minimap %s",
            tostring(Minimap:IsMouseOver()),
            tostring(Minimap:IsMouseEnabled()),
            flag(IsUsingMouse),
            flag(IsCursorVisible),
            flag(C_Minimap.ShouldUseHybridMinimap)
        )
        -- What lies over the shrunk minimap under the cursor: other
        -- addons' minimap icons (Questie's, for one) gather there and are
        -- hidden for the read (Engine.clearWay).
        task.mouse = string.format(
            "Mouse focus: %s; minimap children hidden for the read: %d",
            Engine.mouseFocusText(),
            task.hiddenChildren
        )
        -- The scan's baseline: every tracking filter off, spells as they
        -- are (town arrows, vendors and the like gone).
        local filters = Scan.splitTracking(state.tracking)
        setFilters(filters, nil)
        readFrames("Every filter off")
        Engine.restoreTracking(state)
    end
    task.check = function()
        if InCombatLockdown() then
            return "combat"
        end
        local busy = Engine.cursorBusy()
        return busy ~= nil and canceled(busyWord(busy)) or nil
    end
    task.finish = function(ok, reason, err)
        self.task = nil
        if not ok then
            speak(tostring(reason or L["Minimap scan failed"]))
            if err ~= nil then
                geterrorhandler()(err)
            end
            return
        end
        local lines = { "WowVision minimap raw read, cursor over the game world: " .. tostring(task.overWorld) }
        if task.facts ~= nil then
            tinsert(lines, task.facts)
            tinsert(lines, task.mouse)
        end
        for _, read in ipairs(task.reads) do
            tinsert(lines, read.label)
            for _, line in ipairs(Scan.rawLines(read.data, WowVision.isSecret)) do
                tinsert(lines, line)
            end
            tinsert(lines, "Parsed: " .. Scan.signature(Scan.parseMouseover(read.data, WowVision.isSecret)):gsub("\n", ", "))
        end
        tinsert(lines, "Tracking types")
        for _, t in ipairs(task.state.tracking) do
            tinsert(
                lines,
                string.format(
                    "%d %s, %s, %s",
                    t.index,
                    t.name,
                    t.active and "on" or "off",
                    t.isSpell and ("spell " .. tostring(t.spellID)) or ("filter " .. tostring(t.filter))
                )
            )
        end
        saveDump("minimapRaw", lines)
        WowVision.testing.showResults(table.concat(lines, "\n"))
    end
    Engine.run(task)
end

-- /wv mscan sku: the positive control, Sku's own way of reading. The view
-- radius around the zoom switch, Sku's fast read (the minimap shrunk under
-- the resting cursor), then on the same spot the sweep at full size (the
-- reference), the scan's, a third-size one and the walking check's, timed,
-- each compared with the reference. Saved to WowVisionDump.minimapSku.
local SKU_READ_FRAMES = 10

-- The game's GameTooltip lines, the channel Sku reads.
local function gameTooltipLines()
    if not GameTooltip:IsShown() then
        return {}
    end
    local lines = {}
    for i = 1, GameTooltip:NumLines() do
        local region = _G["GameTooltipTextLeft" .. i]
        local ok, text = pcall(function()
            return region ~= nil and region:GetText() or nil
        end)
        if ok and text ~= nil then
            tinsert(lines, WowVision.isSecret(text) and "(secret)" or tostring(text))
        end
    end
    return lines
end

-- Inside a running task: frames of the cursor's own reads, the fullest
-- one of each channel kept.
local function naturalRead(frames)
    local best = { count = 0, dots = 0, names = "none", tooltip = {} }
    for _ = 1, frames do
        Engine.wait()
        local ok, data = pcall(C_TooltipInfo.GetMinimapMouseover)
        data = ok and data or nil
        local count = data ~= nil and type(data.lines) == "table" and #data.lines or 0
        best.count = math.max(best.count, count)
        -- One tooltip line holds every name (first run, 2026-11-10).
        local dots = Scan.parseMouseover(data, WowVision.isSecret)
        if #dots > best.dots then
            best.dots = #dots
            best.names = Scan.signature(dots):gsub("\n", ", ")
        end
        local tip = gameTooltipLines()
        if #tip > #best.tooltip then
            best.tooltip = tip
        end
    end
    best.focus = Engine.mouseFocusText()
    best.over = tostring(Minimap:IsMouseOver())
    return best
end

local function skuReadText(label, read)
    return string.format(
        "%s: mouse over the minimap %s, focus %s: %d minimap lines, names: %s; GameTooltip %d lines: %s",
        label,
        read.over,
        read.focus,
        read.count,
        read.names,
        #read.tooltip,
        #read.tooltip > 0 and table.concat(read.tooltip, " / ") or "none"
    )
end

function module:skuTest()
    if not self:canStart(true) then
        return
    end
    local task = { lines = {} }
    self.task = task
    local function add(line)
        tinsert(task.lines, line)
    end
    task.body = function()
        speak("Sku minimap test, keep still")
        -- Sku centres the cursor once, then it rests.
        Engine.centreCursor()
        Engine.wait(10)
        local x, y = GetCursorPosition()
        task.cursorX, task.cursorY = x, y
        local state = Engine.capture()
        task.state = state
        Engine.guardFrame(state)
        local hidden = Engine.clearWay()
        -- The view radius frame by frame after the zoom goes to 0: does the
        -- game report the old zoom's radius for a while? (Walk 2026-11-10
        -- 02:52: a rough place at 171 yards passed a pull-in at 0.97 of
        -- the radius read then, while the walking memory used 150.)
        local zoomBefore = Minimap:GetZoom()
        local radii = { tostring(C_Minimap.GetViewRadius()) }
        Minimap:SetZoom(0)
        for _ = 1, 6 do
            tinsert(radii, tostring(C_Minimap.GetViewRadius()))
            Engine.wait()
        end
        add(string.format(
            "Cursor resting at %.0f %.0f; hidden minimap children: %d; zoom before %s; view radius before the zoom, then right after it and the next 5 frames: %s; indoors %s",
            x,
            y,
            hidden,
            tostring(zoomBefore),
            table.concat(radii, " "),
            tostring(IsIndoors ~= nil and IsIndoors())
        ))

        -- The fast read (Sku's way): every name in range, the work for the
        -- sweeps below.
        Engine.shrink(x, y)
        Engine.wait(3)
        local fastRead = naturalRead(SKU_READ_FRAMES)
        add(skuReadText("Fast read, shrunk", fastRead))
        local work, named = {}, {}
        for _, dot in ipairs(Engine.readFirst(10)) do
            if named[dot.name] == nil then
                named[dot.name] = { name = dot.name, count = 0 }
                tinsert(work, named[dot.name])
            end
            named[dot.name].count = named[dot.name].count + 1
        end

        -- The scanner's sweep at several minimap sizes on the same spot:
        -- the first (full size, step 8, the sweep of 2026-11-10 morning)
        -- is the reference; the others report how far their dots lie
        -- from its dots of the same name.
        local radius = state.width / 2
        local yardsPerUnit = (C_Minimap.GetViewRadius() or 0) / radius
        local facing = GetCVar("rotateMinimap") == "1" and (GetPlayerFacing() or 0) or 0
        local variants = {
            { label = "reference, full size", scale = 1, step = 8, halvings = 4 },
            { label = "the scan's", scale = SWEEP.scale, step = SWEEP.step, halvings = SWEEP.halvings },
            { label = "third size", scale = 1 / 3, step = 24, halvings = 3 },
            { label = "the walking check's", walk = true },
        }
        local reference = nil
        task.sweeps = {}
        for _, v in ipairs(variants) do
            task.stats = { questions = 0, dots = 0, merged = 0 }
            if v.walk then
                -- The walking sweep starts from the shrunk minimap, as in
                -- the walking check.
                Engine.restoreFrame(state)
                Minimap:SetZoom(0)
                Engine.shrink(x, y)
                Engine.wait(2)
            end
            local started = GetTime()
            local spots = {}
            if v.walk then
                local px, py = UnitPosition("player")
                local found = module:walkPositions(task, state, x, y, work)
                for name, list in pairs(found) do
                    for _, place in ipairs(list) do
                        tinsert(spots, { name = name, north = place.wx - px, east = -(place.wy - py) })
                    end
                end
            else
                local found = sweepPositions(task, work, radius, v) or {}
                for name, list in pairs(found) do
                    for _, offset in ipairs(list) do
                        local north, west = Scan.offsetToWorld(offset[1], offset[2], yardsPerUnit, facing)
                        tinsert(spots, { name = name, north = north, east = -west })
                    end
                end
            end
            local seconds = GetTime() - started
            table.sort(spots, function(p, q)
                return p.name < q.name or (p.name == q.name and p.north < q.north)
            end)
            local function nearest(spot, list)
                local best = nil
                for _, other in ipairs(list) do
                    if other.name == spot.name then
                        local d = math.sqrt((other.north - spot.north) ^ 2 + (other.east - spot.east) ^ 2)
                        if best == nil or d < best then
                            best = d
                        end
                    end
                end
                return best
            end
            local compare = ""
            if reference ~= nil then
                local sum, max, matched, extra, missing = 0, 0, 0, 0, 0
                for _, spot in ipairs(spots) do
                    local d = nearest(spot, reference)
                    spot.off = d
                    if d == nil or d > 10 then
                        extra = extra + 1
                    else
                        matched = matched + 1
                        sum = sum + d
                        max = math.max(max, d)
                    end
                end
                for _, spot in ipairs(reference) do
                    local d = nearest(spot, spots)
                    if d == nil or d > 10 then
                        missing = missing + 1
                    end
                end
                compare = string.format(
                    "; against the reference: %d within 10 yd (mean %.1f yd, max %.1f yd), %d extra, %d missing",
                    matched,
                    matched > 0 and sum / matched or 0,
                    max,
                    extra,
                    missing
                )
                tinsert(task.sweeps, { label = v.label, seconds = seconds, missing = missing, extra = extra, max = max })
            else
                tinsert(task.sweeps, { label = v.label, seconds = seconds, missing = 0, extra = 0, max = 0 })
            end
            add(string.format(
                "Sweep %s (size %.2f, step %d, %d halvings): %d questions, %.1f s, %d dots, %d split from touching dots%s",
                v.label,
                v.scale or SWEEP_WALK.scale,
                v.step or SWEEP_WALK.step,
                v.halvings or SWEEP_WALK.halvings,
                task.stats.questions,
                seconds,
                #spots,
                task.stats.merged,
                compare
            ))
            for _, spot in ipairs(spots) do
                add(string.format(
                    "  %s: %.0f yd %s, %.0f yd %s%s",
                    spot.name,
                    math.abs(spot.north),
                    spot.north >= 0 and "north" or "south",
                    math.abs(spot.east),
                    spot.east >= 0 and "east" or "west",
                    spot.off ~= nil and string.format(", %.1f yd from the reference", spot.off) or ""
                ))
            end
            reference = reference or spots
        end
    end
    -- As the scan: moving, mouselook or the mouse would make the numbers
    -- junk.
    task.check = function()
        return standingCheck(task)
    end
    task.finish = function(ok, reason, err)
        self.task = nil
        if not ok then
            speak(tostring(reason or L["Minimap scan failed"]))
            if err ~= nil then
                geterrorhandler()(err)
            end
            return
        end
        local lines = { "WowVision Sku minimap test" }
        for _, line in ipairs(task.lines) do
            tinsert(lines, line)
        end
        tinsert(lines, "Tracking types on")
        for _, t in ipairs(task.state.tracking) do
            if t.active then
                tinsert(lines, string.format("%d %s", t.index, t.name))
            end
        end
        saveDump("minimapSku", lines)
        WowVision.testing.showResults(table.concat(lines, "\n"))
        local parts = {}
        for _, sw in ipairs(task.sweeps or {}) do
            tinsert(parts, string.format("%s %.0f seconds, %d missing, %d extra", sw.label, sw.seconds, sw.missing, sw.extra))
        end
        speak("Sku test done. " .. table.concat(parts, "; "))
    end
    Engine.run(task)
end

-- ---- /wv mscan sizes: how large each kind's dot answers ----
-- Dot icons differ by kind (2026-12-14: a repairer lit 30 to 35 points of
-- the half-size sweep, a mailbox 4 to 9); the scanner's constants
-- (Scan.Presence.HEAR_MIN, HEAR_MAX, DOT_ACROSS) come from this probe.
-- Standing still, each kind with something in range is swept once (half
-- size); up to SIZE_SPOTS of its dots are then measured on the full-size
-- minimap: from the dot's middle outward in four directions, a unit at a
-- time until no answer, then three halvings. Width and height go to the
-- log in minimap units (full size) and yards. (Minimap:SetIconScale
-- changed no size, 2026-12-14, so the probe no longer tries it.)
local SIZE_SPOTS = 3
local SIZE_MAX_UNITS = 30

-- Inside a running task: units from (cx, cy) in direction (dx, dy) to
-- where the dot stops answering, nil when it still answers at maxUnits.
local function sizeExtent(read, cx, cy, dx, dy)
    local inside, outside = 0, nil
    for d = 1, SIZE_MAX_UNITS do
        if #read(cx + dx * d, cy + dy * d) == 0 then
            outside = d
            break
        end
        inside = d
    end
    if outside == nil then
        return nil
    end
    for _ = 1, 3 do
        local m = (inside + outside) / 2
        if #read(cx + dx * m, cy + dy * m) > 0 then
            inside = m
        else
            outside = m
        end
    end
    return (inside + outside) / 2
end

-- Inside a running task: one dot's size at a sweep's spot, as a log text,
-- and its width (nil when not measured).
local function measureDot(read, spot, yardsPerUnit)
    -- The middle as the sweep placed it, else a unit beside it.
    local cx, cy = nil, nil
    for _, d in ipairs({ { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        if #read(spot[1] + d[1], spot[2] + d[2]) > 0 then
            cx, cy = spot[1] + d[1], spot[2] + d[2]
            break
        end
    end
    if cx == nil then
        return "no answer at its middle"
    end
    local right = sizeExtent(read, cx, cy, 1, 0)
    local left = sizeExtent(read, cx, cy, -1, 0)
    local up = sizeExtent(read, cx, cy, 0, 1)
    local down = sizeExtent(read, cx, cy, 0, -1)
    if right == nil or left == nil or up == nil or down == nil then
        return string.format("wider than %d units (touching dots?)", SIZE_MAX_UNITS)
    end
    local w, h = left + right, up + down
    return string.format(
        "%.1f by %.1f units (%.0f by %.0f yd), middle off by %.1f %.1f",
        w,
        h,
        w * yardsPerUnit,
        h * yardsPerUnit,
        (right - left) / 2,
        (up - down) / 2
    ),
        w
end

function module:sizeProbe()
    if not self:canStart(true) then
        return
    end
    local task = { lines = {}, stats = { started = GetTime(), questions = 0, dots = 0, merged = 0 } }
    self.task = task
    local function add(line)
        tinsert(task.lines, line)
    end
    task.body = function()
        speak("Minimap size probe, keep still")
        Engine.centreCursor()
        Engine.wait(10)
        task.cursorX, task.cursorY = GetCursorPosition()
        local state = Engine.capture()
        task.state = state
        Engine.guardFrame(state)
        guardTracking(state)
        Minimap:SetZoom(0)
        Engine.shrink(task.cursorX, task.cursorY)
        Engine.wait(2)
        local viewRadius = Engine.viewRadius()
        if viewRadius == nil then
            Engine.abort(L["Minimap scan failed"])
        end
        local radius = state.width / 2
        local yardsPerUnit = viewRadius / radius
        add(string.format(
            "view radius %.0f yd, minimap %.0f units across, %.2f yd a unit",
            viewRadius,
            state.width,
            yardsPerUnit
        ))
        local filters, spells = Scan.splitTracking(state.tracking)
        local passes = kindPasses(presenceFilters(filters, false), spells)
        local ignore = {}
        local opts = { scale = SWEEP.scale, step = SWEEP.step, halvings = SWEEP.halvings }
        local spoken = {}
        for _, pass in ipairs(passes) do
            setFilters(filters, pass.on)
            Engine.wait(SWITCH_FRAMES)
            opts.ignore = not pass.baseline and ignore or nil
            local label = pass.log or pass.label
            if anyBeyond(task, state, task.cursorX, task.cursorY, opts.ignore) then
                local found = sweepPositions(task, { { name = Scan.PRESENT } }, radius, opts) or {}
                local spots = found[Scan.PRESENT] or {}
                if pass.baseline then
                    for _, spot in ipairs(spots) do
                        tinsert(ignore, { x = spot[1], y = spot[2] })
                    end
                end
                add(string.format("%s: %d dots in the half-size sweep", label, #spots))
                local widths = {}
                local read = #spots > 0 and Engine.pointReader(state, task.cursorX, task.cursorY, 1) or nil
                for index = 1, math.min(#spots, SIZE_SPOTS) do
                    local spot = spots[index]
                    local north, west = Scan.offsetToWorld(spot[1], spot[2], yardsPerUnit, 0)
                    local text, width = measureDot(read, spot, yardsPerUnit)
                    if width ~= nil then
                        tinsert(widths, string.format("%.0f", width))
                    end
                    add(string.format("  dot %d, %.0f yd north %.0f yd west: %s", index, north, west, text))
                end
                if #widths > 0 then
                    tinsert(spoken, label .. " " .. table.concat(widths, ", "))
                end
            else
                add(label .. ": nothing in range")
            end
        end
        task.spoken = spoken
    end
    task.check = function()
        return standingCheck(task)
    end
    task.finish = function(ok, reason, err)
        self.task = nil
        local lines = { "WowVision minimap size probe, " .. string.format("%.0f s", GetTime() - task.stats.started) }
        for _, line in ipairs(task.lines) do
            tinsert(lines, line)
        end
        if not ok then
            tinsert(lines, "stopped: " .. tostring(reason or err or "error"))
        end
        saveDump("minimapSizes", lines)
        for _, line in ipairs(lines) do
            logNote("sizes: " .. line)
        end
        if not ok then
            speak(tostring(reason or L["Minimap scan failed"]))
            if err ~= nil then
                geterrorhandler()(err)
            end
            return
        end
        speak("Size probe done, widths in units: " .. table.concat(task.spoken or {}, "; "))
    end
    Engine.run(task)
end

