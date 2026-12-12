local module = WowVision.base.windows:createModule("loot")
local L = module.L
module:setLabel(L["Loot"])
local settings = module:hasSettings()

-- A sound when an item comes up for a roll: rolls start in the middle of a
-- fight, where the game's own frame goes unnoticed.
local rollStartAlert = module:addAlert({
    key = "rollStart",
    label = L["Roll Started"],
})
rollStartAlert:addOutput({
    type = "Sound",
    key = "sound",
    label = L["Sound Alert"],
    path = "Sound/WowVision/alerts/notification14.mp3",
})
settings:addRef("rollStartAlert", rollStartAlert.parameters)

-- The roll a key made, said as a word ("Need"), so a key pressed in a hurry
-- is confirmed.
settings:add({
    type = "Bool",
    key = "announceRoll",
    label = L["Announce Roll Choice"],
    default = true,
})

-- Who won an item. Left to the chat when a chat tab already speaks loot
-- lines (core/chat/module.lua), so it is not heard twice.
local rollWonAlert = module:addAlert({
    key = "rollWon",
    label = L["Roll Winner"],
})
rollWonAlert:addOutput({
    type = "TTS",
    key = "tts",
    label = L["TTS Alert"],
    buildMessage = function(self, message)
        return message.text
    end,
})
settings:addRef("rollWonAlert", rollWonAlert.parameters)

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
        return transmog, "transmog"
    end
    return buttons.GreedButton
end

local rollWords = {
    need = L["Need"],
    greed = L["Greed"],
    transmog = L["Transmog"],
    pass = L["Pass"],
}

-- The first roll frame on screen, the one the keys act on.
local function currentRollFrame()
    for i = 1, 6 do
        local frame = _G["GroupLootFrame" .. i]
        if frame and frame:IsVisible() then
            return frame
        end
    end
    return nil
end

-- The item link of a roll, nil for none or a secret one.
local function rollLink(frame)
    if frame.rollID == nil or GetLootRollItemLink == nil then
        return nil
    end
    local ok, link = pcall(GetLootRollItemLink, frame.rollID)
    if not ok or link == nil or WowVision.isSecret(link) then
        return nil
    end
    return link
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
    local link = rollLink(frame)
    local text, notes = nil, nil
    if link ~= nil then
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
    local frame = currentRollFrame()
    if frame == nil then
        WowVision:notify(L["No loot."])
        return
    end
    if rollType == "info" then
        WowVision:speak(rollText(frame))
        return
    end
    local button, shownType = rollButton(frame, rollType)
    if button:IsEnabled() then
        button:Click()
        if module.settings.announceRoll then
            WowVision:notify(rollWords[shownType or rollType])
        end
    else
        -- the game's own reason, as its tooltip gives it
        WowVision:speak(button.reason or L["Disabled"])
    end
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

-- ---- events ----

-- A roll result line of the loot chat ("Anna won: [Sword]", "You won: ...",
-- "Everyone passed on: ..."), as patterns made from the game's own strings.
local function escapePattern(text)
    return (text:gsub("[%%%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"))
end

local function formatPattern(format)
    local parts = {}
    local pos = 1
    while true do
        local first, last, spec = format:find("%%%d*%$?([sd])", pos)
        if first == nil then
            break
        end
        tinsert(parts, escapePattern(format:sub(pos, first - 1)))
        tinsert(parts, spec == "d" and "%-?%d+" or ".+")
        pos = last + 1
    end
    tinsert(parts, escapePattern(format:sub(pos)))
    return "^" .. table.concat(parts) .. "$"
end
module.formatPattern = formatPattern

local wonFormats = {
    "LOOT_ROLL_WON",
    "LOOT_ROLL_YOU_WON",
    "LOOT_ROLL_ALL_PASSED",
    "LOOT_ROLL_WON_NO_SPAM_NEED",
    "LOOT_ROLL_WON_NO_SPAM_GREED",
    "LOOT_ROLL_WON_NO_SPAM_DE",
    "LOOT_ROLL_WON_NO_SPAM_TRANSMOG",
    "LOOT_ROLL_YOU_WON_NO_SPAM_NEED",
    "LOOT_ROLL_YOU_WON_NO_SPAM_GREED",
    "LOOT_ROLL_YOU_WON_NO_SPAM_DE",
    "LOOT_ROLL_YOU_WON_NO_SPAM_TRANSMOG",
}
local wonPatterns = nil

function module.isRollResult(message)
    if wonPatterns == nil then
        wonPatterns = {}
        for _, name in ipairs(wonFormats) do
            local format = _G[name]
            if type(format) == "string" and format ~= "" then
                tinsert(wonPatterns, formatPattern(format))
            end
        end
    end
    for _, pattern in ipairs(wonPatterns) do
        if message:find(pattern) ~= nil then
            return true
        end
    end
    return false
end

local function chatSpeaksLoot()
    local chat = WowVision.base.chat
    return chat ~= nil and chat.speaksMessageGroup ~= nil and chat:speaksMessageGroup("LOOT")
end

module:registerEvent("event", "START_LOOT_ROLL")
module:registerEvent("event", "CHAT_MSG_LOOT")

function module:onEvent(event, ...)
    if event == "START_LOOT_ROLL" then
        rollStartAlert:fire({})
    elseif event == "CHAT_MSG_LOOT" then
        local message = ...
        -- a secret line cannot be matched; the chat says it if it says loot
        if WowVision.isSecret(message) or type(message) ~= "string" then
            return
        end
        if module.isRollResult(message) and not chatSpeaksLoot() then
            rollWonAlert:fire({ text = message })
        end
    end
end
