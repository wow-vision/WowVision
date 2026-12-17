local testRunner = WowVision.testing.testRunner
local Scan = WowVision.minimapScan
local Presence = Scan.Presence

-- The minimap scanner on secret names: reading a point, the passes, the
-- empty answers kept while walking (presence.lua), the lists and the
-- arrival names (logic.lua). Secrets are faked as tables the test's
-- isSecret knows.

local SECRET = { secret = true }
local function isSecret(value)
    return value == SECRET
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

    ["which kinds stay put"] = function(t)
        t:assertTrue(Presence.staysPut("mailboxes"))
        t:assertTrue(Presence.staysPut("banker"))
        t:assertTrue(Presence.staysPut("classTrainers"))
        t:assertFalse(Presence.staysPut("questGiver"))
        t:assertFalse(Presence.staysPut("unsorted"))
        t:assertFalse(Presence.staysPut("spell:2383"))
        t:assertFalse(Presence.staysPut(nil))
    end,

    ["a guidance's goal is its last waypoint"] = function(t)
        t:assertEqual(Presence.pathGoal(nil), nil)
        t:assertEqual(Presence.pathGoal({}), nil)
        local x, y = Presence.pathGoal({ { x = 1, y = 2 }, { x = 30, y = 40 } })
        t:assertEqual(x, 30)
        t:assertEqual(y, 40)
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

    ["the store forgets an entry by id"] = function(t)
        local store = Scan.Store.new()
        local a = store:upsert({ name = "Mailbox", category = "mailboxes", wx = 0, wy = 0, continent = 1 }, 15)
        store:upsert({ name = "Mailbox", category = "mailboxes", wx = 100, wy = 0, continent = 1 }, 15)
        store:remove(a.id)
        store:remove(nil)
        t:assertEqual(#store.entries, 1)
        t:assertEqual(store.entries[1].wx, 100)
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
})
