-- Headless runner for the WoW-independent test suites (currently the graph
-- core). Runs under LuaJIT (or Lua 5.4), no game client needed.
--
-- Usage, from the repo root:
--   luajit tools/headless-tests.lua [suiteFilter] [-v]
--
-- Which interpreter: LuaJIT has to pass. It is the closest to the game's Lua
-- 5.1 and the builds install it anyway for tools/wownav-pack.lua. Lua 5.4
-- (lua tools/headless-tests.lua) passes too and is worth a second run, but
-- it accepts syntax the game does not, so it never stands in for LuaJIT.
-- Plain Lua 5.1 does not work: WoW's Lua passes xpcall's extra arguments on
-- to the called function (xpcall(f, handler, a, b)), LuaJIT and 5.4 do too,
-- plain 5.1 drops them. The code relies on it (utils.guardedCall,
-- graph/Screen.lua), so under plain 5.1 about 40 menu, scanner and
-- error-handling tests fail with "attempt to call global 'geterrorhandler'".
--
-- Only files with no WoW API dependencies can be loaded here; in-game suites
-- still run through /wowvision test.

tinsert = table.insert
tremove = table.remove
unpack = unpack or table.unpack
-- WoW's Lua 5.1 has math.atan2 (WowNav's fishing code uses it); Lua 5.3+ folded it into math.atan.
math.atan2 = math.atan2 or math.atan

-- WoW API stand-in: records the run script on the fake frame.
function ExecuteFrameScript(frame, script)
    if frame._scripts ~= nil then
        tinsert(frame._scripts, script)
    end
end

local namespace = {}
local function loadAddonFile(path)
    local chunk, err = loadfile(path)
    if chunk == nil then
        error(err)
    end
    return chunk("WowVision", namespace)
end

loadAddonFile("core/Class.lua")
loadAddonFile("core/fieldTypes.lua")

WowVision = {
    Class = namespace.Class, -- the new class library (core/Class.lua)
    NewClass = namespace.Class,
    classes = namespace.classes,
}

function WowVision:getLocale()
    -- Untranslated keys read back as themselves, like AceLocale's fallback.
    return setmetatable({}, {
        __index = function(_, key)
            return key
        end,
    })
end

loadAddonFile("core/testing/TestRunner.lua")

loadAddonFile("core/Event.lua")
loadAddonFile("core/navigation/maps/Router.lua")
loadAddonFile("core/navigation/maps/routerTests.lua")
loadAddonFile("core/navigation/atlas/MapDataset.lua")
loadAddonFile("core/navigation/atlas/datasetTests.lua")
loadAddonFile("core/navigation/stuckMath.lua")
loadAddonFile("core/navigation/stuckTests.lua")
loadAddonFile("core/navigation/remainingAnnounce.lua")
loadAddonFile("core/navigation/remainingAnnounceTests.lua")
loadAddonFile("core/navigation/breathSteps.lua")
loadAddonFile("core/navigation/breathTests.lua")
loadAddonFile("core/navigation/stateRepeat.lua")
loadAddonFile("core/navigation/stateRepeatTests.lua")
loadAddonFile("core/navigation/visitedStore.lua")
loadAddonFile("core/navigation/visitedTests.lua")
loadAddonFile("core/navigation/mapCoordinates.lua")
loadAddonFile("core/navigation/mapCoordinatesTests.lua")
loadAddonFile("core/navigation/customPoints.lua")
loadAddonFile("core/navigation/customPointsTests.lua")
loadAddonFile("core/navigation/corpseFind.lua")
loadAddonFile("core/navigation/corpseTests.lua")
loadAddonFile("core/navigation/unitPosition.lua")
loadAddonFile("core/navigation/unitPositionTests.lua")
loadAddonFile("core/navigation/targetFind.lua")
loadAddonFile("core/navigation/targetTests.lua")

-- What the player bumps into: the logic, then the bump data of every client (mapdata/bumps, tools/bumps/pack.lua).
loadAddonFile("core/navigation/bumpLogic.lua")
-- (the packed data is unpacked by the game's C_EncodingUtil; offline by tools/bumps/inflate.lua)
WowVision.bumpLogic.inflate = dofile("tools/bumps/inflate.lua")
for _, client in ipairs({ "era", "tbc", "forever" }) do
    local base = "mapdata/bumps/" .. client .. "/"
    local xml = io.open(base .. "data.xml", "r")
    if xml ~= nil then
        local text = xml:read("*a")
        xml:close()
        for name in text:gmatch('<Script file="([^"]+)"') do
            loadAddonFile(base .. name)
        end
    end
end
loadAddonFile("core/navigation/bumpTests.lua")

-- WowNav routes: Broesel's engine (camelot/wownav/engine) on his real data, packed into mapdata/WowNavPacked by
-- tools/wownav-pack.lua (its data.xml); without the packed data only the parts that need no network run.
loadAddonFile("camelot/wownav/engine/NavNetwork.lua")
loadAddonFile("camelot/wownav/engine/Guidance.lua")
loadAddonFile("camelot/wownav/engine/TargetCatalog.lua")
loadAddonFile("camelot/wownav/engine/TargetResolver.lua")
loadAddonFile("camelot/wownav/engine/DockNavigation.lua")
loadAddonFile("camelot/wownav/engine/TransitActivation.lua")
loadAddonFile("camelot/wownav/engine/FishingNavigation.lua")
do
    local base = "mapdata/WowNavPacked/"
    local xml = io.open(base .. "data.xml", "r")
    if xml ~= nil then
        local text = xml:read("*a")
        xml:close()
        for name in text:gmatch('<Script file="([^"]+)"') do
            dofile(base .. name:gsub("\\", "/"))
        end
    end
end
loadAddonFile("camelot/wownav/text.lua")
loadAddonFile("camelot/wownav/textTests.lua")
loadAddonFile("camelot/wownav/catalog.lua")
loadAddonFile("camelot/wownav/route.lua")
loadAddonFile("camelot/wownav/dock.lua")
loadAddonFile("camelot/wownav/fishing.lua")
loadAddonFile("camelot/wownav/danger.lua")
loadAddonFile("camelot/wownav/tests.lua")

-- Movement intent: stand-ins record the hooks and the event frame so the
-- suite can play the game's side.
do
    local hooks, eventFrame = {}, nil
    local game = { moving = false, falling = false, combat = false, now = 0 }
    function GetTime()
        return game.now
    end
    function UnitAffectingCombat(unit)
        return unit == "player" and game.combat
    end
    function IsPlayerMoving()
        return game.moving
    end
    function IsFalling()
        return game.falling
    end
    local savedHook, savedCreateFrame = hooksecurefunc, CreateFrame
    hooksecurefunc = function(name, hook)
        hooks[name] = hooks[name] or {}
        tinsert(hooks[name], hook)
    end
    CreateFrame = function()
        eventFrame = { events = {} }
        function eventFrame:RegisterEvent(event)
            self.events[event] = true
        end
        function eventFrame:SetScript(_, script)
            self.onEvent = script
        end
        return eventFrame
    end
    loadAddonFile("core/movement.lua")
    hooksecurefunc, CreateFrame = savedHook, savedCreateFrame

    local movement = WowVision.movement
    local function call(name)
        for _, hook in ipairs(hooks[name]) do
            hook()
        end
    end
    local function event(name)
        if eventFrame.events[name] then
            eventFrame.onEvent(eventFrame, name)
        end
    end
    local function reset()
        for key in pairs(movement.flags) do
            movement.flags[key] = false
        end
        game.moving, game.falling, game.combat = false, false, false
        movement.attacking = false
    end

    WowVision.testing.testRunner:addSuite("Movement", {
        ["autorun cancelled by a movement key does not invert the next toggle"] = function(t)
            reset()
            call("ToggleAutoRun")
            t:assertTrue(movement.flags.autorun)
            -- Forward cancels autorun in the game, without StopAutoRun.
            call("MoveForwardStart")
            call("MoveForwardStop")
            event("PLAYER_STOPPED_MOVING")
            t:assertFalse(movement.flags.autorun)
            call("ToggleAutoRun")
            t:assertTrue(movement.flags.autorun)
        end,

        ["turning follows the game's turning events"] = function(t)
            reset()
            movement.turning = false
            event("PLAYER_STARTED_TURNING")
            t:assertTrue(movement.turning)
            event("PLAYER_STOPPED_TURNING")
            t:assertFalse(movement.turning)
        end,

        ["follow ends with AUTOFOLLOW_END"] = function(t)
            reset()
            call("FollowUnit")
            t:assertTrue(movement.flags.following)
            event("AUTOFOLLOW_END")
            t:assertFalse(movement.flags.following)
        end,

        ["the game walking the player counts as moving, a fall does not"] = function(t)
            reset()
            t:assertFalse(movement:isMoving())
            -- The interact key walks the player with no key held.
            game.moving = true
            t:assertTrue(movement:isMoving())
            game.falling = true
            t:assertFalse(movement:isMoving())
            -- A held key still counts while falling, as before.
            call("MoveForwardStart")
            t:assertTrue(movement:isMoving())
            call("MoveForwardStop")
        end,

        ["a movement key or autorun notes the time of the command"] = function(t)
            reset()
            movement.lastCommandAt = 0
            game.now = 5
            call("MoveForwardStart")
            t:assertEqual(movement.lastCommandAt, 5)
            call("MoveForwardStop")
            game.now = 7
            call("ToggleAutoRun")
            t:assertEqual(movement.lastCommandAt, 7)
            -- Turning is no translation command.
            game.now = 9
            call("TurnLeftStart")
            t:assertEqual(movement.lastCommandAt, 7)
            call("TurnLeftStop")
        end,

        ["in combat, auto-attack with no key held is the game chasing the enemy"] = function(t)
            reset()
            t:assertFalse(movement:isChasing())
            event("PLAYER_ENTER_COMBAT")
            -- The walk up to the enemy, before the fight: obstacles count.
            t:assertFalse(movement:isChasing())
            game.combat = true
            t:assertTrue(movement:isChasing())
            -- A held key makes the movement yours again: walls still count.
            call("MoveForwardStart")
            t:assertFalse(movement:isChasing())
            call("MoveForwardStop")
            t:assertTrue(movement:isChasing())
            event("PLAYER_LEAVE_COMBAT")
            t:assertFalse(movement:isChasing())
        end,

        ["a stale key flag does not count while the game says standing"] = function(t)
            reset()
            -- The Stop function never ran: the flag stays on.
            call("MoveForwardStart")
            t:assertFalse(movement:isMoving())
            game.moving = true
            t:assertTrue(movement:isMoving())
            call("MoveForwardStop")
        end,
    })
end
loadAddonFile("core/navigation/camera.lua")
loadAddonFile("core/navigation/cameraTests.lua")
loadAddonFile("core/navigation/maps/turnMath.lua")
loadAddonFile("core/navigation/maps/turnTests.lua")
loadAddonFile("core/navigation/maps/unitAim.lua")
loadAddonFile("core/navigation/maps/unitAimTests.lua")
loadAddonFile("core/quests/Adapter.lua")
loadAddonFile("core/quests/tests.lua")
-- the Questie backend (a stand-in Questie in the WowNav danger tests)
loadAddonFile("classic/quests/questie.lua")
loadAddonFile("core/quests/completion.lua")
loadAddonFile("core/quests/completionTests.lua")
loadAddonFile("core/quests/nearbyEngine.lua")
loadAddonFile("core/quests/nearbyEngineTests.lua")
-- The quest scanner over a stand-in quest module: the snapshot it builds
-- from and the live log it reads while open (core/quests/scannerLiveTests.lua).
do
    local harness = { providers = {}, snapshot = {}, log = {} }
    local savedBase = WowVision.base
    local questModule = { L = setmetatable({}, {
        __index = function(_, key)
            return key
        end,
    }) }
    -- the module's settings as the scanner reads them (Sort Quests by Proximity off: the log's order)
    questModule.settings = { sortByProximity = false }
    harness.settings = questModule.settings
    function questModule:inProgress()
        return harness.snapshot
    end
    function questModule:targets()
        return {}
    end
    function questModule:objectiveTargets()
        return {}
    end
    function questModule:markerTarget()
        return nil
    end
    function questModule:gameMarkerTarget()
        return nil
    end
    function questModule:hasSource()
        return true
    end
    function questModule:isReady()
        return true
    end
    WowVision.base = {
        quests = questModule,
        scanner = {
            registerProvider = function(_, provider)
                harness.providers[provider.key] = provider
            end,
        },
    }
    -- module.lua only parses headless; the stand-in log answers instead, put
    -- in place by each live test and taken out after it
    harness.gameQuestEntry = function(questId)
        return harness.log[questId]
    end
    loadAddonFile("core/quests/scanner.lua")
    WowVision.quests._scannerLiveHarness = harness
    loadAddonFile("core/quests/scannerLiveTests.lua")
    WowVision.base = savedBase
end
loadAddonFile("core/quests/tooltip.lua")
loadAddonFile("core/quests/tooltipTests.lua")
loadAddonFile("core/quests/zones.lua")
loadAddonFile("core/quests/zonesTests.lua")
loadAddonFile("core/minimap/logic.lua")
loadAddonFile("core/minimap/gatheringNames.lua")
loadAddonFile("core/minimap/tests.lua")
-- Name sources (camelot/nameSources): the walk and the dictionaries, then module.lua against a stand-in WowNav module
-- whose setting is a real settings class, so turning it on reaches the module as in the game.
do
    local savedBase = WowVision.base
    loadAddonFile("camelot/nameSources/namespace.lua")
    loadAddonFile("camelot/nameSources/names.lua")
    loadAddonFile("camelot/nameSources/sources.lua")
    local harness = { commands = {}, events = {}, defaults = {} }
    local stub = { L = WowVision:getLocale() }
    function stub:setLabel() end
    function stub:getEnabled()
        return self.enabled ~= false
    end
    function stub:registerCommand(config)
        harness.commands[config.name] = config
    end
    function stub:registerEvent(...)
        tinsert(harness.events, { ... })
    end
    function stub:hasUpdate(func)
        self.update = func
    end
    function stub:hasSettings()
        local settingsClass = WowVision.Class("Settings:nameSourcesTest")
        self.settings = settingsClass:new()
        return {
            add = function(_, def)
                settingsClass:addFields({ def })
                harness.defaults[def.key] = def.default
                return settingsClass:getField(def.key)
            end,
        }
    end
    harness.module = stub
    WowVision.base = {
        navigation = {
            wownav = {
                createModule = function()
                    return stub
                end,
            },
        },
    }
    loadAddonFile("camelot/nameSources/module.lua")
    WowVision.base = savedBase
    WowVision._nameSourcesTestHarness = harness
    loadAddonFile("camelot/nameSources/tests.lua")
    WowVision._nameSourcesTestHarness = nil
end
loadAddonFile("retail/groupHealth/logic.lua")
loadAddonFile("retail/groupHealth/voices.lua")
loadAddonFile("retail/groupHealth/tests.lua")
loadAddonFile("retail/petHealth/logic.lua")
loadAddonFile("retail/petHealth/tests.lua")
loadAddonFile("retail/auction/prices.lua")
loadAddonFile("retail/auction/ReplicateScanner.lua")
loadAddonFile("retail/auction/tests.lua")
-- The Details damage meter (camelot/detailsMeter): its files, then module.lua against a stand-in window module as
-- many times as a test asks (harness.load takes the addons that count as loaded; loadOther keeps the first load's
-- namespace untouched).
do
    for _, file in ipairs({ "namespace", "text", "game", "data", "screen", "menu" }) do
        loadAddonFile("camelot/detailsMeter/" .. file .. ".lua")
    end
    local harness = {}
    function harness.load(loaded)
        local savedBase, savedLoaded = WowVision.base, WowVision.loadedAddons
        local registered = { bindings = {}, commands = {} }
        local stub = nil
        WowVision.base = {
            windows = {
                createModule = function()
                    stub = { L = WowVision:getLocale() }
                    function stub:setLabel() end
                    function stub:registerBinding(info)
                        tinsert(registered.bindings, info)
                    end
                    function stub:registerCommand(config)
                        registered.commands[config.name] = config
                    end
                    function stub:hasSettings()
                        local settingsClass = WowVision.Class("Settings:detailsMeterTest")
                        self.settings = settingsClass:new()
                        return {
                            add = function(_, def)
                                settingsClass:addFields({ def })
                                return settingsClass:getField(def.key)
                            end,
                        }
                    end
                    return stub
                end,
            },
        }
        WowVision.loadedAddons = loaded
        loadAddonFile("camelot/detailsMeter/module.lua")
        WowVision.base, WowVision.loadedAddons = savedBase, savedLoaded
        return stub, registered
    end
    function harness.loadOther(loaded)
        local ns = WowVision.detailsMeter
        local saved = {}
        for key, value in pairs(ns) do
            saved[key] = value
        end
        local stub, registered = harness.load(loaded)
        for key in pairs(ns) do
            ns[key] = nil
        end
        for key, value in pairs(saved) do
            ns[key] = value
        end
        return stub, registered
    end
    WowVision._detailsMeterTestHarness = harness
end
loadAddonFile("core/colors/names.lua")
loadAddonFile("core/colors/colors.lua")
loadAddonFile("core/colors/tests.lua")
loadAddonFile("core/windows/bars/lock.lua")
loadAddonFile("core/windows/bars/totems.lua")
loadAddonFile("core/windows/bars/tests.lua")
loadAddonFile("core/windows/bars/totemsTests.lua")
loadAddonFile("core/windows/junkStore.lua")
loadAddonFile("core/windows/junkStoreTests.lua")
loadAddonFile("core/targeting/softTargeting.lua")
loadAddonFile("core/targeting/softTargetingTests.lua")
loadAddonFile("core/ui modules/enemyCount.lua")
loadAddonFile("core/ui modules/enemyCountTests.lua")
loadAddonFile("core/ui modules/aggro.lua")
loadAddonFile("core/ui modules/aggroTests.lua")
loadAddonFile("core/ui modules/speechQueueTests.lua")
loadAddonFile("core/ui modules/gameDefaults.lua")
loadAddonFile("core/ui modules/gameDefaultsTests.lua")
loadAddonFile("core/db.lua")
loadAddonFile("core/dbTests.lua")
loadAddonFile("core/utils.lua")
loadAddonFile("core/utilsTests.lua")
loadAddonFile("core/scanner/nearest.lua")
loadAddonFile("core/scanner/nearestTests.lua")
loadAddonFile("core/secrets.lua")
loadAddonFile("core/secretsTests.lua")
loadAddonFile("core/crowdControl.lua")
loadAddonFile("core/crowdControlTests.lua")
loadAddonFile("core/scriptsCheck.lua")
loadAddonFile("core/scriptsCheckTests.lua")
loadAddonFile("core/windows/bagLists.lua")
loadAddonFile("core/windows/bagListsTests.lua")
-- Auction hints (camelot/auctionHints): the pure files, then the module against a stand-in window module as many
-- times as a test asks (harness.load takes the addons that count as loaded).
loadAddonFile("camelot/auctionHints/market.lua")
loadAddonFile("camelot/auctionHints/logic.lua")
loadAddonFile("camelot/auctionHints/tests.lua")
do
    local harness = {}
    function harness.load(loaded)
        local savedBase, savedLoaded = WowVision.base, WowVision.loadedAddons
        local savedLists = WowVision.bagLists.lists
        local savedStops = WowVision.bagLists.stops
        WowVision.bagLists.lists, WowVision.bagLists.stops = {}, {}
        local registered = { commands = {} }
        local module = nil
        local stub = { L = WowVision:getLocale() }
        function stub:setLabel() end
        function stub:getEnabled()
            return self.enabled ~= false
        end
        function stub:hasSettings()
            local settingsClass = WowVision.Class("Settings:auctionHintsTest")
            self.settings = settingsClass:new()
            return {
                add = function(_, def)
                    settingsClass:addFields({ def })
                    return settingsClass:getField(def.key)
                end,
            }
        end
        function stub:registerCommand(config)
            registered.commands[config.name] = config
        end
        function stub:registerEvent() end
        WowVision.base = {
            windows = {
                createModule = function(_, key)
                    module = stub
                    registered.key = key
                    return stub
                end,
            },
        }
        WowVision.loadedAddons = loaded
        loadAddonFile("camelot/auctionHints/module.lua")
        registered.lists, registered.stops = WowVision.bagLists.lists, WowVision.bagLists.stops
        WowVision.base, WowVision.loadedAddons = savedBase, savedLoaded
        WowVision.bagLists.lists, WowVision.bagLists.stops = savedLists, savedStops
        return module, registered
    end
    WowVision._auctionHintsTestHarness = harness
    loadAddonFile("camelot/auctionHints/moduleTests.lua")
    WowVision._auctionHintsTestHarness = nil
end
loadAddonFile("core/windows/newItems.lua")
loadAddonFile("core/windows/newItemsTests.lua")
-- The group health monitor's module: loaded against a stand-in module whose settings are a real settings class (as
-- Module:hasSettings makes them), so a setting's change reaches the module as in the game. The suite stubs the
-- game's unit functions per test.
do
    local savedBase = WowVision.base
    local stub = { key = "groupHealth", L = WowVision:getLocale() }
    local noop = function() end
    stub.setLabel, stub.registerEvent, stub.registerBinding, stub.hasUpdate = noop, noop, noop, noop
    function stub:hasSettings()
        if self.settingsFacade == nil then
            local settingsClass = WowVision.Class("Settings:groupHealthTest")
            self.settings = settingsClass:new()
            self.settingsFacade = {
                add = function(_, def)
                    settingsClass:addFields({ def })
                    return settingsClass:getField(def.key)
                end,
            }
        end
        return self.settingsFacade
    end
    WowVision.base = {
        groupHealth = stub,
        createModule = function()
            return stub
        end,
    }
    loadAddonFile("retail/groupHealth/module.lua")
    loadAddonFile("retail/groupHealth/dispel.lua")
    WowVision.base = savedBase
    WowVision.groupHealth._moduleTestHarness = stub
end
loadAddonFile("retail/groupHealth/moduleTests.lua")
loadAddonFile("retail/groupHealth/dispelTests.lua")
-- The pet health module: loaded against a stand-in module that keeps its key
-- and events and whose settings are a real settings class. The suite stubs the
-- game's pet functions per test.
do
    local savedBase = WowVision.base
    local stub = { key = "petHealth", L = WowVision:getLocale() }
    local harness = { module = stub, bindings = {}, events = {} }
    stub.setLabel = function() end
    function stub:registerEvent(...)
        tinsert(harness.events, { ... })
    end
    function stub:registerBinding(info)
        tinsert(harness.bindings, info)
    end
    function stub:hasUpdate(func)
        self.update = func
    end
    function stub:hasSettings()
        local settingsClass = WowVision.Class("Settings:petHealthTest")
        self.settings = settingsClass:new()
        return {
            add = function(_, def)
                settingsClass:addFields({ def })
                return settingsClass:getField(def.key)
            end,
        }
    end
    WowVision.base = {
        createModule = function()
            return stub
        end,
    }
    loadAddonFile("retail/petHealth/module.lua")
    WowVision.base = savedBase
    WowVision.petHealth._moduleTestHarness = harness
end
loadAddonFile("retail/petHealth/moduleTests.lua")
loadAddonFile("camelot/worldRefresh.lua")
loadAddonFile("camelot/worldRefreshTests.lua")
-- The loot browser over AtlasLoot (camelot/atlasLoot): its files, then module.lua against a stand-in window module
-- as many times as a test asks (harness.load takes the addons that count as loaded; loadOther keeps the first load's
-- namespace untouched).
do
    loadAddonFile("camelot/atlasLoot/namespace.lua")
    loadAddonFile("camelot/atlasLoot/game.lua")
    loadAddonFile("camelot/atlasLoot/loot.lua")
    loadAddonFile("camelot/atlasLoot/screen.lua")
    local harness = {}
    function harness.load(loaded)
        local savedBase, savedLoaded = WowVision.base, WowVision.loadedAddons
        local registered = { bindings = {}, commands = {}, events = {}, windows = {} }
        local stub = nil
        local base = {
            windows = {
                createModule = function()
                    stub = { L = WowVision:getLocale() }
                    function stub:setLabel() end
                    function stub:getEnabled()
                        return true
                    end
                    function stub:registerWindow(config)
                        tinsert(registered.windows, config)
                    end
                    function stub:registerBinding(info)
                        tinsert(registered.bindings, info)
                    end
                    function stub:registerCommand(config)
                        registered.commands[config.name] = config
                    end
                    function stub:registerEvent(...)
                        tinsert(registered.events, { ... })
                    end
                    function stub:hasSettings()
                        local settingsClass = WowVision.Class("Settings:atlasLootTest")
                        self.settings = settingsClass:new()
                        return {
                            add = function(_, def)
                                settingsClass:addFields({ def })
                                return settingsClass:getField(def.key)
                            end,
                        }
                    end
                    return stub
                end,
            },
        }
        WowVision.base, WowVision.loadedAddons = base, loaded
        loadAddonFile("camelot/atlasLoot/module.lua")
        WowVision.base, WowVision.loadedAddons = savedBase, savedLoaded
        return stub, registered
    end
    function harness.loadOther(loaded)
        local ns = WowVision.atlasLoot
        local saved = {}
        for _, key in ipairs({ "module", "settings", "toggle" }) do
            saved[key] = ns[key]
        end
        local stub, registered = harness.load(loaded)
        for key, value in pairs(saved) do
            ns[key] = value
        end
        return stub, registered
    end
    WowVision._atlasLootTestHarness = harness
    loadAddonFile("camelot/atlasLoot/tests.lua")
    WowVision._atlasLootTestHarness = nil
end
loadAddonFile("camelot/petTraining.lua")
loadAddonFile("camelot/petTrainingTests.lua")
-- RestedXP (camelot/restedXP): its files, then module.lua against a stand-in window module as many times as a test
-- asks (harness.load takes the addons that count as loaded; loadOther keeps the first load's namespace untouched).
do
    for _, file in ipairs({ "namespace", "text", "source", "options", "menu", "guidance", "import", "game", "screens" }) do
        loadAddonFile("camelot/restedXP/" .. file .. ".lua")
    end
    local harness = {}
    function harness.load(loaded)
        local savedBase, savedLoaded = WowVision.base, WowVision.loadedAddons
        local registered = { bindings = {}, commands = {}, windows = {}, events = {} }
        local stub = nil
        WowVision.base = {
            windows = {
                createModule = function()
                    stub = { L = WowVision:getLocale() }
                    function stub:setLabel() end
                    function stub:registerBinding(info)
                        tinsert(registered.bindings, info)
                    end
                    function stub:registerCommand(config)
                        registered.commands[config.name] = config
                    end
                    function stub:registerWindow(config)
                        registered.windows[config.name] = config
                    end
                    function stub:registerEvent(...)
                        tinsert(registered.events, { ... })
                    end
                    function stub:hasUpdate(func)
                        self.update = func
                    end
                    function stub:hasSettings()
                        local settingsClass = WowVision.Class("Settings:restedXPTest")
                        self.settings = settingsClass:new()
                        return {
                            add = function(_, def)
                                settingsClass:addFields({ def })
                                return settingsClass:getField(def.key)
                            end,
                        }
                    end
                    return stub
                end,
            },
        }
        WowVision.loadedAddons = loaded
        loadAddonFile("camelot/restedXP/module.lua")
        WowVision.base, WowVision.loadedAddons = savedBase, savedLoaded
        return stub, registered
    end
    function harness.loadOther(loaded)
        local ns = WowVision.restedXP
        local saved = {}
        for key, value in pairs(ns) do
            saved[key] = value
        end
        local stub, registered = harness.load(loaded)
        for key in pairs(ns) do
            ns[key] = nil
        end
        for key, value in pairs(saved) do
            ns[key] = value
        end
        return stub, registered
    end
    WowVision._restedXPTestHarness = harness
    loadAddonFile("camelot/restedXP/tests.lua")
    WowVision._restedXPTestHarness = nil
end
loadAddonFile("core/gameDB/itemQuality.lua")
loadAddonFile("core/gameDB/itemCompare.lua")
loadAddonFile("core/gameDB/itemCompareTests.lua")
loadAddonFile("core/ui/input/heldKeys.lua")
loadAddonFile("core/ui/input/heldKeysTests.lua")
loadAddonFile("core/ui/input/padLogic.lua")
loadAddonFile("core/ui/input/padLogicTests.lua")
loadAddonFile("core/ttsCacheBust.lua")
loadAddonFile("core/ttsCacheBustTests.lua")
loadAddonFile("core/speechInterrupt.lua")
loadAddonFile("core/speechInterruptTests.lua")
loadAddonFile("core/speechTags.lua")
loadAddonFile("core/speechTagsTests.lua")
loadAddonFile("core/speechSounds.lua")
loadAddonFile("core/speechSoundsTests.lua")
loadAddonFile("core/chat/links.lua")
loadAddonFile("core/chat/linkTests.lua")
loadAddonFile("core/chat/tabs.lua")
loadAddonFile("core/chat/tabTests.lua")
loadAddonFile("core/chat/echo.lua")
loadAddonFile("core/chat/echoTests.lua")
loadAddonFile("core/ClassTests.lua")
loadAddonFile("core/ttsVoiceTests.lua")
loadAddonFile("core/errors/utils.lua")
loadAddonFile("core/errors/tests.lua")

-- The component registry and the systems above it, all on the class library.
loadAddonFile("core/Registry.lua")
loadAddonFile("core/ui/WindowManager.lua")
loadAddonFile("core/ui/Window.lua")
loadAddonFile("core/ui/windowTests.lua")
loadAddonFile("core/templates/templates.lua")
loadAddonFile("core/templates/tests.lua")
loadAddonFile("core/components/components.lua")
loadAddonFile("core/components/RegistryType.lua")
loadAddonFile("core/components/ClassRegistryType.lua")
loadAddonFile("core/components/ComponentRegistry.lua")
loadAddonFile("core/components/tests.lua")

-- The tooltip reader's comparison blocks (the frames are the game's side).
strtrim = strtrim or function(text)
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end
loadAddonFile("core/ui/tooltip/TooltipReader.lua")
loadAddonFile("core/ui/tooltip/Tooltip.lua")
loadAddonFile("core/ui/tooltip/comparisonTests.lua")
loadAddonFile("core/ui/tooltip/TooltipType.lua")
loadAddonFile("core/ui/tooltip/types/GameTooltip.lua")
loadAddonFile("core/ui/tooltip/types/gameTooltipTests.lua")
-- The tooltip keys' module (the vendor price key), against a stand-in window module.
do
    local savedBase = WowVision.base
    local harness = { bindings = {} }
    local module = { L = WowVision:getLocale() }
    function module:setLabel() end
    function module:registerBinding(info)
        harness.bindings[info.key] = info
    end
    WowVision.base = {
        ui = {
            createModule = function()
                return module
            end,
        },
    }
    loadAddonFile("core/ui modules/tooltip.lua")
    WowVision.base = savedBase
    harness.module = module
    WowVision._tooltipPriceTestHarness = harness
    loadAddonFile("core/ui modules/tooltipPriceTests.lua")
    WowVision._tooltipPriceTestHarness = nil
end
loadAddonFile("retail/questLogTooltip.lua")
loadAddonFile("retail/questLogTooltipTests.lua")
loadAddonFile("retail/questDifficulty.lua")
loadAddonFile("retail/questDifficultyTests.lua")

-- Object types read the game on demand: their spoken lines run here with
-- stand-ins for the game functions they call.
loadAddonFile("core/templates/Template.lua")
loadAddonFile("core/objects/objects.lua")
loadAddonFile("core/objects/types/type.lua")
loadAddonFile("core/objects/types/PlayerXP.lua")
loadAddonFile("core/objects/types/PlayerMoney.lua")
loadAddonFile("core/objects/types/PlayerBags.lua")
loadAddonFile("core/objects/types/PlayerDurability.lua")
loadAddonFile("core/objects/types/PlayerMail.lua")
loadAddonFile("core/objects/types/Hearthstone.lua")
loadAddonFile("core/objects/types/GameClock.lua")
loadAddonFile("core/objects/types/tests.lua")

-- Alerts construct at every module load in game; a construction smoke here
-- catches recursion/typo failures the parse check cannot.
loadAddonFile("core/alerts/alerts.lua")
loadAddonFile("core/alerts/outputs.lua")
loadAddonFile("core/audio/channelTests.lua")
loadAddonFile("core/audio/beaconVolumeTests.lua")

-- The real Module, for what it does with the stores. Its frames, bindings
-- and profiler are the game's side: stand-ins, in place only while Module.lua
-- loads and while a module is built, since the tests run long after this.
do
    local function libStub()
        return {
            NewLocale = function()
                return {}
            end,
            GetLocale = function()
                return {}
            end,
        }
    end
    local function frame()
        return { SetScript = function() end }
    end
    local standIn = {
        new = function()
            return {
                getDefaultDB = function()
                    return {}
                end,
                -- the profiler's side: off, as the game's starts
                start = function() end,
                stop = function() end,
            }
        end,
    }
    local function withStandIns(body, ...)
        local savedLibStub, savedCreateFrame = LibStub, CreateFrame
        local savedInput, savedProfiler = WowVision.input, WowVision.Profiler
        LibStub, CreateFrame = libStub, frame
        WowVision.input, WowVision.Profiler = { BindingSet = standIn }, standIn
        body(...)
        LibStub, CreateFrame = savedLibStub, savedCreateFrame
        WowVision.input, WowVision.Profiler = savedInput, savedProfiler
    end
    withStandIns(loadAddonFile, "core/module/Module.lua")
    local Module = WowVision.Module
    local initialize = Module.initialize
    function Module:initialize(key)
        withStandIns(initialize, self, key)
    end
    loadAddonFile("core/module/alertScopeTests.lua")
    loadAddonFile("core/module/updateTests.lua")
end

-- The buffer family on the new class system: construction and db round trip.
loadAddonFile("core/ViewList.lua")
loadAddonFile("core/buffers/Buffer.lua")
loadAddonFile("core/buffers/BufferItem.lua")
loadAddonFile("core/buffers/items/ObjectItem.lua")
loadAddonFile("core/buffers/items/MessageItem.lua")
loadAddonFile("core/buffers/BufferGroup.lua")
loadAddonFile("core/buffers/types/StaticBuffer.lua")
loadAddonFile("core/buffers/types/TrackedBuffer.lua")
loadAddonFile("core/MessageStore.lua")
loadAddonFile("core/buffers/types/MessageBuffer.lua")
loadAddonFile("core/buffers/types/ChatTabBuffer.lua")
-- The aura buffer reads the game's aura list by index; a small fake one here.
local fakeAuras = {
    player = { HELPFUL = { { name = "Mark of the Wild", applications = 0, duration = 3600, dispelName = "Magic" } }, HARMFUL = {} },
    target = {
        HARMFUL = {
            { name = "Moonfire", applications = 0, duration = 18, dispelName = "Magic" },
            { name = "Sunfire", applications = 3, duration = 0, dispelName = "" },
        },
        HELPFUL = {},
    },
}
local fakeUnits = { player = true, target = true }
local fakeTooltips = {
    Moonfire = { "Moonfire", "Burns the target.", "12 seconds remaining" },
    Sunfire = { "Sunfire", "Burns." },
    ["Mark of the Wild"] = { "Mark of the Wild", "59 minutes remaining" },
}
C_UnitAuras = C_UnitAuras or {}
C_UnitAuras.GetAuraDataByIndex = function(unit, index, filter)
    local base = filter:match("^(%u+)")
    local list = fakeAuras[unit] and fakeAuras[unit][base]
    return list and list[index] or nil
end
UnitExists = function(unit)
    return fakeUnits[unit] == true
end
-- The game refuses the index read for restricted units; the tooltip still fills.
local restrictedUnits = {}
local fakeIndexRead = C_UnitAuras.GetAuraDataByIndex
C_UnitAuras.GetAuraDataByIndex = function(unit, index, filter)
    if restrictedUnits[unit] then
        error("GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'WowVision'")
    end
    return fakeIndexRead(unit, index, filter)
end
loadAddonFile("core/buffers/types/AuraBuffer.lua")
local scanLines = {}
local scanName = nil
local fakeDispelTypes = {}
WowVision.buffers.AuraBuffer.scanner = {
    fill = function(unit, index, filter)
        local aura = fakeIndexRead(unit, index, filter)
        scanLines = aura and fakeTooltips[aura.name] or {}
        scanName = aura and aura.name or nil
        return #scanLines
    end,
    line = function(index)
        return scanLines[index]
    end,
    right = function(index)
        return index == 1 and fakeDispelTypes[scanName] or nil
    end,
}
WowVision.testing.testRunner:addSuite("AuraBufferStacks", {
    ["under restriction the player's stacks come from Blizzard's buttons"] = function(t)
        local AuraBuffer = WowVision.buffers.AuraBuffer
        local countShown = true
        local count = {
            IsShown = function()
                return countShown
            end,
            GetText = function()
                return "3"
            end,
        }
        local button = {
            hasValidInfo = true,
            unit = "player",
            Count = count,
            buttonInfo = { auraType = "Buff", index = 1 },
        }
        local savedBuff = BuffFrame
        local function read(unit, filter)
            local item = AuraBuffer.AuraItem:new({ unit = unit, filter = filter, index = 1, harmful = false })
            return item:getFocusString()
        end
        BuffFrame = { auraFrames = { { hasValidInfo = false }, button } }
        restrictedUnits.player = true
        local body = function()
            t:assertEqual(read("player", "HELPFUL"), "Mark of the Wild, 3 stacks, 59 minutes remaining")

            -- A filter renumbers the positions: another aura's count must not be said
            t:assertEqual(read("player", "HELPFUL|PLAYER"), "Mark of the Wild, 59 minutes remaining")

            countShown = false
            t:assertEqual(read("player", "HELPFUL"), "Mark of the Wild, 59 minutes remaining")
            countShown = true

            -- Another aura's button, a weapon enchant, another unit: none of them count
            button.buttonInfo = { auraType = "Buff", index = 2 }
            t:assertEqual(read("player", "HELPFUL"), "Mark of the Wild, 59 minutes remaining")
            button.buttonInfo = { auraType = "TempEnchant", index = 1 }
            t:assertEqual(read("player", "HELPFUL"), "Mark of the Wild, 59 minutes remaining")
            button.buttonInfo = { auraType = "Buff", index = 1 }
            button.unit = "vehicle"
            t:assertEqual(read("player", "HELPFUL"), "Mark of the Wild, 59 minutes remaining")
            button.unit = "player"

            -- A button that throws costs the stacks, not the line
            button.Count = {}
            t:assertEqual(read("player", "HELPFUL"), "Mark of the Wild, 59 minutes remaining")

            BuffFrame = nil
            t:assertEqual(read("player", "HELPFUL"), "Mark of the Wild, 59 minutes remaining")
        end
        local ok, err = pcall(body)
        restrictedUnits.player = nil
        BuffFrame = savedBuff
        if not ok then
            error(err, 0)
        end
    end,
})

WowVision.testing.testRunner:addSuite("AuraBufferRefresh", {
    ["entering or walking the buffer counts the auras again, with no event from the game"] = function(t)
        local savedSpeak, savedGetTime = WowVision.speak, GetTime
        local spoken = {}
        WowVision.speak = function(_, text)
            spoken[#spoken + 1] = text
        end
        local clock = 0
        GetTime = function()
            return clock
        end
        local list = fakeAuras.target.HARMFUL
        local savedList = { unpack(list) }
        local body = function()
            local buffer = WowVision.buffers:create("Aura", { label = "Debuffs", sources = { "target:HARMFUL" } })
            t:assertEqual(#buffer.items, 2)

            -- a new debuff lands; the game sends nothing
            tinsert(list, { name = "Insect Swarm", applications = 0, duration = 0, dispelName = "" })
            fakeTooltips["Insect Swarm"] = { "Insect Swarm" }
            clock = 1
            buffer:UIMoveItem(1)
            t:assertEqual(#buffer.items, 3, "walking counts again")
            buffer:UIMoveItem(1)
            buffer:UIMoveItem(1)
            t:assertTrue(spoken[#spoken]:find("Insect Swarm", 1, true) ~= nil, "the new debuff is reached")

            -- two debuffs end; entering the buffer reads the list as it is
            table.remove(list)
            table.remove(list)
            clock = 2
            local text = buffer:getFocusString()
            t:assertEqual(#buffer.items, 1)
            t:assertTrue(text:find("Moonfire", 1, true) ~= nil, "the focus moved back onto what is left")
            t:assertTrue(text:find("Gone", 1, true) == nil)

            -- the same frame asks again: one count is enough
            tinsert(list, { name = "Sunfire", applications = 3, duration = 0, dispelName = "" })
            buffer:startAtTop()
            t:assertEqual(#buffer.items, 1, "same frame: not counted twice")
            clock = 3
            buffer:startAtTop()
            t:assertEqual(#buffer.items, 2)
            buffer:unsubscribe()
        end
        local ok, err = pcall(body)
        for i = #list, 1, -1 do
            list[i] = nil
        end
        for i, aura in ipairs(savedList) do
            list[i] = aura
        end
        fakeTooltips["Insect Swarm"] = nil
        WowVision.speak, GetTime = savedSpeak, savedGetTime
        if not ok then
            error(err, 0)
        end
    end,
})

WowVision.testing.testRunner:addSuite("AuraBufferFilters", {
    ["each client is offered the filters it knows, negated its own way"] = function(t)
        local AuraBuffer = WowVision.buffers.AuraBuffer
        local function tokens(offered)
            local out = {}
            for _, filter in ipairs(offered) do
                tinsert(out, filter.token .. (filter.notToken and ("=" .. filter.notToken) or ""))
            end
            return table.concat(out, " ")
        end
        -- Retail and WoW: Forever: every filter, "!" negation
        local retail = {
            "HELPFUL", "HARMFUL", "PLAYER", "RAID", "CANCELABLE", "INCLUDE_NAME_PLATE_ONLY", "MAW",
            "EXTERNAL_DEFENSIVE", "CROWD_CONTROL", "RAID_IN_COMBAT", "RAID_PLAYER_DISPELLABLE",
            "BIG_DEFENSIVE", "IMPORTANT", "DISPELLABLE",
        }
        t:assertEqual(
            tokens(AuraBuffer.clientFilters(retail, "!")),
            "PLAYER=!PLAYER RAID=!RAID CANCELABLE=!CANCELABLE CROWD_CONTROL=!CROWD_CONTROL "
                .. "RAID_PLAYER_DISPELLABLE=!RAID_PLAYER_DISPELLABLE DISPELLABLE=!DISPELLABLE "
                .. "EXTERNAL_DEFENSIVE=!EXTERNAL_DEFENSIVE BIG_DEFENSIVE=!BIG_DEFENSIVE "
                .. "RAID_IN_COMBAT=!RAID_IN_COMBAT IMPORTANT=!IMPORTANT"
        )
        -- TBC Anniversary: three filters, only Cancelable has a negative
        local tbc = { "HELPFUL", "HARMFUL", "RAID", "INCLUDE_NAME_PLATE_ONLY", "PLAYER", "CANCELABLE", "NOT_CANCELABLE", "MAW" }
        t:assertEqual(tokens(AuraBuffer.clientFilters(tbc, nil)), "PLAYER RAID CANCELABLE=NOT_CANCELABLE")
        t:assertEqual(#AuraBuffer.clientFilters(nil, nil), 0, "no AuraUtil: no filters")
    end,

    ["the filter string joins the source with every Only and Not"] = function(t)
        local AuraBuffer = WowVision.buffers.AuraBuffer
        local offered = AuraBuffer.clientFilters({ "PLAYER", "CANCELABLE", "CROWD_CONTROL" }, "!")
        t:assertEqual(AuraBuffer.buildFilter("HARMFUL", offered, {}), "HARMFUL")
        t:assertEqual(
            AuraBuffer.buildFilter("HARMFUL", offered, { PLAYER = "not", CROWD_CONTROL = "only", CANCELABLE = "any" }),
            "HARMFUL|!PLAYER|CROWD_CONTROL"
        )
        -- Not where the client has no negative is left out
        local old = AuraBuffer.clientFilters({ "PLAYER", "CANCELABLE", "NOT_CANCELABLE" }, nil)
        t:assertEqual(
            AuraBuffer.buildFilter("HELPFUL", old, { PLAYER = "not", CANCELABLE = "not" }),
            "HELPFUL|NOT_CANCELABLE"
        )
    end,
})

WowVision.testing.testRunner:addSuite("BufferConstruction", {
    ["Always Start at Top lands a switched-to buffer on its first item"] = function(t)
        local spoken = {}
        local savedSpeak, savedStarts = WowVision.speak, WowVision.buffers.startsAtTop
        WowVision.speak = function(_, text)
            spoken[#spoken + 1] = text
        end
        local function filled(label, lines)
            local buffer = WowVision.buffers:create("Static", { label = label })
            for _, line in ipairs(lines) do
                buffer:add(WowVision.buffers.MessageItem:new({ data = line }))
            end
            return buffer
        end
        local root = WowVision.buffers.RootBufferGroup:new({})
        local first = WowVision.buffers:create("Group", { label = "One" })
        local second = WowVision.buffers:create("Group", { label = "Two" })
        root:addBuffer(first)
        root:addBuffer(second)
        local a = filled("A", { "a1", "a2", "a3" })
        local b = filled("B", { "b1", "b2", "b3" })
        local c = filled("C", { "c1", "c2" })
        first:addBuffer(a)
        first:addBuffer(b)
        second:addBuffer(c)
        root:getFocus()
        first:getFocus()

        -- Off: a buffer keeps its place
        WowVision.buffers.startsAtTop = function()
            return false
        end
        a:focusDirection(1)
        a:focusDirection(1)
        first:UIFocusDirection(1)
        first:UIFocusDirection(-1)
        local keptOff = a:getFocus():getFocusString()

        -- On: between buffers
        WowVision.buffers.startsAtTop = function()
            return true
        end
        b:focusIndex(2)
        first:UIFocusDirection(1)
        local onB = spoken[#spoken]
        local bIndex = b.index

        -- On: between groups, the group keeps its buffer
        c:focusIndex(2)
        root:UIFocusDirection(1)
        local onC = spoken[#spoken]
        local cIndex = c.index

        WowVision.speak, WowVision.buffers.startsAtTop = savedSpeak, savedStarts
        t:assertEqual(keptOff, "a2")
        t:assertEqual(onB, "B b1")
        t:assertEqual(bIndex, 1)
        t:assertEqual(onC, "Two C c1")
        t:assertEqual(cIndex, 1)
        t:assertEqual(first.index, 2, "the group stays on its buffer")
    end,

    ["a run opens with its first buffer key and closes once when Alt is let go"] = function(t)
        local buffers = WowVision.buffers
        buffers.endRun()
        local savedStarted, savedEnded = buffers.runStarted, buffers.runEnded
        local log = {}
        buffers.runStarted = function()
            log[#log + 1] = "open"
        end
        buffers.runEnded = function()
            log[#log + 1] = "close"
        end
        buffers.endRun() -- Alt or another modifier changing with no run: nothing
        buffers.takeNewRun()
        buffers.takeNewRun() -- Alt held: the run goes on
        buffers.endRun()
        buffers.endRun() -- another modifier changing after the close: nothing
        buffers.takeNewRun()
        buffers.endRun()
        buffers.runStarted, buffers.runEnded = savedStarted, savedEnded
        t:assertEqual(table.concat(log, ","), "open,close,open,close")
    end,

    ["Always Start at Top: Alt let go, the next Alt-Down lands on the first item again"] = function(t)
        local spoken = {}
        local savedSpeak = WowVision.speak
        WowVision.speak = function(_, text)
            spoken[#spoken + 1] = text
        end
        local buffers = WowVision.buffers
        local buffer = buffers:create("Static", { label = "A" })
        for _, line in ipairs({ "health", "mana", "xp" }) do
            buffer:add(buffers.MessageItem:new({ data = line }))
        end
        local function press(direction)
            buffer:UIMoveItem(direction, buffers.takeNewRun())
            return spoken[#spoken]
        end

        buffers.endRun()
        local first = press(1)
        buffers.endRun()
        local again = press(1)
        local held = press(1)
        local heldOn = press(1)
        buffers.endRun()
        local backward = press(-1)
        buffers.endRun()
        local restarted = press(1)

        -- A switch reads the first item: the run goes on from there.
        local group = buffers:create("Group", { label = "G" })
        group:addBuffer(buffer)
        buffers.endRun()
        group:UIFocusDirection(1)
        local afterSwitch = buffers.takeNewRun()

        WowVision.speak = savedSpeak
        t:assertEqual(first, "health")
        t:assertEqual(again, "health")
        t:assertEqual(held, "mana", "Alt held walks on")
        t:assertEqual(heldOn, "xp")
        t:assertEqual(backward, "mana", "a backward press moves on from where the buffer stands")
        t:assertEqual(restarted, "health")
        t:assertEqual(afterSwitch, false)
    end,

    ["Retail and Forever offer no tracked buffer, and saved ones still load"] = function(t)
        local groupTypes = WowVision.buffers.groupTypes
        local saved = {}
        for i, entry in ipairs(groupTypes) do
            saved[i] = entry
        end
        local function offered(key)
            for _, entry in ipairs(WowVision.buffers.BufferGroup:getField("items").availableTypes) do
                if entry.key == key then
                    return true
                end
            end
            return false
        end
        t:assertTrue(offered("Tracked"))
        loadAddonFile("retail/buffers.lua")
        local tracked, static = offered("Tracked"), offered("Static")
        for i = #groupTypes, 1, -1 do
            groupTypes[i] = nil
        end
        for i, entry in ipairs(saved) do
            groupTypes[i] = entry
        end
        t:assertEqual(tracked, false)
        t:assertTrue(static)
        t:assertNotNil(WowVision.buffers:create("Tracked", { label = "Saved" }))
    end,

    ["a static buffer constructs and persists through the root group"] = function(t)
        local db = { items = { _type = "array" } }
        local root = WowVision.buffers.RootBufferGroup:new(db)
        root:setDB(db)
        t:assertEqual(root.enabled, true)

        local group = WowVision.buffers:create("Group", { label = "My Group" })
        root:addBuffer(group)
        t:assertEqual(db.items[1].label, "My Group")
        t:assertEqual(db.items[1].type, "Group")

        local static = WowVision.buffers:create("Static", { label = "Things" })
        group:addBuffer(static)
        t:assertEqual(db.items[1].items[1].label, "Things")

        -- Field writes persist into the nested config
        static.label = "Renamed"
        t:assertEqual(db.items[1].items[1].label, "Renamed")

        -- Restore rebuilds the whole tree from configs
        local again = WowVision.buffers.RootBufferGroup:new(db)
        again:setDB(db)
        t:assertEqual(again.items[1].label, "My Group")
        t:assertEqual(again.items[1].items[1].label, "Renamed")
    end,

    ["a chat tab buffer waits for its tab's store and follows the tab choice"] = function(t)
        local db = { items = { _type = "array" } }
        local root = WowVision.buffers.RootBufferGroup:new(db)
        root:setDB(db)
        local group = WowVision.buffers:create("Group", { label = "Chat" })
        root:addBuffer(group)
        local buffer = WowVision.buffers:create("ChatTab", { tab = "chat.test1" })
        group:addBuffer(buffer)
        t:assertEqual(db.items[1].items[1].type, "ChatTab")
        t:assertEqual(db.items[1].items[1].tab, "chat.test1")
        t:assertEqual(#buffer.items, 0)

        -- The store appears later (chat tabs open after the buffers restore)
        local store = WowVision.createMessageStore("chat.test1", { messages = { "older line", "old line" } })
        t:assertEqual(#buffer.items, 2)
        -- It opens on the newest line and follows new ones
        t:assertEqual(buffer:getFocus():getFocusString(), "old line")
        store:add("new line")
        t:assertEqual(#buffer.items, 3)
        t:assertEqual(buffer.items[3]:getFocusString(), "new line")
        t:assertEqual(buffer:getFocus():getFocusString(), "new line")
        -- Moved back into history, it stays there while lines arrive
        buffer:focusDirection(-1)
        t:assertEqual(buffer:getFocus():getFocusString(), "old line")
        store:add("newer line")
        t:assertEqual(buffer:getFocus():getFocusString(), "old line")
        -- Back at the end, it follows again
        buffer:focusDirection(1)
        buffer:focusDirection(1)
        t:assertEqual(buffer:getFocus():getFocusString(), "newer line")
        store:add("newest line")
        t:assertEqual(buffer:getFocus():getFocusString(), "newest line")

        -- Choosing another tab swaps the lines
        WowVision.createMessageStore("chat.test2", { messages = { "other tab" } })
        buffer.tab = "chat.test2"
        t:assertEqual(db.items[1].items[1].tab, "chat.test2")
        t:assertEqual(#buffer.items, 1)
        t:assertEqual(buffer.items[1]:getFocusString(), "other tab")
        store:add("ignored now")
        t:assertEqual(#buffer.items, 1)

        -- Restored from the saved config, it attaches to the existing store,
        -- on its newest line
        local again = WowVision.buffers.RootBufferGroup:new(db)
        again:setDB(db)
        t:assertEqual(#again.items[1].items[1].items, 1)
        t:assertEqual(again.items[1].items[1]:getFocus():getFocusString(), "other tab")
    end,

    ["an aura buffer lists its sources by index and speaks each aura afresh"] = function(t)
        local db = { items = { _type = "array" } }
        local root = WowVision.buffers.RootBufferGroup:new(db)
        root:setDB(db)
        local group = WowVision.buffers:create("Group", { label = "Combat" })
        root:addBuffer(group)
        local buffer = WowVision.buffers:create("Aura", { sources = { "target:HARMFUL", "player:HELPFUL", "focus:HARMFUL" } })
        group:addBuffer(buffer)
        t:assertEqual(db.items[1].items[1].type, "Aura")
        t:assertEqual(#db.items[1].items[1].sources, 3)
        t:assertEqual(buffer:getLabel(), "Auras")

        -- Two debuffs, one buff, then a missing unit says so; no headings
        t:assertEqual(#buffer.items, 4)
        t:assertEqual(buffer.items[1]:getFocusString(), "Moonfire, 12 seconds remaining, Magic, Burns the target.")
        t:assertEqual(buffer.items[2]:getFocusString(), "Sunfire, 3 stacks, Burns.")
        t:assertEqual(buffer.items[3]:getFocusString(), "Mark of the Wild, 59 minutes remaining")
        t:assertEqual(buffer.items[4]:getFocusString(), "Focus Debuffs, no focus")

        -- The game's list changed: the rebuild keeps the position
        buffer:focusIndex(2)
        table.remove(fakeAuras.target.HARMFUL, 1)
        buffer:rebuild()
        t:assertEqual(#buffer.items, 3)
        t:assertEqual(buffer:getFocus():getFocusString(), "Mark of the Wild, 59 minutes remaining")

        -- Under restriction the index read is refused; the tooltip speaks
        -- the name and the other lines in the game's order
        restrictedUnits.target = true
        buffer:rebuild()
        t:assertEqual(#buffer.items, 3)
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire, Burns.")
        t:assertEqual(buffer.items[2]:getFocusString(), "Mark of the Wild, 59 minutes remaining")

        -- A debuff's dispel type comes from the first line's right side; a
        -- buff's is left out, as in the index read
        fakeDispelTypes.Sunfire = "Magic"
        fakeDispelTypes["Mark of the Wild"] = "Magic"
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire, Magic, Burns.")
        t:assertEqual(buffer.items[2]:getFocusString(), "Mark of the Wild, 59 minutes remaining")
        fakeDispelTypes.Sunfire = ""
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire, Burns.")
        fakeDispelTypes.Sunfire = nil
        fakeDispelTypes["Mark of the Wild"] = nil
        restrictedUnits.target = nil
        buffer:rebuild()

        -- The two settings: what follows the name, stacks and dispel type
        buffer.speakDescription = false
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire, 3 stacks")
        t:assertEqual(buffer.items[2]:getFocusString(), "Mark of the Wild, 59 minutes remaining")
        buffer.speakRemaining = false
        t:assertEqual(buffer.items[2]:getFocusString(), "Mark of the Wild")
        buffer.speakDescription = true
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire, 3 stacks, Burns.")
        buffer.speakRemaining = true
        -- Under restriction the last line cannot be told apart: all of them
        -- with the description, else only the last, none with both off
        restrictedUnits.target = true
        buffer:rebuild()
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire, Burns.")
        buffer.speakDescription = false
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire, Burns.")
        buffer.speakRemaining = false
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire")
        buffer.speakRemaining, buffer.speakDescription = true, true
        restrictedUnits.target = nil
        buffer:rebuild()

        -- Only my auras narrows the filter; a source change rebuilds
        buffer.onlyMine = true
        t:assertEqual(buffer.items[1]:getFocusString(), "Sunfire, 3 stacks, Burns.")
        buffer.sources = { "target:HARMFUL" }
        t:assertEqual(#buffer.items, 1)
        t:assertEqual(buffer:getLabel(), "Target Debuffs")

        -- A source with nothing to list says so
        table.remove(fakeAuras.target.HARMFUL, 1)
        buffer:rebuild()
        t:assertEqual(#buffer.items, 1)
        t:assertEqual(buffer.items[1]:getFocusString(), "Target Debuffs, none")
        tinsert(fakeAuras.target.HARMFUL, { name = "Sunfire", applications = 3, duration = 0, dispelName = "" })
        buffer:rebuild()

        -- Restored from the saved config with its sources
        local again = WowVision.buffers.RootBufferGroup:new(db)
        again:setDB(db)
        t:assertEqual(#again.items[1].items[1].sources, 1)
        t:assertEqual(again.items[1].items[1].items[1]:getFocusString(), "Sunfire, 3 stacks, Burns.")

        -- A new buffer starts on the player's debuffs and buffs
        local fresh = WowVision.buffers:create("Aura", {})
        group:addBuffer(fresh)
        t:assertEqual(#fresh.sources, 2)
        t:assertEqual(#db.items[1].items[2].sources, 2)
        fakeAuras.target.HARMFUL = { { name = "Moonfire", applications = 0, duration = 18, dispelName = "Magic" }, { name = "Sunfire", applications = 3, duration = 0, dispelName = "" } }
    end,
})

-- Monitors and rules on the new class system.
loadAddonFile("core/monitors/Rule.lua")
loadAddonFile("core/monitors/Monitor.lua")
loadAddonFile("core/monitors/rules/StateRule.lua")
-- The Resource monitor reads the powers list (core/gameDB/powers.lua), which
-- takes its ids from the game's Enum.PowerType.
do
    local savedEnum = Enum
    Enum = { PowerType = { Mana = 0, Rage = 1, Focus = 2, Energy = 3, ComboPoints = 4 } }
    loadAddonFile("core/gameDB/gameDB.lua")
    loadAddonFile("core/gameDB/powers.lua")
    Enum = savedEnum
end
loadAddonFile("core/monitors/types/resourceSteps.lua")
loadAddonFile("core/monitors/types/ResourceMonitor.lua")
loadAddonFile("core/monitors/types/resourceTests.lua")
WowVision.testing.testRunner:addSuite("MonitorConstruction", {
    ["a monitor with a state rule round-trips its db"] = function(t)
        local StateRule = WowVision.monitors.ruleRegistry.types:get("State")
        t:assertNotNil(StateRule)
        local db = { monitors = { _type = "array" } }
        local container = { monitors = {} }
        local field = WowVision.classes.newField({
            key = "monitors",
            type = "ComponentArray",
            persist = true,
            factory = function(config)
                return WowVision.monitors.registry:createTemporaryComponent(config)
            end,
            getTypeKey = function(instance)
                return "PlainStandIn"
            end,
        })
        -- A plain Monitor stands in for the WoW-API-dependent types here
        -- (under its own key: the classic Aura type is loaded further down).
        WowVision.monitors.registry.types:register("PlainStandIn", WowVision.monitors.Monitor)
        field:setDB(container, db)

        field:addElement(container, { type = "PlainStandIn", label = "Test Monitor" })
        t:assertEqual(db.monitors[1].label, "Test Monitor")

        local monitor = container.monitors[1]
        monitor.enabled = false
        t:assertEqual(db.monitors[1].enabled, false)

        local container2 = { monitors = {} }
        field:setDB(container2, db)
        t:assertEqual(container2.monitors[1].label, "Test Monitor")
        t:assertEqual(container2.monitors[1].enabled, false)
    end,
})

-- The cooldown manager aura monitor reads Blizzard's item frames; fake ones here.
C_Spell = C_Spell or {}
local fakeSpellNames = { [8921] = "Moonfire", [164812] = "Moonfire", [93402] = "Sunfire", [78674] = "Starsurge", [79577] = "Eclipse", [48518] = "Eclipse (Lunar)", [48517] = "Eclipse (Solar)", [22812] = "Barkskin", [108853] = "Fire Blast" }
C_Spell.GetSpellName = C_Spell.GetSpellName or function(id)
    return fakeSpellNames[id]
end
C_Spell.GetSpellInfo = C_Spell.GetSpellInfo or function(id)
    local name = fakeSpellNames[id]
    return name ~= nil and { name = name, spellID = id } or nil
end
GetTime = GetTime or function()
    return 0
end
local function fakeItem(spellID, buffItem)
    local item = {
        info = { spellID = spellID, cooldownID = spellID },
        auraDataUnit = nil,
        auraDataCached = nil,
        PandemicIcon = nil,
        active = false,
        visible = true,
    }
    function item:GetCooldownInfo()
        return self.info
    end
    function item:IsVisible()
        return self.visible
    end
    function item:SetAuraInstanceInfo() end
    item.Cooldown = {}
    function item.Cooldown:HookScript(_, handler)
        self.onDone = handler
    end
    if buffItem then
        function item:IsActive()
            return self.active
        end
        function item:GetApplicationsText()
            return ""
        end
    end
    return item
end
local moonfireIcon = fakeItem(8921, true)
local moonfireEssential = fakeItem(8921, false)
local sunfireIcon = fakeItem(93402, true)
local starsurgeEssential = fakeItem(78674, false)
-- One entry with two linked spells, the item renaming itself between them
local eclipseEssential = fakeItem(79577, false)
eclipseEssential.info.cooldownID, eclipseEssential.info.linkedSpellIDs = 90, { 48518, 48517 }
BuffIconCooldownViewer = { GetItemFrames = function()
    return { moonfireIcon, sunfireIcon }
end }
EssentialCooldownViewer = { GetItemFrames = function()
    return { moonfireEssential, starsurgeEssential, eclipseEssential }
end }
-- Two bar entries sharing a base spell, told apart by their tooltip spell
local eclipseLunar = fakeItem(79577, true)
eclipseLunar.info.cooldownID, eclipseLunar.info.overrideTooltipSpellID = 1, 48518
local eclipseSolar = fakeItem(79577, true)
eclipseSolar.info.cooldownID, eclipseSolar.info.overrideTooltipSpellID = 2, 48517
BuffBarCooldownViewer = { GetItemFrames = function()
    return { eclipseLunar, eclipseSolar }
end }
-- The rule's Sound outputs browse the audio directory
WowVision.audio = WowVision.audio or { directory = "Sound/WowVision" }
-- The item frame hooks: a stand-in that wraps a table's method
if hooksecurefunc == nil then
    hooksecurefunc = function(target, name, hook)
        local original = target[name]
        target[name] = function(...)
            local result = original(...)
            hook(...)
            return result
        end
    end
end
loadAddonFile("retail/monitors/CdmAuraMonitor.lua")
WowVision.testing.testRunner:addSuite("CdmAuraMonitor", {
    ["frames match rules by spell name and read plain state"] = function(t)
        local CdmAuraMonitor = WowVision.monitors.CdmAuraMonitor
        t:assertEqual(CdmAuraMonitor.frameSpellNames(moonfireIcon).Moonfire, true)
        t:assertEqual(CdmAuraMonitor.frameSpellNames(moonfireIcon).Sunfire, nil)
        -- Only the aura viewers count: Starsurge sits in Essential alone.
        -- Entries are named as the cooldown manager names them, so the two
        -- Eclipses are distinct
        local spells = CdmAuraMonitor.cdmSpells()
        t:assertEqual(#spells, 4)
        t:assertEqual(spells[1].name, "Eclipse (Lunar)")
        t:assertEqual(spells[1].spellID, 48518)
        t:assertEqual(spells[2].name, "Eclipse (Solar)")
        t:assertEqual(spells[3].name, "Moonfire")
        t:assertEqual(spells[3].spellID, 8921)
        t:assertEqual(spells[4].name, "Sunfire")
        t:assertEqual(CdmAuraMonitor.frameSpellNames(eclipseLunar)["Eclipse (Lunar)"], true)
        t:assertEqual(CdmAuraMonitor.frameSpellNames(eclipseLunar)["Eclipse"], true)
        t:assertEqual(CdmAuraMonitor.frameSpellNames(eclipseLunar)["Eclipse (Solar)"], nil)
        -- A name once seen plain stays with the frame while its entry does
        -- (the id turns secret while the aura is up), and goes with it
        eclipseLunar.info.overrideTooltipSpellID = nil
        t:assertEqual(CdmAuraMonitor.frameSpellNames(eclipseLunar)["Eclipse (Lunar)"], true)
        eclipseLunar.info.cooldownID = 3
        t:assertEqual(CdmAuraMonitor.frameSpellNames(eclipseLunar)["Eclipse (Lunar)"], nil)
        eclipseLunar.info.cooldownID, eclipseLunar.info.overrideTooltipSpellID = 1, 48518
        t:assertEqual(WowVision.classes.fieldTypes.CdmSpell ~= nil, true)
        t:assertEqual(WowVision.monitors.CdmAuraStateRule:getField("spell").typeKey, "CdmSpell")
        -- No aura: nothing shown
        t:assertEqual(CdmAuraMonitor.auraShown(moonfireIcon, "target"), false)
        -- A buff item needs IsActive besides the cached data
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached = "target", {}
        t:assertEqual(CdmAuraMonitor.auraShown(moonfireIcon, "target"), false)
        moonfireIcon.active = true
        t:assertEqual(CdmAuraMonitor.auraShown(moonfireIcon, "target"), true)
        t:assertEqual(CdmAuraMonitor.auraShown(moonfireIcon, "player"), false)
        -- A cooldown item's cached data stands for the aura
        moonfireEssential.auraDataUnit, moonfireEssential.auraDataCached = "target", {}
        t:assertEqual(CdmAuraMonitor.auraShown(moonfireEssential, "target"), true)
        -- A hidden frame shows nothing, whatever it last read
        moonfireEssential.visible = false
        t:assertEqual(CdmAuraMonitor.auraShown(moonfireEssential, "target"), false)
        moonfireEssential.visible = true
        moonfireIcon.active, moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached = false, nil, nil
        moonfireEssential.auraDataUnit, moonfireEssential.auraDataCached = nil, nil
    end,

    ["a monitor walks its rule through applied, pandemic and missing"] = function(t)
        local monitor = WowVision.monitors:create("CdmAura", { unit = "target" })
        t:assertEqual(monitor:getLabel(), "Cooldown Manager Auras (Target)")
        local rulesField = monitor.class:getField("rules")
        rulesField:addElement(monitor, { type = "CdmAuraState", spell = 8921 })
        local rule = monitor.rules[1]
        t:assertEqual(rule:spellName(), "Moonfire")
        t:assertEqual(rule:getLabel(), "Moonfire (8921)")

        local fired = {}
        for _, state in ipairs({ "applied", "pandemic", "missing" }) do
            local alert = rule.class:getField(state):getAlert(rule)
            alert:setEnabled(true)
            for _, output in ipairs(alert.outputs) do
                if output.key == "tts" then
                    output:setEnabled(true)
                    output.onFire = function(_, message)
                        tinsert(fired, message.text)
                    end
                end
            end
        end

        -- The first tick finds the frames and settles silently
        monitor:update()
        t:assertEqual(#rule._frames, 1)
        t:assertEqual(#fired, 0)
        t:assertEqual(rule:currentText("target"), "Moonfire, Missing")

        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active = "target", {}, true
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Applied")
        moonfireIcon.PandemicIcon = {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Pandemic")
        t:assertEqual(rule:currentText("target"), "Moonfire, Pandemic")
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active, moonfireIcon.PandemicIcon = nil, nil, false, nil
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Missing")
        t:assertEqual(#fired, 3)

        -- Without a pandemic window (WoW: Forever) the marker means nothing
        rule.class.hasPandemic = false
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active, moonfireIcon.PandemicIcon = "target", {}, true, {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Applied")
        t:assertEqual(rule:currentText("target"), "Moonfire")
        t:assertEqual(#rule:getStates(), 1)
        rule.class.hasPandemic = true
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active, moonfireIcon.PandemicIcon = nil, nil, false, nil
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Missing")
        t:assertEqual(#fired, 5)

        -- A target change holds the rule for two ticks, then announces when asked
        monitor.announceOnUnitChange = "always"
        monitor:onTargetChanged()
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active = "target", {}, true
        monitor:update()
        monitor:update()
        t:assertEqual(#fired, 5)
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Applied")
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active = nil, nil, false
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Missing")
        monitor.announceOnUnitChange = "changes"

        -- The pandemic marker goes at expiry before the aura data does: the
        -- rule holds Pandemic across the gap and goes straight to Missing
        local savedGetTime = GetTime
        local now = 100
        GetTime = function()
            return now
        end
        local count = #fired
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active, moonfireIcon.PandemicIcon = "target", {}, true, {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Pandemic")
        now = now + 0.1
        moonfireIcon.PandemicIcon = nil
        monitor:update()
        t:assertEqual(#fired, count + 1)
        t:assertEqual(rule:getCurrentState(), "pandemic")
        now = now + 0.3
        monitor:update()
        t:assertEqual(#fired, count + 1)
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active = nil, nil, false
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Missing")
        t:assertEqual(#fired, count + 2)

        -- A refresh in pandemic re-reads the aura, so Applied follows on
        -- the second tick without the marker
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active, moonfireIcon.PandemicIcon = "target", {}, true, {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Pandemic")
        now = now + 0.1
        moonfireIcon:SetAuraInstanceInfo({})
        moonfireIcon.PandemicIcon = nil
        monitor:update()
        t:assertEqual(rule:getCurrentState(), "pandemic")
        now = now + 0.02
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Applied")
        t:assertEqual(#fired, count + 4)

        -- A one-tick marker glitch after a re-read changes nothing
        moonfireIcon.PandemicIcon = {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Pandemic")
        now = now + 0.1
        moonfireIcon:SetAuraInstanceInfo({})
        moonfireIcon.PandemicIcon = nil
        monitor:update()
        moonfireIcon.PandemicIcon = {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Pandemic")
        t:assertEqual(#fired, count + 5)
        count = count + 1

        -- The trace recorded the hold
        local traceText = table.concat(WowVision.monitors.CdmAuraMonitor.trace, "|")
        t:assertTrue(traceText:find("hold starts", 1, true) ~= nil, "trace has the hold")
        t:assertTrue(traceText:find("aura reread", 1, true) ~= nil, "trace has the reread")

        -- At expiry the widget finishes first and the viewer's own refresh
        -- re-reads the aura the game still lists: that re-read is no refresh
        now = now + 0.1
        moonfireIcon.PandemicIcon = {}
        monitor:update()
        t:assertEqual(rule:getCurrentState(), "pandemic")
        now = now + 0.1
        moonfireIcon.Cooldown.onDone(moonfireIcon.Cooldown)
        moonfireIcon:SetAuraInstanceInfo({})
        moonfireIcon.PandemicIcon = nil
        monitor:update()
        now = now + 0.02
        monitor:update()
        now = now + 0.02
        monitor:update()
        t:assertEqual(rule:getCurrentState(), "pandemic")
        t:assertEqual(#fired, count + 4)
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active = nil, nil, false
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Missing")
        t:assertEqual(#fired, count + 5)
        count = count + 1
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active, moonfireIcon.PandemicIcon = "target", {}, true, {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Pandemic")
        t:assertEqual(#fired, count + 5)
        count = count + 1

        -- A target change: a hidden viewer's stale aura data does not keep
        -- the rule in Applied on the new target
        now = now + 0.1
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active, moonfireIcon.PandemicIcon = nil, nil, false, nil
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Missing")
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active = "target", {}, true
        moonfireEssential.auraDataUnit, moonfireEssential.auraDataCached = "target", {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Applied")
        count = #fired
        monitor:onTargetChanged()
        moonfireIcon.visible = false
        monitor:update()
        monitor:update()
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Missing")
        t:assertEqual(#fired, count + 1)
        local lastTrace = WowVision.monitors.CdmAuraMonitor.trace[#WowVision.monitors.CdmAuraMonitor.trace]
        t:assertTrue(lastTrace:find("hidden", 1, true) ~= nil, "trace marks the hidden frame")
        t:assertTrue(lastTrace:find("after target change", 1, true) ~= nil, "trace marks the target change")
        moonfireIcon.visible = true
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active = nil, nil, false
        moonfireEssential.auraDataUnit, moonfireEssential.auraDataCached = nil, nil
        monitor:update()
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active, moonfireIcon.PandemicIcon = "target", {}, true, {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Pandemic")
        count = #fired - 4

        -- Without a re-read the hold runs out and Applied follows
        now = now + 0.1
        moonfireIcon.PandemicIcon = {}
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Pandemic")
        now = now + 0.1
        moonfireIcon.PandemicIcon = nil
        monitor:update()
        t:assertEqual(rule:getCurrentState(), "pandemic")
        now = now + 1.1
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Applied")
        t:assertEqual(#fired, count + 5)
        moonfireIcon.auraDataUnit, moonfireIcon.auraDataCached, moonfireIcon.active = nil, nil, false
        monitor:update()
        GetTime = savedGetTime
    end,
    ["a target monitor hears your own auras while you target yourself"] = function(t)
        local saved = { UnitIsUnit = UnitIsUnit, UnitGUID = UnitGUID }
        local selfTarget = false
        UnitIsUnit = function(a, b)
            return selfTarget and a == "target" and b == "player"
        end
        UnitGUID = nil
        local ok, err = pcall(function()
            local monitor = WowVision.monitors:create("CdmAura", { unit = "target" })
            monitor.class:getField("rules"):addElement(monitor, { type = "CdmAuraState", spell = 93402 })
            local rule = monitor.rules[1]
            monitor:update()
            -- The viewers label an aura on you "player", whoever is targeted
            sunfireIcon.auraDataUnit, sunfireIcon.auraDataCached, sunfireIcon.active = "player", {}, true
            monitor:update()
            t:assertEqual(rule:currentText("target"), "Sunfire, Missing")
            -- The first reading settles silently: never Applied, nothing said
            t:assertEqual(rule:getCurrentState(), nil)

            -- Targeting yourself, the target monitor takes it
            selfTarget = true
            monitor:update()
            t:assertEqual(rule:currentText("target"), "Sunfire")
            t:assertEqual(rule:getCurrentState(), "applied")
        end)
        UnitIsUnit, UnitGUID = saved.UnitIsUnit, saved.UnitGUID
        sunfireIcon.auraDataUnit, sunfireIcon.auraDataCached, sunfireIcon.active = nil, nil, false
        if not ok then
            error(err, 0)
        end
    end,
    ["a hidden or refused self-target answer never turns your aura Missing"] = function(t)
        local saved = { UnitIsUnit = UnitIsUnit, UnitGUID = UnitGUID, issecretvalue = issecretvalue }
        local hidden = { secretValue = true }
        issecretvalue = function(value)
            return value == hidden
        end
        local answer, guids = "yes", nil
        UnitIsUnit = function()
            if answer == "refused" then
                error("restricted")
            end
            return answer == "hidden" and hidden or answer == "yes"
        end
        UnitGUID = function(unit)
            return guids ~= nil and guids[unit] or hidden
        end
        local ok, err = pcall(function()
            local monitor = WowVision.monitors:create("CdmAura", { unit = "target" })
            monitor.class:getField("rules"):addElement(monitor, { type = "CdmAuraState", spell = 93402 })
            local rule = monitor.rules[1]
            sunfireIcon.auraDataUnit, sunfireIcon.auraDataCached, sunfireIcon.active = "player", {}, true
            monitor:update()
            t:assertEqual(rule:getCurrentState(), "applied")

            -- Hidden (and no readable GUIDs): the last readable answer holds
            answer = "hidden"
            monitor:update()
            t:assertEqual(rule:getCurrentState(), "applied")
            t:assertEqual(rule:currentText("target"), "Sunfire")
            answer = "refused"
            monitor:update()
            t:assertEqual(rule:getCurrentState(), "applied")

            -- A new target forgets it; the GUIDs answer when they are plain
            monitor:onTargetChanged()
            guids = { target = "Player-1", player = "Player-1" }
            for _ = 1, 3 do
                monitor:update()
            end
            t:assertEqual(rule:getCurrentState(), "applied")
            guids = { target = "Player-2", player = "Player-1" }
            monitor:update()
            t:assertEqual(rule:getCurrentState(), "missing")

            -- A new target with nothing readable is not you
            monitor:onTargetChanged()
            guids = nil
            for _ = 1, 3 do
                monitor:update()
            end
            t:assertEqual(rule:currentText("target"), "Sunfire, Missing")
        end)
        UnitIsUnit, UnitGUID, issecretvalue = saved.UnitIsUnit, saved.UnitGUID, saved.issecretvalue
        sunfireIcon.auraDataUnit, sunfireIcon.auraDataCached, sunfireIcon.active = nil, nil, false
        if not ok then
            error(err, 0)
        end
    end,
    ["on a target change: only changes, always, or never"] = function(t)
        local monitor = WowVision.monitors:create("CdmAura", { unit = "target" })
        local field = monitor.class:getField("announceOnUnitChange")
        t:assertEqual(monitor.announceOnUnitChange, "changes")
        t:assertEqual(field:getValueString(monitor, "changes"), "Only Changes")
        t:assertEqual(field:getValueString(monitor, "never"), "Never")
        -- The field was a Bool: saved true and false keep their meaning
        monitor.announceOnUnitChange = true
        t:assertEqual(monitor.announceOnUnitChange, "always")
        monitor.announceOnUnitChange = false
        t:assertEqual(monitor.announceOnUnitChange, "changes")
        local restored = WowVision.monitors:create("CdmAura", { unit = "target" })
        restored:setDB({ global = { announceOnUnitChange = true } })
        t:assertEqual(restored.announceOnUnitChange, "always")
        restored:setDB({ global = { announceOnUnitChange = false } })
        t:assertEqual(restored.announceOnUnitChange, "changes")
        monitor.class:getField("rules"):addElement(monitor, { type = "CdmAuraState", spell = 93402 })
        local rule = monitor.rules[1]
        local fired = {}
        for _, state in ipairs({ "applied", "missing" }) do
            local alert = rule.class:getField(state):getAlert(rule)
            alert:setEnabled(true)
            for _, output in ipairs(alert.outputs) do
                if output.key == "tts" then
                    output:setEnabled(true)
                    output.onFire = function(_, message)
                        tinsert(fired, message.text)
                    end
                end
            end
        end
        local function up()
            sunfireIcon.auraDataUnit, sunfireIcon.auraDataCached, sunfireIcon.active = "target", {}, true
        end
        local function down()
            sunfireIcon.auraDataUnit, sunfireIcon.auraDataCached, sunfireIcon.active = nil, nil, false
        end
        local function switchTo(present)
            monitor:onTargetChanged()
            if present then
                up()
            else
                down()
            end
            for _ = 1, 3 do
                monitor:update()
            end
        end
        up()
        monitor:update()
        t:assertEqual(#fired, 0)

        -- Only changes: a new target without the aura speaks Missing, one with it stays quiet
        switchTo(false)
        t:assertEqual(fired[#fired], "Sunfire Missing")
        switchTo(true)
        t:assertEqual(fired[#fired], "Sunfire Applied")
        switchTo(true)
        t:assertEqual(#fired, 2)

        -- Always: the new target's state, even when it is the same
        monitor.announceOnUnitChange = "always"
        switchTo(true)
        t:assertEqual(#fired, 3)
        t:assertEqual(fired[3], "Sunfire Applied")

        -- Never: switching speaks nothing, either way
        monitor.announceOnUnitChange = "never"
        switchTo(false)
        switchTo(true)
        switchTo(false)
        t:assertEqual(#fired, 3)
        -- ...but once the reading holds still for a tick, a change on the
        -- new target speaks
        monitor:update()
        up()
        monitor:update()
        t:assertEqual(fired[#fired], "Sunfire Applied")
        down()
        monitor:update()
        t:assertEqual(fired[#fired], "Sunfire Missing")
        t:assertEqual(#fired, 5)

        -- Never, with the viewer a tick late: the first reading is still the
        -- old target's, the next one is the new target's; neither speaks
        monitor:onTargetChanged()
        down()
        for _ = 1, 3 do
            monitor:update()
        end
        up()
        monitor:update()
        monitor:update()
        t:assertEqual(#fired, 5)
        -- once the reading holds still, a change speaks again
        down()
        monitor:update()
        t:assertEqual(fired[#fired], "Sunfire Missing")
        t:assertEqual(#fired, 6)
    end,
})

-- Spell Cooldowns monitor: the cooldown APIs as the game answers them,
-- with plain flags and a fake duration object
local fakeCooldowns = {}
local fakeCharges = {}
local fakeOverlays = {}
C_Spell.GetSpellCooldown = C_Spell.GetSpellCooldown or function(id)
    return fakeCooldowns[id] or { isActive = false, isEnabled = true, startTime = 0, duration = 0 }
end
C_Spell.GetSpellCharges = C_Spell.GetSpellCharges or function(id)
    return fakeCharges[id]
end
C_Spell.GetSpellCooldownDuration = C_Spell.GetSpellCooldownDuration or function(id)
    return {
        FormatRemainingDuration = function(_, formatter)
            return formatter.format(fakeCooldowns[id] and fakeCooldowns[id].remaining or 0)
        end,
    }
end
C_Spell.GetSpellChargeDuration = C_Spell.GetSpellChargeDuration or function(id)
    return {
        FormatRemainingDuration = function(_, formatter)
            return formatter.format(fakeCharges[id] and fakeCharges[id].remaining or 0)
        end,
    }
end
C_StringUtil = C_StringUtil or {}
C_StringUtil.CreateNumericRuleFormatter = C_StringUtil.CreateNumericRuleFormatter or function()
    local formatter = { breakpoints = {} }
    function formatter:AddBreakpoint(breakpoint)
        tinsert(self.breakpoints, breakpoint)
    end
    function formatter.format(seconds)
        if seconds >= 60 then
            return string.format(formatter.breakpoints[2].format, math.floor(seconds / 60), seconds % 60)
        end
        return string.format(formatter.breakpoints[1].format, seconds)
    end
    return formatter
end
Enum = Enum or {}
Enum.NumericRuleFormatRounding = Enum.NumericRuleFormatRounding or { Nearest = 0, Up = 1, Down = 2 }
C_SpellActivationOverlay = C_SpellActivationOverlay or {}
C_SpellActivationOverlay.IsSpellOverlayed = C_SpellActivationOverlay.IsSpellOverlayed or function(id)
    return fakeOverlays[id] == true
end
-- The game says which entries have a cooldown to alert on: Starsurge yes,
-- Moonfire (an instant with only the global cooldown) no
Enum.CooldownViewerAlertEventType = Enum.CooldownViewerAlertEventType or { Available = 1, PandemicTime = 2, OnCooldown = 3, ChargeGained = 4, OnAuraApplied = 5, OnAuraRemoved = 6 }
C_CooldownViewer = C_CooldownViewer or {}
C_CooldownViewer.GetValidAlertTypes = C_CooldownViewer.GetValidAlertTypes or function(cooldownID)
    if cooldownID == 78674 or cooldownID == 90 then
        return { 1, 3 }
    end
    return {}
end
loadAddonFile("retail/monitors/SpellCooldownMonitor.lua")
WowVision.testing.testRunner:addSuite("ComponentCopy", {
    ["a copied monitor carries its rules and alert settings, then lives on its own"] = function(t)
        local db = { monitors = { _type = "array" } }
        local container = { monitors = {} }
        local field = WowVision.classes.newField({
            key = "monitors",
            type = "ComponentArray",
            persist = true,
            factory = function(config)
                return WowVision.monitors.registry:createTemporaryComponent(config)
            end,
            getTypeKey = function(instance)
                return (instance.class.name:gsub("Monitor$", ""))
            end,
        })
        field:setDB(container, { global = db })
        field:addElement(container, { type = "CdmAura", label = "Dots", unit = "target" })
        field:addElement(container, { type = "CdmAura", label = "Last", unit = "target" })
        local original = container.monitors[1]
        local rulesField = original.class:getField("rules")
        rulesField:addElement(original, { type = "CdmAuraState", spell = 8921 })
        rulesField:addElement(original, { type = "CdmAuraState", spell = 93402 })
        local alert = original.rules[1].class:getField("applied"):getAlert(original.rules[1])
        alert:setEnabled(true)

        local copy = field:copyElement(container, original, function(config)
            config.label = "Dots Copy 1"
        end)
        -- Lands right after its original, in memory and in the store
        t:assertEqual(container.monitors[2], copy)
        t:assertEqual(container.monitors[3].label, "Last")
        t:assertEqual(db.monitors[2].label, "Dots Copy 1")
        t:assertEqual(db.monitors[3].label, "Last")
        t:assertEqual(original.label, "Dots")
        -- Everything else comes along: unit, rules, spells, alert settings
        t:assertEqual(copy.unit, "target")
        t:assertEqual(#copy.rules, 2)
        t:assertEqual(copy.rules[1].spell, 8921)
        t:assertEqual(copy.rules[2].spell, 93402)
        local copiedAlert = copy.rules[1].class:getField("applied"):getAlert(copy.rules[1])
        t:assertEqual(copiedAlert:getEnabled(), true)

        -- The copy is its own: changing it leaves the original alone
        copy.unit = "player"
        copiedAlert:setEnabled(false)
        copy.rules[2].spell = 78674
        t:assertEqual(original.unit, "target")
        t:assertEqual(alert:getEnabled(), true)
        t:assertEqual(original.rules[2].spell, 93402)

        -- Both survive a reload as they are
        local again = { monitors = {} }
        field:setDB(again, { global = db })
        t:assertEqual(#again.monitors, 3)
        t:assertEqual(again.monitors[1].unit, "target")
        t:assertEqual(again.monitors[2].unit, "player")
        t:assertEqual(again.monitors[2].rules[2].spell, 78674)
        t:assertEqual(again.monitors[1].rules[2].spell, 93402)
        local reloadedAlert = again.monitors[1].rules[1].class:getField("applied"):getAlert(again.monitors[1].rules[1])
        t:assertEqual(reloadedAlert:getEnabled(), true)

        -- A single rule copies inside its monitor
        local ruleCopy = rulesField:copyElement(again.monitors[1], again.monitors[1].rules[1])
        t:assertEqual(#again.monitors[1].rules, 3)
        t:assertEqual(again.monitors[1].rules[2], ruleCopy)
        t:assertEqual(ruleCopy.spell, 8921)
        t:assertEqual(db.monitors[1].rules[2].spell, 8921)
        t:assertEqual(db.monitors[1].rules[3].spell, 93402)
    end,
    ["a copy needs a store; the store keeps memory's order"] = function(t)
        local field = WowVision.classes.newField({
            key = "monitors",
            type = "ComponentArray",
            persist = true,
            factory = function(config)
                return WowVision.monitors.registry:createTemporaryComponent(config)
            end,
            getTypeKey = function(instance)
                return (instance.class.name:gsub("Monitor$", ""))
            end,
        })
        -- No store: nothing is copied, nothing pretends to be
        local loose = { monitors = {} }
        field:addElement(loose, { type = "CdmAura", label = "Loose" })
        t:assertNil(field:copyElement(loose, loose.monitors[1]))
        t:assertEqual(#loose.monitors, 1)

        -- The original's config is gone from the array: the copy goes in
        -- before the next element's config, as in memory
        local db = { monitors = { _type = "array" } }
        local container = { monitors = {} }
        field:setDB(container, { global = db })
        field:addElement(container, { type = "CdmAura", label = "First" })
        field:addElement(container, { type = "CdmAura", label = "Second" })
        field:addElement(container, { type = "CdmAura", label = "Third" })
        table.remove(db.monitors, 1)
        local copy = field:copyElement(container, container.monitors[1], function(config)
            config.label = "First Copy 1"
        end)
        t:assertEqual(container.monitors[2], copy)
        t:assertEqual(db.monitors[1].label, "First Copy 1")
        t:assertEqual(db.monitors[2].label, "Second")
        t:assertEqual(db.monitors[3].label, "Third")
    end,
    ["a copy builds its rules once"] = function(t)
        local db = { monitors = { _type = "array" } }
        local container = { monitors = {} }
        local field = WowVision.classes.newField({
            key = "monitors",
            type = "ComponentArray",
            persist = true,
            factory = function(config)
                return WowVision.monitors.registry:createTemporaryComponent(config)
            end,
            getTypeKey = function(instance)
                return (instance.class.name:gsub("Monitor$", ""))
            end,
        })
        field:setDB(container, { global = db })
        field:addElement(container, { type = "CdmAura", label = "Dots", unit = "target" })
        local original = container.monitors[1]
        local rulesField = original.class:getField("rules")
        rulesField:addElement(original, { type = "CdmAuraState", spell = 8921 })
        rulesField:addElement(original, { type = "CdmAuraState", spell = 93402 })
        local registry = WowVision.monitors.ruleRegistry
        local built = 0
        local saved = registry.createTemporaryComponent
        registry.createTemporaryComponent = function(...)
            built = built + 1
            return saved(...)
        end
        local ok, err = pcall(field.copyElement, field, container, original)
        registry.createTemporaryComponent = saved
        t:assertTrue(ok, tostring(err))
        t:assertEqual(built, 2)
        t:assertEqual(#container.monitors[2].rules, 2)
    end,
    ["Copy is offered on labeled components with a store only"] = function(t)
        local Unnamed = WowVision.Class("CopyTestUnnamed")
        Unnamed:addFields({ { key = "value", type = "Number", persist = true } })
        local function arrayOf(factory)
            return WowVision.classes.newField({
                key = "things",
                type = "ComponentArray",
                persist = true,
                factory = factory,
                getTypeKey = function()
                    return "Thing"
                end,
            })
        end
        local unnamedField = arrayOf(function(config)
            return Unnamed:new(config)
        end)
        local unnamed = { things = {} }
        unnamedField:setDB(unnamed, { global = { things = { _type = "array" } } })
        unnamedField:addElement(unnamed, { value = 1 })
        t:assertFalse(unnamedField:canCopy(unnamed, unnamed.things[1]))

        local monitorField = arrayOf(function(config)
            return WowVision.monitors.registry:createTemporaryComponent(config)
        end)
        local stored = { things = {} }
        monitorField:setDB(stored, { global = { things = { _type = "array" } } })
        monitorField:addElement(stored, { type = "CdmAura", label = "Dots" })
        t:assertTrue(monitorField:canCopy(stored, stored.things[1]))
        local loose = { things = {} }
        monitorField:addElement(loose, { type = "CdmAura", label = "Loose" })
        t:assertFalse(monitorField:canCopy(loose, loose.things[1]))
    end,
    ["copying a buffer before the focused one keeps the focus"] = function(t)
        local group = WowVision.buffers:create("Group", { label = "Group" })
        group:setDB({ global = {} })
        for _, label in ipairs({ "A", "B", "C" }) do
            group:addBuffer(WowVision.buffers:create("Static", { label = label }))
        end
        group:focusIndex(3)
        t:assertEqual(group:getFocus().label, "C")
        local field = group.class:getField("items")
        local copy = field:copyElement(group, group.items[1], function(config)
            config.label = "A Copy 1"
        end)
        t:assertEqual(group.items[2], copy)
        t:assertEqual(group:getFocus().label, "C")
        -- A copy after the focus leaves it alone
        field:copyElement(group, group.items[4])
        t:assertEqual(group:getFocus().label, "C")
    end,
})

-- The classic Aura monitor (TBC, Mists, Vanilla) with a stand-in tracker:
-- the harness has no Aura object type, so each test hands the monitor a
-- tracker whose events it fires itself.
loadAddonFile("classic/monitors/types/AuraMonitor.lua")
local function classicAuraSetup(mode)
    local tracker = {
        items = {},
        events = {
            add = WowVision.Event:new("add"),
            remove = WowVision.Event:new("remove"),
            unitsChanged = WowVision.Event:new("unitsChanged"),
        },
        untrack = function() end,
    }
    local monitor = WowVision.monitors:create("Aura", { unit = "target", announceOnUnitChange = mode })
    monitor.createTracker = function()
        return tracker
    end
    monitor:setDB({ global = {} })
    monitor.class:getField("rules"):addElement(monitor, { type = "AuraState", spell = 8921, playerOnly = false })
    local fired = {}
    local function listen(rule)
        for _, state in ipairs({ "applied", "missing" }) do
            local alert = rule.class:getField(state):getAlert(rule)
            alert:setEnabled(true)
            for _, output in ipairs(alert.outputs) do
                if output.key == "tts" then
                    output:setEnabled(true)
                    output.onFire = function(_, message)
                        tinsert(fired, message.text)
                    end
                end
            end
        end
    end
    listen(monitor.rules[1])
    local function aura()
        local values = { spellId = 8921, duration = 0 }
        return {
            get = function(_, key)
                return values[key]
            end,
        }
    end
    -- A new target: the game's order, the unit change first, then the old
    -- target's auras go and the new one's come
    local function switchTo(old, new)
        tracker.events.unitsChanged:emit(tracker, "target", "guid")
        if old ~= nil then
            tracker.items[old] = nil
            tracker.events.remove:emit(tracker, old)
        end
        if new ~= nil then
            tracker.items[new] = true
            tracker.events.add:emit(tracker, new)
        end
        monitor:update()
    end
    return monitor, tracker, fired, aura, switchTo, listen
end

WowVision.testing.testRunner:addSuite("ClassicAuraMonitor", {
    ["on a target change: only changes, always, or never"] = function(t)
        local monitor, tracker, fired, aura, switchTo = classicAuraSetup("changes")
        local first = aura()
        tracker.items[first] = true
        monitor:update()
        t:assertEqual(#fired, 0)
        -- Only changes: a target without the aura speaks Missing, one with it Applied
        switchTo(first, nil)
        t:assertEqual(fired[#fired], "Moonfire Missing")
        local second = aura()
        switchTo(nil, second)
        t:assertEqual(fired[#fired], "Moonfire Applied")
        local third = aura()
        switchTo(second, third)
        t:assertEqual(#fired, 2)
        -- Always: the new target's state, even when it is the same
        monitor.announceOnUnitChange = "always"
        local fourth = aura()
        switchTo(third, fourth)
        t:assertEqual(#fired, 3)
        t:assertEqual(fired[3], "Moonfire Applied")
        -- Never: switching speaks nothing, either way
        monitor.announceOnUnitChange = "never"
        switchTo(fourth, nil)
        local fifth = aura()
        switchTo(nil, fifth)
        t:assertEqual(#fired, 3)
        -- ...but a change on the new target still speaks
        tracker.items[fifth] = nil
        tracker.events.remove:emit(tracker, fifth)
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Missing")
        t:assertEqual(#fired, 4)
    end,
    ["copying a rule announces nothing"] = function(t)
        local monitor, tracker, fired, aura, _, listen = classicAuraSetup("changes")
        tracker.items[aura()] = true
        monitor:update()
        monitor:update()
        t:assertEqual(#fired, 0)
        local copy = monitor.class:getField("rules"):copyElement(monitor, monitor.rules[1])
        listen(copy)
        monitor:update()
        monitor:update()
        t:assertEqual(#monitor.rules, 2)
        t:assertEqual(#fired, 0)
        -- Changing what a rule tracks still starts over and announces
        monitor.rules[1].spell = 8921
        monitor.rules[1].playerOnly = true
        monitor.rules[1].playerOnly = false
        monitor:update()
        t:assertEqual(fired[#fired], "Moonfire Applied")
    end,
})

-- WoW: Forever lists a spell's ranks, each an id of its own, under one
-- entry: the pickers offer the spell once, as the rank the player has.
-- Runs body with the Essential viewer holding one ranked Devouring Plague
-- entry; known (id -> bool, or nil for no API) and byName (the id the name
-- resolves to) stand in for the game.
local function withRankedEntry(known, byName, body)
    local saved = {
        viewer = EssentialCooldownViewer,
        alertTypes = C_CooldownViewer.GetValidAlertTypes,
        info = C_Spell.GetSpellInfo,
        isPlayerSpell = IsPlayerSpell,
    }
    local ranks = { 2944, 19276, 19277 }
    for _, id in ipairs(ranks) do
        fakeSpellNames[id] = "Devouring Plague"
    end
    local plague = fakeItem(2944, false)
    plague.info.cooldownID, plague.info.linkedSpellIDs = 91, ranks
    EssentialCooldownViewer = { GetItemFrames = function()
        return { plague, starsurgeEssential }
    end }
    C_CooldownViewer.GetValidAlertTypes = function(cooldownID)
        if cooldownID == 91 then
            return { 1, 3 }
        end
        return saved.alertTypes(cooldownID)
    end
    C_Spell.GetSpellInfo = function(spell)
        if spell == "Devouring Plague" then
            return byName ~= nil and { name = spell, spellID = byName } or nil
        end
        return saved.info(spell)
    end
    IsPlayerSpell = known ~= nil and function(id)
        return known[id] == true
    end or nil
    local ok, err = pcall(body)
    EssentialCooldownViewer = saved.viewer
    C_CooldownViewer.GetValidAlertTypes = saved.alertTypes
    C_Spell.GetSpellInfo = saved.info
    IsPlayerSpell = saved.isPlayerSpell
    for _, id in ipairs(ranks) do
        fakeSpellNames[id] = nil
    end
    if not ok then
        error(err, 0)
    end
end

local function plaguePicks(t)
    local picks = {}
    for _, spell in ipairs(WowVision.monitors.SpellCooldownMonitor.cooldownSpells()) do
        if spell.name == "Devouring Plague" then
            tinsert(picks, spell.spellID)
        end
    end
    t:assertEqual(#picks, 1, "one pick for all ranks")
    return picks[1]
end

WowVision.testing.testRunner:addSuite("SpellCooldownPickerRanks", {
    ["the rank the name resolves to, when the player knows it"] = function(t)
        withRankedEntry({ [2944] = true, [19276] = true }, 19276, function()
            t:assertEqual(plaguePicks(t), 19276)
        end)
    end,
    ["else the highest known rank"] = function(t)
        withRankedEntry({ [2944] = true, [19276] = true }, nil, function()
            t:assertEqual(plaguePicks(t), 19276)
        end)
        -- A name that resolves to a rank the player lacks loses to a known one
        withRankedEntry({ [2944] = true }, 19277, function()
            t:assertEqual(plaguePicks(t), 2944)
        end)
    end,
    ["with nothing known, the name's rank, else the highest"] = function(t)
        withRankedEntry(nil, 19276, function()
            t:assertEqual(plaguePicks(t), 19276)
        end)
        withRankedEntry(nil, nil, function()
            t:assertEqual(plaguePicks(t), 19277)
            t:assertEqual(#WowVision.monitors.SpellCooldownMonitor.cooldownSpells(), 2)
        end)
    end,
    ["with Hide Other Ranks off, every rank in id order"] = function(t)
        local savedBase = WowVision.base
        WowVision.base = { monitors = { settings = { hideOtherRanks = false } } }
        local ok, err = pcall(withRankedEntry, { [2944] = true }, nil, function()
            local ids = {}
            for _, spell in ipairs(WowVision.monitors.SpellCooldownMonitor.cooldownSpells()) do
                if spell.name == "Devouring Plague" then
                    tinsert(ids, spell.spellID)
                end
            end
            t:assertEqual(table.concat(ids, ","), "2944,19276,19277")
        end)
        WowVision.base = savedBase
        if not ok then
            error(err, 0)
        end
    end,
    ["a spell reads with its rank when the game gives one"] = function(t)
        local savedSubtext = C_Spell.GetSpellSubtext
        C_Spell.GetSpellSubtext = function(id)
            if id == 19277 then
                return "Rank 3"
            end
            return ""
        end
        local classes = WowVision.classes
        local withRank = classes.spellLabel(19277, "Devouring Plague")
        local without = classes.spellLabel(22812, "Barkskin")
        local value = classes.fieldTypes.Spell.valueString(nil, nil, 22812)
        C_Spell.GetSpellSubtext = savedSubtext
        t:assertEqual(withRank, "Devouring Plague Rank 3")
        t:assertEqual(without, "Barkskin (22812)")
        t:assertEqual(value, "Barkskin (22812)")
    end,
    ["procs list the ranked spell once too"] = function(t)
        withRankedEntry({ [19277] = true }, nil, function()
            local count = 0
            for _, spell in ipairs(WowVision.monitors.SpellCooldownMonitor.procSpells()) do
                if spell.name == "Devouring Plague" then
                    count = count + 1
                    t:assertEqual(spell.spellID, 19277)
                end
            end
            t:assertEqual(count, 1)
        end)
    end,
})

WowVision.testing.testRunner:addSuite("SpellCooldownMonitor", {
    ["the pickers list the Essential and Utility spells, cooldowns only for cooldown rules"] = function(t)
        -- An entry's linked spells are picks of their own, the base is not
        local spells = WowVision.monitors.SpellCooldownMonitor.cooldownSpells()
        t:assertEqual(#spells, 3)
        t:assertEqual(spells[1].name, "Eclipse (Lunar)")
        t:assertEqual(spells[1].spellID, 48518)
        t:assertEqual(spells[2].name, "Eclipse (Solar)")
        t:assertEqual(spells[3].name, "Starsurge")
        local procs = WowVision.monitors.SpellCooldownMonitor.procSpells()
        t:assertEqual(#procs, 4)
        t:assertEqual(procs[1].name, "Eclipse (Lunar)")
        t:assertEqual(procs[3].name, "Moonfire")
        t:assertEqual(procs[4].name, "Starsurge")
        t:assertEqual(WowVision.classes.fieldTypes.CooldownSpell ~= nil, true)
        t:assertEqual(WowVision.classes.fieldTypes.ProcSpell ~= nil, true)
    end,
    ["a cooldown rule walks Ready, On Cooldown and back, ignoring the global cooldown"] = function(t)
        local savedGetTime = GetTime
        local now = 500
        GetTime = function()
            return now
        end
        local monitor = WowVision.monitors:create("SpellCooldown", {})
        t:assertEqual(monitor:getLabel(), "Spell Cooldowns")
        local rulesField = monitor.class:getField("rules")
        rulesField:addElement(monitor, { type = "SpellCooldownState", spell = 22812 })
        local rule = monitor.rules[1]
        t:assertEqual(rule:getLabel(), "Barkskin (22812)")

        local fired = {}
        for _, state in ipairs({ "ready", "charging", "on_cooldown" }) do
            local alert = rule.class:getField(state):getAlert(rule)
            alert:setEnabled(true)
            for _, output in ipairs(alert.outputs) do
                if output.key == "tts" then
                    output:setEnabled(true)
                    output.onFire = function(_, message)
                        tinsert(fired, message.text)
                    end
                end
            end
        end

        -- The first tick settles silently on Ready
        monitor:update()
        t:assertEqual(rule:getCurrentState(), "ready")
        t:assertEqual(#fired, 0)
        t:assertEqual(rule:currentText(), "Barkskin, Ready")

        -- The global cooldown alone is not a cooldown
        fakeCooldowns[22812] = { isActive = true, isEnabled = true, isOnGCD = true, remaining = 1 }
        monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
        t:assertEqual(rule:getCurrentState(), "ready")
        t:assertEqual(#fired, 0)
        fakeCooldowns[22812] = nil
        monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")

        -- A real cooldown: the event says so, with the time left in our words
        fakeCooldowns[22812] = { isActive = true, isEnabled = true, duration = 60, remaining = 49 }
        monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
        t:assertEqual(fired[#fired], "Barkskin On Cooldown")
        t:assertEqual(rule:currentText(), "Barkskin, On Cooldown, 49 seconds")
        fakeCooldowns[22812].remaining = 75
        t:assertEqual(rule:currentText(), "Barkskin, On Cooldown, 1 minutes 15 seconds")

        -- No event marks the end: the poll finds the flag down, on its
        -- schedule rather than every tick
        monitor:update()
        fakeCooldowns[22812] = nil
        monitor:update()
        t:assertEqual(rule:getCurrentState(), "on_cooldown")
        now = now + 0.2
        monitor:update()
        t:assertEqual(fired[#fired], "Barkskin Ready")
        t:assertEqual(#fired, 2)

        -- Charges: recharging with one in hand is Charging, none left is On Cooldown
        rulesField:addElement(monitor, { type = "SpellCooldownState", spell = 108853 })
        local charged = monitor.rules[2]
        local chargedFired = {}
        for _, state in ipairs({ "ready", "charging", "on_cooldown" }) do
            local alert = charged.class:getField(state):getAlert(charged)
            alert:setEnabled(true)
            for _, output in ipairs(alert.outputs) do
                if output.key == "tts" then
                    output:setEnabled(true)
                    output.onFire = function(_, message)
                        tinsert(chargedFired, message.text)
                    end
                end
            end
        end
        monitor._trackingDirty = true
        monitor:update()
        t:assertEqual(charged:getCurrentState(), "ready")
        fakeCharges[108853] = { maxCharges = 2, currentCharges = 1, isActive = true, remaining = 8 }
        monitor:onCooldownEvent("SPELL_UPDATE_CHARGES")
        t:assertEqual(chargedFired[#chargedFired], "Fire Blast Charging")
        t:assertEqual(charged:currentText(), "Fire Blast, Charging, 1 charges, 8 seconds")
        fakeCooldowns[108853] = { isActive = true, isEnabled = true, duration = 10, remaining = 8 }
        fakeCharges[108853].currentCharges = 0
        monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
        t:assertEqual(chargedFired[#chargedFired], "Fire Blast On Cooldown")
        fakeCooldowns[108853] = nil
        monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
        t:assertEqual(chargedFired[#chargedFired], "Fire Blast Charging")
        fakeCharges[108853] = nil
        now = now + 0.2
        monitor:update()
        t:assertEqual(chargedFired[#chargedFired], "Fire Blast Ready")
        GetTime = savedGetTime
    end,
    ["a short lockout such as a wand shot is not the spell's cooldown"] = function(t)
        local savedGetTime = GetTime
        local now = 900
        GetTime = function()
            return now
        end
        local monitor = WowVision.monitors:create("SpellCooldown", {})
        monitor.class:getField("rules"):addElement(monitor, { type = "SpellCooldownState", spell = 22812 })
        local rule = monitor.rules[1]
        local fired = {}
        for _, state in ipairs({ "ready", "on_cooldown" }) do
            local alert = rule.class:getField(state):getAlert(rule)
            alert:setEnabled(true)
            for _, output in ipairs(alert.outputs) do
                if output.key == "tts" then
                    output:setEnabled(true)
                    output.onFire = function(_, message)
                        tinsert(fired, message.text)
                    end
                end
            end
        end
        local function tick(seconds)
            now = now + seconds
            monitor:update()
        end
        local body = function()
            monitor:update()
            t:assertEqual(rule:getCurrentState(), "ready")

            -- The length is plain and short: five shots, not a word
            for _ = 1, 5 do
                fakeCooldowns[22812] = { isActive = true, isEnabled = true, duration = 1.5, remaining = 1 }
                monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
                tick(0.5)
                tick(0.5)
                t:assertEqual(rule:getCurrentState(), "ready")
                t:assertEqual(rule:currentText(), "Barkskin, Ready")
                fakeCooldowns[22812] = nil
                tick(0.6)
            end
            t:assertEqual(#fired, 0, "plain short lockouts")

            -- The length is secret (no number to read): our clock decides.
            -- A lockout ends before it counts...
            for _ = 1, 3 do
                fakeCooldowns[22812] = { isActive = true, isEnabled = true, remaining = 1 }
                monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
                tick(0.7)
                tick(0.7)
                fakeCooldowns[22812] = nil
                tick(0.2)
            end
            t:assertEqual(#fired, 0, "secret short lockouts")

            -- ...and so does a chain of them with no gap to see (a wand's
            -- shots in combat), however long it runs
            for _ = 1, 8 do
                fakeCooldowns[22812] = { isActive = true, isEnabled = true, remaining = 1 }
                monitor:onCast(5019)
                monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
                tick(0.5)
                tick(0.5)
            end
            t:assertEqual(rule:getCurrentState(), "ready", "a chain of secret lockouts")
            fakeCooldowns[22812] = nil
            tick(0.2)
            t:assertEqual(#fired, 0, "a chain of secret lockouts")

            -- A secret cooldown not begun by the player's cast waits for its
            -- length to read plainly (after combat), then is announced, and
            -- its end too
            fakeCooldowns[22812] = { isActive = true, isEnabled = true, remaining = 40 }
            monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
            tick(1.0)
            tick(5.0)
            t:assertEqual(#fired, 0, "still secret")
            fakeCooldowns[22812].duration = 40
            tick(0.2)
            t:assertEqual(fired[#fired], "Barkskin On Cooldown")
            fakeCooldowns[22812] = nil
            tick(0.2)
            t:assertEqual(fired[#fired], "Barkskin Ready")
            t:assertEqual(#fired, 2)

            -- The player's own cast needs no wait, even with a secret length,
            -- whichever event comes first
            fakeCooldowns[22812] = { isActive = true, isEnabled = true, remaining = 40 }
            monitor:onCast(22812)
            t:assertEqual(fired[#fired], "Barkskin On Cooldown")
            t:assertEqual(#fired, 3)
            fakeCooldowns[22812] = nil
            tick(0.2)
            t:assertEqual(#fired, 4)
            fakeCooldowns[22812] = { isActive = true, isEnabled = true, remaining = 40 }
            monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
            t:assertEqual(#fired, 4, "the cooldown event came first: still waiting")
            monitor:onCast(22812)
            t:assertEqual(fired[#fired], "Barkskin On Cooldown")
            fakeCooldowns[22812] = nil
            tick(0.2)
            t:assertEqual(fired[#fired], "Barkskin Ready")
            t:assertEqual(#fired, 6)

            -- Another spell's cast, a wand's Shoot, proves nothing
            fakeCooldowns[22812] = { isActive = true, isEnabled = true, remaining = 1 }
            monitor:onCast(5019)
            monitor:onCooldownEvent("SPELL_UPDATE_COOLDOWN")
            tick(0.5)
            fakeCooldowns[22812] = nil
            tick(0.2)
            t:assertEqual(#fired, 6)

            -- A cooldown already running when the rule settles is taken as it is
            fakeCooldowns[22812] = { isActive = true, isEnabled = true, remaining = 40 }
            monitor._trackingDirty = true
            monitor:update()
            t:assertEqual(rule:getCurrentState(), "on_cooldown")
            t:assertEqual(#fired, 6, "settled silently")
        end
        local ok, err = pcall(body)
        fakeCooldowns[22812] = nil
        GetTime = savedGetTime
        if not ok then
            error(err, 0)
        end
    end,
    ["a proc rule follows the glow"] = function(t)
        local monitor = WowVision.monitors:create("SpellCooldown", {})
        local rulesField = monitor.class:getField("rules")
        rulesField:addElement(monitor, { type = "SpellProc", spell = 78674 })
        local rule = monitor.rules[1]
        local fired = {}
        for _, state in ipairs({ "active", "inactive" }) do
            local alert = rule.class:getField(state):getAlert(rule)
            alert:setEnabled(true)
            for _, output in ipairs(alert.outputs) do
                if output.key == "tts" then
                    output:setEnabled(true)
                    output.onFire = function(_, message)
                        tinsert(fired, message.text)
                    end
                end
            end
        end
        monitor:update()
        t:assertEqual(rule:getCurrentState(), "inactive")
        t:assertEqual(#fired, 0)
        t:assertEqual(rule:currentText(), "Starsurge, No proc")
        monitor:onGlow(78674, true)
        t:assertEqual(fired[#fired], "Starsurge Proc")
        t:assertEqual(rule:currentText(), "Starsurge, Proc")
        monitor:onGlow(22812, false)
        t:assertEqual(rule:getCurrentState(), "active")
        monitor:onGlow(78674, false)
        t:assertEqual(fired[#fired], "Starsurge Proc Ended")
        t:assertEqual(#fired, 2)
        -- A glow that starts before the rule exists is found on settling
        fakeOverlays[78674] = true
        monitor._trackingDirty = true
        monitor:update()
        t:assertEqual(rule:getCurrentState(), "active")
        fakeOverlays[78674] = nil
    end,
})

-- Module settings as fields: the per-module settings class contract
-- (Module.lua itself is WoW-bound, so the shape is replicated here).
WowVision.testing.testRunner:addSuite("ModuleSettings", {
    ["settings declare, read, persist, and restore"] = function(t)
        local mod = { key = "fake" }
        local settingsClass = WowVision.Class("Settings:fake")
        local settingsObj = settingsClass:new()
        mod.settings = settingsObj
        settingsClass:addFields({
            { key = "volume", type = "Number", default = 80, persist = true, setting = true },
            { key = "muted", type = "Bool", default = false, persist = true, setting = true },
        })
        t:assertEqual(mod.settings.volume, 80)

        local node = { volume = 40, muted = true }
        settingsObj:setDB({ char = node })
        t:assertEqual(mod.settings.volume, 40)
        t:assertEqual(mod.settings.muted, true)

        mod.settings.volume = 55
        t:assertEqual(node.volume, 55)
        t:assertEqual(WowVision.classes.instanceConfig(settingsObj).muted, true)
    end,
})

-- The chat module's real hook, on a stand-in for the module frame around it.
WowVision.testing.testRunner:addSuite("ChatEchoHistory", {
    ["an addon message lands in the tab's history and is not spoken again"] = function(t)
        local function noop() end
        local chatModule = {
            L = setmetatable({}, {
                __index = function(_, key)
                    return key
                end,
            }),
            setLabel = noop,
            addAlert = function()
                return { addOutput = noop, parameters = { add = noop } }
            end,
            hasSettings = function()
                return { add = noop, addRef = noop }
            end,
        }
        local savedBase, savedDate = WowVision.base, date
        WowVision.base = {
            createModule = function()
                return chatModule
            end,
        }
        date = date or os.date
        loadAddonFile("core/chat/module.lua")

        local stored, fired = {}, 0
        local frame = {
            GetID = function()
                return 1
            end,
            IsShown = function()
                return true
            end,
        }
        function frame:AddMessage(text)
            chatModule.onMessage(self, text)
        end
        chatModule.frames = {
            [1] = {
                frame = frame,
                store = {
                    add = function(_, data)
                        stored[#stored + 1] = data.message
                    end,
                },
                alert = {
                    enabled = true,
                    parameters = {
                        getFieldValue = function()
                            return "always"
                        end,
                    },
                    fire = function()
                        fired = fired + 1
                    end,
                },
            },
        }

        WowVision.chatEcho.send(frame, "Route started")
        local firedAfterEcho = fired
        frame:AddMessage("Someone says hello")
        WowVision.base, date = savedBase, savedDate

        t:assertEqual(stored[1], "WowVision: Route started")
        t:assertEqual(firedAfterEcho, 0, "already spoken by notify")
        t:assertEqual(stored[2], "Someone says hello")
        t:assertEqual(fired, 1, "a normal line still speaks")
    end,
})

WowVision.testing.testRunner:addSuite("NearbyQuestSounds", {
    ["the three alerts construct with Sku's defaults and a ping plays the file for its level"] = function(t)
        local alerts, refs, played = {}, {}, {}
        local nearby = {
            L = setmetatable({}, {
                __index = function(_, key)
                    return key
                end,
            }),
        }
        function nearby:setLabel() end
        function nearby:registerEvent() end
        function nearby:hasSettings()
            return {
                add = function() end,
                addRef = function(_, key)
                    tinsert(refs, key)
                end,
            }
        end
        function nearby:addAlert(info)
            local alert = WowVision.alerts.Alert:new(info)
            alerts[info.key] = alert
            return alert
        end
        local directory = {
            getPath = function(_, key)
                return {
                    maxDistance = 30,
                    getFile = function(_, angle, level)
                        return key .. ";" .. angle .. ";" .. level
                    end,
                }
            end,
        }
        local audio = WowVision.audio
        local savedBase, savedPlay = WowVision.base, PlaySoundFile
        local savedGetPath, savedChannel = rawget(audio, "getPath"), rawget(audio, "channel")
        WowVision.base = {
            quests = {
                createModule = function()
                    return nearby
                end,
            },
            speech = { settings = {} },
        }
        audio.getPath = function()
            return directory
        end
        audio.channel = function()
            return "SFX"
        end
        PlaySoundFile = function(path, channel)
            tinsert(played, path .. "@" .. channel)
        end
        local ok, err = pcall(function()
            loadAddonFile("core/quests/nearbySounds.lua")
            t:assertEqual(#refs, 3)
            local expected = {
                availableQuest = { "WowVision/Notification_soft_100", 30 },
                turnInQuest = { "WowVision/steel_gong", 40 },
                questObjective = { "WowVision/probe_deep_1", 30 },
            }
            for key, want in pairs(expected) do
                local db = alerts[key]:getDefaultDBRecursive()
                t:assertEqual(db.outputs.beacon.beacon, want[1])
                t:assertEqual(db.outputs.beacon.volume, want[2])
                t:assertEqual(db.outputs.tts.enabled, false)
                alerts[key]:setDB(db)
            end
            -- volume 30 is seven levels down; the file levels stop at 1 and 30
            alerts.availableQuest:fire({ angle = 10, level = 4, text = "x" })
            alerts.availableQuest:fire({ angle = 10, level = 29, text = "x" })
            t:assertEqual(played[1], "WowVision/Notification_soft_100;10;11@SFX")
            t:assertEqual(played[2], "WowVision/Notification_soft_100;10;30@SFX")
            t:assertEqual(#played, 2, "the speech output starts off")
        end)
        WowVision.base, PlaySoundFile = savedBase, savedPlay
        audio.getPath, audio.channel = savedGetPath, savedChannel
        if not ok then
            error(err, 0)
        end
    end,
})

WowVision.testing.testRunner:addSuite("AlertConstruction", {
    ["an alert with an output constructs enabled"] = function(t)
        local alert = WowVision.alerts.Alert:new({ key = "smoke", label = "Smoke" })
        t:assertEqual(alert.enabled, true)
        t:assertEqual(alert.defaultEnabled, true)
        alert:setEnabled(false)
        t:assertEqual(alert.enabled, false)
        t:assertEqual(alert.defaultEnabled, true)
    end,

    ["a TTS output with a game voice keeps that voice when voices are installed"] = function(t)
        local voices = { { voiceID = 0, name = "Hedda" }, { voiceID = 1, name = "Zira" } }
        local spoken = {}
        C_VoiceChat = {
            GetTtsVoices = function()
                return voices
            end,
            SpeakText = function(voice, text)
                tinsert(spoken, voice)
            end,
        }
        WowVision.base = { speech = { settings = { speechVolume = 100, speechRate = 0 } } }
        local alert = WowVision.alerts.Alert:new({ key = "walk", label = "Walk" })
        alert:addOutput({
            type = "TTS",
            key = "tts",
            label = "TTS",
            voice = 0,
            buildMessage = function(self, message)
                return message.text
            end,
        })
        -- A db saved before the Voice setting existed: pinned to voice 0's name.
        local db = alert:getDefaultDBRecursive()
        db.outputs.tts.voice = nil
        alert:setDB(db)
        t:assertEqual(db.outputs.tts.voice, "Hedda")
        alert:fire({ text = "Brunnen" })
        t:assertEqual(spoken[1], 0)
        -- Two voices installed ahead of Hedda: the same voice, a new number.
        voices = {
            { voiceID = 0, name = "Katja" },
            { voiceID = 1, name = "Stefan" },
            { voiceID = 2, name = "Hedda" },
            { voiceID = 3, name = "Zira" },
        }
        alert:setDB(db)
        alert:fire({ text = "Tor" })
        t:assertEqual(spoken[2], 2)
        C_VoiceChat = nil
        WowVision.base = nil
    end,

})

loadAddonFile("core/graph/ControlId.lua")
loadAddonFile("core/graph/types.lua")
loadAddonFile("core/graph/Announcer.lua")
loadAddonFile("core/graph/KeyGraph.lua")
loadAddonFile("core/graph/typeAhead.lua")
loadAddonFile("core/graph/typeAheadTests.lua")
loadAddonFile("core/graph/doublePress.lua")
loadAddonFile("core/graph/Builder.lua")
loadAddonFile("core/graph/ControlTypes.lua")
loadAddonFile("core/graph/nodes.lua")
loadAddonFile("core/graph/dropdownMenu.lua")
loadAddonFile("core/graph/dropdownTests.lua")
loadAddonFile("core/graph/scrollBox.lua")
loadAddonFile("core/graph/settings.lua")
loadAddonFile("core/graph/fieldControls.lua")
loadAddonFile("core/graph/tests.lua")
loadAddonFile("core/graph/doublePressTests.lua")
-- Forever Fishing (camelot/foreverFishing), after the graph core: its files, then module.lua against a stand-in
-- window module as many times as a test asks (harness.load takes the addons that count as loaded; loadOther keeps the
-- first load's namespace untouched). The menu entry it adds to the WowVision menu is kept aside.
do
    for _, file in ipairs({ "namespace", "value", "fishing", "game", "screen", "settings" }) do
        loadAddonFile("camelot/foreverFishing/" .. file .. ".lua")
    end
    local harness = {}
    function harness.load(loaded)
        local savedBase, savedLoaded = WowVision.base, WowVision.loadedAddons
        local registered = { bindings = {}, commands = {}, events = {}, windows = {} }
        local stub = nil
        WowVision.base = {
            windows = {
                createModule = function()
                    stub = { L = WowVision:getLocale() }
                    function stub:setLabel() end
                    function stub:getEnabled()
                        return true
                    end
                    function stub:registerBinding(info)
                        tinsert(registered.bindings, info)
                    end
                    function stub:registerCommand(config)
                        registered.commands[config.name] = config
                    end
                    function stub:registerEvent(...)
                        tinsert(registered.events, { ... })
                    end
                    function stub:registerWindow(config)
                        tinsert(registered.windows, config)
                    end
                    function stub:hasSettings()
                        local settingsClass = WowVision.Class("Settings:foreverFishingTest")
                        self.settings = settingsClass:new()
                        return {
                            add = function(_, def)
                                settingsClass:addFields({ def })
                                return settingsClass:getField(def.key)
                            end,
                        }
                    end
                    return stub
                end,
            },
        }
        WowVision.loadedAddons = loaded
        loadAddonFile("camelot/foreverFishing/module.lua")
        WowVision.base, WowVision.loadedAddons = savedBase, savedLoaded
        return stub, registered
    end
    function harness.loadOther(loaded)
        local ns = WowVision.foreverFishing
        local saved = {}
        for key, value in pairs(ns) do
            saved[key] = value
        end
        local stub, registered = harness.load(loaded)
        for key in pairs(ns) do
            ns[key] = nil
        end
        for key, value in pairs(saved) do
            ns[key] = value
        end
        return stub, registered
    end
    WowVision._foreverFishingTestHarness = harness
    loadAddonFile("camelot/foreverFishing/tests.lua")
    loadAddonFile("camelot/foreverFishing/settingsTests.lua")
    WowVision._foreverFishingTestHarness = nil
end
loadAddonFile("core/graph/controlTests.lua")
-- The trainer window (core/windows/training.lua): loads against a stand-in windows module; the suite renders its
-- service list over a stand-in ScrollBox.
do
    local savedBase = WowVision.base
    local savedEnum = Enum
    local stub = { L = WowVision:getLocale() }
    function stub:createModule(key)
        local child = { L = self.L }
        function child:setLabel(label)
            self.label = label
        end
        function child:registerWindow(def)
            self.window = def
        end
        self[key] = child
        return child
    end
    WowVision.base = { windows = stub }
    Enum = Enum or {}
    Enum.PlayerInteractionType = Enum.PlayerInteractionType or { Trainer = 7 }
    loadAddonFile("core/windows/training.lua")
    WowVision._trainingTestHarness = { module = stub.training }
    WowVision.base = savedBase
    Enum = savedEnum
    loadAddonFile("core/windows/trainingTests.lua")
    WowVision._trainingTestHarness = nil
end
loadAddonFile("camelot/detailsMeter/tests.lua")
WowVision._detailsMeterTestHarness = nil
-- The graph host, with its frame stubbed (its announcer words saved and restored so the graph suites keep their
-- own), then the scanner window and the key-press suite on it and the window manager loaded further up.
do
    local announcer = WowVision.graph.announcer
    local savedCreateFrame = CreateFrame
    local savedPosition, savedExpanded = announcer.positionText, announcer.expandedStateText
    CreateFrame = function()
        return { RegisterEvent = function() end, SetScript = function() end }
    end
    loadAddonFile("core/graph/Screen.lua")
    loadAddonFile("core/graph/Host.lua")
    loadAddonFile("core/graph/liveWatch.lua")
    loadAddonFile("core/graph/combatKeys.lua")
    CreateFrame = savedCreateFrame
    announcer.positionText, announcer.expandedStateText = savedPosition, savedExpanded
    WowVision.graphHost = nil
end
loadAddonFile("core/graph/hostTooltipTests.lua")
loadAddonFile("core/scanner/menuTests.lua")
loadAddonFile("core/navigation/maps/openAgainTests.lua")
-- Group invitations: the popups window and the role popups load against a stand-in window module (the
-- windows they register and the popups module come back to the suite); the game's frames are per test.
do
    local savedBase = WowVision.base
    local harness = { windows = {} }
    local function stubModule()
        local stub = { L = WowVision:getLocale() }
        function stub:setLabel() end
        function stub:registerCommand() end
        function stub:registerBinding() end
        function stub:registerEvent() end
        function stub:registerWindow(def)
            harness.windows[def.name] = def
        end
        function stub:createModule(key)
            local child = stubModule()
            self[key] = child
            return child
        end
        return stub
    end
    WowVision.base = { windows = stubModule() }
    loadAddonFile("core/windows/popups.lua")
    -- Pending windows: the game's dialog table and button words, as the game has them (restored below).
    local savedDialogs, savedAccept, savedDecline = StaticPopupDialogs, ACCEPT, DECLINE
    StaticPopupDialogs = {}
    ACCEPT, DECLINE = "Accept", "Decline"
    loadAddonFile("core/windows/pending.lua")
    loadAddonFile("core/windows/RolePoll.lua")
    loadAddonFile("core/windows/trade.lua")
    harness.popups = WowVision.base.windows.popups
    harness.trade = WowVision.base.windows.trade
    WowVision.base = savedBase
    WowVision._popupsTestHarness = harness
    loadAddonFile("core/windows/popupsTests.lua")
    loadAddonFile("core/windows/tradeTests.lua")
    loadAddonFile("core/windows/pendingTests.lua")
    WowVision._popupsTestHarness = nil
    StaticPopupDialogs, ACCEPT, DECLINE = savedDialogs, savedAccept, savedDecline
end
-- Group loot: loads against a stand-in window module with the real alerts; the tooltip is a stand-in too (no
-- tooltip frames here).
do
    local saved = {
        base = WowVision.base,
        tooltip = WowVision.Tooltip,
    }
    local loot = { L = WowVision:getLocale(), alerts = {}, bindings = {}, events = {} }
    function loot:setLabel() end
    function loot:registerEvent(_, event)
        tinsert(self.events, event)
    end
    function loot:hasSettings()
        return {
            add = function(_, def)
                loot.settings[def.key] = def.default
            end,
            addRef = function() end,
        }
    end
    loot.settings = {}
    function loot:addAlert(info)
        local alert = WowVision.alerts.Alert:new(info)
        self.alerts[info.key] = alert
        return alert
    end
    function loot:registerBinding(info)
        local binding = { key = info.key, inputs = info.inputs }
        self.bindings[info.key] = binding
        return binding
    end
    WowVision.Tooltip = {
        new = function()
            return {}
        end,
    }
    WowVision.base = {
        windows = {
            createModule = function()
                return loot
            end,
        },
    }
    -- the game's strings stay for the tests, which run after the loading here
    LOOT_ROLL_WON = "%s won: %s"
    LOOT_ROLL_YOU_WON = "You won: %s"
    LOOT_ROLL_ALL_PASSED = "Everyone passed on: %s"
    LOOT_ROLL_WON_NO_SPAM_NEED = "%1$s won: %3$s |cff818181(Need - %2$d)|r"
    loadAddonFile("core/windows/loot.lua")

    WowVision.testing.testRunner:addSuite("GroupLoot", {
        ["the roll alerts and the settings construct"] = function(t)
            t:assertEqual(loot.alerts.rollStart ~= nil, true)
            t:assertEqual(loot.alerts.rollWon ~= nil, true)
            t:assertEqual(loot.settings.announceRoll, true)
            t:assertEqual(loot.events[1], "START_LOOT_ROLL")
        end,

        ["roll results are told from other loot lines"] = function(t)
            t:assertEqual(loot.isRollResult("Anna won: [Sword of Testing]"), true)
            t:assertEqual(loot.isRollResult("You won: [Sword of Testing]"), true)
            t:assertEqual(loot.isRollResult("Everyone passed on: [Sword of Testing]"), true)
            t:assertEqual(loot.isRollResult("Anna won: [Sword] |cff818181(Need - 87)|r"), true)
            t:assertEqual(loot.isRollResult("You receive loot: [Linen Cloth]."), false)
            t:assertEqual(loot.isRollResult("Need Roll - 87 for [Sword] by Anna"), false)
        end,
    })

    WowVision.base, WowVision.Tooltip = saved.base, saved.tooltip
end
-- The Social window: loads against a stand-in window module for its card keys.
do
    local savedBase = WowVision.base
    local stub = { L = WowVision:getLocale() }
    function stub:setLabel() end
    function stub:registerWindow() end
    WowVision.base = {
        windows = {
            createModule = function()
                return stub
            end,
        },
    }
    loadAddonFile("retail/socialUI.lua")
    WowVision.base = savedBase
    WowVision._socialUITestHarness = stub
    loadAddonFile("retail/socialUITests.lua")
    WowVision._socialUITestHarness = nil
end
-- The trainer's selection fix: loads against a stand-in training module.
do
    local savedBase = WowVision.base
    local stub = {
        servicePayload = function(data)
            return data
        end,
    }
    function stub:registerEvent() end
    WowVision.base = { windows = { training = stub } }
    loadAddonFile("retail/trainer.lua")
    WowVision.base = savedBase
    WowVision._trainerTestHarness = { module = stub }
    loadAddonFile("retail/trainerTests.lua")
    WowVision._trainerTestHarness = nil
end
-- LFG Forever's window (camelot/lfgForever): the files load against a stand-in window module, as many times as a test
-- asks (harness.load takes the addons that count as loaded); the window, key and command they register come back
-- to the suite, and the game's frames are per test.
do
    local savedBase, savedLoaded = WowVision.base, WowVision.loadedAddons
    local function stubModule(registered)
        local stub = { L = WowVision:getLocale() }
        function stub:setLabel() end
        function stub:registerWindow(def)
            registered.windows[def.name] = def
        end
        function stub:registerBinding(def)
            registered.bindings[def.key] = def
        end
        function stub:registerCommand(def)
            registered.commands[def.name] = def
        end
        function stub:createModule(key)
            local child = stubModule(registered)
            self[key] = child
            return child
        end
        return stub
    end
    local harness = {}
    function harness.load(loaded)
        local registered = { windows = {}, bindings = {}, commands = {} }
        WowVision.base = { windows = stubModule(registered) }
        WowVision.loadedAddons = loaded
        for _, file in ipairs({ "lfgForever", "labels", "screen" }) do
            loadAddonFile("camelot/lfgForever/" .. file .. ".lua")
        end
        local module = WowVision.base.windows.lfgForever
        WowVision.base, WowVision.loadedAddons = savedBase, savedLoaded
        return module, registered
    end
    harness.module, harness.registered = harness.load({ LFGForever = true })
    WowVision._lfgForeverTestHarness = harness
    loadAddonFile("camelot/lfgForever/tests.lua")
    WowVision._lfgForeverTestHarness = nil
end
loadAddonFile("core/windows/options/layoutPages.lua")
loadAddonFile("core/windows/options/layoutPagesTests.lua")
loadAddonFile("core/graph/menuNavTests.lua")
loadAddonFile("core/graph/combatKeysTests.lua")
loadAddonFile("core/graph/secretLabelTests.lua")

-- The player auras (the key that says every buff and debuff, the list window): playerAuras.lua loads against a stand-in
-- buffers module that keeps the key, the command and the window it registers, and the suite runs them on the real Aura
-- buffer over the fake game of the Aura buffer suites above (its auras, restriction and tooltips).
do
    local savedBase = WowVision.base
    local harness = {
        world = {
            auras = fakeAuras,
            tooltips = fakeTooltips,
            units = fakeUnits,
            restricted = restrictedUnits,
            dispel = fakeDispelTypes,
        },
    }
    local function stubModule()
        local stub = { L = WowVision:getLocale(), bindings = {}, commands = {}, windows = {} }
        function stub:setLabel(label)
            self.label = label
        end
        function stub:registerBinding(info)
            tinsert(self.bindings, info)
        end
        function stub:registerCommand(config)
            tinsert(self.commands, config)
        end
        function stub:registerWindow(def)
            self.windows[def.name] = def
        end
        function stub:createModule(key)
            local child = stubModule()
            self[key] = child
            return child
        end
        return stub
    end
    WowVision.base = { buffers = stubModule() }
    loadAddonFile("core/buffers/playerAuras.lua")
    harness.module = WowVision.base.buffers.auras
    WowVision.base = savedBase
    WowVision._playerAurasTestHarness = harness
    loadAddonFile("core/buffers/playerAurasTests.lua")
    WowVision._playerAurasTestHarness = nil
end

loadAddonFile("core/targeting/targetNames.lua")
loadAddonFile("core/targeting/targetNamesTests.lua")
loadAddonFile("core/targeting/pingTarget.lua")
loadAddonFile("core/targeting/pingTargetTests.lua")

-- Sharpie's Gear Judge on loot rolls (core/windows/gearJudge.lua): the file loads against a stand-in loot module,
-- as many times as a test asks (harness.load takes the addons that count as loaded); the keys it registers come back
-- to the suite.
do
    local savedBase, savedLoaded = WowVision.base, WowVision.loadedAddons
    local harness = {}
    function harness.load(loaded)
        local registered = { bindings = {} }
        local function stubModule()
            local stub = { L = WowVision:getLocale() }
            function stub:setLabel() end
            function stub:registerBinding(info)
                tinsert(registered.bindings, info)
            end
            function stub:createModule(key)
                local child = stubModule()
                self[key] = child
                return child
            end
            return stub
        end
        WowVision.base = { windows = { loot = stubModule() } }
        -- the loot module's notes for the reading of a roll's item, where the Judge adds its verdict
        registered.notes = {}
        WowVision.base.windows.loot.rollNotes = registered.notes
        WowVision.loadedAddons = loaded
        loadAddonFile("core/windows/gearJudge.lua")
        local module = WowVision.base.windows.loot.gearJudge
        WowVision.base, WowVision.loadedAddons = savedBase, savedLoaded
        return module, registered
    end
    WowVision._gearJudgeTestHarness = harness
    loadAddonFile("core/windows/gearJudgeTests.lua")
    WowVision._gearJudgeTestHarness = nil
end

-- The junk module and the merchant sale, against a stand-in for the game.
loadAddonFile("tools/junkModuleTests.lua")
-- Native quest source and the scanner's quest categories: the adapter and
-- the provider load against stand-ins for the quest module and the scanner;
-- the suite installs the game's map and quest log APIs per test and points
-- the stand-in module at its own source.
do
    local savedBase = WowVision.base
    local harness = { providers = {}, source = nil }
    local questModule = { L = WowVision:getLocale() }
    questModule.settings = { sortByProximity = false }
    function questModule:hasSource()
        return true
    end
    function questModule:isReady()
        return true
    end
    function questModule:inProgress()
        return harness.source:inProgress()
    end
    function questModule:targets(questId, phase)
        return harness.source:targets(questId, phase)
    end
    function questModule:objectiveTargets(questId, index)
        return harness.source:objectiveTargets(questId, index)
    end
    function questModule:quest(questId)
        return harness.source:quest(questId)
    end
    function questModule:placeName()
        return nil
    end
    -- the scanner's last resorts; like the real module, nil when the source
    -- has no such lookup (the native source has neither)
    function questModule:markerTarget(questId, index)
        if harness.source.markerTarget == nil then
            return nil
        end
        return harness.source:markerTarget(questId, index)
    end
    function questModule:gameMarkerTarget(questId)
        if harness.source.gameMarkerTarget == nil then
            return nil
        end
        return harness.source:gameMarkerTarget(questId)
    end
    WowVision.base = {
        quests = questModule,
        scanner = {
            registerProvider = function(_, provider)
                harness.providers[provider.key] = provider
            end,
        },
    }
    loadAddonFile("core/quests/Adapter.lua")
    loadAddonFile("core/quests/native.lua")
    loadAddonFile("core/quests/scanner.lua")
    WowVision.quests._nativeTestHarness = harness
    loadAddonFile("core/quests/nativeTests.lua")
    WowVision.base = savedBase
end

-- Files that need the game client to run but should at least parse cleanly.
local parseOnly = {
    "vanilla/speech.lua",
    "tbc/speech.lua",
    "mists/speech.lua",
    "retail/speech.lua",
    "core/graph/liveWatch.lua",
    "core/graph/textEntry.lua",
    "core/graph/keyCapture.lua",
    "core/ui/input/actions.lua",
    "core/ui/input/activator.lua",
    "core/ui/input/pad.lua",
    "core/ui/input/tests.lua",
    "core/ui/Window.lua",
    "core/windows/GameMenu.lua",
    "core/errors/module.lua",
    "core/quests/module.lua",
    "core/ui modules/graphBindings.lua",
    "core/ui modules/gameDefaultsMenu.lua",
    "core/buffers/module.lua",
    "core/windows/options/ui.lua",
    "core/windows/options/Module.lua",
    "mists/talents/talents.lua",
    "mists/talents/glyphs.lua",
    "core/windows/gossip.lua",
    "core/windows/questWindow.lua",
    "core/windows/colorPicker.lua",
    "camelot/character.lua",
    "camelot/spellbook.lua",
    "camelot/talents.lua",
    "camelot/legacy/legacy.lua",
    "camelot/legacy/rewardTrack.lua",
    "camelot/legacy/challenges.lua",
    "camelot/legacy/tree.lua",
    "core/graph/hybridScroll.lua",
    "mists/QuestLog.lua",
    "core/windows/merchant.lua",
    "camelot/auctionHints/module.lua",
    "core/windows/marks.lua",
    "core/windows/junk.lua",
    "core/windows/favorites.lua",
    "core/windows/containers.lua",
    "classic/containers/Bag.lua",
    "classic/containers/Bank.lua",
    "retail/containers/containers.lua",
    "retail/containers/Bags.lua",
    "retail/containers/Bank.lua",
    "retail/channels.lua",
    "retail/socialUI.lua",
    "retail/communities.lua",
    "retail/guildControl.lua",
    "core/windows/guildInvite.lua",
    "retail/QuestLog.lua",
    "retail/cooldownManager.lua",
    "retail/talentTree.lua",
    "retail/spellSearch.lua",
    "core/windows/training.lua",
    "core/windows/ready.lua",
    "core/windows/taxi.lua",
    "core/windows/mail.lua",
    "classic/mail.lua",
    "classic/friends.lua",
    "core/quests/module.lua",
    "core/quests/nearbySounds.lua",
    "core/quests/scanner.lua",
    "core/quests/places.lua",
    "core/quests/native.lua",
    "core/quests/probe.lua",
    "core/quests/seen.lua",
    "core/minimap/engine.lua",
    "core/minimap/module.lua",
    "core/minimap/scanner.lua",
    "core/minimap/tracking.lua",
    "retail/groupHealth/module.lua",
    "retail/groupHealth/dispel.lua",
    "retail/petHealth/module.lua",
    "core/scanner/module.lua",
    "core/scanner/ui.lua",
    "core/scanner/providers.lua",
    "core/navigation/maps/module.lua",
    "core/navigation/maps/ui.lua",
    "core/navigation/maps/customPointsUi.lua",
    "core/navigation/visited.lua",
    "camelot/wownav/module.lua",
    "camelot/customPointsData.lua",
    "core/navigation/corpse.lua",
    "core/navigation/targetRoute.lua",
    "core/windows/Macros.lua",
    "core/windows/itemText.lua",
    "core/windows/trade.lua",
    "core/windows/bars/bars.lua",
    "core/windows/bars/GenericActionBar.lua",
    "core/windows/bars/MainActionBar.lua",
    "core/windows/bars/StanceBar.lua",
    "core/windows/bars/PetActionBar.lua",
    "core/windows/bars/TotemBar.lua",
    "core/windows/bars/instances.lua",
    "core/ui/input/actions.lua",
    "mists/spellbook/module.lua",
    "mists/spellbook/spellbook.lua",
    "mists/spellbook/professions.lua",
    "mists/character.lua",
    "mists/TradeSkill.lua",
    "mists/reforging.lua",
    "mists/socketing.lua",
    "mists/itemUpgrade.lua",
    "mists/QuestChoice.lua",
    "mists/collections/module.lua",
    "mists/collections/MountJournal.lua",
    "core/chat/module.lua",
    "core/chat/ui.lua",
    "core/ui/tooltip/types/HyperlinkTooltip.lua",
    "core/ui/tooltip/types/LinesTooltip.lua",
    "core/ui/tooltip/types/AuraTooltip.lua",
    "mists/auction.lua",
    "retail/auction/module.lua",
    "tbc/QuestLog.lua",
    "tbc/socketing.lua",
    "tbc/spellbook.lua",
    "tbc/talents.lua",
    "tbc/tradeskill.lua",
    "tbc/lfg.lua",
    "camelot/lfg.lua",
    "camelot/atlasLoot/module.lua",
    "camelot/foreverFishing/module.lua",
    "camelot/restedXP/module.lua",
    "camelot/detailsMeter/module.lua",
    "camelot/nameSources/module.lua",
    "tbc/character/character.lua",
    "tbc/character/PaperDoll.lua",
    "tbc/character/Pet.lua",
    "tbc/character/PVP.lua",
    "tbc/character/Reputation.lua",
    "tbc/character/Skills.lua",
    "tbc/auction/module.lua",
    "core/navigation/maps/ui.lua",
    "core/navigation/maps/customPointsUi.lua",
    "core/movement.lua",
    "core/navigation/walls.lua",
    "core/navigation/falling.lua",
    "core/navigation/compass.lua",
    "core/navigation/maps/turnTo.lua",
    "core/navigation/maps/turnToUnit.lua",
    "core/navigation/maps/module.lua",
    "core/navigation/maps/Beacon.lua",
    "core/navigation/maps/Path.lua",
    "core/graph/contextMenu.lua",
    "core/commands/SlashCommand.lua",
    "core/data.lua",
    "core/MessageStore.lua",
    "core/navigation/atlas/MapDataset.lua",
    "core/ui/input/binding.lua",
    "core/ui/input/bindings.lua",
    "core/ui/input/input.lua",
    "core/windows/bars/StanceBar.lua",
    "classic/containers/Bag.lua",
    "core/WowVision.lua",
    "core/module/Module.lua",
    "core/alerts/alerts.lua",
    "retail/targeting.lua",
}
for _, path in ipairs(parseOnly) do
    local chunk, err = loadfile(path)
    if chunk == nil then
        print("PARSE FAIL: " .. err)
        os.exit(1)
    end
end

local filter = nil
local verbose = false
for _, argument in ipairs({ ... }) do
    if argument == "-v" or argument == "--verbose" then
        verbose = true
    else
        filter = argument
    end
end

local runner = WowVision.testing.testRunner
print(runner:run(filter, verbose))
if runner.failed > 0 then
    os.exit(1)
end
