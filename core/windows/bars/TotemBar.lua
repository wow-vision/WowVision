local module = WowVision.base.windows.bars
local L = module.L

local graph = WowVision.graph
local nodes = graph.nodes
local kinds = graph.kinds
local ControlId = graph.ControlId
local totems = WowVision.totemBar

-- The shaman totem bar (MultiCastActionBarFrame), on the clients that have one. Its shape is totems.lua's: one row
-- per page the shaman knows, each the page's Call spell and then its totems, with Totemic Recall after the totems of
-- the page the game shows.
--
-- Nothing here calls the game's own bar code. Its page turning and its flyout are plain addon-callable functions,
-- but run from an addon they write the action buttons' fields, and the game's secure code that reads those later
-- would inherit the taint. So:
--   * a totem is cast by a real click on the game's button, which works while its page is hidden;
--   * a Call spell is cast by a secure spell action of our own (the game has one button for the page it shows);
--   * a slot's totem is set by the secure "multispell" action the game has for exactly that, on a secure button of
--     ours. Like every secure action it can only be staged out of combat.
local TotemBar = WowVision.components.createType("bars", { key = "TotemBar" })

local CHOICE_WINDOW = "totemChoice"

local function barFrame()
    return MultiCastActionBarFrame
end

local ELEMENTS = {
    [FIRE_TOTEM_SLOT or 1] = L["Fire"],
    [EARTH_TOTEM_SLOT or 2] = L["Earth"],
    [WATER_TOTEM_SLOT or 3] = L["Water"],
    [AIR_TOTEM_SLOT or 4] = L["Air"],
}

local function noTotem()
    return MULTI_CAST_TOOLTIP_NO_TOTEM or L["No Totem"]
end

local function spellName(spellID)
    local name = module.GetSpellInfo(spellID)
    if name == nil or name == "" then
        return tostring(spellID)
    end
    return name
end

local function knows(spellID)
    if spellID == nil then
        return false
    end
    if C_SpellBook ~= nil and C_SpellBook.IsSpellInSpellBook ~= nil then
        return C_SpellBook.IsSpellInSpellBook(spellID, Enum.SpellBookSpellBank.Player, false) == true
    end
    return IsSpellKnown ~= nil and IsSpellKnown(spellID) == true
end

local function layout()
    local frame = barFrame()
    return totems.layout({
        numPages = NUM_MULTI_CAST_PAGES or 3,
        perPage = NUM_MULTI_CAST_BUTTONS_PER_PAGE or 4,
        currentPage = frame.currentPage,
        numActiveSlots = frame.numActiveSlots,
        elementOf = function(index)
            local slotButton = _G["MultiCastSlotButton" .. index]
            return slotButton ~= nil and slotButton:GetID() or nil
        end,
        summonSpell = function(page)
            local spellID = TOTEM_MULTI_CAST_SUMMON_SPELLS ~= nil and TOTEM_MULTI_CAST_SUMMON_SPELLS[page] or nil
            if knows(spellID) then
                return spellID
            end
            return nil
        end,
    })
end

-- The spell in a totem slot now, nil when it is empty.
local function slotSpell(button)
    if button.action == nil or not HasAction(button.action) then
        return nil
    end
    local actionType, actionID = GetActionInfo(button.action)
    if actionType == "spell" then
        return actionID
    end
    return nil
end

local function spellTooltip(spellID)
    return {
        type = "Game",
        mode = "immediate",
        populate = function(tooltip)
            tooltip:SetSpellByID(spellID)
        end,
    }
end

-- A spell cast by a secure action of our own.
local function castNode(spellID)
    return {
        controlType = graph.controlTypes.button,
        announcements = {
            {
                text = function()
                    return spellName(spellID)
                end,
                kind = kinds.label,
            },
        },
        bindings = {
            { binding = "leftClick", type = "Spell", spell = spellID },
        },
        tooltip = spellTooltip(spellID),
        tooltipFrame = barFrame(),
    }
end

-- ---- choosing a slot's totem ----

-- The slot whose totem is being chosen: { button, element }.
local choosing = nil

local function closeChoice()
    choosing = nil
    WowVision.UIHost:closeWindow(CHOICE_WINDOW)
end

local function choiceNode(button, choice)
    local spellID = choice.spell
    local vtable = {
        controlType = graph.controlTypes.button,
        announcements = {
            {
                text = function()
                    if choice.none then
                        return noTotem()
                    end
                    return spellName(spellID)
                end,
                kind = kinds.label,
            },
            {
                text = function()
                    local current = slotSpell(button)
                    if (choice.none and current == nil) or (not choice.none and current == spellID) then
                        return L["selected"]
                    end
                    return nil
                end,
                kind = kinds.selected,
            },
            -- a secure action is staged out of combat only, and the game does not change a slot in a fight either
            {
                text = function()
                    if InCombatLockdown() then
                        return L["Disabled"]
                    end
                    return nil
                end,
                kind = kinds.enabled,
            },
        },
        bindings = {
            {
                binding = "leftClick",
                type = "MultiSpell",
                action = button.action,
                spell = spellID,
                -- the activator's follow-up on the same key press, after the secure action
                postClick = closeChoice,
            },
        },
    }
    if not choice.none then
        vtable.tooltip = spellTooltip(spellID)
        vtable.tooltipFrame = barFrame()
    end
    return vtable
end

local function renderChoice(builder)
    local frame = barFrame()
    if choosing == nil or frame == nil or not frame:IsShown() then
        return
    end
    local button, element = choosing.button, choosing.element
    local spells = { GetMultiCastTotemSpells(element) }
    builder:beginStop("totemChoice")
    builder:pushContext("totemChoice:" .. tostring(element), ELEMENTS[element] or L["Choose Totem"])
    for _, choice in ipairs(totems.choices(spells, slotSpell(button))) do
        builder:addItem(
            ControlId.structural("totemChoice:" .. tostring(element) .. ":" .. choice.spell),
            choiceNode(button, choice)
        )
    end
    builder:popContext()
end

local function openChoice(button, element)
    if InCombatLockdown() then
        WowVision:notify(L["Not available in combat"])
        return
    end
    if button.action == nil or element == nil then
        return
    end
    WowVision.UIHost:closeWindow(CHOICE_WINDOW)
    choosing = { button = button, element = element }
    WowVision.UIHost:openTemporaryWindow({
        name = CHOICE_WINDOW,
        graphScreen = {
            key = CHOICE_WINDOW,
            captureClose = true,
            render = renderChoice,
            onRequestClose = closeChoice,
        },
    })
end

-- A totem slot: the game's action button. Enter casts the totem (a real click). Backspace opens the list the slot's
-- totem is chosen from, where a mouse has the flyout arrow; a right click on these buttons casts as the left does,
-- so nothing of the game's is lost. The context menu has the same entry.
local function slotNode(button, element)
    local vtable = module.actionButtonNode(button, function()
        local spellID = slotSpell(button)
        return totems.slotLabel(ELEMENTS[element], spellID ~= nil and spellName(spellID) or nil, noTotem())
    end)
    local function choose()
        openChoice(button, element)
    end
    for index, spec in ipairs(vtable.bindings) do
        if spec.binding == "rightClick" then
            vtable.bindings[index] = { binding = "rightClick", type = "Function", func = choose }
        end
    end
    local base = vtable.contextActions
    vtable.contextActions = function(add)
        add({ label = L["Choose Totem"], notInCombat = true, onActivate = choose })
        base(add)
    end
    return vtable
end

-- ---- the bar ----

function TotemBar:isVisible()
    local frame = barFrame()
    return frame ~= nil and frame:IsShown() and (frame.numActiveSlots or 0) > 0
end

function TotemBar:renderGraph(builder)
    builder:pushContext(self.key, self.label)
    for _, row in ipairs(layout()) do
        -- the rows share a key, so up and down between the pages keep the element
        builder:startRow("totems")
        if row.summon ~= nil then
            builder:addItem(ControlId.structural("totemBar:summon:" .. row.page), castNode(row.summon))
        end
        for _, slot in ipairs(row.slots) do
            local button = _G["MultiCastActionButton" .. slot.button]
            if button ~= nil then
                builder:addItem(ControlId.forObject(button), slotNode(button, slot.element))
            end
        end
        local recall = MultiCastRecallSpellButton
        if row.current and recall ~= nil then
            -- hidden (the shaman does not know Totemic Recall yet): proxyButton yields nil and addItem skips it
            builder:addItem(
                ControlId.forObject(recall),
                nodes.proxyButton({
                    target = recall,
                    hover = false,
                    label = function()
                        return recall.spellId ~= nil and spellName(recall.spellId) or nil
                    end,
                    tooltip = {
                        type = "Game",
                        mode = "immediate",
                        populate = function(tooltip)
                            if recall.spellId ~= nil then
                                tooltip:SetSpellByID(recall.spellId)
                            end
                        end,
                    },
                })
            )
        end
        builder:endRow()
    end
    builder:popContext()
end
