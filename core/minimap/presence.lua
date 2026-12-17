local Scan = WowVision.minimapScan
local distanceSq = Scan.distanceSq

-- The minimap scanner when the game keeps dot names secret: the reading
-- and the passes the search (coreModel.lua, coreSearch.lua) builds on.
--
-- Since WoW: Forever 1.60.1.70938 (2026-11-13; Retail 12.1.7 the same) the
-- minimap mouseover's text is a secret value: "Minimap mouseover tooltip
-- text for objects such as gathering nodes is now a secret value" (12.1.7
-- PTR notes). Measured 2026-11-13 (/wv mscan sku) and by NodeRadar on
-- 71139: an empty point still reads no line, a point with dots one line
-- (every name under it joined in one secret string). So a point answers
-- "something is here", nothing more: no name to compare, no count. The
-- secret itself can still be spoken (the speech API takes it), which is
-- what a sighted player reads when hovering the dot.
--
-- What the scanner rebuilds from that: where (a descent over the minimap
-- finds where it shows something, each dot placed by its edges), what
-- kind (each place asked with half the tracking types on, then half of
-- the half that answered, down to one: the icon a sighted player sees
-- tells the same) and which one (a dot is known by its place, not its
-- name).

local Presence = {}
Scan.Presence = Presence

-- The name every present dot carries in a secret read, so the sweep's
-- per-name bookkeeping works unchanged. Never shown or spoken.
Scan.PRESENT = "\1present"

-- Tooltip data -> dots, and whether the read was secret. A read with a
-- secret line is one dot named Scan.PRESENT carrying that line's text
-- (secret, to be spoken only); a plain read parses as ever.
function Scan.presenceDots(data, isSecret)
    if type(data) ~= "table" or type(data.lines) ~= "table" then
        return {}, false
    end
    if isSecret ~= nil then
        for _, line in ipairs(data.lines) do
            -- Secret first: a secret is never compared, not even with nil.
            if isSecret(line.leftText) then
                return { { name = Scan.PRESENT, text = line.leftText } }, true
            end
        end
    end
    return Scan.parseMouseover(data, isSecret), false
end

-- Dot sizes are fixed by kind of icon, in minimap units at full size
-- (the dots keep their size when the minimap shrinks). Measured with a
-- size probe (not shipped), 2026-12-14 Stormwind, Forever 71346: two
-- mailboxes and a dot shown whatever tracking is on 18.8 by 18.8 units each, a trainer
-- 24.1 by 24.8; Minimap:SetIconScale (1, 0.5, 0.25) changed none of them.
-- (2026-11-10: about 9 units each way.) A dot answers within HEAR_MIN to
-- HEAR_MAX units of its middle.
Presence.HEAR_MIN = 9
Presence.HEAR_MAX = 13
-- True for a kind whose places do not move (mailboxes, bankers,
-- trainers...): kept for the session whatever the
-- minimap shows (coreModel.lua, Model.judged).
function Presence.staysPut(category)
    return type(category) == "string"
        and category ~= "questGiver"
        and category ~= "unsorted"
        and category ~= "poi"
        and category:sub(1, 6) ~= "spell:"
end

-- The world place a guidance leads to: the last of its waypoints ({ x, y }
-- list, the navigation's path), nil without any.
function Presence.pathGoal(waypoints)
    local last = waypoints ~= nil and waypoints[#waypoints] or nil
    if last == nil or last.x == nil or last.y == nil then
        return nil
    end
    return last.x, last.y
end

-- The kinds a pass can sort: the sorted filters (Scan.FILTER_CATEGORY,
-- Scan.QUEST_FILTER_FLAG) without town arrows (POI: they ride the rim at a
-- fixed distance and their names are secret now). Quest areas stay off:
-- they answered 275 of 593 points (2026-11-13). activeOnly: only the ones
-- the player has on.
function Presence.kindFilters(filters, activeOnly)
    local sortable = {}
    for _, t in ipairs(filters) do
        if (Scan.FILTER_CATEGORY[t.filter] ~= nil and t.filter ~= "POI") or Scan.QUEST_FILTER_FLAG[t.filter] ~= nil then
            if not activeOnly or t.active then
                tinsert(sortable, t)
            end
        end
    end
    return sortable
end

-- The passes, one kind each: every filter off first, then the filters,
-- asked together and split by halving (sortByKind). Some dots show
-- whatever tracking is on (2026-12-14 Stormwind: one answered in all 18
-- passes of a scan, and the walking check called it an innkeeper): quest givers, and others such as the ley lines a Skyborne
-- character always sees (2026-12-15: called quest givers on a flight);
-- with a tracking spell on, its dots too. The first pass finds them
-- (baseline): the active tracking spell's kind (the others then stand
-- among its dots; no name can split them), else unsorted: presence cannot
-- tell a quest giver from a ley line, the game's own name, spoken, says
-- what each is (user 2026-12-15). The filter passes leave them out. A
-- pass: { category, label (what lists and speech call its dots), log?
-- (the filter's name), flag?, baseline?, on? (filter index -> true) }.
-- Second result: category -> label of the tracking spells.
function Presence.kindPasses(sortable, spells, gatheringNames, locale, questGiverLabel, unsortedLabel)
    local kinds = Scan.gatheringKinds(spells, gatheringNames, locale)
    local labels = {}
    for _, kind in ipairs(kinds) do
        labels[kind.category] = kind.label
    end
    -- Another tracking spell on (hunter tracking): its dots show in the
    -- first pass too, so they are that spell's kind, named by the game.
    local other = nil
    for _, t in ipairs(spells) do
        if t.active and t.spellID ~= nil then
            other = t
            break
        end
    end
    local passes = {}
    if kinds[1] ~= nil then
        tinsert(passes, { category = kinds[1].category, label = kinds[1].label, baseline = true })
    elseif other ~= nil then
        local category = "spell:" .. tostring(other.spellID)
        labels[category] = other.name
        tinsert(passes, { category = category, label = other.name, baseline = true })
    else
        tinsert(passes, { category = "unsorted", label = unsortedLabel, baseline = true })
    end
    for _, t in ipairs(sortable) do
        local category = Scan.FILTER_CATEGORY[t.filter] or "questGiver"
        -- Quest filters (low level quests) find quest givers, flagged.
        tinsert(passes, {
            category = category,
            label = category == "questGiver" and questGiverLabel or t.name,
            log = t.name,
            flag = Scan.QUEST_FILTER_FLAG[t.filter],
            on = { [t.index] = true },
        })
    end
    return passes, labels
end

-- The filter indexes a list of passes switches on together (index -> true).
function Presence.filtersOn(list)
    local on = {}
    for _, pass in ipairs(list) do
        for index in pairs(pass.on or {}) do
            on[index] = true
        end
    end
    return on
end

-- ---- empty answers remembered while walking ----
-- A walking round asks the same parts of the minimap round after round.
-- An empty answer (a world disc where no dot of that tracking showed) is
-- trusted for MAX_AGE seconds (user 2026-12-15: about 10 seconds is fine
-- for something new to show), per key (the filters on and the view
-- radius). Discs sit in a grid of CELL yards for quick lookup.
local EmptyMemory = {}
EmptyMemory.__index = EmptyMemory
Presence.EmptyMemory = EmptyMemory
EmptyMemory.MAX_AGE = 10
EmptyMemory.CELL = 50

function EmptyMemory.new()
    return setmetatable({ byKey = {} }, EmptyMemory)
end

local function gridKey(gx, gy)
    return gx .. ":" .. gy
end

-- An empty answer: no dot within r yards of (wx, wy) at time now.
function EmptyMemory:record(key, wx, wy, r, now)
    if r <= 0 then
        return
    end
    local grid = self.byKey[key]
    if grid == nil then
        grid = { cells = {}, count = 0 }
        self.byKey[key] = grid
    end
    local disc = { wx = wx, wy = wy, r = r, at = now }
    local size = EmptyMemory.CELL
    for gx = math.floor((wx - r) / size), math.floor((wx + r) / size) do
        for gy = math.floor((wy - r) / size), math.floor((wy + r) / size) do
            local k = gridKey(gx, gy)
            local list = grid.cells[k]
            if list == nil then
                list = {}
                grid.cells[k] = list
            end
            tinsert(list, disc)
        end
    end
    grid.count = grid.count + 1
end

-- True when every world point ({ wx, wy } list) lies in a disc of the key
-- younger than MAX_AGE.
function EmptyMemory:covers(key, points, now)
    local grid = self.byKey[key]
    if grid == nil then
        return false
    end
    local size = EmptyMemory.CELL
    for _, p in ipairs(points) do
        local list = grid.cells[gridKey(math.floor(p[1] / size), math.floor(p[2] / size))]
        local inside = false
        for _, d in ipairs(list or {}) do
            if now - d.at <= EmptyMemory.MAX_AGE and distanceSq(p[1], p[2], d.wx, d.wy) <= d.r * d.r then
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

-- Drops the discs older than MAX_AGE (and every key but the given one,
-- whose filters or view radius are no longer on).
function EmptyMemory:prune(now, keep)
    for key, grid in pairs(self.byKey) do
        if keep ~= nil and keep[key] == nil then
            self.byKey[key] = nil
        else
            local cells, count = {}, 0
            for k, list in pairs(grid.cells) do
                local fresh = {}
                for _, d in ipairs(list) do
                    if now - d.at <= EmptyMemory.MAX_AGE then
                        tinsert(fresh, d)
                    end
                end
                if #fresh > 0 then
                    cells[k] = fresh
                    count = count + #fresh
                end
            end
            grid.cells, grid.count = cells, count
        end
    end
end

function EmptyMemory:clear()
    self.byKey = {}
end
