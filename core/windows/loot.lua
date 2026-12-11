local module = WowVision.base.windows:createModule("loot")
local L = module.L
module:setLabel(L["Loot"])

-- The button of a roll. WoW: Forever keeps them in a container, other clients on
-- the frame itself. An item with a transmog roll shows that button in Greed's place.
local function rollButton(frame, rollType)
    local buttons = frame.LootButtonContainer or frame
    if rollType == "need" then
        return buttons.NeedButton
    elseif rollType == "pass" then
        return buttons.PassButton
    end
    local transmog = buttons.TransmogButton
    if transmog ~= nil and transmog:IsShown() then
        return transmog
    end
    return buttons.GreedButton
end

-- The whole tooltip of the item up for a roll (name, quality, item level,
-- stats, requirements), read from its link on a private tooltip frame. If
-- the game gives no link or no lines, the name on the roll frame.
local rollTooltip = WowVision.Tooltip:new("lootRoll")

-- What other modules add to the reading of the item up for a roll (Gear Judge's verdict): functions that take the
-- item's link and return a sentence or nil. They are said before the tooltip, so the short answer comes first. What
-- an addon adds to a game window is read as part of that window, not behind a key of its own.
module.rollNotes = {}

-- The sentences of the notes for a link, joined, or nil when there is none.
function module.rollNotesText(link)
    local said = {}
    for _, note in ipairs(module.rollNotes) do
        local ok, text = pcall(note, link)
        if not ok then
            geterrorhandler()(text)
        elseif type(text) == "string" and text ~= "" then
            tinsert(said, text)
        end
    end
    if #said == 0 then
        return nil
    end
    return table.concat(said, ". ") .. "."
end

local function rollText(frame)
    local link = nil
    if frame.rollID ~= nil and GetLootRollItemLink ~= nil then
        local ok, result = pcall(GetLootRollItemLink, frame.rollID)
        if ok then
            link = result
        end
    end
    local text, notes = nil, nil
    if link ~= nil and not WowVision.isSecret(link) then
        notes = module.rollNotesText(link)
        rollTooltip:set(nil, { type = "Hyperlink", link = link })
        local read = rollTooltip:getText()
        rollTooltip:reset()
        if WowVision.secrets.hasText(read) then
            text = read
        end
    end
    if text == nil then
        text = frame.Name:GetText()
    end
    if notes ~= nil then
        -- joined with "..", which a secret text allows
        return notes .. " " .. (text or "")
    end
    return text
end

local function rollLoot(rollType)
    for i = 1, 6 do
        local frame = _G["GroupLootFrame" .. i]
        if frame and frame:IsVisible() then
            if rollType == "info" then
                WowVision:speak(rollText(frame))
            else
                local button = rollButton(frame, rollType)
                if button:IsEnabled() then
                    button:Click()
                else
                    -- the game's own reason, as its tooltip gives it
                    WowVision:speak(button.reason or L["Disabled"])
                end
            end
            return
        end
    end
    WowVision:notify(L["No loot."])
end

module:registerBinding({
    type = "Function",
    key = "loot/readItem",
    inputs = { "ALT-CTRL-Y" },
    label = L["Roll Tooltip"],
    interruptSpeech = true,
    func = function()
        rollLoot("info")
    end,
})

module:registerBinding({
    type = "Function",
    key = "loot/rollNeed",
    inputs = { "ALT-CTRL-U" },
    label = L["Roll Need"],
    interruptSpeech = true,
    func = function()
        rollLoot("need")
    end,
})

module:registerBinding({
    type = "Function",
    key = "loot/rollGreed",
    inputs = { "ALT-CTRL-I" },
    label = L["Roll Greed"],
    interruptSpeech = true,
    func = function()
        rollLoot("greed")
    end,
})

module:registerBinding({
    type = "Function",
    key = "loot/rollPass",
    inputs = { "ALT-CTRL-O" },
    label = L["Roll Pass"],
    interruptSpeech = true,
    func = function()
        rollLoot("pass")
    end,
})

if BonusRollFrame then
    module:registerBinding({
        type = "Click",
        key = "loot/rollBonus",
        inputs = { "ALT-CTRL-P" },
        label = L["Roll Bonus"],
        emulatedKey = "LeftButton",
        targetFrame = BonusRollFrame.PromptFrame.RollButton,
    })
end
