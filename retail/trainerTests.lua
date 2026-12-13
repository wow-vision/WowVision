local testRunner = WowVision.testing.testRunner
local harness = WowVision._trainerTestHarness

-- A trainer window as WoW: Forever opens it: Train off, the selected row on
-- screen and learnable. npc says whether a trainer NPC is open (false: the
-- hunter's Beast Training). Returns what the selection code did.
local function openWindow(npc, event)
    local did = { rowClicks = 0, nearest = 0 }
    local row = {
        isAvailable = true,
        Click = function()
            did.rowClicks = did.rowClicks + 1
        end,
    }
    local saved = {
        frame = ClassTrainerFrame,
        manager = C_PlayerInteractionManager,
        enum = Enum,
        nearest = ClassTrainer_SelectNearestLearnableSkill,
        timer = C_Timer,
    }
    -- The selection runs one frame later: queued here, run below.
    local pending = {}
    C_Timer = {
        After = function(_, callback)
            table.insert(pending, callback)
        end,
    }
    ClassTrainerFrame = {
        selectedService = 3,
        IsShown = function()
            return true
        end,
        TrainButton = {
            IsEnabled = function()
                return false
            end,
            HookScript = function() end,
        },
        ScrollBox = {
            FindFrameByPredicate = function(_, predicate)
                if predicate(row, { displayIndex = 3 }) then
                    return row
                end
                return nil
            end,
        },
    }
    Enum = { PlayerInteractionType = { Trainer = 7 } }
    C_PlayerInteractionManager = {
        IsInteractingWithNpcOfType = function(kind)
            return npc and kind == 7
        end,
    }
    ClassTrainer_SelectNearestLearnableSkill = function()
        did.nearest = did.nearest + 1
    end
    local ok, err = pcall(function()
        harness.module:onEvent(event or "TRAINER_SHOW")
        for _, callback in ipairs(pending) do
            callback()
        end
    end)
    C_Timer = saved.timer
    ClassTrainerFrame = saved.frame
    C_PlayerInteractionManager = saved.manager
    Enum = saved.enum
    ClassTrainer_SelectNearestLearnableSkill = saved.nearest
    if not ok then
        error(err, 0)
    end
    return did
end

testRunner:addSuite("Trainer", {
    ["at a trainer NPC the selected row gets the game's click, so Train works at once"] = function(t)
        local did = openWindow(true)
        t:assertEqual(did.rowClicks, 1)
    end,

    ["the pet's training window (no trainer NPC) is left to the player's own clicks"] = function(t)
        local did = openWindow(false)
        t:assertEqual(did.rowClicks, 0, "no addon click on the row")
        t:assertEqual(did.nearest, 0, "no addon selection")
    end,

    ["after a purchase in the pet's window nothing is selected by the addon either"] = function(t)
        local did = openWindow(false, "TRAINER_UPDATE")
        t:assertEqual(did.rowClicks, 0)
        t:assertEqual(did.nearest, 0)
    end,
})

-- The list watch (module.watchServiceList): the game's list against the trainer's live data. game = { npc, rows =
-- the list's top level (a number: a service by its index; a table { n }: a category with n services under it),
-- services = how many the trainer has, step = the profession step's index, frames = rows on screen as { id, name },
-- names = the trainer's name per index }. run(clock) calls the watch at each given time; it returns how often the
-- game's list was rebuilt and the saved trail.
local function watchList(game, clock)
    local names = {
        "GetTime",
        "GetNumTrainerServices",
        "GetTrainerServiceStepIndex",
        "GetTrainerServiceInfo",
        "ClassTrainerFrame",
        "ClassTrainerFrame_Update",
        "C_PlayerInteractionManager",
        "Enum",
        "C_Timer",
        "WowVisionDump",
    }
    local saved = {}
    for _, name in ipairs(names) do
        saved[name] = _G[name]
    end
    local time = 0
    local rebuilt = 0
    GetTime = function()
        return time
    end
    GetNumTrainerServices = function()
        return game.services
    end
    GetTrainerServiceStepIndex = function()
        return game.step
    end
    GetTrainerServiceInfo = function(index)
        return game.names ~= nil and game.names[index] or nil
    end
    -- The list's top level as it is now: a rebuild in a test changes game.rows.
    local function topLevel()
        local top = {}
        for _, row in ipairs(game.rows) do
            local data = type(row) == "table" and { categoryInfo = { name = "Category" } } or { skillIndex = row }
            local size = type(row) == "table" and row[1] or 0
            table.insert(top, {
                GetData = function()
                    return data
                end,
                GetSize = function()
                    return size
                end,
            })
        end
        return top
    end
    local provider = {
        GetRootNode = function()
            return { GetNodes = topLevel }
        end,
    }
    ClassTrainerFrame = {
        IsShown = function()
            return true
        end,
        -- Train is on: the selection has nothing to finish after a rebuild.
        TrainButton = {
            IsEnabled = function()
                return true
            end,
            HookScript = function() end,
        },
        ScrollBox = {
            GetDataProvider = function()
                return provider
            end,
            ForEachFrame = function(_, func)
                for _, frame in ipairs(game.frames or {}) do
                    func({
                        name = {
                            GetText = function()
                                return frame.name
                            end,
                        },
                        GetID = function()
                            return frame.id
                        end,
                    })
                end
            end,
        },
    }
    ClassTrainerFrame_Update = function(retainScrollPosition)
        assert(retainScrollPosition == true, "the rebuild keeps the scroll position")
        rebuilt = rebuilt + 1
        if game.onRebuild ~= nil then
            game.onRebuild()
        end
    end
    Enum = { PlayerInteractionType = { Trainer = 7 } }
    C_PlayerInteractionManager = {
        IsInteractingWithNpcOfType = function(kind)
            return game.npc ~= false and kind == 7
        end,
    }
    C_Timer = { After = function() end }
    WowVisionDump = {}
    local ok, err = pcall(function()
        -- a window just opened: the watch starts afresh
        harness.module:onEvent("TRAINER_SHOW")
        for _, moment in ipairs(clock) do
            time = moment
            harness.module.watchServiceList()
        end
    end)
    local lines = WowVisionDump.trainer or {}
    for _, name in ipairs(names) do
        _G[name] = saved[name]
    end
    if not ok then
        error(err, 0)
    end
    return rebuilt, lines
end

testRunner:addSuite("Trainer list watch", {
    ["a list that matches the trainer is left alone"] = function(t)
        local rebuilt, lines = watchList({
            rows = { 1, { 2 }, 4 },
            services = 5,
            step = 5,
            frames = { { id = 1, name = "Fireball" } },
            names = { "Fireball" },
        }, { 0, 1, 2 })
        t:assertEqual(rebuilt, 0)
        t:assertEqual(#lines, 0)
    end,

    ["a service the list has no row for: the game's list is rebuilt, once the gap has lasted"] = function(t)
        local game = { rows = { 1, 2 }, services = 3 }
        game.onRebuild = function()
            game.rows = { 1, 2, 3 }
        end
        local rebuilt, lines = watchList(game, { 0, 0.1, 0.2 })
        t:assertEqual(rebuilt, 0, "still within the game's own update time")
        rebuilt, lines = watchList(game, { 0, 0.1, 0.4, 0.5, 1 })
        t:assertEqual(rebuilt, 1)
        t:assertEqual(#lines, 1)
        t:assertTrue(lines[1]:find("the list holds 2 services, the trainer has 3", 1, true) ~= nil)
        t:assertTrue(lines[1]:find("list rebuilt", 1, true) ~= nil)
    end,

    ["a gap the game closes by itself in time is not touched"] = function(t)
        local game = { rows = { 1, 2 }, services = 3 }
        local saved = GetTime
        local rebuilt = watchList(game, { 0, 0.1 })
        game.rows = { 1, 2, 3 }
        t:assertEqual(rebuilt, 0)
        -- the watch began afresh with the match: a new gap waits its own time again
        rebuilt = watchList(game, { 5, 5.1 })
        t:assertEqual(rebuilt, 0)
        t:assertEqual(GetTime, saved)
    end,

    ["a row on screen that shows another service than the trainer has there: rebuilt"] = function(t)
        local rebuilt, lines = watchList({
            rows = { 1, 2 },
            services = 2,
            frames = { { id = 1, name = "Fireball" }, { id = 2, name = "Frostbolt" } },
            names = { "Fireball", "Arcane Missiles" },
        }, { 0, 0.4 })
        t:assertEqual(rebuilt, 1)
        t:assertTrue(lines[1]:find("row 2 shows Frostbolt, the trainer has Arcane Missiles there", 1, true) ~= nil)
    end,

    ["a name the trainer has not loaded yet is no mismatch"] = function(t)
        local rebuilt = watchList({
            rows = { 1 },
            services = 1,
            frames = { { id = 1, name = "Unknown" } },
            names = {},
        }, { 0, 0.4, 0.8 })
        t:assertEqual(rebuilt, 0)
    end,

    ["in the pet's window (no trainer NPC) the list is not touched, the case is recorded once"] = function(t)
        local rebuilt, lines = watchList({ npc = false, rows = { 1, 2 }, services = 3 }, { 0, 0.4, 0.8, 1.2, 1.6 })
        t:assertEqual(rebuilt, 0)
        t:assertEqual(#lines, 1)
        t:assertTrue(lines[1]:find("left as it is", 1, true) ~= nil)
    end,

    ["a list the rebuild does not mend is not rebuilt for ever"] = function(t)
        local clock = {}
        for i = 0, 200 do
            clock[#clock + 1] = i * 0.2
        end
        local rebuilt, lines = watchList({ rows = { 1, 2 }, services = 3 }, clock)
        t:assertEqual(rebuilt, 20)
        t:assertEqual(#lines, 21)
        t:assertTrue(lines[21]:find("left as it is", 1, true) ~= nil)
    end,
})
