local module = WowVision.base.minimap
local scanner = WowVision.base.scanner
local L = module.L

-- The scanner's Gathering category: nodes the minimap scanner placed this
-- session, one subcategory per tracking spell ("Find Herbs", "Find
-- Minerals", named by the game). On the name path nodes are known by name
-- (gatheringNames.lua); where names are secret every dot the spell shows
-- is its kind. Hidden while there is nothing. The Unsorted category holds
-- the dots of no kind: on the name path the names no list sorts while
-- another tracking spell (hunter tracking) is on; where names are secret
-- the dots shown whatever tracking is on (quest givers, a Skyborne
-- character's ley lines), each spoken with the game's own name (the
-- node's spokenLabel; the route window gets the kind's name).
-- The Points of Interest category below holds the town markers.
-- Quest givers and other NPCs feed the Quests and NPCs categories instead
-- (see module.lua).

-- One category's entries around the player, nearest first, capped.
local function entryNodes(category, ctx)
    local px, py, _, continent = UnitPosition("player")
    local out = {}
    if px == nil then
        return out
    end
    for _, near in ipairs(module.store:around(px, py, continent, ctx.radius, category)) do
        local entry = near.entry
        tinsert(out, {
            key = "seen:" .. entry.id,
            label = entry.name,
            -- The game's own name where it is secret (known by place): an
            -- Unsorted dot says who it is, not "Unsorted". Only tested for
            -- being there, never compared.
            spokenLabel = entry.byPlace and entry.text or nil,
            detail = entry.indoors and (L["seen"] .. ", " .. L["indoors"]) or L["seen"],
            x = entry.wx,
            y = entry.wy,
        })
        if #out >= ctx.maxEntries then
            break
        end
    end
    return out
end

scanner:registerProvider({
    key = "gathering",
    label = L["Gathering"],
    order = 30,
    build = function(ctx)
        local out, seen = {}, {}
        for _, entry in ipairs(module.store.entries) do
            local category = entry.category
            if not seen[category] and category:sub(1, 6) == "spell:" then
                seen[category] = true
                if #entryNodes(category, ctx) > 0 then
                    tinsert(out, {
                        key = category,
                        label = module:categoryLabel(category),
                        children = function()
                            return entryNodes(category, ctx)
                        end,
                    })
                end
            end
        end
        return out
    end,
})

scanner:registerProvider({
    key = "unsorted",
    label = L["Unsorted"],
    order = 31,
    build = function(ctx)
        return entryNodes("unsorted", ctx)
    end,
})

-- Points of interest: the towns and landmarks whose arrows the last scan
-- saw on the minimap (tracking type POI), such as Goldshire and Stormwind.
-- Names only, like a glance at the map: the arrows give no position (see
-- module.places).
scanner:registerProvider({
    key = "poi",
    label = L["Points of Interest"],
    order = 25,
    build = function()
        local out = {}
        for _, name in ipairs(module.places) do
            tinsert(out, { key = "poi:" .. name, label = name })
        end
        return out
    end,
})
