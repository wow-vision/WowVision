local Scan = WowVision.minimapScan
local Presence = Scan.Presence
local distance = Scan.distance

-- The scanner's new core by presence (names secret: Forever, Retail).
-- Three pure parts, tested headless: the model of what the minimap
-- answers (this file), the one world store (this file) and the search
-- (coreSearch.lua); the game glue is coreRound.lua. Plan and reasons:
-- Dev/WowVision/notes/minimap-restructure-analysis-2026-12-17.md.
--
-- The whole search rests on one sentence, measured 2026-11 to 2026-12:
-- a question at a point of the minimap at size s (s times its own size)
-- answers when a dot of the kinds switched on, or a dot shown whatever
-- tracking is on, lies within about HEAR_MIN / s to HEAR_MAX / s
-- full-size units of that point (a dot keeps its size on screen when the
-- minimap grows; Minimap:SetIconScale changes nothing).

local Core = {}
Scan.Core = Core

-- ---- the model ----
local Model = {}
Core.Model = Model

-- Full-size units round a dot's middle within which it answers: 9 for
-- the smallest icons measured (mailbox, quest giver: 18.8 across), 13 to
-- spare over the largest (trainer: 24.8 across).
Model.HEAR_MIN = Presence.HEAR_MIN
Model.HEAR_MAX = Presence.HEAR_MAX
-- Share of HEAR_MIN a silent answer vouches for (an icon a little smaller
-- than the ones measured).
Model.CERTAIN = 0.9
-- The descent's minimap sizes, one a level; the squares halve each level,
-- so a size may at most double the one before (a square's corners stay
-- within its middle's silent reach). The last is the finest: 2 is the
-- largest size the old scan used. 2026-12-17 Stormwind /wv mscan probe:
-- a dot's width times the size was 18.8 at sizes 1, 2, 4 and 8 (the dots
-- keep their size on screen, and the larger sizes answer). A scan ladder
-- on to 8 placed every simulated dot within 0.8 yards instead of 2 to 4,
-- but found no dot more and cost 1 to 3 s a scan (a repeat scan 4 -> 9 s):
-- dropped, the user (2026-12-17): 2 to 3 yards are close enough. Only a
-- size of 12.8 also found a dot this ladder misses (an auctioneer 3 yards
-- from a quest giver): the probe measures 12.8 and 16.
Model.SIZES = { 0.2, 0.4, 0.8, 1.6, 2 }
-- Yards round the player within which a dot does not answer at its own
-- middle (the player's arrow lies on it): 2026-12-16 Booty Bay, dots 0.6
-- to 2.9 yards away never answered there, one 4 yards away did.
Model.ARROW_YARDS = 4
-- Full-size units round the middle the arrow covers at size 1 (2026-12-17
-- Stormwind: a mailbox under it answered from about 6.5 units out). The
-- arrow is taken to keep its size on screen like the dots: at size s it
-- covers ARROW / s (/wv mscan probe can tell).
Model.ARROW = 6.5
-- The size the ring round the arrow is asked at: its points lie ARROW + s
-- units out on screen, within the smallest dot's HEAR_MIN (9) only up to
-- size 2.
Model.RING_SIZE = 2
-- Shares of the view radius: beyond RIM the minimap may pin a far dot to
-- its edge (only the direction is real, 2026-12-14 Stormwind); a known
-- dot further out than JUDGE is not judged missing (the city's minimap
-- drops dots near its edge now and then, 2026-12-14).
Model.RIM_SHARE = 0.9
Model.JUDGE_SHARE = 0.75
-- Walking rounds in a row that must miss a dot of a kind that moves; a
-- scan that misses it removes it at once. A kind that stays put (mailbox,
-- banker, trainer...) is never removed by silence: the minimap hides
-- such dots from some spots (2026-12-15 Booty Bay, floors; 2026-12-17
-- Stormwind, a mailbox silent from 47 yards and once from 29 yards while
-- it answered from 12 to 39), and the user keeps them for the session
-- (2026-12-16, 2026-12-17).
Model.GONE_ROUNDS = 3
-- Yards beyond which a dot of a kind that moves (quest givers, nodes,
-- unsorted) is forgotten (and on another continent).
Model.FORGET = 1500
-- Yards added to both placings' error when telling whether two places of
-- one kind are one dot (the player moves a little between questions).
Model.SLACK = 3
-- Yards a place found by its edges counts as off at least (the halving
-- alone says a fraction of a yard): 2026-12-17 the mailboxes opened lay
-- 0.9 yards from their entries, and a dot placed again 4 to 5 yards from
-- its entry must still be the same dot (Model.sameDot), not a second one.
Model.PLACED_ERR = 1

-- Full-size units a silent answer at this size vouches for.
function Model.emptyReach(size)
    return Model.HEAR_MIN / size * Model.CERTAIN
end

-- Full-size units within which a dot may still answer at this size.
function Model.reach(size)
    return Model.HEAR_MAX / size
end

function Model.finest()
    return Model.SIZES[#Model.SIZES]
end

-- Full-size units across the squares of a level: the first level's
-- squares have every corner within the silent reach of their middle; each
-- level halves them (the sizes double, the finest is capped, so its
-- reach is more than enough).
function Model.side(level)
    local first = 2 * Model.emptyReach(Model.SIZES[1]) / math.sqrt(2)
    return first / 2 ^ (level - 1)
end

-- Full-size units the finest level's heard squares of ONE dot span at
-- most (its whole reach both ways, and a square).
function Model.oneDotSpan()
    return 2 * Model.reach(Model.finest()) + Model.side(#Model.SIZES)
end

-- True for a kind whose places do not move.
function Model.staysPut(category)
    return Presence.staysPut(category)
end

-- True when a dot at this distance (yards) lies under the player's arrow.
function Model.underArrow(yards)
    return yards <= Model.ARROW_YARDS
end

-- True when a known dot's silence in this check counts against it: its
-- kind was asked (how.kinds: category -> true), it lies where the minimap
-- shows it (inside JUDGE of the view, not under the arrow, found the way
-- the player is now: indoors or outdoors, or seen both ways), never a
-- kind that stays put, and not on the small city scale while walking
-- (how.frozen: there the minimap hides parts of a city, 2026-12-14).
-- how: { px, py, viewRadius, kinds, indoors, frozen }.
function Model.judged(dot, how)
    if not (how.kinds[dot.category] or dot.baseline) or how.frozen or Model.staysPut(dot.category) then
        return false
    end
    if (dot.indoors == true) ~= (how.indoors == true) and not dot.seenBoth then
        return false
    end
    local d = distance(dot.wx, dot.wy, how.px, how.py)
    return d <= how.viewRadius * Model.JUDGE_SHARE and not Model.underArrow(d)
end

-- The share of "gone" one judged miss adds (a dot goes at 1).
function Model.missWeight(isScan)
    return isScan and 1 or 1 / Model.GONE_ROUNDS
end

-- True when two places of one kind are one dot. Two dots shown whatever
-- tracking is on (baseline) count as one kind: their kind is the tracking
-- spell's that is on (a quest giver among herbs is called a herb; its
-- spoken game name says what it is), so it changes with the spell.
function Model.sameDot(a, b)
    return (a.category == b.category or (a.baseline and b.baseline)) and distance(a.wx, a.wy, b.wx, b.wy) <= (a.err or 0) + (b.err or 0) + Model.SLACK
end

-- ---- the world store ----
-- Every dot the core knows this session, by world place: { id, wx, wy,
-- err (yards the place may be off), continent, mapId, category, label,
-- flag, text (the game's secret name, only ever spoken), indoors,
-- seenBoth, baseline (shown whatever tracking is on), arrow (placed at the
-- player, under the arrow), scanned (a scan searched round it), misses
-- (share of gone), entry (its list entry, F9) }. The
-- scan and the walking rounds read and write only this; the scanner's
-- list (module.store) mirrors it one entry a dot.
local World = {}
World.__index = World
Core.World = World

function World.new()
    return setmetatable({ dots = {}, nextId = 1 }, World)
end

-- Dots on the continent within radius yards of (px, py) whose kind is in
-- kinds (category -> true; nil: every kind).
function World:within(px, py, continent, radius, kinds)
    local out = {}
    for _, dot in ipairs(self.dots) do
        if dot.continent == continent and (kinds == nil or kinds[dot.category])
            and distance(dot.wx, dot.wy, px, py) <= radius
        then
            tinsert(out, dot)
        end
    end
    return out
end

-- The one identity rule (Model.sameDot), nearest pairs first, each dot
-- and each place once. found: places { wx, wy, err, category, ... }.
-- Returns pairs ({ dot, place }) and the places that match no dot.
function World:match(found, continent)
    local candidates = {}
    for pi, place in ipairs(found) do
        for di, dot in ipairs(self.dots) do
            if dot.continent == continent and Model.sameDot(place, dot) then
                tinsert(candidates, { pi = pi, di = di, d = distance(place.wx, place.wy, dot.wx, dot.wy) })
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
    local placeTaken, dotTaken, pairs_ = {}, {}, {}
    for _, c in ipairs(candidates) do
        if not placeTaken[c.pi] and not dotTaken[c.di] then
            placeTaken[c.pi], dotTaken[c.di] = true, true
            tinsert(pairs_, { dot = self.dots[c.di], place = found[c.pi] })
        end
    end
    local fresh = {}
    for pi, place in ipairs(found) do
        if not placeTaken[pi] then
            tinsert(fresh, place)
        end
    end
    return pairs_, fresh
end

-- A dot found again: the more exact place wins; it counts as seen.
-- Returns true when the dot moved.
function World:seen(dot, place, indoors)
    dot.misses = 0
    if indoors ~= nil and (dot.indoors == true) ~= (indoors == true) then
        dot.seenBoth = true
    end
    -- (A secret name: tested only for being there, never compared.)
    if place.text then
        dot.text = place.text
    end
    if place.err ~= nil and place.err <= dot.err then
        dot.arrow = place.arrow
        local moved = distance(dot.wx, dot.wy, place.wx, place.wy) > 0.05
        dot.wx, dot.wy, dot.err = place.wx, place.wy, place.err
        return moved
    end
    return false
end

-- A new dot from a place.
function World:add(place, continent, mapId, indoors)
    local dot = {
        id = self.nextId,
        wx = place.wx,
        wy = place.wy,
        err = place.err,
        continent = continent,
        mapId = mapId,
        category = place.category,
        label = place.label,
        flag = place.flag,
        text = place.text,
        baseline = place.baseline,
        -- Placed at the player for a dot under the arrow (rough).
        arrow = place.arrow,
        indoors = indoors == true,
        misses = 0,
    }
    self.nextId = self.nextId + 1
    tinsert(self.dots, dot)
    return dot
end

-- A judged miss; true when the dot is gone now (then removed).
function World:miss(dot, weight)
    dot.misses = (dot.misses or 0) + weight
    if dot.misses >= 1 - 1e-6 then
        self:remove(dot)
        return true
    end
    return false
end

function World:remove(dot)
    for i, d in ipairs(self.dots) do
        if d == dot then
            table.remove(self.dots, i)
            return
        end
    end
end

-- Forgets the dots of kinds that move when far or on another continent;
-- returns them. Kinds that stay put stay for the session (user
-- 2026-12-16: nothing beyond a reload).
function World:forget(px, py, continent)
    local kept, gone = {}, {}
    for _, dot in ipairs(self.dots) do
        local far = dot.continent ~= continent or distance(dot.wx, dot.wy, px, py) > Model.FORGET
        if far and not Model.staysPut(dot.category) then
            tinsert(gone, dot)
        else
            tinsert(kept, dot)
        end
    end
    self.dots = kept
    return gone
end

function World:nearest(wx, wy, continent)
    local best, bestD = nil, nil
    for _, dot in ipairs(self.dots) do
        if dot.continent == continent then
            local d = distance(dot.wx, dot.wy, wx, wy)
            if bestD == nil or d < bestD then
                best, bestD = dot, d
            end
        end
    end
    return best, bestD
end

function World:clear()
    self.dots = {}
end
