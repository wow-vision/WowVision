local module = WowVision.base.windows:createModule("guildBank")
local L = module.L
module:setLabel(L["Guild Bank"])

local graph = WowVision.graph
local nodes = graph.nodes
local ControlId = graph.ControlId
local kinds = graph.kinds

-- The guild bank (GuildBankFrame, Blizzard_GuildBankUI, loaded the first time a guild bank is opened). WoW: Forever
-- runs the modern build of that window: the 98 item buttons are the Buttons of GuildBankFrame.Columns[1..7] (the
-- button's id is its slot), the bank tabs are GuildBankFrame.BankTabs[i].Button, and the four pages are
-- GuildBankFrame.mode: bank, log, moneylog and tabinfo.
--
-- The window has four pages, its tabs at the bottom: the items of one bank tab, the item log, the money log and
-- the tab's info text. The bank tabs (the buttons at the side) choose which tab the items, the log and the info
-- show. Clicking the tab you stand on does nothing (the game disables it); right-click one to rename it, when you
-- may.
--
-- Items: all 98 slots of the shown tab in slot order, empty ones included (the double arrow skips them). Enter is
-- the left click (picks the item up, or puts down what is held), the right click takes it to your bags, Drag the
-- drag key. A search typed in the search box keeps only the matching items. Right-clicking an item in your bags
-- while the bank is open deposits it (the bags window says so).
--
-- Money: what the guild bank holds, what you may still withdraw, Withdraw and Deposit (the amount is typed in the
-- game's own popup).

local SLOTS_PER_COLUMN = NUM_SLOTS_PER_GUILDBANK_GROUP or 14
local COLUMNS = NUM_GUILDBANK_COLUMNS or 7
local MAX_TABS = MAX_GUILDBANK_TABS or 8

local function currentTab()
    return GetCurrentGuildBankTab()
end

local function currentMode()
    return GuildBankFrame.mode or "bank"
end

local function shown(frame)
    return frame ~= nil and frame:IsShown()
end

-- The item button of a column and place, found the way the game's own code finds it.
local function slotButton(column, index)
    local holder = GuildBankFrame.Columns ~= nil and GuildBankFrame.Columns[column] or GuildBankFrame["Column" .. column]
    if holder == nil then
        return nil
    end
    return holder.Buttons ~= nil and holder.Buttons[index] or holder["Button" .. index]
end

local function slotInfo(slot)
    local texture, count, locked, isFiltered = GetGuildBankItemInfo(currentTab(), slot)
    return texture, count, locked, isFiltered
end

local function slotLabel(slot)
    return function()
        local texture, count, locked, filtered = slotInfo(slot)
        if texture == nil then
            return L["Empty"]
        end
        local link = GetGuildBankItemLink(currentTab(), slot)
        local parts = { link ~= nil and WowVision.items.getLinkLabel(link) or L["Loading"] }
        if count ~= nil and count > 1 then
            tinsert(parts, tostring(count))
        end
        if locked then
            tinsert(parts, L["Locked"])
        end
        if filtered then
            tinsert(parts, L["Filtered"])
        end
        return table.concat(parts, ", ")
    end
end

local function slotNode(button)
    local slot = button:GetID()
    local vtable = nodes.proxyButton({
        target = button,
        label = slotLabel(slot),
        clickLabels = {
            left = function()
                if CursorHasItem() then
                    return L["Place Item"]
                end
                if slotInfo(slot) ~= nil then
                    return L["Pick Up"]
                end
                return nil
            end,
            right = function()
                if slotInfo(slot) ~= nil then
                    return L["Move to Bags"]
                end
                return nil
            end,
        },
    })
    if vtable == nil then
        return nil
    end
    vtable.announcements[1].live = "focus"
    vtable.isEmpty = function()
        return slotInfo(slot) == nil
    end
    tinsert(vtable.bindings, {
        binding = "drag",
        type = "Function",
        func = function()
            WowVision.cursor = WowVision.cursor or {}
            WowVision.cursor.pickupIsActionBar = false
            nodes.runDrag(button)
        end,
    })
    return vtable
end

local function searchText()
    local box = GuildItemSearchBox
    if box == nil or box.GetText == nil then
        return ""
    end
    return box:GetText() or ""
end

local function addButton(builder, button, label)
    if button == nil then
        return false
    end
    local vtable = nodes.proxyButton({ target = button, label = label })
    if vtable == nil then
        return false
    end
    builder:addItem(ControlId.forObject(button), vtable)
    return true
end

-- A line of the game's own text, read live; nothing while its FontString is hidden.
local function textLine(builder, key, fontString, fallback)
    builder:addItem(
        ControlId.structural(key),
        nodes.text({
            label = function()
                local text = nodes.shownText(fontString)
                if text ~= nil then
                    return nodes.plainText(text)
                end
                if fallback ~= nil then
                    return fallback()
                end
                return nil
            end,
            live = "always",
        })
    )
end

-- ---- the bank tabs ----

local function bankTabButton(index)
    local holder = GuildBankFrame.BankTabs ~= nil and GuildBankFrame.BankTabs[index] or _G["GuildBankTab" .. index]
    return holder ~= nil and holder.Button or nil
end

-- The game keeps the tab's name on its button (the next tab to buy reads Buy Guild Bank Tab).
local function tabName(index)
    local button = bankTabButton(index)
    if button ~= nil and button.tooltip ~= nil and button.tooltip ~= "" then
        return button.tooltip
    end
    local name = GetGuildBankTabInfo(index)
    if name ~= nil and name ~= "" then
        return name
    end
    return format(GUILDBANK_TAB_NUMBER, index)
end

local function renderBankTabs(builder)
    builder:beginStop("bankTabs")
    builder:pushContext("bankTabs", L["Bank Tabs"])
    builder:startRow()
    for i = 1, MAX_TABS do
        local button = bankTabButton(i)
        if shown(button) then
            local index = i
            local vtable = nodes.proxyButton({
                target = button,
                label = function()
                    return tabName(index)
                end,
                hover = false,
            })
            if vtable ~= nil then
                tinsert(vtable.announcements, {
                    text = function()
                        return currentTab() == index and L["selected"] or nil
                    end,
                    kind = kinds.selected,
                })
                builder:addItem(ControlId.forObject(button), vtable)
            end
        end
    end
    builder:endRow()
    builder:popContext()
end

-- ---- the pages ----

-- The tab's name with the access you have to it, and what you may still withdraw: the game's own lines.
local function renderHeader(builder)
    builder:beginStop("tabInfo")
    builder:pushContext("tabInfo", L["Tab"])
    textLine(builder, "tabTitle", GuildBankFrame.TabTitle, function()
        return tabName(currentTab())
    end)
    textLine(builder, "tabLimit", GuildBankFrame.LimitLabel)
    builder:popContext()
end

local function renderItems(builder)
    local columns = GuildBankFrame.Columns
    if columns == nil or not shown(columns[1]) then
        return
    end
    builder:beginStop("items")
    builder:pushContext("items", L["Items"])
    local searching = searchText() ~= ""
    local emitted = 0
    for column = 1, COLUMNS do
        for index = 1, SLOTS_PER_COLUMN do
            local button = slotButton(column, index)
            if shown(button) then
                local include = true
                if searching then
                    local texture, _, _, filtered = slotInfo(button:GetID())
                    include = texture ~= nil and not filtered
                end
                if include then
                    local vtable = slotNode(button)
                    if vtable ~= nil then
                        builder:addItem(ControlId.forObject(button), vtable)
                        emitted = emitted + 1
                    end
                end
            end
        end
    end
    if emitted == 0 then
        builder:addItem(
            ControlId.structural("itemsEmpty"),
            nodes.text({ label = searching and L["No results"] or L["Empty"] })
        )
    end
    builder:popContext()
end

-- What you may withdraw in money, the way the game works it out (UpdateWithdrawMoney).
local function withdrawable()
    local limit = GetGuildBankWithdrawMoney()
    if limit == nil or limit < 0 then
        return nil
    end
    local amount = GetGuildBankMoney() or 0
    if not CanWithdrawGuildBankMoney() then
        amount = 0
    end
    return math.min(limit, amount)
end

local function renderMoney(builder)
    builder:beginStop("money")
    builder:pushContext("money", L["Money"])
    builder:addItem(
        ControlId.structural("bankMoney"),
        nodes.text({
            label = function()
                return L["Guild Bank Money"] .. ": " .. C_CurrencyInfo.GetCoinText(GetGuildBankMoney() or 0)
            end,
            live = "always",
        })
    )
    builder:addItem(
        ControlId.structural("withdrawLimit"),
        nodes.text({
            label = function()
                local prefix = nodes.shownText(GuildBankMoneyLimitLabel) or GUILDBANK_AVAILABLE_MONEY
                local amount = withdrawable()
                local text = amount == nil and UNLIMITED or C_CurrencyInfo.GetCoinText(amount)
                return nodes.plainText((prefix or "") .. " " .. text)
            end,
            live = "always",
        })
    )
    builder:startRow()
    addButton(builder, GuildBankFrame.WithdrawButton)
    addButton(builder, GuildBankFrame.DepositButton)
    builder:endRow()
    builder:popContext()
end

-- Buying the next tab, offered to the guild leader at the tab after the last one.
local function renderBuyInfo(builder)
    local info = GuildBankFrame.BuyInfo
    builder:beginStop("buy")
    builder:pushContext("buy", BUY_GUILDBANK_TAB or L["Buy Tab"])
    textLine(builder, "buyText", info.TabText)
    textLine(builder, "buyPurchased", info.PurchasedText)
    builder:addItem(
        ControlId.structural("buyCost"),
        nodes.text({
            label = function()
                local cost = GetGuildBankTabCost()
                if cost == nil then
                    return nil
                end
                return (nodes.shownText(GuildBankFrameTabCost) or COSTS_LABEL) .. " " .. C_CurrencyInfo.GetCoinText(cost)
            end,
            live = "always",
        })
    )
    addButton(builder, info.PurchaseButton)
    builder:popContext()
end

local function renderBank(builder)
    renderBankTabs(builder)
    if shown(GuildBankFrame.BuyInfo) then
        renderBuyInfo(builder)
    elseif shown(GuildBankFrame.ErrorMessage) then
        builder:beginStop("error")
        textLine(builder, "error", GuildBankFrame.ErrorMessage)
    else
        renderHeader(builder)
        local box = GuildItemSearchBox
        if shown(box) then
            builder:beginStop("search")
            local vtable = nodes.proxyEditBox({ editBox = box, label = L["Search"] })
            if vtable ~= nil then
                builder:addItem(ControlId.forObject(box), vtable)
            end
        end
        renderItems(builder)
    end
    renderMoney(builder)
end

-- The log pages read the lines the game wrote into its message frame, the same text a mouse user reads.
local function renderLog(builder)
    local mode = currentMode()
    renderBankTabs(builder)
    local messages = GuildBankFrame.Log ~= nil and GuildBankFrame.Log.MessageFrame or GuildBankMessageFrame
    builder:beginStop("log")
    builder:pushContext("log", mode == "moneylog" and L["Money Log"] or L["Log"])
    if mode == "log" then
        textLine(builder, "logTabTitle", GuildBankFrame.TabTitle)
    end
    if shown(GuildBankFrame.ErrorMessage) then
        textLine(builder, "logError", GuildBankFrame.ErrorMessage)
    else
        local count = messages ~= nil and messages:GetNumMessages() or 0
        if count == 0 then
            builder:addItem(ControlId.structural("log:empty"), nodes.text({ label = L["Empty"] }))
        end
        for i = 1, count do
            local text = messages:GetMessageInfo(i)
            builder:addItem(
                ControlId.structural("log:line:" .. i),
                nodes.text({
                    label = function()
                        if text == nil then
                            return ""
                        end
                        return nodes.plainText(WowVision.chatLinks.plainText(tostring(text))) or ""
                    end,
                })
            )
        end
    end
    builder:popContext()
end

local function renderTabText(builder)
    renderBankTabs(builder)
    builder:beginStop("tabText")
    builder:pushContext("tabText", L["Tab Info"])
    textLine(builder, "tabTitle", GuildBankFrame.TabTitle)
    local edit = GuildBankTabInfoEditBox
    if edit == nil and GuildBankFrame.Info ~= nil and GuildBankFrame.Info.ScrollFrame ~= nil then
        edit = GuildBankFrame.Info.ScrollFrame.EditBox
    end
    if edit ~= nil then
        local vtable = nodes.proxyEditBox({ editBox = edit, label = L["Tab Info"] })
        if vtable ~= nil then
            builder:addItem(ControlId.forObject(edit), vtable)
        end
    end
    addButton(builder, GuildBankFrame.Info ~= nil and GuildBankFrame.Info.SaveButton or GuildBankInfoSaveButton)
    builder:popContext()
end

-- ---- the page tabs ----

local function renderPageTabs(builder)
    builder:beginStop("pages")
    builder:pushContext("pages", L["Tabs"])
    builder:startRow()
    for i = 1, 4 do
        local tab = GuildBankFrame.Tabs ~= nil and GuildBankFrame.Tabs[i] or _G["GuildBankFrameTab" .. i]
        if shown(tab) then
            local index = i
            local vtable = nodes.proxyButton({ target = tab, hover = false })
            if vtable ~= nil then
                tinsert(vtable.announcements, {
                    text = function()
                        if PanelTemplates_GetSelectedTab(GuildBankFrame) == index then
                            return L["selected"]
                        end
                        return nil
                    end,
                    kind = kinds.selected,
                })
                builder:addItem(ControlId.forObject(tab), vtable)
            end
        end
    end
    builder:endRow()
    builder:popContext()
end

local function render(builder, screen)
    if GuildBankFrame == nil or not GuildBankFrame:IsShown() then
        return
    end
    builder:pushContext("guildBank", L["Guild Bank"])
    local mode = currentMode()
    if mode == "log" or mode == "moneylog" then
        renderLog(builder)
    elseif mode == "tabinfo" then
        renderTabText(builder)
    else
        renderBank(builder)
    end
    renderPageTabs(builder)
    builder:popContext()
end

module:registerWindow({
    type = "FrameWindow",
    name = "guildBank",
    frameName = "GuildBankFrame",
    conflictingAddons = { "Sku" },
    graphScreen = { render = render },
})

-- ---- renaming a tab ----
--
-- Right-click a bank tab (when you may) and the game opens its icon window: the tab's name and its icon. The name is
-- a box; the icon is a number into the game's icon list, as in the equipment set window.

local function renderPopup(builder, screen)
    local popup = GuildBankPopupFrame
    if not shown(popup) or popup.BorderBox == nil then
        return
    end
    local box = popup.BorderBox
    -- Blizzard focuses the name box on show; take the keyboard back once so navigation works (the box's own stop
    -- refocuses it on Enter).
    if not screen._tookFocus and box.IconSelectorEditBox ~= nil then
        screen._tookFocus = true
        box.IconSelectorEditBox:ClearFocus()
    end
    builder:pushContext("guildBankPopup", L["Tab Name"])
    if box.IconSelectorEditBox ~= nil then
        builder:beginStop("name")
        local vtable = nodes.proxyEditBox({
            editBox = box.IconSelectorEditBox,
            fixAutoFocus = true,
            label = function()
                return nodes.fontText(box.EditBoxHeaderText)() or L["Tab Name"]
            end,
        })
        if vtable ~= nil then
            builder:addItem(ControlId.structural("guildBankPopup:name"), vtable)
        end
    end
    local selector = popup.IconSelector
    if selector ~= nil and selector.GetSelectedIndex ~= nil then
        builder:beginStop("icon")
        builder:addItem(
            ControlId.structural("guildBankPopup:icon"),
            nodes.number({
                label = L["Icon"],
                get = function()
                    return selector:GetSelectedIndex() or 1
                end,
                set = function(value)
                    if type(value) ~= "number" then
                        error("not a number")
                    end
                    local count = selector:GetNumSelections() or 0
                    if count == 0 then
                        return
                    end
                    value = math.max(1, math.min(count, math.floor(value + 0.5)))
                    selector:SetSelectedIndex(value)
                    if selector.selectedCallback ~= nil then
                        selector.selectedCallback(value, selector:GetSelection(value))
                    end
                    if selector.ScrollToSelectedIndex ~= nil then
                        selector:ScrollToSelectedIndex()
                    end
                end,
                valueText = function()
                    return tostring(selector:GetSelectedIndex() or 0)
                        .. " "
                        .. L["of"]
                        .. " "
                        .. tostring(selector:GetNumSelections() or 0)
                end,
            })
        )
    end
    builder:beginStop("buttons")
    builder:startRow()
    for _, button in ipairs({ box.OkayButton, box.CancelButton }) do
        if shown(button) then
            builder:addItem(ControlId.forObject(button), nodes.proxyButton({ target = button }))
        end
    end
    builder:endRow()
    builder:popContext()
end

module:registerWindow({
    type = "FrameWindow",
    name = "guildBankPopup",
    frameName = "GuildBankPopupFrame",
    conflictingAddons = { "Sku" },
    graphScreen = { render = renderPopup },
})
