-- The loot browser's module: optional (OptionalDeps in WowVision_Camelot.toc), only with AtlasLootClassic or
-- AtlasLootContinued installed. The screen is AtlasLoot's own window: it opens and closes with it (/al, AtlasLoot's
-- Toggle key binding, /wv atlasloot), and WowVision adds no key of its own.
local loaded = WowVision.loadedAddons
if
    loaded == nil
    or not (
        loaded["AtlasLootClassic"]
        or loaded["atlaslootclassic"]
        or loaded["AtlasLootContinued"]
        or loaded["atlaslootcontinued"]
    )
then
    return
end

local ns = WowVision.atlasLoot
local L = ns.L
local Game = ns.Game
local Loot = ns.Loot
local Screen = ns.Screen

local module = WowVision.base.windows:createModule("atlasLoot")
module:setLabel(L["AtlasLoot"])
ns.module = module

-- Settings ----------------------------------------------------------------------

local settings = module:hasSettings()
local defaults = Game.defaults
settings:add({ type = "Bool", key = "classFilter", label = L["Only what my class can use"], default = defaults.classFilter })
settings:add({ type = "Bool", key = "levelFilter", label = L["Only what my level allows"], default = defaults.levelFilter })
settings:add({
    type = "Bool",
    key = "upgradesOnly",
    label = L["Only upgrades"],
    default = defaults.upgradesOnly,
})
settings:add({
    type = "Choice",
    key = "measure",
    label = L["Judge of upgrades"],
    default = defaults.measure,
    choices = Loot.measureChoices(),
})
settings:add({
    type = "Choice",
    key = "sort",
    label = L["Sort"],
    default = defaults.sort,
    choices = Loot.sortChoices(),
})
ns.settings = module.settings

-- Opening and closing ------------------------------------------------------------

-- The screen is registered on AtlasLoot's own window, like the screens of the game's windows on theirs: it opens when
-- that window is shown and closes when it is hidden, however that happens. Escape at the top level hides the window
-- (Screen.close).
module:registerWindow({
    type = "FrameWindow",
    name = Game.WINDOW,
    frameName = Game.ATLAS_FRAME,
    graphScreen = Screen.config(),
})

-- /wv atlasloot: AtlasLoot's own toggle, what /al and its key binding run. The screen follows the window.
function ns.toggle()
    if Game.atlas() == nil or not Game.toggleAtlas() then
        Game.notify(L["AtlasLoot is not installed or not enabled."])
    end
end

-- Events ------------------------------------------------------------------------

module:registerEvent("event", "PLAYER_EQUIPMENT_CHANGED")
module:registerEvent("event", "PLAYER_LEVEL_UP")
module:registerEvent("event", "GET_ITEM_INFO_RECEIVED")

function module:onEvent(event, itemId, success)
    if event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LEVEL_UP" then
        -- what is an upgrade depends on what is worn, and what a class can wear depends on its level
        Game.gearChanged()
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- an item the server does not know never gets a name: the search must not wait for it
        Game.itemReceived(itemId, success)
    end
end

-- The command --------------------------------------------------------------------

module:registerCommand({
    name = "atlasloot",
    description = L["Open or close the AtlasLoot loot browser."],
    func = function()
        ns.toggle()
    end,
})
