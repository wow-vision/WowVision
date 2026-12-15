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

    ["a dot pinned to the rim is matched by direction from a new spot"] = function(t)
        local m = Memory.new()
        -- 171 yards south-west of the player (radius 150): a rim place.
        local r = m:update({ place(-121, 121) }, 0, 0, 1, 150)
        t:assertEqual(#r.new, 1)
        t:assertTrue(r.new[1].rim)
        m:add(r.new[1], 1, 150, { category = "mailboxes" })
        t:assertTrue(m.dots[1].rim)
        -- 75 yards further on, again 171 yards south-west.
        local p = place(-121 + 75, 121)
        p.category = "mailboxes"
        r = m:update({ p }, 75, 0, 1, 150)
        t:assertEqual(#r.new, 0)
        t:assertEqual(#r.matched, 1)
        t:assertTrue(m.dots[1].rim)
    end,

    ["a rim dot found inside the view has arrived and gets its place"] = function(t)
        local m = Memory.new()
        local rim = place(0, 160)
        m:update({ rim }, 0, 0, 1, 150)
        m:add(rim, 1, 150)
        local r = m:update({ place(0, 110) }, 0, 0, 1, 150)
        t:assertEqual(#r.inRange, 1)
        t:assertEqual(#r.new, 0)
        t:assertFalse(m.dots[1].rim)
        t:assertEqual(m.dots[1].wy, 110)
    end,

    ["a rim dot no longer drawn is left quietly, never gone"] = function(t)
        local m = Memory.new()
        local rim = place(0, 160)
        m:update({ rim }, 0, 0, 1, 150)
        m:add(rim, 1, 150)
        local left = 0
        for _ = 1, 3 do
            local r = m:update({}, 0, 0, 1, 150)
            t:assertEqual(#r.gone, 0)
            left = left + #r.left
        end
        t:assertEqual(left, 1)
    end,

    ["a band-only round does not count a rim dot missing"] = function(t)
        local m = Memory.new()
        local rim = place(0, 160)
        m:update({ rim }, 0, 0, 1, 150)
        m:add(rim, 1, 150)
        for _ = 1, 5 do
            local r = m:update({}, 0, 0, 1, 150, { partial = true })
            t:assertEqual(#r.left, 0)
        end
        t:assertEqual(#m.dots, 1)
    end,

    ["a dot leaving view and drawn at the rim keeps its real place"] = function(t)
        local m = Memory.new()
        m:add(place(0, 130), 1, 150)
        local r = m:update({ place(0, 140) }, 0, 0, 1, 150)
        t:assertEqual(#r.matched, 1)
        t:assertEqual(#r.new, 0)
        t:assertEqual(m.dots[1].wy, 130)
        t:assertFalse(m.dots[1].rim)
    end,

    ["the band is the outer ring toward the walk"] = function(t)
        t:assertTrue(Presence.inBand(0, 90, 100, 0, 1))
        t:assertFalse(Presence.inBand(0, 40, 100, 0, 1))
        t:assertFalse(Presence.inBand(0, -90, 100, 0, 1))
        t:assertTrue(Presence.inBand(90, 0, 100, 0, 1))
        t:assertTrue(Presence.inBand(0, -90, 100, 0, 0))
    end,

    ["a full round every fourth, after a turn, or without a heading"] = function(t)
        t:assertTrue(Presence.fullRound(1, 0, 0))
        t:assertFalse(Presence.fullRound(2, 10, 0))
        t:assertTrue(Presence.fullRound(5, 10, 0))
        t:assertTrue(Presence.fullRound(2, 90, 0))
        t:assertTrue(Presence.fullRound(2, nil, 0))
        t:assertTrue(Presence.fullRound(2, 0, nil))
        t:assertTrue(Presence.fullRound(3, 350, 20) == false)
    end,

    ["a rim dot is found by its direction"] = function(t)
        local m = Memory.new()
        m:add({ wx = 0, wy = 160, rim = true }, 1, 150, { category = "mailboxes" })
        t:assertTrue(m:rimToward(0, 0, 1, 10, 150, "mailboxes"))
        t:assertFalse(m:rimToward(0, 0, 1, 150, 0, "mailboxes"))
        t:assertFalse(m:rimToward(0, 0, 1, 10, 150, "repair"))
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

    ["only a whole round counts a dot missing"] = function(t)
        local m = Memory.new()
        m:add(place(100, 0), 1, 233)
        for _ = 1, 5 do
            t:assertEqual(#m:update({}, 0, 0, 1, 233, { partial = true }).gone, 0)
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
        local rim = place(0, 220)
        rim.rim = true
        m:add(rim, 1, 233, { category = "repair", name = "Repair" })
        m:add(place(30, 0), 2, 233, { category = "repair", name = "Far away" })
        local lines = m:describe(0, 0, 1)
        t:assertEqual(#lines, 3)
        t:assertTrue(lines[1]:find("Mailbox: 100 yd north", 1, true) ~= nil)
        t:assertTrue(lines[2]:find("at the rim, west", 1, true) ~= nil)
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
})
