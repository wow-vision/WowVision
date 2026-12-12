-- The shape of the shaman totem bar (the game's MultiCastActionBarFrame, on the clients that have one), worked out
-- apart from the game so the headless tests run it. TotemBar.lua reads the game and builds the screen from this.
--
-- The game's bar shows one page at a time: a Call spell (Call of the Elements, of the Ancestors, of the Spirits) and
-- the four totems it drops, one per element. The other pages sit behind a flyout a mouse opens. Their buttons exist
-- all the same and work while hidden, so the window lists every page the shaman knows as a row of its own, and
-- nothing has to be turned.
local totems = {}
WowVision.totemBar = totems

-- env: {
--   numPages, perPage     the game's NUM_MULTI_CAST_PAGES and NUM_MULTI_CAST_BUTTONS_PER_PAGE
--   currentPage           the page the game's bar shows
--   numActiveSlots        how many totem slots the shaman has (0: no bar)
--   elementOf(index)      the element (the game's totem slot id) of the slot at this position
--   summonSpell(page)     the page's Call spell when the shaman knows it, else nil
-- }
-- Returns the rows to list: { page, current, summon, slots = { { index, element, button } } }, where button is the
-- number of the game's MultiCastActionButton. A page is listed when its Call spell is known; the page the game shows
-- is always listed, Call spell or not (a shaman too young for one still has the slots).
function totems.layout(env)
    local rows = {}
    local active = env.numActiveSlots or 0
    if active <= 0 then
        return rows
    end
    local current = env.currentPage or 1
    for page = 1, env.numPages do
        local summon = env.summonSpell(page)
        if summon ~= nil or page == current then
            local row = { page = page, current = page == current, summon = summon, slots = {} }
            for index = 1, active do
                tinsert(row.slots, {
                    index = index,
                    element = env.elementOf(index),
                    button = (page - 1) * env.perPage + index,
                })
            end
            tinsert(rows, row)
        end
    end
    return rows
end

-- What a totem slot reads: its element, then the totem in it or the words for none.
function totems.slotLabel(element, totem, none)
    if element == nil or element == "" then
        return totem or none
    end
    return element .. ": " .. (totem or none)
end

-- The list a slot's totem is chosen from: none first (spell 0, which empties the slot, as the first entry of the
-- game's flyout does), then the spells the game offers for the slot. current is the spell in the slot now, or nil.
-- Returns { { spell, none, selected } }.
function totems.choices(spells, current)
    local list = { { spell = 0, none = true, selected = current == nil } }
    for _, spell in ipairs(spells) do
        tinsert(list, { spell = spell, none = false, selected = spell == current })
    end
    return list
end
