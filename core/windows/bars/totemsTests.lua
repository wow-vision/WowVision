local testRunner = WowVision.testing.testRunner
local totems = WowVision.totemBar

-- A shaman's bar: which Call spells are known, which page the game shows, how many slots.
local function env(known, currentPage, slots)
    -- the game's order of the slots is earth, fire, water, air (totem slot ids 2, 1, 3, 4)
    local elements = { 2, 1, 3, 4 }
    return {
        numPages = 3,
        perPage = 4,
        currentPage = currentPage,
        numActiveSlots = slots,
        elementOf = function(index)
            return elements[index]
        end,
        summonSpell = function(page)
            return known[page]
        end,
    }
end

testRunner:addSuite("TotemBar", {
    ["a shaman without totem slots has no rows"] = function(t)
        t:assertEqual(#totems.layout(env({ 66842 }, 1, 0)), 0)
        t:assertEqual(#totems.layout(env({}, 1, nil)), 0)
    end,

    ["one known Call spell gives one row: the spell, then the four slots in the game's order"] = function(t)
        local rows = totems.layout(env({ 66842 }, 1, 4))
        t:assertEqual(#rows, 1)
        t:assertEqual(rows[1].page, 1)
        t:assertTrue(rows[1].current)
        t:assertEqual(rows[1].summon, 66842)
        t:assertEqual(#rows[1].slots, 4)
        t:assertEqual(rows[1].slots[1].element, 2)
        t:assertEqual(rows[1].slots[2].element, 1)
        t:assertEqual(rows[1].slots[4].button, 4)
    end,

    ["every known page is a row, with its own buttons, whichever page the game shows"] = function(t)
        local rows = totems.layout(env({ 66842, 66843, 66844 }, 2, 4))
        t:assertEqual(#rows, 3)
        t:assertFalse(rows[1].current)
        t:assertTrue(rows[2].current)
        t:assertEqual(rows[2].summon, 66843)
        t:assertEqual(rows[2].slots[1].button, 5)
        t:assertEqual(rows[3].slots[4].button, 12)
        t:assertEqual(rows[3].slots[4].element, 4)
    end,

    ["a page whose Call spell is not known is left out, except the page the game shows"] = function(t)
        local rows = totems.layout(env({ [1] = 66842, [3] = 66844 }, 1, 4))
        t:assertEqual(#rows, 2)
        t:assertEqual(rows[2].page, 3)
        -- a shaman too young for any Call spell still has the slots of the page shown
        rows = totems.layout(env({}, 1, 2))
        t:assertEqual(#rows, 1)
        t:assertNil(rows[1].summon)
        t:assertEqual(#rows[1].slots, 2)
    end,

    ["a slot reads its element, then its totem or the words for none"] = function(t)
        t:assertEqual(totems.slotLabel("Earth", "Stoneskin Totem", "No Totem"), "Earth: Stoneskin Totem")
        t:assertEqual(totems.slotLabel("Fire", nil, "No Totem"), "Fire: No Totem")
        t:assertEqual(totems.slotLabel(nil, "Stoneskin Totem", "No Totem"), "Stoneskin Totem")
    end,

    ["the choices start with none, and the totem in the slot is the selected one"] = function(t)
        local list = totems.choices({ 8071, 8075 }, 8075)
        t:assertEqual(#list, 3)
        t:assertTrue(list[1].none)
        t:assertEqual(list[1].spell, 0)
        t:assertFalse(list[1].selected)
        t:assertFalse(list[2].selected)
        t:assertTrue(list[3].selected)
        list = totems.choices({ 8071 }, nil)
        t:assertTrue(list[1].selected)
        t:assertFalse(list[2].selected)
    end,
})
