local testRunner = WowVision.testing.testRunner
local harness = WowVision._tooltipPriceTestHarness
local module = harness.module

-- Runs the vendor price key over a stand-in game and returns what is spoken, joined with "|".
-- game: { link = the shown item's link, name, price, loadsAfter = calls until the item is loaded }
local function press(game, during)
    local spoken, timers, calls = {}, {}, 0
    local saved = {
        UIHost = WowVision.UIHost,
        speak = WowVision.speak,
        C_Item = C_Item,
        C_Timer = C_Timer,
        C_CurrencyInfo = C_CurrencyInfo,
    }
    WowVision.UIHost = {
        tooltip = {
            getItemLink = function()
                return game.link
            end,
        },
    }
    WowVision.speak = function(_, text)
        tinsert(spoken, text)
    end
    C_Item = {
        GetItemInfo = function()
            calls = calls + 1
            if calls <= (game.loadsAfter or 0) then
                return nil
            end
            return game.name, nil, 1, 1, 1, "", "", 20, "", 1, game.price
        end,
        RequestLoadItemDataByID = function(id)
            game.requested = id
        end,
    }
    C_Timer = {
        After = function(_, func)
            tinsert(timers, func)
        end,
    }
    C_CurrencyInfo = {
        GetCoinText = function(copper)
            return copper .. " Copper"
        end,
    }
    local ok, err = pcall(function()
        module:announceVendorPrice()
        if during ~= nil then
            during(game)
        end
        while #timers > 0 do
            table.remove(timers, 1)()
        end
    end)
    WowVision.UIHost, WowVision.speak = saved.UIHost, saved.speak
    C_Item, C_Timer, C_CurrencyInfo = saved.C_Item, saved.C_Timer, saved.C_CurrencyInfo
    if not ok then
        error(err, 0)
    end
    return table.concat(spoken, "|")
end

-- A tooltip whose item is given; log takes the steps in order.
local function tooltipShowing(link, log)
    local tooltip = setmetatable({}, { __index = WowVision.Tooltip })
    tooltip.activeFrame = {
        GetItem = function()
            tinsert(log, "read")
            return "name", link
        end,
    }
    tooltip.prepareRead = function()
        tinsert(log, "fill")
    end
    tooltip.finishRead = function()
        tinsert(log, "release")
    end
    return tooltip
end

-- Runs fn with nothing secret (the game's check is not loaded here).
local function withoutSecrets(fn)
    local saved = WowVision.isSecret
    WowVision.isSecret = function()
        return false
    end
    local ok, err = pcall(fn)
    WowVision.isSecret = saved
    if not ok then
        error(err, 0)
    end
end

testRunner:addSuite("TooltipVendorPrice", {
    ["the key has no default"] = function(t)
        local binding = harness.bindings["tooltip/vendorPrice"]
        t:assertNotNil(binding)
        t:assertEqual(#binding.inputs, 0)
    end,

    ["the price of one piece is said with its coins"] = function(t)
        t:assertEqual(press({ link = "item:2589", name = "Linen Cloth", price = 13 }), "13 Copper")
    end,

    ["an item no vendor buys, and no item at all"] = function(t)
        t:assertEqual(press({ link = "item:6948", name = "Hearthstone", price = 0 }), "No vendor price")
        t:assertEqual(press({}), "No item")
    end,

    ["an item still loading is asked again and named"] = function(t)
        local game = { link = "|Hitem:2589::|h[x]|h", name = "Linen Cloth", price = 13, loadsAfter = 2 }
        t:assertEqual(press(game), "The item is loading.|Linen Cloth, 13 Copper")
        t:assertEqual(game.requested, 2589)
    end,

    ["an item that never loads ends with a message"] = function(t)
        t:assertEqual(
            press({ link = "item:1", loadsAfter = 100 }),
            "The item is loading.|the item is not loaded yet"
        )
    end,

    ["a new press ends the wait of the one before"] = function(t)
        local spoken = press({ link = "item:1", name = "One", price = 5, loadsAfter = 1 }, function(game)
            game.link = "item:2"
            module:announceVendorPrice()
        end)
        t:assertEqual(spoken, "The item is loading.|5 Copper")
    end,

    ["the tooltip is filled before its item is read, and released"] = function(t)
        local log = {}
        withoutSecrets(function()
            t:assertEqual(tooltipShowing("item:2589", log):getItemLink(), "item:2589")
        end)
        t:assertEqual(table.concat(log, ","), "fill,read,release")
    end,

    ["with no tooltip set, the game's own counts only while it is up"] = function(t)
        local saved = GameTooltip
        local shown = true
        GameTooltip = {
            IsShown = function()
                return shown
            end,
            GetItem = function()
                return "name", "item:7"
            end,
        }
        local tooltip = setmetatable({}, { __index = WowVision.Tooltip })
        local ok, err = pcall(withoutSecrets, function()
            t:assertEqual(tooltip:getItemLink(), "item:7")
            shown = false
            t:assertNil(tooltip:getItemLink())
        end)
        GameTooltip = saved
        if not ok then
            error(err, 0)
        end
    end,
})
