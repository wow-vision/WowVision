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
