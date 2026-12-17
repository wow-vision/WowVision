local testRunner = WowVision.testing.testRunner
local Scan = WowVision.minimapScan
local Presence = Scan.Presence
local Memory = Presence.Memory

-- The minimap scanner on secret names (presence.lua). Secrets are faked
-- as tables the test's isSecret knows.

local SECRET = { secret = true }
local function isSecret(value)
    return value == SECRET
end

local function place(wx, wy, match)
    return { wx = wx, wy = wy, match = match or 25 }
end

testRunner:addSuite("MinimapPresence", {
    ["a secret line is one present dot carrying the secret"] = function(t)
        local data = { lines = { { leftText = SECRET, leftColor = { r = 1, g = 0.82, b = 0 } } } }
        local dots, secret = Scan.presenceDots(data, isSecret)
        t:assertTrue(secret)
        t:assertEqual(#dots, 1)
        t:assertEqual(dots[1].name, Scan.PRESENT)
        t:assertTrue(dots[1].text == SECRET)
    end,

    ["a plain read parses as ever, an empty one has no dots"] = function(t)
        local dots, secret = Scan.presenceDots({ lines = { { leftText = "Mailbox", leftColor = { r = 1, g = 0.82, b = 0 } } } }, isSecret)
        t:assertFalse(secret)
        t:assertEqual(dots[1].name, "Mailbox")
        dots, secret = Scan.presenceDots({ lines = {} }, isSecret)
        t:assertEqual(#dots, 0)
        t:assertFalse(secret)
        dots = Scan.presenceDots(nil, isSecret)
        t:assertEqual(#dots, 0)
    end,

    ["a patch is one dot until clearly larger than the largest dot"] = function(t)
        -- Half size, every 16 units: a mailbox lit 4 to 9 points, a trainer
        -- 8 to 10, a repair group 30 to 36 (2026-12-14).
        local one = Presence.expectedCells(0.5, 16)
        t:assertTrue(one > 10 and one < 15)
        t:assertEqual(Presence.dotsInPatch({ size = 9 }, 0.5, 16), 1)
        t:assertEqual(Presence.dotsInPatch({ size = 10 }, 0.5, 16), 1)
        t:assertEqual(Presence.dotsInPatch({ size = 36 }, 0.5, 16), 3)
        -- By length on the half-size sweep (cells of 16): one dot spans at
        -- most two cells' distance, three in a row (Booty Bay) four.
        t:assertEqual(Presence.dotsInPatch({ size = 6, minX = 0, maxX = 2, minY = 0, maxY = 1 }, 0.5, 16), 1)
        t:assertEqual(Presence.dotsInPatch({ size = 8, minX = 0, maxX = 3, minY = 0, maxY = 1 }, 0.5, 16), 2)
        t:assertEqual(Presence.dotsInPatch({ size = 9, minX = 0, maxX = 4, minY = 0, maxY = 1 }, 0.5, 16), 3)
        -- The walking sweep (third size, cells of 24): a lone dot spans two.
        t:assertEqual(Presence.dotsInPatch({ size = 5, minX = 0, maxX = 2, minY = 0, maxY = 2 }, 1 / 3, 24), 1)
        -- The same dot lights about as many cells of the third-size sweep.
        local third = Presence.expectedCells(1 / 3, 24)
        t:assertTrue(math.abs(third - one) < 1)
    end,

    ["party members' places are skipped"] = function(t)
        local party = { { wx = 100, wy = 100 } }
        t:assertTrue(Presence.nearAny(105, 100, party, 12))
        t:assertFalse(Presence.nearAny(120, 100, party, 12))
        t:assertFalse(Presence.nearAny(0, 0, nil, 12))
    end,

    ["a place of another kind beside a remembered dot is new"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233, { category = "mailboxes" })
        local p = place(5, 0)
        p.category = "repair"
        local r = m:update({ p }, 0, 0, 1, 233)
        t:assertEqual(#r.new, 1)
        p = place(5, 0)
        p.category = "mailboxes"
        r = m:update({ p }, 0, 0, 1, 233)
        t:assertEqual(#r.matched, 1)
    end,

    ["a rough dot placed again moves and is no longer rough"] = function(t)
        local m = Memory.new()
        m:add(place(100, 0), 1, 233, { category = "mailboxes", entryId = 7, rough = true })
        m:add(place(30, 0), 1, 233, { category = "repair", entryId = 8 })
        m:moveEntry(7, 85, 2)
        local dot = m:nearest(85, 2, 1, "mailboxes")
        t:assertEqual(dot.wx, 85)
        t:assertEqual(dot.wy, 2)
        t:assertNil(dot.rough)
        -- nil touches nothing
        m:moveEntry(nil, 0, 0)
        t:assertEqual(m:nearest(30, 0, 1, "repair").wx, 30)
    end,

    ["the lists find an entry by id"] = function(t)
        local store = Scan.Store.new()
        local a = store:upsert({ name = "Mailbox", category = "mailboxes", continent = 1, wx = 0, wy = 0 }, 5)
        local b = store:upsert({ name = "Mailbox", category = "mailboxes", continent = 1, wx = 100, wy = 0 }, 5)
        t:assertTrue(store:byId(b.id) == b)
        t:assertTrue(store:byId(a.id) == a)
        t:assertNil(store:byId(99))
        t:assertNil(store:byId(nil))
    end,

    ["the lists never hand a held entry to another dot"] = function(t)
        local store = Scan.Store.new()
        local held = store:upsert({ name = "Mailbox", category = "mailboxes", continent = 1, wx = 0, wy = 0 }, 20)
        -- 18 yards on, the entry held by the dot met again this round:
        -- a second mailbox, its own entry; the held one stays put.
        local other, isNew = store:upsert({ name = "Mailbox", category = "mailboxes", continent = 1, wx = 18, wy = 0 }, 20, { [held.id] = true })
        t:assertTrue(isNew)
        t:assertTrue(other ~= held)
        t:assertEqual(held.wx, 0)
        -- Not held: the nearest entry in reach is the one.
        local far = store:upsert({ name = "Mailbox", category = "mailboxes", continent = 1, wx = 40, wy = 0 }, 20)
        local again = store:upsert({ name = "Mailbox", category = "mailboxes", continent = 1, wx = 30, wy = 0 }, 20)
        t:assertTrue(again == far)
        t:assertEqual(other.wx, 18)
    end,

    ["nearest can look at one kind only"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233, { category = "mailboxes" })
        m:add(place(50, 0), 1, 233, { category = "repair" })
        local dot = m:nearest(10, 0, 1, "repair")
        t:assertEqual(dot.category, "repair")
        t:assertEqual(m:nearest(10, 0, 1).category, "mailboxes")
    end,

    ["a new place is new, the same place next sweep is known"] = function(t)
        local m = Memory.new()
        local r = m:update({ place(50, 0) }, 0, 0, 1, 233)
        t:assertEqual(#r.new, 1)
        m:add(r.new[1], 1, 233, { category = "spell:1" })
        r = m:update({ place(58, 4) }, 5, 0, 1, 233)
        t:assertEqual(#r.new, 0)
        t:assertEqual(#r.matched, 1)
        t:assertEqual(m.dots[1].wx, 58)
    end,

    ["two dots close together each keep their own, closest pairs first"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233)
        m:add(place(30, 0), 1, 233)
        local r = m:update({ place(28, 0), place(2, 0) }, 0, 0, 1, 233)
        t:assertEqual(#r.matched, 2)
        t:assertEqual(#r.new, 0)
        t:assertEqual(m.dots[1].wx, 2)
        t:assertEqual(m.dots[2].wx, 28)
    end,

    ["a third dot beside two known ones is new"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233)
        m:add(place(30, 0), 1, 233)
        local r = m:update({ place(0, 0), place(30, 0), place(15, 0) }, 0, 0, 1, 233)
        t:assertEqual(#r.new, 1)
        t:assertEqual(r.new[1].wx, 15)
    end,

    ["a dot well in view missing three sweeps is gone, not before"] = function(t)
        local m = Memory.new()
        m:add(place(100, 0), 1, 233)
        t:assertEqual(#m:update({}, 0, 0, 1, 233).gone, 0)
        t:assertEqual(#m:update({}, 0, 0, 1, 233).gone, 0)
        local r = m:update({}, 0, 0, 1, 233)
        t:assertEqual(#r.gone, 1)
        t:assertEqual(#m.dots, 0)
    end,

    ["a kind that stays put goes gone only near the player"] = function(t)
        local m = Memory.new()
        m:add(place(100, 0), 1, 233, { category = "auctioneer" })
        m:add(place(30, 0), 1, 233, { category = "banker" })
        m:add(place(-100, 0), 1, 233, { category = "questGiver" })
        m:update({}, 0, 0, 1, 233)
        m:update({}, 0, 0, 1, 233)
        local r = m:update({}, 0, 0, 1, 233)
        t:assertEqual(#r.gone, 2)
        t:assertEqual(#m.dots, 1)
        t:assertEqual(m.dots[1].category, "auctioneer")
        t:assertEqual(m.dots[1].missing, 0)
    end,

    ["a dot under the player's arrow is not judged missing"] = function(t)
        local m = Memory.new()
        m:add(place(2, 0), 1, 233, { category = "questGiver" })
        m:update({}, 0, 0, 1, 233)
        m:update({}, 0, 0, 1, 233)
        t:assertEqual(#m:update({}, 0, 0, 1, 233).gone, 0)
        t:assertEqual(m.dots[1].missing, 0)
    end,

    ["the ring beside the arrow finds a dot under it by kind, not one a place explains"] = function(t)
        local banker = { category = "banker" }
        local mailbox = { category = "mailboxes" }
        local function run(placed)
            local on, none = {}, false
            return Presence.underArrow({
                none = function()
                    none, on = true, {}
                end,
                all = function()
                    none, on = false, { [banker] = true, [mailbox] = true }
                end,
                switch = function(g)
                    none, on = false, {}
                    for _, pass in ipairs(g) do
                        on[pass] = true
                    end
                end,
                kinds = { banker, mailbox },
                -- A banker under the arrow: every ring point hears it.
                ask = function()
                    return (not none and on[banker]) and { { name = "x" } } or {}
                end,
                placed = placed,
                ignore = {},
            })
        end
        local out = run({})
        t:assertEqual(#out.kinds, 1)
        t:assertEqual(out.kinds[1], banker)
        t:assertEqual(out.heardAll, 8)
        -- A banker place found beside the arrow explains it.
        out = run({ { x = 5, y = 0, category = "banker" } })
        t:assertEqual(#out.kinds, 0)
    end,

    ["a lone dot is placed by its edges, two close dots are left to the sweep"] = function(t)
        local scale = 0.8
        local function oracle(dots, half)
            return function(x, y)
                for _, d in ipairs(dots) do
                    -- a square icon answering half units each way
                    if math.abs(x - d[1]) <= half and math.abs(y - d[2]) <= half then
                        return true
                    end
                end
                return false
            end
        end
        local half = Presence.HEAR_MAX / scale
        local x, y, n = Presence.edgePlace(oracle({ { 30, -20 } }, half), 22, -12, scale)
        t:assertTrue(x ~= nil)
        t:assertTrue(math.abs(x - 30) <= 0.5 and math.abs(y + 20) <= 0.5)
        t:assertTrue(n <= 50)
        -- Two dots side by side 11 units apart pass the width bound but are
        -- wider than high: swept instead.
        x = Presence.edgePlace(oracle({ { 30, -20 }, { 41, -20 } }, half), 35, -20, scale)
        t:assertNil(x)
        -- A neighbour 30 units off: swept instead.
        x, y, n = Presence.edgePlace(oracle({ { 30, -20 }, { 60, -20 } }, half), 22, -12, scale)
        t:assertNil(x)
        t:assertTrue(n <= 8)
    end,

    ["which kinds stay put"] = function(t)
        t:assertTrue(Presence.staysPut("mailboxes"))
        t:assertTrue(Presence.staysPut("banker"))
        t:assertTrue(Presence.staysPut("classTrainers"))
        t:assertFalse(Presence.staysPut("questGiver"))
        t:assertFalse(Presence.staysPut("unsorted"))
        t:assertFalse(Presence.staysPut("spell:2383"))
        t:assertFalse(Presence.staysPut(nil))
    end,

    ["a gone dot is handed back the same, for the goal check taken before"] = function(t)
        local m = Memory.new()
        m:add(place(100, 0), 1, 233, { category = "spell:2383" })
        m:add(place(-100, 0), 1, 233, { category = "spell:2383" })
        local led = m:nearest(100, 0, 1)
        t:assertEqual(#m:update({ place(-100, 0) }, 0, 0, 1, 233).gone, 0)
        t:assertEqual(#m:update({ place(-100, 0) }, 0, 0, 1, 233).gone, 0)
        local r = m:update({ place(-100, 0) }, 0, 0, 1, 233)
        t:assertEqual(#r.gone, 1)
        t:assertTrue(r.gone[1] == led)
        -- The update dropped it: asked now, the goal would be another dot.
        t:assertFalse(m:nearest(100, 0, 1) == led)
    end,

    ["kinds are checked in halves, their filters on together"] = function(t)
        local a, b = Presence.halves({ 1, 2, 3, 4, 5 })
        t:assertEqual(#a, 3)
        t:assertEqual(#b, 2)
        t:assertEqual(b[1], 4)
        a, b = Presence.halves({ 1 })
        t:assertEqual(#a, 1)
        t:assertEqual(#b, 0)
        local passes = { { baseline = true }, { on = { [3] = true } }, { on = { [7] = true } } }
        local later = Presence.laterPasses(passes)
        t:assertEqual(#later, 2)
        local on = Presence.filtersOn(later)
        t:assertTrue(on[3])
        t:assertTrue(on[7])
        t:assertEqual(on[1], nil)
    end,

    ["a guidance's goal is its last waypoint"] = function(t)
        t:assertEqual(Presence.pathGoal(nil), nil)
        t:assertEqual(Presence.pathGoal({}), nil)
        local x, y = Presence.pathGoal({ { x = 1, y = 2 }, { x = 30, y = 40 } })
        t:assertEqual(x, 30)
        t:assertEqual(y, 40)
    end,

    ["a dot found indoors is not judged by rounds outdoors"] = function(t)
        local m = Memory.new()
        m:add(place(100, 0), 1, 233, { indoors = true })
        for _ = 1, 4 do
            t:assertEqual(#m:update({}, 0, 0, 1, 233, { indoors = false }).gone, 0)
        end
        t:assertEqual(#m:placedWithin(0, 0, 1, 233, nil, false), 0)
        m.dots[1].category = "bank"
        t:assertEqual(#m:placedWithin(0, 0, 1, 233, "bank", true), 1)
        t:assertEqual(#m:placedWithin(0, 0, 1, 233, "bank", false), 0)
        t:assertEqual(#m.dots, 1)
    end,

    ["found again in between resets the count"] = function(t)
        local m = Memory.new()
        m:add(place(100, 0), 1, 233)
        m:update({}, 0, 0, 1, 233)
        m:update({}, 0, 0, 1, 233)
        m:update({ place(100, 0) }, 0, 0, 1, 233)
        m:update({}, 0, 0, 1, 233)
        t:assertEqual(#m:update({}, 0, 0, 1, 233).gone, 0)
    end,

    ["near the rim a missing dot is neither gone nor left"] = function(t)
        local m = Memory.new()
        m:add(place(225, 0), 1, 233)
        for _ = 1, 5 do
            local r = m:update({}, 0, 0, 1, 233)
            t:assertEqual(#r.gone + #r.left, 0)
        end
    end,

    ["a smaller view radius in a city does not forget a dot"] = function(t)
        local m = Memory.new()
        m:add(place(200, 0), 1, 233)
        for _ = 1, 5 do
            local r = m:update({}, 0, 0, 1, 150)
            t:assertEqual(#r.gone + #r.left, 0)
        end
    end,

    ["a dot walked away from stays known and is found again"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233)
        for _ = 1, 5 do
            local r = m:update({}, 270, 0, 1, 233)
            t:assertEqual(#r.left + #r.gone, 0)
        end
        local r = m:update({ place(0, 0) }, 100, 0, 1, 233)
        t:assertEqual(#r.new, 0)
        t:assertEqual(#r.matched, 1)
    end,

    ["a known dot back in view and missing is gone"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233)
        m:update({}, 400, 0, 1, 233)
        m:update({}, 50, 0, 1, 233)
        m:update({}, 50, 0, 1, 233)
        t:assertEqual(#m:update({}, 50, 0, 1, 233).gone, 1)
    end,

    ["a dot far beyond the zone is forgotten"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233)
        local r = m:update({}, 1600, 0, 1, 233)
        t:assertEqual(#r.left, 1)
        t:assertEqual(#m.dots, 0)
    end,

    ["another continent leaves every dot"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233)
        local r = m:update({}, 0, 0, 2, 233)
        t:assertEqual(#r.left, 1)
        t:assertEqual(#m.dots, 0)
    end,

    ["nearest finds the closest remembered dot"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233, { name = "a" })
        m:add(place(50, 0), 1, 233, { name = "b" })
        local dot, d = m:nearest(40, 0, 1)
        t:assertEqual(dot.name, "b")
        t:assertEqual(d, 10)
        t:assertNil((m:nearest(0, 0, 2)))
    end,

    ["a place at the rim is left out, the dot counts once inside"] = function(t)
        local m = Memory.new()
        -- 171 yards south-west of the player (radius 150): a rim place.
        local r = m:update({ place(-121, 121) }, 0, 0, 1, 150)
        t:assertEqual(#r.new, 0)
        t:assertEqual(#r.rim, 1)
        t:assertEqual(#m.dots, 0)
        -- Walked closer, it shows inside: new.
        r = m:update({ place(-121, 121) }, -50, 50, 1, 150)
        t:assertEqual(#r.new, 1)
        t:assertEqual(#r.rim, 0)
    end,

    ["a dot leaving view and drawn at the rim keeps its real place"] = function(t)
        local m = Memory.new()
        m:add(place(0, 130), 1, 150)
        local r = m:update({ place(0, 140) }, 0, 0, 1, 150)
        t:assertEqual(#r.rim, 1)
        t:assertEqual(#r.new, 0)
        t:assertEqual(#r.gone + #r.left, 0)
        t:assertEqual(m.dots[1].wy, 130)
    end,

    ["the descent finds every dot, the smallest too, near the rim as well"] = function(t)
        -- A model minimap of radius 100: a point at scale s hears a dot
        -- within hear / s units (hear 9, the smallest measured).
        local worst = 0
        for x = -100, 100, 7 do
            for y = -100, 100, 7 do
                if x * x + y * y <= 100 * 100 then
                    local spots = Presence.descend(100, nil, function(_, scale, px, py)
                        return Scan.distance(px, py, x, y) <= Presence.HEAR_MIN / scale
                    end)
                    local best = math.huge
                    for _, s in ipairs(spots) do
                        best = math.min(best, Scan.distance(s.x, s.y, x, y))
                    end
                    worst = math.max(worst, best)
                end
            end
        end
        -- Every dot has a spot within the last level's reach of it.
        t:assertTrue(worst <= Presence.HEAR_MIN / 0.8)
    end,

    ["the descent asks far fewer points than a sweep, and none of a known empty minimap"] = function(t)
        local function hearsAt(dots)
            return function(_, scale, px, py)
                for _, d in ipairs(dots) do
                    if Scan.distance(px, py, d.x, d.y) <= 11 / scale then
                        return true
                    end
                end
                return false
            end
        end
        local spots, asked = Presence.descend(100, nil, hearsAt({ { x = 40, y = -30 } }))
        t:assertTrue(#spots > 0)
        t:assertTrue(asked < 80)
        -- Nothing there and no dot to ignore: every square answers empty
        -- on the first level, nothing more is asked.
        local empty
        spots, empty = Presence.descend(100, nil, hearsAt({}))
        t:assertEqual(#spots, 0)
        t:assertTrue(empty < 30)
        -- Remembered empty: nothing asked.
        local skipped
        spots, asked, skipped = Presence.descend(100, nil, hearsAt({ { x = 40, y = -30 } }), {
            knownEmpty = function()
                return true
            end,
        })
        t:assertEqual(asked, 0)
        t:assertEqual(#spots, 0)
        t:assertTrue(skipped > 0)
    end,

    ["the descent leaves out a dot to ignore and finds one beside it"] = function(t)
        local dots = { { x = 0, y = 50 }, { x = 0, y = -50 } }
        local function hears(_, scale, px, py)
            for _, d in ipairs(dots) do
                if Scan.distance(px, py, d.x, d.y) <= 11 / scale then
                    return true
                end
            end
            return false
        end
        local spots = Presence.descend(100, { { x = 0, y = 50 } }, hears)
        t:assertTrue(#spots > 0)
        for _, s in ipairs(spots) do
            t:assertTrue(Scan.distance(s.x, s.y, 0, -50) <= 17)
        end
        -- Every empty answer is passed on, with its reach.
        local recorded = 0
        Presence.descend(100, { { x = 0, y = 50 } }, hears, {
            onEmpty = function(_, _, reach)
                t:assertTrue(reach > 0)
                recorded = recorded + 1
            end,
        })
        t:assertTrue(recorded > 0)
    end,

    ["a square is covered only when all of it lies in empty answers"] = function(t)
        local cell = { x = 0, y = 0, size = 20 }
        t:assertFalse(Presence.squareCovered(cell, {}))
        t:assertTrue(Presence.squareCovered(cell, { { x = 0, y = 0, r = 15 } }))
        t:assertFalse(Presence.squareCovered(cell, { { x = 0, y = 0, r = 13 } }))
        t:assertTrue(Presence.squareCovered(cell, { { x = -10, y = 0, r = 15 }, { x = 10, y = 0, r = 15 } }))
        local near = Presence.nearSpots({ { x = 10, y = 10 } }, 20)
        t:assertTrue(near(20, 20))
        t:assertFalse(near(40, 40))
    end,

    ["empty answers are trusted for ten seconds, per key"] = function(t)
        local m = Presence.EmptyMemory.new()
        m:record("a", 100, 100, 60, 0)
        t:assertTrue(m:covers("a", { { 120, 100 }, { 100, 150 } }, 5))
        t:assertFalse(m:covers("a", { { 120, 100 }, { 100, 170 } }, 5))
        t:assertFalse(m:covers("b", { { 120, 100 } }, 5))
        t:assertFalse(m:covers("a", { { 120, 100 } }, 11))
        m:record("a", 220, 100, 70, 4)
        -- A point in the second disc only, across a grid border.
        t:assertTrue(m:covers("a", { { 120, 100 }, { 270, 100 } }, 8))
        m:prune(12)
        t:assertFalse(m:covers("a", { { 120, 100 } }, 12))
        t:assertTrue(m:covers("a", { { 270, 100 } }, 12))
        m:prune(12, { b = true })
        t:assertFalse(m:covers("a", { { 270, 100 } }, 12))
    end,

    ["places are sorted by asking at them with half the kinds on"] = function(t)
        local A, B, C, D = { category = "a" }, { category = "b" }, { category = "c" }, { category = "d" }
        local on = {}
        local switches, asks = 0, 0
        local function switch(group)
            switches = switches + 1
            on = {}
            for _, pass in ipairs(group) do
                on[pass] = true
            end
        end
        local function ask(cand)
            asks = asks + 1
            for _, pass in ipairs(cand.kinds) do
                if on[pass] then
                    return { { name = Scan.PRESENT, text = cand.name } }
                end
            end
            return {}
        end
        local one = { name = "one", kinds = { B } }
        local two = { name = "two", kinds = { D } }
        local both = { name = "both", kinds = { A, C } }
        local off = { name = "off", kinds = {} }
        local items = { { cand = one }, { cand = two }, { cand = both }, { cand = off } }
        local sorted, lost = Presence.sortByKind({ A, B, C, D }, items, switch, ask)
        local got = {}
        for _, s in ipairs(sorted) do
            got[s.cand.name .. ":" .. s.pass.category] = true
            t:assertTrue(#s.dots > 0)
        end
        t:assertTrue(got["one:b"])
        t:assertTrue(got["two:d"])
        t:assertTrue(got["both:a"])
        t:assertTrue(got["both:c"])
        t:assertEqual(#sorted, 4)
        t:assertEqual(#lost, 1)
        t:assertTrue(lost[1].cand == off)
        t:assertEqual(#lost[1].group, 4)
        -- Many kinds, a few places: far fewer questions and switches than
        -- every kind at every place (16 kinds, 3 places: 48 and 16; 19 and
        -- 12 measured).
        local many = {}
        for i = 1, 16 do
            many[i] = { category = "k" .. i }
        end
        asks, switches = 0, 0
        items = {
            { cand = { name = "x", kinds = { many[3] } } },
            { cand = { name = "y", kinds = { many[11] } } },
            { cand = { name = "z", kinds = { many[11] } } },
        }
        sorted, lost = Presence.sortByKind(many, items, switch, ask)
        t:assertEqual(#sorted, 3)
        t:assertEqual(#lost, 0)
        t:assertTrue(asks < 25)
        t:assertTrue(switches < 16)
    end,

    ["kinds found near before are split from the rest"] = function(t)
        local A, B, C = { category = "a" }, { category = "b" }, { category = "c" }
        local a, b = Presence.splitKinds({ A, B, C }, function(pass)
            return pass == C
        end)
        t:assertEqual(#a, 1)
        t:assertTrue(a[1] == C)
        t:assertEqual(#b, 2)
        a, b = Presence.splitKinds({ A, B, C }, function()
            return true
        end)
        t:assertEqual(#a, 2)
        t:assertEqual(#b, 1)
        -- One kind: no questions to sort, the place's own read kept.
        local asked = 0
        local sorted = Presence.sortByKind({ A }, { { cand = {}, dots = { { name = Scan.PRESENT } } } }, function() end, function()
            asked = asked + 1
            return {}
        end)
        t:assertEqual(#sorted, 1)
        t:assertEqual(asked, 0)
    end,

    ["offsets near a dot to ignore are found"] = function(t)
        local ignore = { { x = 10, y = 0 } }
        t:assertTrue(Presence.nearAnyOffset(15, 0, ignore, 6))
        t:assertFalse(Presence.nearAnyOffset(30, 0, ignore, 6))
        t:assertFalse(Presence.nearAnyOffset(0, 0, nil, 6))
    end,

    ["a dot of a kind the round did not ask about is never missing"] = function(t)
        local m = Memory.new()
        m:add(place(50, 0), 1, 233, { category = "repair" })
        for _ = 1, 5 do
            local r = m:update({}, 0, 0, 1, 233, { judged = { classTrainers = true } })
            t:assertEqual(#r.gone, 0)
        end
        t:assertEqual(#m:update({}, 0, 0, 1, 233, { judged = { repair = true } }).gone, 0)
        t:assertEqual(#m:update({}, 0, 0, 1, 233, { judged = { repair = true } }).gone, 0)
        t:assertEqual(#m:update({}, 0, 0, 1, 233, { judged = { repair = true } }).gone, 1)
    end,

    ["a frozen round counts nothing missing"] = function(t)
        local m = Memory.new()
        m:add(place(50, 0), 1, 150)
        for _ = 1, 5 do
            t:assertEqual(#m:update({}, 0, 0, 1, 150, { frozen = true }).gone, 0)
        end
        t:assertEqual(#m.dots, 1)
    end,

    ["a dot near the rim is not judged"] = function(t)
        local m = Memory.new()
        m:add(place(200, 0), 1, 233)
        for _ = 1, 5 do
            t:assertEqual(#m:update({}, 0, 0, 1, 233).gone, 0)
        end
    end,

    ["a dot shown whatever tracking is on takes over the dot at its spot"] = function(t)
        local m = Memory.new()
        m:add(place(50, 0), 1, 233, { category = "mailboxes", name = "Mailbox" })
        local p = place(52, 0)
        p.category, p.label, p.baseline = "unsorted", "Unsorted", true
        local r = m:update({ p }, 0, 0, 1, 233)
        t:assertEqual(#r.new, 0)
        t:assertEqual(#r.recategorized, 1)
        t:assertEqual(m.dots[1].category, "unsorted")
        t:assertEqual(m.dots[1].name, "Unsorted")
    end,

    ["the store forgets an entry by id"] = function(t)
        local store = Scan.Store.new()
        local a = store:upsert({ name = "Mailbox", category = "mailboxes", wx = 0, wy = 0, continent = 1 }, 15)
        store:upsert({ name = "Mailbox", category = "mailboxes", wx = 100, wy = 0, continent = 1 }, 15)
        store:remove(a.id)
        store:remove(nil)
        t:assertEqual(#store.entries, 1)
        t:assertEqual(store.entries[1].wx, 100)
    end,

    ["a patch that is only a dot to ignore is that dot, one reaching further holds another"] = function(t)
        local function patch(x0, x1)
            local cells = {}
            for ix = x0, x1 do
                for iy = -1, 1 do
                    tinsert(cells, { ix = ix, iy = iy, n = 1 })
                end
            end
            return { cells = cells }
        end
        local ignore = { { x = 2, y = 0 } }
        -- Half size, every 16 units: one dot answers within 26 units.
        local inside, more = Presence.ignoredIn(patch(-1, 1), 16, ignore, 26)
        t:assertEqual(#inside, 1)
        t:assertFalse(more)
        inside, more = Presence.ignoredIn(patch(-1, 4), 16, ignore, 26)
        t:assertEqual(#inside, 1)
        t:assertTrue(more)
        inside, more = Presence.ignoredIn(patch(6, 8), 16, ignore, 26)
        t:assertEqual(#inside, 0)
        t:assertFalse(more)
    end,

    ["the spot at a dot to ignore is dropped, the other dot stays"] = function(t)
        local spots = Presence.withoutIgnored({ { 0, 0 }, { 40, 0 } }, { { x = 3, y = 0 } }, 13)
        t:assertEqual(#spots, 1)
        t:assertEqual(spots[1][1], 40)
        t:assertEqual(#Presence.withoutIgnored({ { 0, 0 }, { 40, 0 } }, { { x = 200, y = 0 } }, 13), 2)
    end,

    ["the margin round a dot to ignore grows with the scale"] = function(t)
        -- More than the dot answers at every scale, and a tenth of the
        -- minimap more at a tenth of its size than at full size.
        for _, scale in ipairs({ 0.1, 0.2, 0.4, 0.8, 1 }) do
            t:assertTrue(Presence.ignoreRadius(scale) > Presence.HEAR_MAX / scale + 2)
        end
        t:assertEqual(Presence.ignoreRadius(0.1), Presence.ignoreRadius(1) * 10)
    end,

    ["a place is asked at its point, then round it"] = function(t)
        -- One dot 5 units east of the point, answering 4 units round.
        local asked = {}
        local function ask(x, y)
            tinsert(asked, x .. " " .. y)
            return (x - 5) ^ 2 + y ^ 2 <= 16 and { { name = Scan.PRESENT } } or {}
        end
        t:assertEqual(#Presence.askAround(ask, 0, 0), 1)
        t:assertEqual(#asked, 2)
        t:assertEqual(asked[2], Presence.PLACE_RING .. " 0")
        asked = {}
        t:assertEqual(#Presence.askAround(ask, 5, 0), 1)
        t:assertEqual(#asked, 1)
        asked = {}
        t:assertEqual(#Presence.askAround(ask, -40, 0), 0)
        t:assertEqual(#asked, 5)
    end,

    ["a scan's gone entry leaves the walking memory too"] = function(t)
        local m = Memory.new()
        m:add(place(50, 0), 1, 233, { category = "mailboxes", entryId = 7 })
        m:add(place(90, 0), 1, 233, { category = "mailboxes", entryId = 8 })
        m:forgetEntry(7)
        m:forgetEntry(nil)
        t:assertEqual(#m.dots, 1)
        t:assertEqual(m.dots[1].entryId, 8)
    end,

    ["the walking memory describes each dot, nearest first"] = function(t)
        local m = Memory.new()
        m:add(place(100, 0), 1, 233, { category = "mailboxes", name = "Mailbox", entryId = 1 })
        m:add(place(0, 150), 1, 233, { category = "repair", name = "Repair" })
        m:add(place(30, 0), 2, 233, { category = "repair", name = "Far away" })
        local lines = m:describe(0, 0, 1)
        t:assertEqual(#lines, 3)
        t:assertTrue(lines[1]:find("Mailbox: 100 yd north", 1, true) ~= nil)
        t:assertTrue(lines[2]:find("Repair: 150 yd west", 1, true) ~= nil)
        t:assertTrue(lines[2]:find("no list entry", 1, true) ~= nil)
        t:assertTrue(lines[3]:find("elsewhere", 1, true) ~= nil)
    end,

    ["a scan by place drops what it did not find in range, not elsewhere"] = function(t)
        local store = Scan.Store.new()
        local a = store:upsert({ name = "Mailbox", category = "mailboxes", wx = 50, wy = 0, continent = 1 }, 15)
        store:upsert({ name = "Mailbox", category = "mailboxes", wx = 90, wy = 0, continent = 1 }, 15)
        store:upsert({ name = "Mailbox", category = "mailboxes", wx = 500, wy = 0, continent = 1 }, 15)
        store:upsert({ name = "Mailbox", category = "mailboxes", wx = 50, wy = 0, continent = 2 }, 15)
        local dropped = store:dropExcept({ [a.id] = true }, 0, 0, 1, 200)
        t:assertEqual(#dropped, 1)
        t:assertEqual(dropped[1].wx, 90)
        t:assertEqual(#store.entries, 3)
    end,

    ["a scan does not judge an entry under the player's arrow"] = function(t)
        local store = Scan.Store.new()
        local stay = { staysPut = Presence.staysPut, near = 50, scans = 2, under = 4 }
        local mailbox = store:upsert({ name = "Mailbox", category = "mailboxes", wx = 1, wy = 0, continent = 1 }, 15)
        store:upsert({ name = "Quest", category = "questGiver", wx = 0, wy = 2, continent = 1 }, 15)
        t:assertEqual(#store:dropExcept({}, 0, 0, 1, 200, false, stay), 0)
        t:assertEqual(#store:dropExcept({}, 0, 0, 1, 200, false, stay), 0)
        t:assertEqual(mailbox.missed, nil)
    end,

    ["a scan drops a kind that stays put only near, after two scans missing it"] = function(t)
        local store = Scan.Store.new()
        local stay = { staysPut = Presence.staysPut, near = 50, scans = 2 }
        local near = store:upsert({ name = "Banker", category = "banker", wx = 30, wy = 0, continent = 1 }, 15)
        store:upsert({ name = "Auctioneer", category = "auctioneer", wx = 120, wy = 0, continent = 1 }, 15)
        store:upsert({ name = "Quest", category = "questGiver", wx = 0, wy = 120, continent = 1 }, 15)
        local dropped = store:dropExcept({}, 0, 0, 1, 200, false, stay)
        t:assertEqual(#dropped, 1)
        t:assertEqual(dropped[1].name, "Quest")
        t:assertEqual(near.missed, 1)
        -- Found again: the count starts over.
        store:dropExcept({ [near.id] = true }, 0, 0, 1, 200, false, stay)
        t:assertEqual(near.missed, nil)
        store:dropExcept({}, 0, 0, 1, 200, false, stay)
        dropped = store:dropExcept({}, 0, 0, 1, 200, false, stay)
        t:assertEqual(#dropped, 1)
        t:assertEqual(dropped[1].name, "Banker")
        t:assertEqual(#store.entries, 1)
        t:assertEqual(store.entries[1].name, "Auctioneer")
    end,

    ["a scan by place judges only entries found indoors or outdoors as it runs"] = function(t)
        local store = Scan.Store.new()
        store:upsert({ name = "Innkeeper", category = "innkeeper", wx = 50, wy = 0, continent = 1, indoors = true }, 15)
        store:upsert({ name = "Mailbox", category = "mailboxes", wx = 90, wy = 0, continent = 1 }, 15)
        local dropped = store:dropExcept({}, 0, 0, 1, 200, false)
        t:assertEqual(#dropped, 1)
        t:assertEqual(dropped[1].name, "Mailbox")
        dropped = store:dropExcept({}, 0, 0, 1, 200, true)
        t:assertEqual(#dropped, 1)
        t:assertEqual(dropped[1].name, "Innkeeper")
        t:assertEqual(#store.entries, 0)
    end,

    ["an entry found indoors and outdoors is judged both ways"] = function(t)
        local store = Scan.Store.new()
        local e = store:upsert({ name = "Quest", category = "unsorted", wx = 50, wy = 0, continent = 1, indoors = false }, 15)
        t:assertEqual(e.seenBoth, nil)
        store:upsert({ name = "Quest", category = "unsorted", wx = 52, wy = 0, continent = 1, indoors = true }, 15)
        t:assertEqual(e.seenBoth, true)
        t:assertEqual(e.indoors, true)
        -- Found the same way again: still seen both ways.
        store:upsert({ name = "Quest", category = "unsorted", wx = 52, wy = 0, continent = 1, indoors = true }, 15)
        t:assertEqual(e.seenBoth, true)
        local dropped = store:dropExcept({}, 0, 0, 1, 200, false)
        t:assertEqual(#dropped, 1)
        -- The walking memory knows it outdoors too.
        local memory = Presence.Memory.new()
        memory:add({ wx = 50, wy = 0 }, 1, 233, { category = "unsorted", indoors = true, seenBoth = true })
        memory:add({ wx = 80, wy = 0 }, 1, 233, { category = "unsorted", indoors = true })
        t:assertEqual(#memory:placedWithin(0, 0, 1, 200, "unsorted", false), 1)
    end,

    ["on arrival the soft target names an entry known by place"] = function(t)
        local candidates = {
            { name = "Guard", unit = "nameplate1", minRange = 5, maxRange = 8 },
            { name = "Innkeeper Allison", unit = "softinteract" },
        }
        t:assertEqual(Scan.pickArrivalName("Innkeeper", candidates, 10), "Innkeeper Allison")
    end,

    ["without a soft target only one clearly closest NPC names it"] = function(t)
        local close = { name = "Allison", unit = "nameplate1", minRange = 0, maxRange = 5 }
        local farther = { name = "Guard", unit = "nameplate2", minRange = 8, maxRange = 10 }
        local alsoClose = { name = "Child", unit = "nameplate3", minRange = 0, maxRange = 5 }
        local far = { name = "Banker", unit = "nameplate4", minRange = 20, maxRange = 25 }
        t:assertEqual(Scan.pickArrivalName("Innkeeper", { farther, close, far }, 10), "Allison")
        local name, reason = Scan.pickArrivalName("Innkeeper", { close, alsoClose }, 10)
        t:assertEqual(name, nil)
        t:assertEqual(reason, "ambiguous")
        name, reason = Scan.pickArrivalName("Innkeeper", { far }, 10)
        t:assertEqual(reason, "none")
        -- An object called like the kind (a mailbox) tells nothing.
        name, reason = Scan.pickArrivalName("Mailbox", { { name = "Mailbox", unit = "softinteract" } }, 10)
        t:assertEqual(reason, "none")
    end,

    ["a pass sorts the kinds with a category, never town arrows or quest areas"] = function(t)
        local filters = {
            { index = 1, filter = "Mailbox", active = true },
            { index = 2, filter = "POI", active = true },
            { index = 3, filter = "QuestPOIs", active = true },
            { index = 4, filter = "TrivialQuests", active = false },
        }
        local all = Presence.kindFilters(filters, false)
        t:assertEqual(#all, 2)
        t:assertEqual(all[1].filter, "Mailbox")
        t:assertEqual(all[2].filter, "TrivialQuests")
        t:assertEqual(#Presence.kindFilters(filters, true), 1)
    end,

    ["without a tracking spell the first pass is unsorted, quest filters find flagged quest givers"] = function(t)
        local sortable = {
            { index = 1, filter = "Mailbox", name = "Mailbox" },
            { index = 4, filter = "TrivialQuests", name = "Low Level Quests" },
        }
        local passes, labels = Presence.kindPasses(sortable, {}, {}, "enUS", "quest giver", "Unsorted")
        t:assertEqual(#passes, 3)
        t:assertEqual(passes[1].category, "unsorted")
        t:assertEqual(passes[1].label, "Unsorted")
        t:assertTrue(passes[1].baseline)
        t:assertEqual(passes[2].category, "mailboxes")
        t:assertTrue(passes[2].on[1])
        t:assertEqual(passes[3].category, "questGiver")
        t:assertEqual(passes[3].label, "quest giver")
        t:assertEqual(passes[3].log, "Low Level Quests")
        t:assertEqual(passes[3].flag, "trivial")
        t:assertEqual(next(labels), nil)
    end,

    ["a tracking spell names the first pass, a gathering one first"] = function(t)
        local names = { herbs = { spells = { 2383 }, enUS = { "Peacebloom" } } }
        local herbs = { spellID = 2383, name = "Find Herbs", active = true }
        local tracking = { spellID = 999, name = "Track Beasts", active = true }
        local passes, labels = Presence.kindPasses({}, { tracking, herbs }, names, "enUS", "quest giver")
        t:assertEqual(passes[1].category, "spell:2383")
        t:assertEqual(passes[1].label, "Find Herbs")
        t:assertEqual(labels["spell:2383"], "Find Herbs")
        passes, labels = Presence.kindPasses({}, { tracking }, names, "enUS", "quest giver")
        t:assertEqual(passes[1].category, "spell:999")
        t:assertEqual(labels["spell:999"], "Track Beasts")
    end,

    ["the probe squares cover the minimap, each splits into four quarters"] = function(t)
        local cells = Presence.probeCells(99, 124)
        t:assertTrue(#cells >= 1)
        local covered = false
        for _, c in ipairs(cells) do
            covered = covered or (c.x == 0 and c.y == 0)
        end
        t:assertTrue(covered)
        local q = Presence.quarters({ x = 0, y = 0, size = 40 })
        t:assertEqual(#q, 4)
        t:assertEqual(q[1].size, 20)
        t:assertEqual(q[1].x, -10)
        t:assertEqual(q[4].y, 10)
    end,

    ["the same-dot rules: kind reach, same spot, a dot shown whatever tracking is on"] = function(t)
        local entry = { known = true }
        t:assertEqual(Presence.kindReach({ known = true }, entry, 40), Presence.SAME_DOT)
        t:assertEqual(Presence.kindReach({ exact = true }, entry, 40), Presence.SAME_KIND_EXACT)
        t:assertEqual(Presence.kindReach({}, entry, 40), 40)
        local bank = { wx = 0, wy = 0, category = "banker" }
        t:assertTrue(Presence.onSameSpot({ wx = 4, wy = 0, category = "repair" }, bank))
        t:assertFalse(Presence.onSameSpot({ wx = 4, wy = 0, category = "mailboxes" }, bank))
        t:assertFalse(Presence.onSameSpot({ wx = 6, wy = 0, category = "repair" }, bank))
        local giver = { wx = 0, wy = 0, category = "unsorted", baseline = true }
        t:assertTrue(Presence.samePlace({ wx = 18, wy = 0, category = "repair" }, giver, 25))
        t:assertFalse(Presence.samePlace({ wx = 22, wy = 0, category = "repair" }, giver, 25))
        -- One renamed to the kind shown whatever tracking is on (confirm):
        -- that kind's match, as for any place of that kind.
        t:assertTrue(Presence.samePlace({ wx = 24, wy = 0, category = "unsorted", baseline = true }, giver, 25))
        t:assertFalse(Presence.samePlace({ wx = 24, wy = 0, category = "unsorted", baseline = true, exact = true }, giver, 25))
    end,

    ["two dots shown whatever tracking is on, each swept, stay two 27 yards apart"] = function(t)
        local places = {}
        local a = { wx = 100, wy = 0, category = "unsorted", baseline = true, exact = true }
        local b = { wx = 127, wy = 0, category = "unsorted", baseline = true, exact = true }
        t:assertEqual(Presence.addPlace(places, a, {}, 0, 0), nil)
        t:assertEqual(Presence.addPlace(places, b, {}, 0, 0), nil)
        -- A place of another kind 15 yards from one is that dot.
        t:assertEqual(Presence.addPlace(places, { wx = 115, wy = 0, category = "repair" }, {}, 0, 0), "same")
    end,

    ["places of two kinds each swept alone, or a mailbox, stay two dots however close"] = function(t)
        local places = {}
        t:assertEqual(Presence.addPlace(places, { wx = 100, wy = 0, category = "auctioneer", exact = true }, {}, 0, 0), nil)
        -- The mailbox 3.7 yards off (simulated Booty Bay bank).
        t:assertEqual(Presence.addPlace(places, { wx = 100, wy = 3.7, category = "mailboxes" }, {}, 0, 0), nil)
        t:assertEqual(Presence.addPlace(places, { wx = 103, wy = 0, category = "banker", exact = true }, {}, 0, 0), nil)
        -- Not swept alone: a vendor who repairs is one dot.
        t:assertEqual(Presence.addPlace(places, { wx = 98, wy = 0, category = "repair" }, {}, 0, 0), "same")
        t:assertEqual(#places, 3)
    end,

    ["a place at a group member or on a found dot is left out, the name read only when kept"] = function(t)
        local places, reads = {}, 0
        local function readName()
            reads = reads + 1
            return "Innkeeper Allison"
        end
        local group = { { wx = 0, wy = 50 } }
        t:assertEqual(Presence.addPlace(places, { wx = 3, wy = 50, category = "innkeeper" }, group, 0, 0, readName), "group")
        t:assertEqual(Presence.addPlace(places, { wx = 100, wy = 0, category = "innkeeper" }, group, 0, 0, readName), nil)
        t:assertEqual(places[1].text, "Innkeeper Allison")
        -- Another kind within SAME_DOT is the same dot (a vendor who repairs).
        t:assertEqual(Presence.addPlace(places, { wx = 105, wy = 0, category = "repair" }, group, 0, 0, readName), "same")
        -- Its own kind within Presence.MATCH (20) is the same dot too,
        -- however far out; beyond it a second dot (two mailboxes 33 yards
        -- apart in Stormwind were one under the old match for the
        -- distance, 25 to 60 yards).
        t:assertEqual(Presence.addPlace(places, { wx = 118, wy = 0, category = "innkeeper" }, group, 0, 0, readName), "same")
        t:assertEqual(Presence.addPlace(places, { wx = 133, wy = 0, category = "innkeeper" }, group, 0, 0, readName), nil)
        t:assertEqual(Presence.addPlace(places, { wx = 160, wy = 0, category = "repair" }, group, 0, 0, readName), nil)
        t:assertEqual(reads, 3)
        -- A dot shown whatever tracking is on swallows a place of any kind
        -- within BASELINE_SAME only (a repairer 55 yards from one is its
        -- own dot).
        local base = {}
        Presence.addPlace(base, { wx = 100, wy = 0, category = "unsorted", baseline = true }, {}, 0, 0)
        t:assertEqual(Presence.addPlace(base, { wx = 115, wy = 0, category = "repair" }, {}, 0, 0), "same")
        t:assertEqual(Presence.addPlace(base, { wx = 100, wy = 50, category = "repair" }, {}, 0, 0), nil)
        -- Two known places are two dots beyond SAME_DOT, whatever the
        -- wide matches say (known quest givers 41 yards apart, 100 off).
        local both = {}
        Presence.addPlace(both, { wx = 100, wy = 0, category = "unsorted", baseline = true, known = true }, {}, 0, 0)
        t:assertEqual(Presence.addPlace(both, { wx = 141, wy = 0, category = "unsorted", baseline = true, known = true }, {}, 0, 0), nil)
        t:assertEqual(Presence.addPlace(both, { wx = 115, wy = 0, category = "unsorted", baseline = true, known = true }, {}, 0, 0), nil)
        t:assertEqual(Presence.addPlace(both, { wx = 103, wy = 0, category = "unsorted", baseline = true, known = true }, {}, 0, 0), "same")
        -- A place one kind's own sweep put down: its kind within
        -- SAME_KIND_EXACT only (a repairer 30 yards from another).
        local rep = {}
        Presence.addPlace(rep, { wx = 100, wy = 0, category = "repair" }, {}, 0, 0)
        t:assertEqual(Presence.addPlace(rep, { wx = 130, wy = 0, category = "repair", exact = true }, {}, 0, 0), nil)
        t:assertEqual(Presence.addPlace(rep, { wx = 108, wy = 0, category = "repair", exact = true }, {}, 0, 0), "same")
        -- A sorted place: its kind within Presence.MATCH.
        t:assertEqual(Presence.addPlace(rep, { wx = 115, wy = 0, category = "repair" }, {}, 0, 0), "same")
        t:assertEqual(Presence.addPlace(rep, { wx = 160, wy = 0, category = "repair" }, {}, 0, 0), nil)
        -- A new place still falls under them.
        t:assertEqual(Presence.addPlace(both, { wx = 125, wy = 0, category = "unsorted", baseline = true }, {}, 0, 0), "same")
    end,

    ["known dots that still answer at their place are found again"] = function(t)
        local places, baseline = {}, {}
        local known = { { wx = 50, wy = 0 }, { wx = -80, wy = 0 } }
        local pass = { category = "questGiver", label = "quest giver", baseline = true }
        local asked, still = Presence.askKnown(places, pass, known, function(k)
            return k.wx > 0 and { { name = Scan.PRESENT, text = SECRET } } or {}
        end, {}, 0, 0, function(place)
            tinsert(baseline, place)
        end)
        t:assertEqual(asked, 2)
        t:assertEqual(still, 1)
        t:assertEqual(#places, 1)
        t:assertTrue(places[1].text == SECRET)
        t:assertEqual(#baseline, 1)
        t:assertEqual(Presence.nameAt({}), nil)
        t:assertEqual(Presence.nameAt({ { name = "Mailbox" } }), "Mailbox")
    end,
})
