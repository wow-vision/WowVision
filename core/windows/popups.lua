local module = WowVision.base.windows:createModule("popups")
local L = module.L
module:setLabel(L["Popups"])

local graph = WowVision.graph
local nodes = graph.nodes
local ControlId = graph.ControlId

-- StaticPopup dialogs. Modern clients pool them (StaticPopup_ForEachShownDialog
-- is the authority on what is shown); older clients keep the numbered frames.
-- One window renders every shown dialog: each dialog is a context holding its
-- text (live: countdown popups rewrite it in place), its edit box when
-- present (the real one -- Enter hands it keyboard focus and the popup's own
-- handlers take Enter and Escape from there), and its buttons as stops.
-- Between the text and the buttons come the template's other parts when the
-- dialog shows them, in the order the game lays them out (GameDialog.lua,
-- SetupElementAnchoring): the confirmation prompt, the sub text, the item,
-- the amount of money, the money input and the dropdown; after the buttons
-- the extra button and the close button.

local function forEachShownDialog(func)
    if StaticPopup_ForEachShownDialog ~= nil then
        StaticPopup_ForEachShownDialog(func)
        return
    end
    for i = 1, STATICPOPUP_NUMDIALOGS or 4 do
        local frame = _G["StaticPopup" .. i]
        if frame ~= nil and frame:IsShown() then
            func(frame)
        end
    end
end

-- The game's list of shown dialogs also holds the special popups shown with
-- StaticPopupSpecial_Show (StaticPopup_SetUpPosition inserts every dialog):
-- the role popups, the role invitation, the guild invite and others. They
-- have no `which`, no dialog text and no dialog buttons; the role popups
-- have their own windows (RolePoll.lua). This window takes the static
-- dialogs only.
local function forEachStaticDialog(func)
    forEachShownDialog(function(frame)
        if frame.which ~= nil then
            func(frame)
        end
    end)
end

-- The static dialogs in front: those not put aside to Pending (pending.lua).
local function forEachFrontDialog(func)
    forEachStaticDialog(function(frame)
        if WowVision.pending == nil or not WowVision.pending.isAside(frame) then
            func(frame)
        end
    end)
end

local function getPopupText(frame)
    if frame.GetTextFontString ~= nil then
        return frame:GetTextFontString()
    end
    return frame.text
end

local function getPopupEditBox(frame)
    if frame.GetEditBox ~= nil then
        return frame:GetEditBox()
    end
    return frame.editBox
end

local function getPopupButtons(frame)
    if frame.GetButtons ~= nil then
        return frame:GetButtons()
    end
    local buttons = {}
    for i = 1, frame.numButtons or 0 do
        local button = _G[frame:GetName() .. "Button" .. i]
        if button ~= nil then
            tinsert(buttons, button)
        end
    end
    return buttons
end

-- A part of the dialog template by its key, the same on every client
-- (GameDialog.xml): the part when it is shown, else nil.
local function shownPart(frame, key)
    local part = frame[key]
    if part ~= nil and part.IsShown ~= nil and part:IsShown() then
        return part
    end
    return nil
end

-- A further line of the dialog's own text (the confirmation prompt, the sub
-- text) as a stop after the main text. Read live, like the main text: a sub
-- text may count a time down or be filled in after the dialog opens.
local function addTextStop(builder, key, fontString)
    if nodes.shownText(fontString) == nil then
        return
    end
    builder:beginStop(key)
    builder:addItem(
        ControlId.structural(key),
        nodes.text({
            label = function()
                return fontString:GetText()
            end,
        })
    )
end

-- The item the dialog is about (a purchase that cannot be refunded, an item
-- to mail): its name and count. Space reads its tooltip when the dialog gave
-- the item's link, filled here as the frame's own OnEnter fills it.
local function addItemStop(builder, key, itemFrame)
    if itemFrame == nil then
        return
    end
    local vtable = nodes.text({
        label = function()
            local name = itemFrame.Text ~= nil and itemFrame.Text:GetText() or nil
            local count = itemFrame.Item ~= nil and nodes.shownText(itemFrame.Item.Count) or nil
            if name ~= nil and count ~= nil then
                return name .. " x " .. count
            end
            return name or ""
        end,
    })
    if itemFrame.link ~= nil then
        vtable.tooltipFrame = itemFrame
        vtable.tooltip = {
            type = "Game",
            mode = "immediate",
            populate = function(tooltip)
                if itemFrame.link ~= nil then
                    tooltip:SetHyperlink(itemFrame.link)
                end
            end,
        }
    end
    builder:beginStop(key)
    builder:addItem(ControlId.structural(key), vtable)
end

-- The amount of money the dialog shows under its text (the cost of resetting
-- talents, of a bank slot, of a letter sent cash on delivery): the money
-- frame keeps the amount it displays in staticMoney (MoneyFrame_Update).
local function addMoneyStop(builder, key, moneyFrame)
    if moneyFrame == nil then
        return
    end
    builder:beginStop(key)
    builder:addItem(
        ControlId.structural(key),
        nodes.text({
            label = function()
                return C_CurrencyInfo.GetCoinText(moneyFrame.staticMoney or 0)
            end,
        })
    )
end

-- The money input (a guild bank deposit, money picked up to trade): the
-- gold, silver and copper boxes, each a stop. Tab leaves a box for the next
-- stop and gives the next box the keyboard; the game's own Tab went round
-- the three boxes without a word.
local COINS = {
    { key = "gold", label = L["Gold"] },
    { key = "silver", label = L["Silver"] },
    { key = "copper", label = L["Copper"] },
}

local function addMoneyInputStops(builder, key, inputFrame)
    if inputFrame == nil then
        return
    end
    for _, coin in ipairs(COINS) do
        local editBox = inputFrame[coin.key]
        local node = editBox ~= nil and nodes.proxyEditBox({ editBox = editBox, label = coin.label }) or nil
        if node ~= nil then
            builder:beginStop(key .. ":" .. coin.key)
            builder:addItem(ControlId.forObject(editBox), node)
        end
    end
end

-- Retail's dialog template enables keyboard input on the dialog and on its
-- full-screen cover (shown for dialogs like the unapplied-settings
-- prompt). A keyboard-enabled frame swallows every key it does not
-- handle, so Tab and the arrows never reached our bindings. Release it:
-- Escape still reaches the dialog through UIParent's escape cascade, and
-- Enter goes through the focused node (the text node clicks the first
-- button when the dialog asks for that).
local function releaseKeyboard(frame)
    if frame ~= nil and frame.IsKeyboardEnabled ~= nil and frame:IsKeyboardEnabled() then
        frame:EnableKeyboard(false)
    end
end

local function firstShownButton(frame)
    for _, button in ipairs(getPopupButtons(frame)) do
        if button:IsShown() then
            return button
        end
    end
    return nil
end

-- The dialogs whose buttons may run their own click from addon code in combat (graph/Host.lua combatKey): their
-- handlers call nothing protected (AcceptGroup, DeclineGroup, RespondToInviteConfirmation for a suggested invitation
-- or a request to join, the summon and resurrection answers, RepopMe,
-- DeleteCursorItem; GameDialogDefs.lua), and the delete questions were answered so in a fight in game. Any other
-- dialog's buttons say Not available in combat: a handler that calls a protected function (AcceptBattlefieldPort)
-- would be blocked from addon code.
local COMBAT_CLICKS = {
    PARTY_INVITE = true,
    PARTY_INVITE_XREALM = true,
    GROUP_INVITE_CONFIRMATION = true,
    CONFIRM_SUMMON = true,
    CONFIRM_SUMMON_SCENARIO = true,
    CONFIRM_SUMMON_STARTING_AREA = true,
    RESURRECT = true,
    RESURRECT_NO_SICKNESS = true,
    RESURRECT_NO_TIMER = true,
    DEATH = true,
    HARDCORE_DEATH = true,
    DELETE_ITEM = true,
    DELETE_GOOD_ITEM = true,
    DELETE_QUEST_ITEM = true,
    DELETE_GOOD_QUEST_ITEM = true,
    WOWVISION_PENDING_TEST = true,
}

local function renderDialog(builder, frame, index)
    local contextKey = "popup:" .. tostring(frame.which or index)
    builder:pushContext(contextKey, L["Popup"])
    releaseKeyboard(frame)
    releaseKeyboard(frame.CoverFrame)
    releaseKeyboard(frame.Cover)

    local info = StaticPopupDialogs ~= nil and frame.which ~= nil and StaticPopupDialogs[frame.which] or nil
    local text = getPopupText(frame)
    if text ~= nil and text:IsShown() then
        builder:beginStop()
        local vtable = nodes.text({
            label = function()
                return text:GetText()
            end,
        })
        if info ~= nil and info.enterClicksFirstButton and firstShownButton(frame) ~= nil then
            vtable.controlType = graph.controlTypes.button
            vtable.bindings = {
                {
                    binding = "leftClick",
                    type = "Click",
                    emulatedKey = "LeftButton",
                    combatClick = COMBAT_CLICKS[frame.which],
                    target = function()
                        return firstShownButton(frame)
                    end,
                },
            }
        end
        builder:addItem(ControlId.structural(contextKey .. ":text"), vtable)
    end

    addTextStop(builder, contextKey .. ":confirm", frame.ConfirmText)
    if info ~= nil and info.itemFrameAboveSubtext then
        addItemStop(builder, contextKey .. ":item", shownPart(frame, "ItemFrame"))
        addTextStop(builder, contextKey .. ":subText", frame.SubText)
    else
        addTextStop(builder, contextKey .. ":subText", frame.SubText)
        addItemStop(builder, contextKey .. ":item", shownPart(frame, "ItemFrame"))
    end
    addMoneyStop(builder, contextKey .. ":money", shownPart(frame, "MoneyFrame"))
    addMoneyInputStops(builder, contextKey .. ":moneyInput", shownPart(frame, "MoneyInputFrame"))
    local dropdown = shownPart(frame, "Dropdown")
    if dropdown ~= nil then
        builder:beginStop(contextKey .. ":dropdown")
        builder:addItem(ControlId.forObject(dropdown), nodes.proxyDropdown({ target = dropdown }))
    end

    local editBox = getPopupEditBox(frame)
    if editBox ~= nil and editBox:IsShown() then
        builder:beginStop()
        builder:addItem(
            ControlId.forObject(editBox),
            nodes.button({
                label = function()
                    if editBox.Instructions ~= nil then
                        return editBox.Instructions:GetText()
                    end
                    return nil
                end,
                value = function()
                    return editBox:GetText()
                end,
                onActivate = function()
                    editBox:SetFocus()
                end,
            })
        )
    end

    -- The buttons are plain game buttons, not protected: in combat their own click runs from addon code for the
    -- dialogs known to call nothing protected (COMBAT_CLICKS), as the Accept Group Invitation key does.
    local combatClick = COMBAT_CLICKS[frame.which]
    for _, button in ipairs(getPopupButtons(frame)) do
        if button:IsShown() then
            builder:beginStop()
            builder:addItem(
                ControlId.forObject(button),
                nodes.proxyButton({ target = button, combatClick = combatClick })
            )
        end
    end

    -- The extra button under the separator (a community invitation's Open Invite Manager) and the close button
    -- of the few dialogs that have one (a dialog without buttons, such as the battlefield border warning).
    local extraButton = shownPart(frame, "ExtraButton")
    if extraButton ~= nil then
        builder:beginStop(contextKey .. ":extraButton")
        builder:addItem(
            ControlId.forObject(extraButton),
            nodes.proxyButton({ target = extraButton, combatClick = combatClick })
        )
    end
    local closeButton = shownPart(frame, "CloseButton")
    if closeButton ~= nil then
        builder:beginStop(contextKey .. ":closeButton")
        builder:addItem(
            ControlId.forObject(closeButton),
            nodes.proxyButton({ target = closeButton, label = L["Close"], combatClick = combatClick })
        )
    end

    builder:popContext()
end

local function render(builder, screen)
    local index = 0
    forEachFrontDialog(function(frame)
        index = index + 1
        renderDialog(builder, frame, index)
    end)
end

-- Accepting a group invitation without the popups window. In combat the
-- window cannot take over the keyboard, so the invitation could not be
-- answered until the fight ended. The popup's own buttons are not
-- protected: clicking Accept runs the dialog's OnAccept (AcceptGroup, and
-- the flag that keeps its OnHide from declining), in or out of combat.
-- An invitation that asks for a role comes in its own window
-- (LFGInvitePopup, see RolePoll.lua), a special popup the static dialog walk
-- skips, so it is checked by name; its Accept takes the checked role and
-- stays disabled until one is checked (the game checks it when only one is
-- open), so then the role has to be picked in that window first.
--
-- A group member suggesting someone to invite, or a player asking to join the
-- group, comes to the leader as GROUP_INVITE_CONFIRMATION (GameDialogDefs.lua,
-- the same on Classic and Retail): its Accept runs RespondToInviteConfirmation,
-- not protected either. An invitation to the player comes first: the two are not
-- shown together in the game (one needs a group, the other none), but the
-- player's own invitation is the one meant if they were.
local INVITE_POPUPS = { PARTY_INVITE = 1, PARTY_INVITE_XREALM = 1, GROUP_INVITE_CONFIRMATION = 2 }

function module.acceptInvite()
    local accept, rank = nil, nil
    forEachStaticDialog(function(frame)
        local popupRank = INVITE_POPUPS[frame.which]
        if popupRank ~= nil and (rank == nil or popupRank < rank) then
            local button = firstShownButton(frame)
            if button ~= nil then
                accept, rank = button, popupRank
            end
        end
    end)
    local rolePopup = LFGInvitePopup
    if accept == nil and rolePopup ~= nil and rolePopup:IsShown() then
        accept = LFGInvitePopupAcceptButton
        if accept ~= nil and not accept:IsEnabled() then
            WowVision:notify(L["Choose a role first"])
            return false
        end
    end
    if accept == nil then
        WowVision:notify(L["No group invitation"])
        return false
    end
    accept:Click()
    WowVision:notify(L["Group invitation accepted"])
    return true
end

module:registerCommand({
    name = "accept",
    description = "Accept the pending group invitation, also in combat",
    func = function()
        module.acceptInvite()
    end,
})

module:registerBinding({
    type = "Function",
    key = "popups/acceptInvite",
    inputs = {},
    label = L["Accept Group Invitation"],
    interruptSpeech = true,
    func = function()
        module.acceptInvite()
    end,
})

-- Pending windows (pending.lua): Escape is WowVision's only while every dialog in front ignores Escape in the game
-- (one that takes it, Really delete this item?, keeps the game's Escape, which cancels it).
local function holdsEscape()
    local pending = WowVision.pending
    if pending == nil or not pending.holdsEscape() then
        return false
    end
    local any, all = false, true
    forEachFrontDialog(function(frame)
        any = true
        if pending.takesEscape(frame) then
            all = false
        end
    end)
    return any and all
end

-- A put-aside dialog's short name, said with Pending (its text was read when it opened).
local TITLES = {
    PARTY_INVITE = "Group Invitation",
    PARTY_INVITE_XREALM = "Group Invitation",
    GROUP_INVITE_CONFIRMATION = "Group Invitation",
    CONFIRM_SUMMON = "Summon",
    CONFIRM_SUMMON_SCENARIO = "Summon",
    CONFIRM_SUMMON_STARTING_AREA = "Summon",
    RESURRECT = "Resurrection",
    RESURRECT_NO_SICKNESS = "Resurrection",
    RESURRECT_NO_TIMER = "Resurrection",
    DEATH = "Death",
    HARDCORE_DEATH = "Death",
    WOWVISION_PENDING_TEST = "Pending test",
}

local function dialogTitle(frame)
    local key = frame.which ~= nil and TITLES[frame.which] or nil
    return L[key or "Popup"]
end

-- Escape (or the Close All Windows key) on the window: the dialogs in front that ignore Escape go to Pending, their
-- frames left on screen, labelled with their text (read live: a countdown the game shows in it reads as it runs).
-- In a fight WowVision holds Escape: on a dialog that takes Escape in the game its Escape only gives the keys back
-- (graph/combatKeys.lua), and the next Escape reaches the game, which cancels the dialog its own way. Calling the
-- game's StaticPopup_EscapePressed from addon code would taint the dialogs and the game's later Escape. Waiting
-- dialogs go to Pending, as out of combat.
local function takesEscapeInFront()
    local any = false
    forEachFrontDialog(function(frame)
        if WowVision.pending.takesEscape(frame) then
            any = true
        end
    end)
    return any
end

local function requestClose(_, reason)
    if reason == "escape" and InCombatLockdown() and takesEscapeInFront() then
        return
    end
    local entries = {}
    forEachFrontDialog(function(frame)
        if not WowVision.pending.takesEscape(frame) then
            local text = getPopupText(frame)
            tinsert(entries, {
                frame = frame,
                which = frame.which,
                title = dialogTitle(frame),
                label = function()
                    return text ~= nil and text:GetText() or L["Popup"]
                end,
            })
        end
    end)
    WowVision.pending.closeRequest("popups", entries, reason)
end

module:registerWindow({
    type = "CustomWindow",
    name = "popups",
    isOpen = function(self)
        local any = false
        forEachFrontDialog(function()
            any = true
        end)
        return any
    end,
    conflictingAddons = { "Sku" },
    graphScreen = {
        render = render,
        captureClose = holdsEscape,
        onRequestClose = requestClose,
        waits = true,
        -- a dialog in front waits for an answer and ignores Escape (graph/combatKeys.lua puts it aside in a fight)
        hasWaiting = function()
            local any = false
            forEachFrontDialog(function(frame)
                if not WowVision.pending.takesEscape(frame) then
                    any = true
                end
            end)
            return any
        end,
    },
})
