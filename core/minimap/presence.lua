local Scan = WowVision.minimapScan

-- The minimap scanner when the game keeps dot names secret: the pure half.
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
-- What the scanner rebuilds from that:
-- - where: the sweep (module.lua) finds each dot's patch by presence alone;
-- - what kind: a dot's place asked again with one tracking type on at a
--   time (the icon a sighted player sees tells the same); while a gathering
--   spell is on, what still shows with every other type off is its node;
-- - which one: a dot is known by its place (Memory below), not its name.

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
            if line.leftText ~= nil and isSecret(line.leftText) then
                return { { name = Scan.PRESENT, text = line.leftText } }, true
            end
        end
    end
    return Scan.parseMouseover(data, isSecret), false
end

-- How many dots one patch holds when no read can count them. The size
-- estimate (Scan.dotsInComponent) split 2 mailboxes into 4 (2026-11-10
-- Stormwind), so a patch is one dot until it is clearly larger than two;
-- the scan then looks closer (module.lua, refineMerged).
Presence.SPLIT_FACTOR = 2.5

function Presence.dotsInPatch(comp, singleSize)
    if singleSize == nil or singleSize <= 0 or comp.size < Presence.SPLIT_FACTOR * singleSize then
        return 1
    end
    return math.max(1, math.floor(comp.size / singleSize + 0.5))
end

local function distanceSq(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return dx * dx + dy * dy
end

-- True when (wx, wy) lies within radius yards of one of the points
-- ({ wx, wy } list): a party member's own dot answers like any other.
function Presence.nearAny(wx, wy, points, radius)
    for _, p in ipairs(points or {}) do
        if distanceSq(wx, wy, p.wx, p.wy) <= radius * radius then
            return true
        end
    end
    return false
end

-- The kind of a dot from the classification passes: the first pass in
-- which its place still answered. passes: list of { category, label,
-- present = set of spot indexes }. Returns category, label or nil.
function Presence.kindOf(index, passes)
    for _, pass in ipairs(passes) do
        if pass.present[index] then
            return pass.category, pass.label
        end
    end
    return nil
end

-- ---- the walking memory by place ----
-- Each dot the walking sweeps found, kept by its world place. A found
-- place within the match distance (Scan.Walk.matchFor: wider far out, where
-- places are less sure) of a remembered dot is that dot; pairs are taken
-- closest first, each dot and each place once. A place matching none is
-- new. A remembered dot is gone after GONE_SWEEPS sweeps in a row that
-- did not find it while it lay well inside the view (a herb picked); it is
-- left once the player is MARGIN yards beyond the largest view radius it
-- was seen with (reach), so the view radius jumping in a city (150 and
-- 233 yards) neither forgets it nor announces it again.

local Memory = {}
Memory.__index = Memory
Presence.Memory = Memory

Memory.GONE_SWEEPS = 3
Memory.INNER = 15
Memory.MARGIN = 25

function Memory.new()
    return setmetatable({ dots = {}, nextId = 1 }, Memory)
end

-- found: list of { wx, wy, match } (match: yards); player px, py,
-- continent; radius: the view radius of this sweep.
-- Returns { new = found places matching no dot, matched = { { dot, place } },
-- gone = dots dropped as missing, left = dots dropped as out of range }.
-- Matched dots take the new place (the later sweep is no worse).
function Memory:update(found, px, py, continent, radius)
    local out = { new = {}, matched = {}, gone = {}, left = {} }
    local candidates = {}
    for pi, place in ipairs(found) do
        for di, dot in ipairs(self.dots) do
            if dot.continent == continent then
                local match = math.max(place.match or Scan.Walk.MATCH, dot.match or 0)
                local d = distanceSq(place.wx, place.wy, dot.wx, dot.wy)
                if d <= match * match then
                    tinsert(candidates, { pi = pi, di = di, d = d })
                end
            end
        end
    end
    table.sort(candidates, function(a, b)
        if a.d ~= b.d then
            return a.d < b.d
        end
        if a.pi ~= b.pi then
            return a.pi < b.pi
        end
        return a.di < b.di
    end)
    local placeTaken, dotTaken = {}, {}
    for _, c in ipairs(candidates) do
        if not placeTaken[c.pi] and not dotTaken[c.di] then
            placeTaken[c.pi], dotTaken[c.di] = true, true
            local dot, place = self.dots[c.di], found[c.pi]
            dot.wx, dot.wy, dot.match = place.wx, place.wy, place.match
            dot.missing = 0
            dot.reach = math.max(dot.reach or radius, radius)
            tinsert(out.matched, { dot = dot, place = place })
        end
    end
    for pi, place in ipairs(found) do
        if not placeTaken[pi] then
            tinsert(out.new, place)
        end
    end
    local kept = {}
    for di, dot in ipairs(self.dots) do
        local keep = true
        if not dotTaken[di] then
            if dot.continent ~= continent then
                keep = false
                tinsert(out.left, dot)
            else
                local d = math.sqrt(distanceSq(dot.wx, dot.wy, px, py))
                dot.distance = d
                dot.reach = math.max(dot.reach or radius, radius)
                if d > dot.reach + Memory.MARGIN then
                    keep = false
                    tinsert(out.left, dot)
                elseif d <= radius - Memory.INNER then
                    dot.missing = (dot.missing or 0) + 1
                    if dot.missing >= Memory.GONE_SWEEPS then
                        keep = false
                        tinsert(out.gone, dot)
                    end
                end
            end
        end
        if keep then
            tinsert(kept, dot)
        end
    end
    self.dots = kept
    return out
end

-- Remembers a new dot at place with its kind; returns it.
function Memory:add(place, continent, radius, fields)
    local dot = {
        id = self.nextId,
        wx = place.wx,
        wy = place.wy,
        match = place.match,
        continent = continent,
        reach = radius,
        missing = 0,
    }
    self.nextId = self.nextId + 1
    for key, value in pairs(fields or {}) do
        dot[key] = value
    end
    tinsert(self.dots, dot)
    return dot
end

-- The remembered dot nearest (wx, wy) on the continent: dot, distance.
function Memory:nearest(wx, wy, continent)
    local best, bestD = nil, nil
    for _, dot in ipairs(self.dots) do
        if dot.continent == continent then
            local d = math.sqrt(distanceSq(dot.wx, dot.wy, wx, wy))
            if bestD == nil or d < bestD then
                best, bestD = dot, d
            end
        end
    end
    return best, bestD
end

function Memory:clear()
    self.dots = {}
end
