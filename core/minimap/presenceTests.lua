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

    ["a patch is one dot until clearly larger than two"] = function(t)
        t:assertEqual(Presence.dotsInPatch({ size = 4 }, 4), 1)
        t:assertEqual(Presence.dotsInPatch({ size = 9 }, 4), 1)
        t:assertEqual(Presence.dotsInPatch({ size = 12 }, 4), 3)
        t:assertEqual(Presence.dotsInPatch({ size = 12 }, nil), 1)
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

    ["walked out of range it is left, back in view it is new again"] = function(t)
        local m = Memory.new()
        m:add(place(0, 0), 1, 233)
        local r = m:update({}, 270, 0, 1, 233)
        t:assertEqual(#r.left, 1)
        r = m:update({ place(0, 0) }, 100, 0, 1, 233)
        t:assertEqual(#r.new, 1)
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
            local r = m:update({}, 0, 0, 1, 150, true)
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

    ["one dot's size needs two patches that look like one"] = function(t)
        local one = { size = 4, minX = 0, maxX = 1, minY = 0, maxY = 1 }
        t:assertNil(Presence.singleSize({ one }))
        local two = { size = 9, minX = 0, maxX = 2, minY = 0, maxY = 2 }
        t:assertEqual(Presence.singleSize({ one, two }), 6.5)
        local long = { size = 6, minX = 0, maxX = 5, minY = 0, maxY = 0 }
        t:assertNil(Presence.singleSize({ one, long }))
    end,

    ["offsets near a dot to ignore are found"] = function(t)
        local ignore = { { x = 10, y = 0 } }
        t:assertTrue(Presence.nearAnyOffset(15, 0, ignore, 6))
        t:assertFalse(Presence.nearAnyOffset(30, 0, ignore, 6))
        t:assertFalse(Presence.nearAnyOffset(0, 0, nil, 6))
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
})
