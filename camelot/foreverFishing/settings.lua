-- Forever Fishing's settings window (/fish settings), read as it is: the screen opens and closes with that window, and
-- every control is the real one. The tab stops, in order: the window's own tabs (General, Fishing View, Interface,
-- Sounds), one stop for each section of the open tab, what the section tables below do not know (a control a newer
-- version of Forever Fishing added), and the buttons at the window's foot.
-- Three more of its windows open from there and are read too: the reset question, the key assignment and the bug report.
--
-- The window is drawn by hand, without the game's check boxes and menus: a check box is a button with a text that says
-- On or Off (row.state), a menu is a button with its choices in button.options, a slider is a row with the real slider
-- in row.slider and its own keyboard step in row.settingsAdjust. All headings and labels are Forever Fishing's own
-- texts, in its own language (Game.localized).
local ns = WowVision.foreverFishing
local L = ns.L
local Game = ns.Game

local Settings = {}
ns.Settings = Settings

Settings.FRAME = "ForeverFishingSettings"
Settings.BUG_FRAME = "ForeverFishingBugReport"

local graph = WowVision.graph
local nodes = graph.nodes
local kinds = graph.kinds
local ControlId = graph.ControlId

local function structural(key)
    return ControlId.structural(key)
end

-- ------------------------------------------------------------------ texts

-- Forever Fishing's text for one of its keys, kept: its language only changes with a reload.
local words = {}
local function word(key)
    local text = words[key]
    if text == nil then
        text = nodes.plainText(Game.localized(key)) or false
        words[key] = text
    end
    return text or nil
end

-- A font string's text now, whether it is drawn or not (a compact page hides the On and Off of its check boxes).
-- A star at the end is a mark for the eyes (a footnote on one label).
local function textOf(fontString)
    if type(fontString) ~= "table" or fontString.GetText == nil then
        return nil
    end
    local text = nodes.plainText(fontString:GetText())
    if type(text) == "string" and not WowVision.secrets.isSecret(text) then
        text = text:gsub("%*$", "")
    end
    return text
end

local function visible(frame)
    return type(frame) == "table" and frame.IsVisible ~= nil and frame:IsVisible() == true
end

local function enabledOf(control)
    return control.IsEnabled == nil or control:IsEnabled() == true
end

-- Runs a button's own click script, as Forever Fishing does for its own keyboard: for the choices of a menu, whose
-- buttons are hidden while the menu is closed.
local press = Game.guarded(function(button)
    local click = button:GetScript("OnClick")
    if click ~= nil then
        click(button, "LeftButton")
    end
end)

-- --------------------------------------------------------------- controls

-- The page scrolls along for someone who watches.
local function follow(vtable, frame)
    return nodes.attachScrollFrame(vtable, function()
        local panel = rawget(_G, Settings.FRAME)
        return panel ~= nil and panel.scroll or nil
    end, frame)
end

local function buttonNode(button, label)
    return nodes.proxyButton({
        target = button,
        label = label or function()
            return textOf(button.label) or nodes.frameText(button)()
        end,
    })
end

-- A check box. badge: the "Recommended" mark drawn on its row, when it has one.
local function toggleNode(row, badge)
    local vtable = nodes.proxyButton({
        target = row,
        label = function()
            local recommended = visible(badge) and word("settings.copy.recommended-baa5") or nil
            return nodes.joinLabel(textOf(row.title), recommended)
        end,
    })
    if vtable == nil then
        return nil
    end
    vtable.controlType = graph.controlTypes.toggle
    tinsert(vtable.announcements, {
        text = function()
            local state = textOf(row.state)
            if state == word("settings.copy.on-1300") then
                return L["Checked"]
            elseif state == word("settings.copy.off-ca79") then
                return L["Unchecked"]
            end
            return state
        end,
        kind = kinds.value,
    })
    return vtable
end

-- Says Disabled, and refuses Enter with the same word.
local function withEnabled(vtable, enabled)
    tinsert(vtable.announcements, {
        text = function()
            return not enabled() and L["Disabled"] or nil
        end,
        kind = kinds.enabled,
    })
    local activate = vtable.onActivate
    vtable.onActivate = function()
        if not enabled() then
            Game.speak(L["Disabled"])
            return
        end
        activate()
    end
    return vtable
end

-- One value out of several: options() lists { text =, button =, disabled = }, current() the index of the one in force.
-- Enter opens the choices; a choice presses the real button.
local function pickNode(config)
    local vtable = nodes.choice({
        label = config.label,
        get = config.current,
        set = function(index)
            local option = config.options()[index]
            if option ~= nil and not option.disabled then
                press(option.button)
            end
        end,
        choices = function()
            local list = {}
            for index, option in ipairs(config.options()) do
                local disabled = option.disabled and L["Disabled"] or nil
                list[index] = { value = index, label = nodes.joinLabel(option.text, disabled) }
            end
            return list
        end,
        valueText = config.valueText,
    })
    return nodes.attachHover(withEnabled(vtable, config.enabled), config.frame)
end

-- A menu button. badge: as for a check box.
local function menuNode(button, label, badge)
    local function options()
        local list = {}
        for index, row in ipairs(button.options or {}) do
            list[index] = {
                text = textOf(row.title),
                button = row.button,
                disabled = row.choice ~= nil and row.choice.disabled == true,
            }
        end
        return list
    end
    return pickNode({
        frame = button,
        label = function()
            local recommended = visible(badge) and word("settings.copy.recommended-baa5") or nil
            return nodes.joinLabel(label, recommended)
        end,
        options = options,
        current = function()
            local shown = textOf(button.label)
            for index, option in ipairs(options()) do
                if option.text == shown then
                    return index
                end
            end
            return nil
        end,
        valueText = function()
            return textOf(button.label)
        end,
        enabled = function()
            return enabledOf(button)
        end,
    })
end

-- Buttons side by side of which one is in force.
local function groupNode(group, label)
    local function options()
        local list = {}
        for index, option in ipairs(group.options or {}) do
            list[index] = { text = textOf(option.button.label), button = option.button }
        end
        return list
    end
    local first = group.options ~= nil and group.options[1] or nil
    return pickNode({
        frame = first ~= nil and first.button or group,
        label = label,
        options = options,
        current = function()
            for index, option in ipairs(group.options or {}) do
                if option.button.selected then
                    return index
                end
            end
            return nil
        end,
        enabled = function()
            return enabledOf(group)
        end,
    })
end

-- A slider row. Its own keyboard step does the work (its volume sliders ignore a value set from code): any number of
-- steps at once, kept in its range there.
local function sliderNode(row)
    local slider = row.slider
    local function enabled()
        return row.adjustable ~= false and (row.canAdjust == nil or row.canAdjust() == true)
    end
    local low, high = slider:GetMinMaxValues()
    local step = slider:GetValueStep()
    if step == nil or step <= 0 then
        step = 1
    end
    local function value()
        return math.floor((slider:GetValue() or low) * 100 + 0.5) / 100
    end
    local vtable = nodes.number({
        label = function()
            return textOf(row.label) or ""
        end,
        get = value,
        set = function(wanted)
            wanted = tonumber(wanted)
            if wanted == nil or not enabled() then
                return
            end
            wanted = math.max(low, math.min(high, wanted))
            local steps = math.floor((wanted - value()) / step + 0.5)
            -- flyouts of different sizes show no common value: there a step of none still writes the one chosen
            if steps ~= 0 or row.mixed then
                row.settingsAdjust(steps)
            end
        end,
        step = step,
        largeStep = math.max(1, math.floor((high - low) / step / 10 + 0.5)) * step,
        valueText = function()
            return textOf(row.value)
        end,
    })
    return withEnabled(vtable, enabled)
end

-- What a control of the window is, told from its parts: for the ones the section tables do not know.
local function anyNode(control, label)
    if control.slider ~= nil and control.settingsAdjust ~= nil then
        return sliderNode(control)
    elseif control.state ~= nil and control.title ~= nil then
        return toggleNode(control)
    elseif control.options ~= nil and control.menu ~= nil then
        return menuNode(control, label)
    end
    return buttonNode(control, label)
end

-- ----------------------------------------------------------- the sections

-- One pass over the window. seen: the controls already placed, so that the rest can be added at the end of a page.
local function add(pass, frame, vtable)
    if vtable ~= nil then
        pass.seen[frame] = true
        pass.builder:addItem(ControlId.forObject(frame), follow(vtable, frame))
    end
end

local function toggles(pass, owner, ...)
    for index = 1, select("#", ...) do
        local row = owner[(select(index, ...))]
        if visible(row) then
            add(pass, row, toggleNode(row))
        end
    end
end

local function sliders(pass, ...)
    for index = 1, select("#", ...) do
        local row = pass.panel[(select(index, ...))]
        if visible(row) and row.slider ~= nil then
            add(pass, row, sliderNode(row))
        end
    end
end

local function menu(pass, field, labelKey, badge)
    local button = pass.panel[field]
    if visible(button) then
        add(pass, button, menuNode(button, word(labelKey), badge))
    end
end

local function group(pass, field, labelKey)
    local frame = pass.panel[field]
    if not visible(frame) then
        return
    end
    for _, option in ipairs(frame.options or {}) do
        pass.seen[option.button] = true
    end
    add(pass, frame, groupNode(frame, word(labelKey)))
end

local function line(pass, key, text)
    if text ~= nil then
        pass.builder:addItem(structural("text:" .. key), nodes.text({ label = text }))
    end
end

-- A row of several controls that belong to one name.
local function bar(pass, key, name, fill)
    pass.builder:pushContext("row:" .. key, name or "")
    pass.builder:startRow()
    fill()
    pass.builder:endRow()
    pass.builder:popContext()
end

-- One key binding: what it does with its key (Enter assigns a new one), and Clear.
local function bindingRow(pass, action)
    local row = pass.panel.bindingRows ~= nil and pass.panel.bindingRows[action] or nil
    if row == nil or not visible(row.choose) then
        return
    end
    local name = textOf(row.title)
    bar(pass, "binding:" .. action, name, function()
        add(pass, row.choose, buttonNode(row.choose, function()
            return nodes.joinLabel(name, textOf(row.choose.label))
        end))
        if visible(row.clear) then
            add(pass, row.clear, buttonNode(row.clear))
        end
    end)
end

local ADVANCED_BINDINGS = { "recast", "gear", "lure", "chef-menu", "utility-menu", "journal", "jump", "close", "open" }

local PAGES = {
    ["general"] = {
        { title = "settings.behavior", render = function(pass)
            toggles(pass, pass.panel, "autoOpenButton", "fastNativeAutoLootButton", "autoEquipGearButton",
                "fasterRecastButton", "autoEquipLuresButton", "hideLureGlowButton")
        end },
        { title = "settings.keybindings", render = function(pass)
            local panel = pass.panel
            bindingRow(pass, "fishing")
            local advanced = panel.advancedBindingsButton
            if visible(advanced) then
                local vtable = buttonNode(advanced)
                tinsert(vtable.announcements, {
                    text = function()
                        return panel.advancedBindingsExpanded and L["Expanded"] or L["Collapsed"]
                    end,
                    kind = kinds.value,
                })
                add(pass, advanced, vtable)
            end
            if panel.advancedBindingsExpanded then
                for _, action in ipairs(ADVANCED_BINDINGS) do
                    bindingRow(pass, action)
                end
                line(pass, "bindings", word("settings.binding-guidance"))
            end
        end },
        { title = "settings.copy.language-a4fe", render = function(pass)
            local panel = pass.panel
            menu(pass, "languageButton", "settings.addon-language")
            for _, field in ipairs({ "languagePreviewHint", "languageReloadHint" }) do
                if visible(panel[field]) then
                    line(pass, field, textOf(panel[field]))
                end
            end
            if visible(panel.languageReloadButton) then
                add(pass, panel.languageReloadButton, buttonNode(panel.languageReloadButton))
            end
        end },
        { title = "settings.gamepad-heading", render = function(pass)
            local mode = pass.panel.gamepadModeButton
            if visible(mode) then
                add(pass, mode, buttonNode(mode))
            end
            toggles(pass, pass.panel, "interactAssistButton")
        end },
    },
    ["fishing-view"] = {
        { title = "information.title", render = function(pass)
            local panel = pass.panel
            toggles(pass, panel.informationRows or {}, "enabled", "goldPerHour", "skill", "showBonus")
            local recap = panel.generalCatchRecapButton
            if visible(recap) then
                add(pass, recap, toggleNode(recap, panel.generalCatchRecapRecommended))
            end
        end },
        { title = "settings.hide-blizzard-ui", render = function(pass)
            group(pass, "hideBlizzardUIModeButton", "settings.hide-blizzard-ui")
            menu(pass, "chatModeButton", "settings.show-chat")
            toggles(pass, pass.panel, "showFishingMinimapButton", "minimalCastButton")
        end },
        { title = "information.progress", render = function(pass)
            group(pass, "castProgressButton", "information.progress")
            line(pass, "progress", word("progress.summary"))
            menu(pass, "castBarModeButton", "cast-bars.label", pass.panel.castBarRecommended)
        end },
    },
    ["interface"] = {
        { title = "settings.buttons-shortcuts", render = function(pass)
            toggles(pass, pass.panel, "minimapIconButton", "utilityVisibilityButton")
        end },
        { title = "settings.copy.fishing-bar-c149", render = function(pass)
            menu(pass, "barOrientationButton", "bar.layout")
            toggles(pass, pass.panel, "barAutoCollapseButton")
            sliders(pass, "iconBarSpacingRow")
            line(pass, "barSizing", word("bar.sizing-hint"))
        end },
        -- the menu comes first: it picks what the three sliders change
        { title = "settings.copy.flyout-layout-0e5e", render = function(pass)
            menu(pass, "flyoutSelector", "flyout.adjust")
            sliders(pass, "flyoutIconSizeRow", "flyoutColumnsRow", "flyoutIconSpacingRow")
        end },
        { title = "settings.copy.journal-only", render = function(pass)
            sliders(pass, "journalTextSizeRow")
            menu(pass, "journalFactionButton", "settings.copy.journal-faction-59a0")
        end },
    },
    ["sounds"] = {
        { title = "settings.copy.game-sounds-7f6b", render = function(pass)
            local recovery = pass.panel.soundRecoveryButton
            if visible(recovery) then
                add(pass, recovery, buttonNode(recovery))
            end
            toggles(pass, pass.panel, "soundButton", "backgroundSoundButton", "mutePetsButton")
            sliders(pass, "masterVolumeRow", "ambientVolumeRow", "musicVolumeRow", "dialogueVolumeRow")
        end },
        { title = "settings.copy.addon-sounds-50bc", render = function(pass)
            toggles(pass, pass.panel, "alertSoundsButton")
            sliders(pass, "voiceVolumeRow", "reminderRow", "repeatRow")
        end },
        { title = "settings.copy.event-sounds-5e65", render = function(pass)
            for index, spec in ipairs(pass.panel.soundOptions or {}) do
                local name = nodes.plainText(spec.title)
                if visible(spec.button) then
                    bar(pass, "sound:" .. tostring(spec.key or index), name, function()
                        add(pass, spec.button, menuNode(spec.button, name))
                        if visible(spec.loopButton) then
                            add(pass, spec.loopButton, toggleNode(spec.loopButton))
                        end
                        if visible(spec.playButton) then
                            add(pass, spec.playButton, buttonNode(spec.playButton))
                        end
                    end)
                end
            end
        end },
    },
}

-- An error in one part (a control built differently in a later version) leaves the others working: reported once, and
-- the builder's open contexts and row closed again.
local function part(builder, name, fn, ...)
    local depth = #builder.parents
    if WowVision.utils.guardedCall("foreverFishingSettings:" .. name, fn, ...) then
        return
    end
    if builder.currentRow ~= nil and not pcall(builder.endRow, builder) then
        builder.currentRow = nil
    end
    while #builder.parents > depth do
        if not pcall(builder.popContext, builder) then
            builder.parents[#builder.parents] = nil
        end
    end
end

local function renderTabs(pass)
    local builder, panel = pass.builder, pass.panel
    builder:beginStop("tabs")
    builder:pushContext("tabs", L["Tabs"])
    builder:startRow()
    for index, tab in ipairs(panel.tabs or {}) do
        pass.seen[tab] = true
        local page = panel.pages ~= nil and panel.pages[index] or nil
        local vtable = nodes.proxyButton({
            target = tab,
            label = function()
                return textOf(tab.caption)
            end,
        })
        if vtable ~= nil then
            tinsert(vtable.announcements, {
                text = function()
                    return page ~= nil and page.pageID == panel.activePage and L["selected"] or nil
                end,
                kind = kinds.selected,
            })
            builder:addItem(ControlId.forObject(tab), vtable)
        end
    end
    builder:endRow()
    builder:popContext()
end

-- The open page's controls that no section placed, in the order the window made them.
local function renderRest(pass, pageId)
    local builder, open = pass.builder, false
    for _, control in ipairs(pass.panel.focusables or {}) do
        if control.settingsPage == pageId and not pass.seen[control] and visible(control) then
            if not open then
                open = true
                builder:beginStop("rest:" .. pageId)
                builder:pushContext("rest:" .. pageId, L["Other"])
            end
            add(pass, control, anyNode(control))
        end
    end
    if open then
        builder:popContext()
    end
end

-- The buttons on the window itself: the journal, the bug report, the reset, and Close at the end.
local function renderFoot(pass)
    local builder, panel = pass.builder, pass.panel
    builder:beginStop("foot")
    builder:pushContext("foot", L["Actions"])
    for _, control in ipairs(panel.focusables or {}) do
        if
            control.settingsPage == nil
            and not pass.seen[control]
            and control ~= panel.closeButton
            and control.GetParent ~= nil
            and control:GetParent() == panel
            and visible(control)
        then
            builder:addItem(ControlId.forObject(control), buttonNode(control))
        end
    end
    if visible(panel.closeButton) then
        builder:addItem(ControlId.forObject(panel.closeButton), buttonNode(panel.closeButton, L["Close"]))
    end
    builder:popContext()
end

function Settings.render(builder)
    local panel = rawget(_G, Settings.FRAME)
    if panel == nil then
        return
    end
    local pass = { builder = builder, panel = panel, seen = {} }
    builder:pushContext("window", word("settings.title") or L["Forever Fishing"], nil, false)
    part(builder, "tabs", renderTabs, pass)
    local pageId = panel.activePage
    for index, section in ipairs(PAGES[pageId] or {}) do
        local key = pageId .. ":" .. index
        builder:beginStop(key)
        part(builder, key, function()
            builder:pushContext(key, word(section.title) or "")
            section.render(pass)
            builder:popContext()
        end)
    end
    part(builder, "rest", renderRest, pass, pageId)
    part(builder, "foot", renderFoot, pass)
    builder:popContext()
end

function Settings.config()
    return { key = "foreverFishingSettings", render = Settings.render }
end

-- ------------------------------------------------------ the reset question

-- One frame asks three things: what to reset ("settings"), whether to erase everything ("all"), and a notice about the
-- gamepad ("notice"). Each is a window of its own for WowVision: the second question then opens on its text, not on
-- the button that erases.
function Settings.question()
    local addon = Game.addon()
    local shield = addon ~= nil and addon.fishingResetConfirmation or nil
    if not visible(shield) then
        return nil
    end
    if visible(addon.fishingAutoLootNoticePanel) then
        return "notice", shield, addon.fishingAutoLootNoticePanel
    end
    return shield.allData and "all" or "settings", shield
end

local function renderQuestion(builder, wanted)
    local which, shield, notice = Settings.question()
    if which ~= wanted then
        return
    end
    -- it takes every key while it is up; its keys do what ours do here (see releaseKeyboard in core/windows/popups.lua)
    if shield.IsKeyboardEnabled ~= nil and shield:IsKeyboardEnabled() then
        shield:EnableKeyboard(false)
    end
    local texts = notice ~= nil and { notice.title, notice.subtitle, notice.message } or { shield.title, shield.message }
    builder:beginStop("text")
    builder:addItem(
        structural("text"),
        nodes.text({
            label = function()
                local parts = {}
                for _, fontString in ipairs(texts) do
                    parts[#parts + 1] = visible(fontString) and textOf(fontString) or nil
                end
                return table.concat(parts, " ")
            end,
        })
    )
    for index, button in ipairs(shield.actions or {}) do
        if visible(button) then
            builder:beginStop("button" .. index)
            builder:addItem(ControlId.forObject(button), buttonNode(button))
        end
    end
end

function Settings.questionConfig(which)
    return {
        key = "foreverFishingQuestion:" .. which,
        -- Escape would close the settings window behind it and leave the question unanswered
        captureClose = true,
        render = function(builder)
            renderQuestion(builder, which)
        end,
        onRequestClose = function()
            local _, shield = Settings.question()
            if shield ~= nil and shield.dismiss ~= nil then
                press(shield.dismiss)
            end
        end,
    }
end

-- ------------------------------------------------------ assigning a key

-- Forever Fishing asks for the key itself and takes every key while it does, Escape and Enter too: the screen is one
-- text, which is read when it opens and again when it changes (the key is taken by something else).
function Settings.capturing()
    local addon = Game.addon()
    return addon ~= nil and visible(addon.capture)
end

function Settings.captureText()
    local addon = Game.addon()
    if addon == nil then
        return ""
    end
    local parts = {}
    local function put(text)
        if text ~= nil then
            parts[#parts + 1] = text
        end
    end
    put(textOf(addon.captureTitle))
    put(textOf(addon.captureInstruction))
    if visible(addon.captureScope) then
        put(textOf(addon.captureScope))
    end
    put(textOf(addon.captureDetail))
    if visible(addon.captureGamepadQuestion) then
        put(textOf(addon.captureGamepadQuestion))
    end
    if addon.captureCanConfirm and visible(addon.captureConfirm) then
        local confirm = textOf(addon.captureConfirm.label) or nodes.frameText(addon.captureConfirm)()
        if confirm ~= nil then
            -- what is left of "(picture of a gamepad button) 9483 Assign binding"
            put(L["Press Enter: %s"]:format((confirm:gsub("^\194\183%s*", ""))))
        end
    end
    if visible(addon.captureEscape) then
        -- its gamepad mode names the buttons with pictures; Enter and Escape work there too
        put(addon.captureGamepadMode and word("binding.escape") or textOf(addon.captureEscape))
    end
    return table.concat(parts, ". ")
end

function Settings.captureConfig()
    return {
        key = "foreverFishingCapture",
        render = function(builder)
            builder:addItem(structural("capture"), nodes.text({ label = Settings.captureText }))
        end,
    }
end

-- ---------------------------------------------------------- the bug report

-- The report itself is a long table for the author: it is copied, not read. Copy and the link button put the keyboard
-- into a box with the text selected; what to press then stands in a line of its own, said with the button.
function Settings.renderBugReport(builder)
    local panel = rawget(_G, Settings.BUG_FRAME)
    if panel == nil then
        return
    end
    local status = panel.copyStatus
    builder:beginStop("text")
    for index, region in ipairs({ panel:GetRegions() }) do
        if region ~= status and region.GetText ~= nil and visible(region) and textOf(region) ~= nil then
            builder:addItem(
                structural("text:" .. index),
                nodes.text({
                    label = function()
                        return textOf(region)
                    end,
                })
            )
        end
    end
    for _, field in ipairs({ "copyButton", "openButton", "closeButton" }) do
        local button = panel[field]
        if visible(button) then
            local vtable = buttonNode(button, field == "closeButton" and L["Close"] or nil)
            if field ~= "closeButton" then
                tinsert(vtable.announcements, {
                    text = function()
                        return textOf(status)
                    end,
                    kind = kinds.value,
                })
            end
            builder:beginStop(field)
            builder:addItem(ControlId.forObject(button), vtable)
        end
    end
end

function Settings.bugReportConfig()
    return { key = "foreverFishingBugReport", render = Settings.renderBugReport }
end

-- -------------------------------------------------------------- the windows

-- Every window of this file for the module to register. The settings and the bug report are followed on their frames;
-- the other two have no name and are asked for.
function Settings.windows()
    local list = {
        {
            type = "FrameWindow",
            name = "foreverFishingSettings",
            frameName = Settings.FRAME,
            graphScreen = Settings.config(),
        },
        {
            type = "FrameWindow",
            name = "foreverFishingBugReport",
            frameName = Settings.BUG_FRAME,
            graphScreen = Settings.bugReportConfig(),
        },
        {
            type = "CustomWindow",
            name = "foreverFishingCapture",
            isOpenFunc = function()
                return Settings.capturing()
            end,
            graphScreen = Settings.captureConfig(),
        },
    }
    for _, which in ipairs({ "settings", "all", "notice" }) do
        list[#list + 1] = {
            type = "CustomWindow",
            name = "foreverFishingQuestion:" .. which,
            isOpenFunc = function()
                return Settings.question() == which
            end,
            graphScreen = Settings.questionConfig(which),
        }
    end
    return list
end
