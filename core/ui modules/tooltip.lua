local module = WowVision.base.ui:createModule("tooltip")
local L = module.L
module:setLabel(L["Tooltip"])

module:registerBinding({
    type = "Function",
    key = "tooltip/previousLine",
    inputs = { "SHIFT-UP" },
    label = L["Previous Tooltip Line"],
    interruptSpeech = true,
    conflictingAddons = { "Sku" },
    func = function()
        WowVision.UIHost.tooltip:previousLine()
    end,
})

module:registerBinding({
    type = "Function",
    key = "tooltip/nextLine",
    inputs = { "SHIFT-DOWN" },
    label = L["Next Tooltip Line"],
    interruptSpeech = true,
    conflictingAddons = { "Sku" },
    func = function()
        WowVision.UIHost.tooltip:nextLine()
    end,
})

module:registerBinding({
    type = "Function",
    key = "tooltip/previousBlock",
    inputs = { "CTRL-SHIFT-UP" },
    label = L["Previous Tooltip Block"],
    interruptSpeech = true,
    conflictingAddons = { "Sku" },
    func = function()
        WowVision.UIHost.tooltip:previousBlock()
    end,
})

module:registerBinding({
    type = "Function",
    key = "tooltip/nextBlock",
    inputs = { "CTRL-SHIFT-DOWN" },
    label = L["Next Tooltip Block"],
    interruptSpeech = true,
    conflictingAddons = { "Sku" },
    func = function()
        WowVision.UIHost.tooltip:nextBlock()
    end,
})

module:registerBinding({
    type = "Function",
    key = "tooltip/readLeft",
    inputs = { "SHIFT-LEFT" },
    label = L["Read Tooltip Left"],
    interruptSpeech = true,
    conflictingAddons = { "Sku" },
    func = function()
        WowVision.UIHost.tooltip:speakCurrentLeft()
    end,
})

module:registerBinding({
    type = "Function",
    key = "tooltip/readRight",
    inputs = { "SHIFT-RIGHT" },
    label = L["Read Tooltip Right"],
    interruptSpeech = true,
    conflictingAddons = { "Sku" },
    func = function()
        WowVision.UIHost.tooltip:speakCurrentRight()
    end,
})

-- What a vendor pays for one piece of the item the player is on, wherever its tooltip can be read: bags, a merchant's
-- goods, quest rewards, loot, a link in the chat.

-- How many times, and how often, the key asks again for an item the game has not loaded yet.
local PRICE_RETRIES = 4
local PRICE_RETRY_DELAY = 0.5

-- Each press is a new request, which ends the retries of the one before.
local latestPriceRequest = 0

-- The item's name and its vendor price in copper (0 for none); nil while the game has not loaded the item.
local function vendorPrice(link)
    local get = C_Item ~= nil and C_Item.GetItemInfo or GetItemInfo
    local ok, name, _, _, _, _, _, _, _, _, _, price = pcall(get, link)
    if not ok or name == nil then
        return nil
    end
    return name, price or 0
end

local function sayVendorPrice(link, attempt, request)
    local name, price = vendorPrice(link)
    if name == nil then
        if attempt >= PRICE_RETRIES then
            WowVision:speak(L["the item is not loaded yet"])
            return
        end
        if attempt == 0 then
            WowVision:speak(L["The item is loading."])
            local id = tonumber(link:match("item:(%d+)"))
            if id ~= nil and C_Item ~= nil and C_Item.RequestLoadItemDataByID ~= nil then
                pcall(C_Item.RequestLoadItemDataByID, id)
            end
        end
        C_Timer.After(PRICE_RETRY_DELAY, function()
            if request == latestPriceRequest then
                sayVendorPrice(link, attempt + 1, request)
            end
        end)
        return
    end
    local text = price > 0 and C_CurrencyInfo.GetCoinText(price) or L["No vendor price"]
    -- A late answer says whose price it is: the player may have moved on.
    if attempt > 0 then
        text = name .. ", " .. text
    end
    WowVision:speak(text)
end

function module:announceVendorPrice()
    latestPriceRequest = latestPriceRequest + 1
    local link = WowVision.UIHost.tooltip:getItemLink()
    if link == nil then
        WowVision:speak(L["No item"])
        return
    end
    sayVendorPrice(link, 0, latestPriceRequest)
end

module:registerBinding({
    type = "Function",
    key = "tooltip/vendorPrice",
    inputs = {},
    label = L["Announce Vendor Price per Item"],
    interruptSpeech = true,
    func = function()
        module:announceVendorPrice()
    end,
})
