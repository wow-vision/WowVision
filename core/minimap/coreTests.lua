local testRunner = WowVision.testing.testRunner
local Scan = WowVision.minimapScan
local Core = Scan.Core
local Model, World, Search = Core.Model, Core.World, Core.Search

-- The new core against a fake minimap that answers as the model says: a
-- dot answers where a question's point lies within its hit radius (full-
-- size units, fixed on screen: divided by the size), when its kind is
-- switched on or it is shown whatever tracking is on, and while it lies
-- within the view. A dot within 3 yards of the player is covered by the
-- arrow: it does not answer where the question's point lies within
-- ARROW units (on screen) of the middle.

local ARROW = 6.5

-- dots: { wx, wy, kind ("always" or a filter key), hear (units, 9.4 by
-- default) }; opts: { radius (yards, 150), units (the minimap's radius in
-- full-size units, 99), px, py }.
local function fakeMinimap(dots, opts)
    opts = opts or {}
    local m = {
        px = opts.px or 0,
        py = opts.py or 0,
        radius = opts.radius or 150,
        units = opts.units or 99,
        on = {},
        questions = 0,
        switches = 0,
        dots = dots,
    }
    local probe = {}
    function probe.view()
        return { px = m.px, py = m.py, continent = 1, ypu = m.radius / m.units, radius = m.radius }
    end
    function probe.switch(passes)
        m.switches = m.switches + 1
        m.on = {}
        for _, pass in ipairs(passes) do
            m.on[pass.kind] = true
        end
    end
    function probe.ask(wx, wy, size)
        m.questions = m.questions + 1
        local ypu = m.radius / m.units
        local qx, qy = (wx - m.px) / ypu, (wy - m.py) / ypu
        for _, dot in ipairs(m.dots) do
            local shown = dot.kind == "always" or m.on[dot.kind]
            local dd = math.sqrt((dot.wx - m.px) ^ 2 + (dot.wy - m.py) ^ 2)
            if shown and dd <= m.radius then
                local dx, dy = (dot.wx - m.px) / ypu, (dot.wy - m.py) / ypu
                local onScreen = math.sqrt((dx - qx) ^ 2 + (dy - qy) ^ 2) * size
                local covered = dd < 3 and math.sqrt(qx * qx + qy * qy) * size <= ARROW
                if onScreen <= (dot.hear or 9.4) and not covered then
                    return { { text = dot.name or dot.kind } }
                end
            end
        end
        return {}
    end
    m.probe = probe
    return m
end

local BASELINE = { category = "unsorted", label = "Unsorted", baseline = true, kind = "always" }
local function pass(kind, category)
    return { category = category, label = kind, kind = kind }
end
local MAIL = pass("Mailbox", "mailboxes")
local BANK = pass("Banker", "banker")
local AUCT = pass("Auctioneer", "auctioneer")
local REPAIR = pass("Repair", "repair")
local VENDOR = pass("VenderFood", "vendor")
local TRAINER = pass("TrainerProfession", "trainer")
local ALL = { MAIL, BANK, AUCT, REPAIR, VENDOR, TRAINER }

local function round(m, world, kinds, isScan)
    return Search.round(m.probe, world, {
        baseline = BASELINE,
        kinds = kinds or ALL,
        isScan = isScan ~= false,
        continent = 1,
    })
end

-- The world dot of a category nearest (wx, wy), and how far.
local function nearestOf(world, category, wx, wy)
    local best, bestD = nil, math.huge
    for _, dot in ipairs(world.dots) do
        local d = Scan.distance(dot.wx, dot.wy, wx, wy)
        if dot.category == category and d < bestD then
            best, bestD = dot, d
        end
    end
    return best, bestD
end

local function countOf(world, category)
    local n = 0
    for _, dot in ipairs(world.dots) do
        if dot.category == category then
            n = n + 1
        end
    end
    return n
end

testRunner:addSuite("MinimapCore", {
    ["the descent's squares are vouched for by their middle on every level"] = function(t)
        for level, size in ipairs(Model.SIZES) do
            t:assertTrue(Model.side(level) / math.sqrt(2) <= Model.emptyReach(size) + 1e-9, "level " .. level)
        end
    end,

    ["a lone mailbox is found, placed within 3 yards and named its kind"] = function(t)
        local m = fakeMinimap({ { wx = 40, wy = -25, kind = "Mailbox", name = "Briefkasten" } })
        local world = World.new()
        local r = round(m, world)
        t:assertEqual(#r.new, 1)
        local dot, d = nearestOf(world, "mailboxes", 40, -25)
        t:assertNotNil(dot)
        t:assertTrue(d <= 3, "placed " .. d .. " yards off")
        t:assertEqual(dot.text, "Briefkasten")
    end,

    ["two mailboxes 33 yards apart on the city scale are two dots"] = function(t)
        -- Stormwind 2026-12-17: the second mailbox was taken for the first.
        local m = fakeMinimap({
            { wx = 0, wy = 10, kind = "Mailbox" },
            { wx = 26, wy = -10, kind = "Mailbox" },
        }, { px = -15, py = 20 })
        local world = World.new()
        round(m, world)
        t:assertEqual(countOf(world, "mailboxes"), 2)
        local _, d1 = nearestOf(world, "mailboxes", 0, 10)
        local _, d2 = nearestOf(world, "mailboxes", 26, -10)
        t:assertTrue(d1 <= 4 and d2 <= 4, string.format("%.1f %.1f", d1, d2))
    end,

    ["a banker and an auctioneer 8 yards apart are both kept"] = function(t)
        -- Booty Bay 2026-12-15: the auctioneer by the banker.
        local m = fakeMinimap({
            { wx = 44, wy = 64, kind = "Banker", hear = 10 },
            { wx = 51, wy = 61, kind = "Auctioneer", hear = 10 },
            { wx = 60, wy = 52, kind = "Mailbox" },
        })
        local world = World.new()
        round(m, world)
        t:assertEqual(countOf(world, "banker"), 1)
        t:assertEqual(countOf(world, "auctioneer"), 1)
        t:assertEqual(countOf(world, "mailboxes"), 1)
    end,

    ["a mailbox 25 yards from an always-shown dot is a mailbox, the other unsorted"] = function(t)
        local m = fakeMinimap({
            { wx = 30, wy = 0, kind = "always" },
            { wx = 30, wy = 25, kind = "Mailbox" },
        })
        local world = World.new()
        round(m, world)
        t:assertEqual(countOf(world, "unsorted"), 1)
        t:assertEqual(countOf(world, "mailboxes"), 1)
    end,

    ["a vendor who repairs is a dot of each kind"] = function(t)
        local m = fakeMinimap({
            { wx = -60, wy = 40, kind = "VenderFood", hear = 10 },
            { wx = -60, wy = 40, kind = "Repair", hear = 12 },
        })
        local world = World.new()
        round(m, world)
        t:assertEqual(countOf(world, "vendor"), 1)
        t:assertEqual(countOf(world, "repair"), 1)
    end,

    ["a repeat scan finds nothing new and asks fewer questions"] = function(t)
        local dots = {
            { wx = 40, wy = -25, kind = "Mailbox" },
            { wx = -70, wy = 30, kind = "TrainerProfession", hear = 12 },
            { wx = 10, wy = 80, kind = "always" },
        }
        local m = fakeMinimap(dots)
        local world = World.new()
        round(m, world)
        local first = m.questions
        m.questions = 0
        local r = round(m, world)
        t:assertEqual(#r.new, 0)
        t:assertEqual(#r.gone, 0)
        t:assertEqual(#world.dots, 3)
        t:assertTrue(m.questions < first, m.questions .. " vs " .. first)
    end,

    ["a dot under the arrow is found and placed near the player"] = function(t)
        local m = fakeMinimap({ { wx = 1.5, wy = 1, kind = "Mailbox" } })
        local world = World.new()
        round(m, world)
        local dot, d = nearestOf(world, "mailboxes", 1.5, 1)
        t:assertNotNil(dot, "not found")
        t:assertTrue(d <= 4, "placed " .. tostring(d) .. " yards off")
    end,

    ["a quest giver gone from the minimap goes with the first scan"] = function(t)
        local m = fakeMinimap({ { wx = 40, wy = 40, kind = "always" } })
        local world = World.new()
        round(m, world)
        t:assertEqual(#world.dots, 1)
        m.dots = {}
        local r = round(m, world)
        t:assertEqual(#r.gone, 1)
        t:assertEqual(#world.dots, 0)
    end,

    ["a mailbox under the arrow is not named after a quest giver beside it"] = function(t)
        -- 2026-12-17 Stormwind: standing on the mailbox, a quest giver 11
        -- yards off answered at a point round the arrow with every filter
        -- off, and the arrow's place was announced as Unsorted.
        local m = fakeMinimap({ { wx = 1, wy = 1, kind = "Mailbox" }, { wx = 8.5, wy = -6.9, kind = "always", hear = 10 } })
        local world = World.new()
        for _ = 1, 4 do
            round(m, world, { MAIL }, false)
        end
        t:assertEqual(countOf(world, "unsorted"), 1)
        local _, off = nearestOf(world, "unsorted", 8.5, -6.9)
        t:assertTrue(off <= 4, "the quest giver at its own place")
        local _, mail = nearestOf(world, "mailboxes", 1, 1)
        t:assertTrue(mail <= 5, "the mailbox under the arrow")
    end,

    ["a dot placed roughly under the arrow is placed exactly once the player walks away"] = function(t)
        -- Review 2026-12-17: the rough place explained the answers round
        -- it, so the descent never placed it again.
        local m = fakeMinimap({ { wx = 2, wy = 2, kind = "Mailbox" } }, { radius = 233 })
        local world = World.new()
        round(m, world, { MAIL }, false)
        m.px = 25
        for _ = 1, 3 do
            round(m, world, { MAIL }, false)
        end
        local _, off = nearestOf(world, "mailboxes", 2, 2)
        t:assertTrue(off <= 1.5, "placed " .. tostring(off) .. " yards off")
        t:assertEqual(countOf(world, "mailboxes"), 1)
    end,

    ["a scan finds a banker beside a mailbox a walking round placed"] = function(t)
        -- Review 2026-12-17: the known mailbox explained the banker's
        -- answers, and no scan ever found it.
        local m = fakeMinimap({ { wx = 40, wy = 0, kind = "Mailbox" }, { wx = 48, wy = 0, kind = "Banker", hear = 10 } }, { radius = 233 })
        local world = World.new()
        round(m, world, { MAIL }, false)
        t:assertEqual(countOf(world, "banker"), 0)
        round(m, world, { MAIL, BANK })
        t:assertEqual(countOf(world, "banker"), 1)
        t:assertEqual(countOf(world, "mailboxes"), 1)
    end,

    ["a mailbox silent on the minimap is never removed, scanning or walking"] = function(t)
        local m = fakeMinimap({ { wx = 30, wy = 20, kind = "Mailbox" }, { wx = 100, wy = 0, kind = "Mailbox" } })
        local world = World.new()
        round(m, world)
        t:assertEqual(#world.dots, 2)
        m.dots = {}
        for _ = 1, 3 do
            t:assertEqual(#round(m, world).gone, 0)
            t:assertEqual(#round(m, world, { MAIL }, false).gone, 0)
        end
        t:assertEqual(#world.dots, 2)
    end,

    ["walking rounds drop a missing dot after three rounds"] = function(t)
        local m = fakeMinimap({ { wx = 40, wy = 40, kind = "always" } })
        local world = World.new()
        round(m, world, { MAIL }, false)
        m.dots = {}
        round(m, world, { MAIL }, false)
        round(m, world, { MAIL }, false)
        t:assertEqual(#world.dots, 1)
        local r = round(m, world, { MAIL }, false)
        t:assertEqual(#r.gone, 1)
    end,

    ["a kind not asked is neither found nor judged"] = function(t)
        local m = fakeMinimap({ { wx = 40, wy = -25, kind = "Mailbox" }, { wx = -50, wy = 0, kind = "Banker", hear = 10 } })
        local world = World.new()
        round(m, world)
        t:assertEqual(#world.dots, 2)
        m.dots = { m.dots[1] }
        for _ = 1, 4 do
            round(m, world, { MAIL }, false)
        end
        t:assertEqual(countOf(world, "banker"), 1)
    end,

    ["a roughly placed known dot is placed anew"] = function(t)
        local m = fakeMinimap({ { wx = 40, wy = -25, kind = "Mailbox" } })
        local world = World.new()
        local dot = world:add({ wx = 50, wy = -20, err = 12, category = "mailboxes" }, 1)
        local r = round(m, world)
        t:assertEqual(#r.new, 0)
        t:assertEqual(#world.dots, 1)
        t:assertTrue(Scan.distance(dot.wx, dot.wy, 40, -25) <= 3, string.format("at %.1f %.1f", dot.wx, dot.wy))
        t:assertTrue(dot.err <= 3)
    end,

    ["a dot at the rim is not kept"] = function(t)
        local m = fakeMinimap({ { wx = 145, wy = 0, kind = "Mailbox" } })
        local world = World.new()
        local r = round(m, world)
        t:assertEqual(#world.dots, 0)
        t:assertEqual(#r.rim, 1)
    end,

    ["a walking player still places the dot"] = function(t)
        local m = fakeMinimap({ { wx = 90, wy = 30, kind = "Mailbox" } })
        local ask = m.probe.ask
        -- 7 yards a second, a question a frame at 60 frames.
        m.probe.ask = function(...)
            m.px = m.px + 7 / 60
            return ask(...)
        end
        local world = World.new()
        round(m, world, { MAIL }, false)
        local dot, d = nearestOf(world, "mailboxes", 90, 30)
        t:assertNotNil(dot)
        t:assertTrue(d <= 4, "placed " .. tostring(d) .. " yards off")
    end,

    ["three quest givers touching in a row are three dots"] = function(t)
        -- Booty Bay 2026-12-14: three in a row made one patch. Outdoors.
        local m = fakeMinimap({
            { wx = 19, wy = 57, kind = "always" },
            { wx = -20, wy = 57, kind = "always" },
            { wx = 28, wy = -47, kind = "always" },
            { wx = 10, wy = -60, kind = "always" },
        }, { radius = 233.3 })
        local world = World.new()
        round(m, world)
        t:assertEqual(countOf(world, "unsorted"), 4)
        for _, d in ipairs(m.dots) do
            local _, off = nearestOf(world, "unsorted", d.wx, d.wy)
            t:assertTrue(off <= 6, string.format("%.0f %.0f placed %.1f yards off", d.wx, d.wy, off))
        end
    end,

    ["an auctioneer and two repairers in a chain make no extra repairer"] = function(t)
        local m = fakeMinimap({
            { wx = 71, wy = -60, kind = "Auctioneer", hear = 10 },
            { wx = 87, wy = -56, kind = "Repair", hear = 12 },
            { wx = 118, wy = -47, kind = "Repair", hear = 12 },
        }, { radius = 233.3 })
        local world = World.new()
        round(m, world)
        t:assertEqual(countOf(world, "repair"), 2)
        t:assertEqual(countOf(world, "auctioneer"), 1)
    end,

    ["the bank corner: banker, auctioneer and mailbox each placed on its own"] = function(t)
        local m = fakeMinimap({
            { wx = 44, wy = 64, kind = "Banker", hear = 10 },
            { wx = 51, wy = 61, kind = "Auctioneer", hear = 10 },
            { wx = 61, wy = 51, kind = "Mailbox" },
        }, { radius = 233.3 })
        local world = World.new()
        round(m, world)
        for _, d in ipairs({ { "banker", 44, 64 }, { "auctioneer", 51, 61 }, { "mailboxes", 61, 51 } }) do
            local dot, off = nearestOf(world, d[1], d[2], d[3])
            t:assertNotNil(dot, d[1])
            t:assertTrue(off <= 2, d[1] .. " placed " .. tostring(off) .. " yards off")
        end
    end,

    ["standing at a known mailbox, the rounds stay quiet and switch nothing"] = function(t)
        local m = fakeMinimap({ { wx = 1, wy = 1, kind = "Mailbox" }, { wx = 26, wy = -20, kind = "Mailbox" } })
        local world = World.new()
        round(m, world, { MAIL }, false)
        t:assertEqual(countOf(world, "mailboxes"), 2)
        m.switches = 0
        for _ = 1, 3 do
            local r = round(m, world, { MAIL }, false)
            t:assertEqual(#r.new + #r.gone, 0)
        end
        -- One switch a round: the player's own kinds at the start.
        t:assertEqual(m.switches, 3)
    end,

    ["world identity: one kind within both errors, nearest pairs first"] = function(t)
        local world = World.new()
        local a = world:add({ wx = 0, wy = 0, err = 2, category = "mailboxes" }, 1)
        local b = world:add({ wx = 20, wy = 0, err = 2, category = "mailboxes" }, 1)
        local pairs_, fresh = world:match({
            { wx = 18, wy = 0, err = 2, category = "mailboxes" },
            { wx = 1, wy = 0, err = 2, category = "mailboxes" },
            { wx = 1, wy = 0, err = 2, category = "banker" },
        }, 1)
        t:assertEqual(#pairs_, 2)
        t:assertEqual(#fresh, 1)
        for _, p in ipairs(pairs_) do
            if p.dot == a then
                t:assertEqual(p.place.wx, 1)
            else
                t:assertTrue(p.dot == b)
                t:assertEqual(p.place.wx, 18)
            end
        end
    end,
})
