local testRunner = WowVision.testing.testRunner

-- Headless only (tools/headless-tests.lua; not in modules.xml): the
-- scanner's In Progress lines are built once, but what they say about
-- progress follows the game's log while the tree stays open. The harness
-- hands in a snapshot (what the tree was built from) and a log the test
-- changes afterwards.

local harness = WowVision.quests._scannerLiveHarness

local function snapshotEntry()
    return {
        questId = 7,
        title = "Kobold Camp Cleanup",
        known = true,
        objectives = {
            { index = 1, text = "Kobold Vermin slain: 2/8", finished = false },
            { index = 2, text = "Candles: 0/4", finished = false },
        },
    }
end

local function logEntry(kills, candles)
    return {
        questId = 7,
        title = "Kobold Camp Cleanup",
        complete = kills >= 8 and candles >= 4,
        failed = false,
        objectives = {
            { text = "Kobold Vermin slain: " .. kills .. "/8", finished = kills >= 8 },
            { text = "Candles: " .. candles .. "/4", finished = candles >= 4 },
        },
    }
end

local function speak(value)
    if type(value) == "function" then
        return value()
    end
    return value
end

-- A test that reads the stand-in log: WowVision.quests.gameQuestEntry
-- answers from it only while the test runs, then the real one is back.
local function withLog(test)
    return function(t)
        local saved = WowVision.quests.gameQuestEntry
        WowVision.quests.gameQuestEntry = harness.gameQuestEntry
        local ok, err = pcall(test, t)
        WowVision.quests.gameQuestEntry = saved
        if not ok then
            error(err, 0)
        end
    end
end

-- The In Progress category's quest node, built from the snapshot.
local function questNode()
    harness.snapshot = { snapshotEntry() }
    harness.log = { [7] = logEntry(2, 0) }
    local tree = harness.providers.quests.build({ maxEntries = 10, radius = 500 })
    local inProgress = tree[2]
    -- one level per quest log zone, then the zone's quests
    return inProgress.children()[1].children[1]
end

testRunner:addSuite("QuestScannerLive", {
    ["the quest's progress follows the log after the tree was built"] = withLog(function(t)
        local node = questNode()
        t:assertEqual(speak(node.detail), "0 of 2")
        harness.log[7] = logEntry(8, 1)
        t:assertEqual(speak(node.detail), "1 of 2")
        harness.log[7] = logEntry(8, 4)
        t:assertEqual(speak(node.detail), "Complete")
    end),

    ["an objective's text and state follow the log"] = withLog(function(t)
        local objectives = questNode().children()
        t:assertEqual(speak(objectives[1].label), "Kobold Vermin slain: 2/8")
        t:assertNil(speak(objectives[1].detail))
        harness.log[7] = logEntry(8, 0)
        t:assertEqual(speak(objectives[1].label), "Kobold Vermin slain: 8/8")
        t:assertEqual(speak(objectives[1].detail), "Complete")
        t:assertEqual(speak(objectives[2].label), "Candles: 0/4")
    end),

    ["a quest gone from the log keeps what the tree was built with"] = withLog(function(t)
        local node = questNode()
        harness.log[7] = nil
        t:assertEqual(speak(node.detail), "0 of 2")
    end),

    ["Sort Quests by Proximity puts In Progress before Nearby"] = function(t)
        local function keys()
            local out = {}
            for _, category in ipairs(harness.providers.quests.build({ maxEntries = 10, radius = 500 })) do
                tinsert(out, category.key)
            end
            return table.concat(out, ", ")
        end
        t:assertEqual(keys(), "nearby, inProgress", "off: Nearby first, as always")
        harness.settings.sortByProximity = true
        local ok, err = pcall(function()
            t:assertEqual(keys(), "inProgress, nearby", "on: In Progress first")
        end)
        harness.settings.sortByProximity = false
        if not ok then
            error(err, 0)
        end
    end,
    ["an NPC the minimap knows by place merges with the database one of its kind nearby"] = function(t)
        local function spawnAt(wx, wy)
            local s = { mapId = 1, x = 0, y = 0, wx = wx, wy = wy, continent = 0 }
            return s
        end
        local function dbTarget(id, name, wx, wy)
            local s = spawnAt(wx, wy)
            return { kind = "npc", id = id, name = name, spawns = { s }, nearest = s, distance = 10 }
        end
        local function seenTarget(id, name, wx, wy, byPlace)
            local s = spawnAt(wx, wy)
            return {
                kind = "seen",
                id = id,
                name = name,
                spawns = { s },
                nearest = s,
                distance = 20,
                seen = true,
                indoors = true,
                byPlace = byPlace,
            }
        end
        local bankers = { dbTarget(1, "Fizzle", 0, 0) }
        local auctioneers = { dbTarget(2, "Gizzle", 8, 0) }
        local seen = {
            -- 10 yards from the banker: the same; 8 from the auctioneer
            -- but another kind: compared only with bankers
            banker = {
                seenTarget(11, "Banker", 10, 0, true),
                -- far from any banker: a banker the database lacks
                seenTarget(12, "Banker", 200, 0, true),
            },
            auctioneer = {
                -- a real name the database lacks right next to a database
                -- auctioneer: neighbours by name stay apart
                seenTarget(13, "Someone Else", 9, 0, false),
            },
        }
        local m = harness.module
        local saved = {
            seen = WowVision.quests.seen,
            hasNpcIndex = m.hasNpcIndex,
            indexReady = m.indexReady,
            npcsByRole = m.npcsByRole,
            placeTargets = m.placeTargets,
            townsfolk = m.townsfolk,
            placeName = m.placeName,
        }
        WowVision.quests.seen = {
            npcs = function(_, role)
                return seen[role] or {}
            end,
        }
        m.hasNpcIndex = function()
            return true
        end
        m.indexReady = function()
            return true
        end
        m.npcsByRole = function()
            return { banker = bankers, auctioneer = auctioneers }
        end
        m.placeTargets = function()
            return {}
        end
        m.townsfolk = function()
            return {}
        end
        m.placeName = function()
            return nil
        end
        local ok, err = pcall(function()
            local byKey = {}
            for _, category in ipairs(harness.providers.npcs.build({ radius = 500, maxEntries = 20 })) do
                byKey[category.key] = category
            end
            local bankerNodes = byKey.banker.children()
            t:assertEqual(#bankerNodes, 2)
            t:assertEqual(bankerNodes[1].label, "Fizzle")
            t:assertEqual(bankerNodes[1].detail, "seen, indoors")
            t:assertEqual(bankerNodes[2].label, "Banker")
            -- the database's own table is left as it was
            t:assertNil(bankers[1].seen)
            local auctioneerNodes = byKey.auctioneer.children()
            t:assertEqual(#auctioneerNodes, 2)
        end)
        for key, value in pairs(saved) do
            if key == "seen" then
                WowVision.quests.seen = value
            else
                m[key] = value
            end
        end
        if not ok then
            error(err, 0)
        end
    end,
})

testRunner:addSuite("QuestNearestObjective", {
    ["the nearest target of all quests is picked, quests without one are skipped"] = function(t)
        local entries = {
            { questId = 1, title = "Far", distance = 300 },
            { questId = 2, title = "Nowhere" },
            { questId = 3, title = "Near", distance = 40 },
            { questId = 4, title = "Other continent", place = true },
        }
        local target = WowVision.quests.nearestNavigationTarget(entries, function(entry)
            if entry.distance == nil and not entry.place then
                return nil
            end
            return { title = entry.title, yards = entry.distance }
        end, function(target)
            return target.yards
        end)
        t:assertEqual(target.title, "Near")
        t:assertEqual(target.distance, 40)
    end,

    ["a quest whose target fails to read is passed over"] = function(t)
        local target = WowVision.quests.nearestNavigationTarget({ { title = "Broken" }, { title = "Fine" } },
            function(entry)
                if entry.title == "Broken" then
                    error("no data")
                end
                return { title = entry.title }
            end, function()
                return 10
            end)
        t:assertEqual(target.title, "Fine")
    end,

    ["equal distances keep the log's order, nothing at all gives nil"] = function(t)
        local function same()
            return 25
        end
        local target = WowVision.quests.nearestNavigationTarget({ { title = "First" }, { title = "Second" } },
            function(entry)
                return { title = entry.title }
            end, same)
        t:assertEqual(target.title, "First")
        t:assertNil(WowVision.quests.nearestNavigationTarget({}, function() end, same))
        t:assertNil(WowVision.quests.nearestNavigationTarget({ { title = "A" } }, function(entry)
            return { title = entry.title }
        end, function()
            return nil
        end))
    end,
})
