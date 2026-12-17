-- Headless only (tools/headless-tests.lua loads it inside the Forever Fishing block): the settings window drawn by the
-- real graph engine over stand-in frames built with the same parts as Forever Fishing's own.
local testRunner = WowVision.testing.testRunner
local harness = WowVision._foreverFishingTestHarness
local ns = WowVision.foreverFishing
local Game, Settings = ns.Game, ns.Settings
local kinds = WowVision.graph.kinds

local function fontString(text, shown)
    return {
        GetText = function(self)
            return self.text
        end,
        IsVisible = function(self)
            return self.shown
        end,
        IsShown = function(self)
            return self.shown
        end,
        text = text,
        shown = shown ~= false,
    }
end

local function frame(fields)
    local new = fields or {}
    new.visible = new.visible ~= false
    new.enabled = new.enabled ~= false
    function new:IsVisible()
        return self.visible
    end
    function new:IsShown()
        return self.visible
    end
    if new.IsEnabled == nil then
        function new:IsEnabled()
            return self.enabled
        end
    end
    function new:GetText()
        return nil
    end
    function new:GetRegions() end
    function new:GetParent()
        return self.parent
    end
    function new:GetScript(name)
        return name == "OnClick" and self.click or nil
    end
    return new
end

local function button(text, fields)
    local new = frame(fields)
    new.label = fontString(text)
    return new
end

local function toggle(text, state, fields)
    local new = frame(fields)
    new.title = fontString(text)
    -- a compact page hides the On and Off
    new.state = fontString(state, false)
    return new
end

local function slider(text, value, low, high, step)
    local row = frame()
    row.label = fontString(text)
    row.value = fontString(value .. " percent")
    row.current = value
    row.slider = {
        GetMinMaxValues = function()
            return low, high
        end,
        GetValueStep = function()
            return step
        end,
        GetValue = function()
            return row.current
        end,
    }
    row.settingsAdjust = function(steps)
        row.current = math.max(low, math.min(high, row.current + steps * step))
        row.value.text = row.current .. " percent"
    end
    return row
end

local function menu(names, picked)
    local new = button(names[picked])
    new.options, new.menu = {}, {}
    for index, name in ipairs(names) do
        new.options[index] = { title = fontString(name), choice = {}, button = frame({ visible = false }) }
        new.options[index].button.click = function()
            new.label.text = name
        end
    end
    return new
end

local TEXTS = {
    ["settings.title"] = "Fishing Settings",
    ["settings.copy.on-1300"] = "On",
    ["settings.copy.off-ca79"] = "Off",
    ["settings.behavior"] = "Behavior",
    ["binding.escape"] = "Esc to cancel",
    ["settings.keybindings"] = "Keybindings",
    ["settings.show-chat"] = "Chat",
    ["settings.hide-blizzard-ui"] = "Hide Blizzard UI",
    ["settings.copy.game-sounds-7f6b"] = "Game Sounds",
    ["settings.copy.event-sounds-5e65"] = "Event Sounds",
}

local function withWindow(page, build, test)
    local saved = {}
    for _, name in ipairs({ "ForeverFishing", Settings.FRAME, Settings.BUG_FRAME }) do
        saved[name] = rawget(_G, name)
    end
    local savedLocalized = Game.localized
    Game.localized = function(key)
        return TEXTS[key]
    end
    local panel = frame()
    panel.activePage = page
    panel.pages = { { pageID = "general" }, { pageID = "fishing-view" }, { pageID = "interface" }, { pageID = "sounds" } }
    panel.tabs, panel.focusables = {}, {}
    for index, name in ipairs({ "General", "Fishing View", "Interface", "Sounds" }) do
        panel.tabs[index] = frame({ caption = fontString(name), parent = panel })
        table.insert(panel.focusables, panel.tabs[index])
    end
    panel.closeButton = button("", { parent = panel })
    table.insert(panel.focusables, button("Open Journal", { parent = panel }))
    table.insert(panel.focusables, panel.closeButton)
    table.insert(panel.focusables, button("Reset All Settings", { parent = panel }))
    local addon = {}
    build(panel, addon)
    rawset(_G, Settings.FRAME, panel)
    rawset(_G, "ForeverFishing", addon)
    local ok, err = pcall(test, panel, addon)
    for _, name in ipairs({ "ForeverFishing", Settings.FRAME, Settings.BUG_FRAME }) do
        rawset(_G, name, saved[name])
    end
    Game.localized = savedLocalized
    if not ok then
        error(err, 0)
    end
end

local function textOfPart(part)
    if type(part.text) == "function" then
        return part.text()
    end
    return part.text
end

-- What a node says, in the order of its parts, and the nodes by their label.
local function draw(render)
    local builder = WowVision.graph.Builder:new()
    render(builder)
    local said, byLabel = {}, {}
    local built = builder:build()
    -- nothing declared: the engine closes the screen
    for _, node in ipairs(built ~= nil and built.order or {}) do
        local words = {}
        for _, part in ipairs(node.vtable.announcements) do
            local text = textOfPart(part)
            if text ~= nil and text ~= "" then
                words[#words + 1] = text
            end
        end
        said[#said + 1] = table.concat(words, "|")
        byLabel[textOfPart(node.vtable.announcements[1])] = node.vtable
    end
    return said, byLabel
end

local function index(list, wanted)
    for position, value in ipairs(list) do
        if value == wanted then
            return position
        end
    end
    return nil
end

testRunner:addSuite("ForeverFishingSettings", {
    ["the module follows the settings window and what opens from it, with no key"] = function(t)
        local _, registered = harness.loadOther({ ForeverFishing = true })
        t:assertEqual(#registered.bindings, 1, "only the fishing window's key")
        local byName = {}
        for _, window in ipairs(registered.windows) do
            byName[window.name] = window
        end
        t:assertEqual(byName.foreverFishingSettings.frameName, "ForeverFishingSettings")
        t:assertNil(byName.foreverFishingSettings.graphScreen.captureClose, "Escape is the game's")
        t:assertEqual(byName.foreverFishingBugReport.frameName, "ForeverFishingBugReport")
        t:assertNotNil(byName.foreverFishingCapture)
        t:assertNotNil(byName["foreverFishingQuestion:all"])
    end,

    ["tabs, check boxes with their state, an unknown control, the foot with Close at the end"] = function(t)
        withWindow("general", function(panel)
            panel.autoOpenButton = toggle("Auto open", "On")
            panel.fasterRecastButton = toggle("Faster recast|cffffcc64*|r", "Off")
            panel.autoEquipGearButton = toggle("Auto gear", "On", { enabled = false })
            table.insert(panel.focusables, toggle("Brand new", "On", { settingsPage = "general" }))
            table.insert(panel.focusables, toggle("On another page", "On", { settingsPage = "sounds" }))
        end, function()
            local said = draw(Settings.render)
            t:assertEqual(said[1], "General|selected")
            t:assertEqual(said[2], "Fishing View")
            t:assertNotNil(index(said, "Auto open|Checked"))
            t:assertNotNil(index(said, "Faster recast|Unchecked"), "without the star drawn after it")
            t:assertNotNil(index(said, "Auto gear|Disabled|Checked"))
            t:assertNotNil(index(said, "Brand new|Checked"), "a control of a later version is still there")
            t:assertNil(index(said, "On another page|Checked"))
            t:assertNotNil(index(said, "Open Journal"))
            t:assertEqual(said[#said], "Close")
            t:assertEqual(said[#said - 1], "Reset All Settings")
        end)
    end,

    ["a key binding is one row: the name with its key, and Clear; the others only when they are unfolded"] = function(t)
        withWindow("general", function(panel)
            local function row(name, key)
                return {
                    title = fontString(name),
                    choose = button(key),
                    clear = button("Clear", { enabled = key ~= "Unassigned" }),
                }
            end
            panel.bindingRows = { fishing = row("Fishing Key", "F"), gear = row("Gear", "Unassigned") }
            panel.advancedBindingsButton = button("Advanced Bindings")
            panel.advancedBindingsExpanded = false
        end, function(panel)
            local said = draw(Settings.render)
            local at = index(said, "Fishing Key, F")
            t:assertNotNil(at)
            t:assertEqual(said[at + 1], "Clear")
            t:assertNotNil(index(said, "Advanced Bindings|Collapsed"))
            t:assertNil(index(said, "Gear, Unassigned"))
            panel.advancedBindingsExpanded = true
            said = draw(Settings.render)
            t:assertNotNil(index(said, "Advanced Bindings|Expanded"))
            at = index(said, "Gear, Unassigned")
            t:assertEqual(said[at + 1], "Clear|Disabled")
        end)
    end,

    ["a menu lists its choices and presses the real one; a disabled menu does not open"] = function(t)
        withWindow("fishing-view", function(panel)
            panel.chatModeButton = menu({ "Hidden", "Always", "Whispers" }, 3)
            local group = frame()
            group.options = {}
            for position, name in ipairs({ "Never", "While fishing" }) do
                group.options[position] = { button = button(name) }
                group.options[position].button.selected = position == 1
                group.options[position].button.click = function()
                    for other, option in ipairs(group.options) do
                        option.button.selected = other == position
                    end
                end
            end
            panel.hideBlizzardUIModeButton = group
        end, function(panel)
            local said, nodes = draw(Settings.render)
            t:assertNotNil(index(said, "Chat|Whispers"))
            t:assertNotNil(index(said, "Hide Blizzard UI|Never"))

            local savedHost, pushed, popped = WowVision.graphHost, nil, 0
            WowVision.graphHost = {
                focusedStack = function()
                    return {}
                end,
                push = function(_, _, config)
                    pushed = config
                end,
                pop = function()
                    popped = popped + 1
                end,
            }
            local ok, err = pcall(function()
                nodes["Chat"].onActivate()
                local choices, byName = draw(pushed.render)
                t:assertEqual(#choices, 3)
                t:assertEqual(choices[3], "Whispers|Selected")
                byName["Always"].onActivate()
                t:assertEqual(panel.chatModeButton.label.text, "Always")
                t:assertEqual(popped, 1)

                nodes["Hide Blizzard UI"].onActivate()
                local _, modes = draw(pushed.render)
                modes["While fishing"].onActivate()
                t:assertTrue(panel.hideBlizzardUIModeButton.options[2].button.selected)

                pushed = nil
                panel.chatModeButton.enabled = false
                local savedSpeak, spoken = Game.speak, nil
                Game.speak = function(text)
                    spoken = text
                end
                nodes["Chat"].onActivate()
                Game.speak = savedSpeak
                t:assertNil(pushed)
                t:assertEqual(spoken, "Disabled")
            end)
            WowVision.graphHost = savedHost
            if not ok then
                error(err, 0)
            end
        end)
    end,

    ["a slider moves by its own steps, takes a typed value, and stays put while it cannot be changed"] = function(t)
        withWindow("sounds", function(panel)
            panel.masterVolumeRow = slider("Master volume", 50, 0, 100, 1)
            panel.voiceVolumeRow = slider("Voice volume", 50, 0, 100, 10)
        end, function(panel)
            local said, nodes = draw(Settings.render)
            t:assertNotNil(index(said, "Master volume|50 percent"))
            local master, voice = nodes["Master volume"], nodes["Voice volume"]
            master.onAdjust(1, false)
            t:assertEqual(panel.masterVolumeRow.current, 51)
            master.onAdjust(-1, true)
            t:assertEqual(panel.masterVolumeRow.current, 41, "a large step is a tenth of the range")
            voice.onAdjust(1, false)
            t:assertEqual(panel.voiceVolumeRow.current, 60)
            voice.onAdjust(1, true)
            t:assertEqual(panel.voiceVolumeRow.current, 70)
            for _ = 1, 9 do
                voice.onAdjust(1, false)
            end
            t:assertEqual(panel.voiceVolumeRow.current, 100)

            local savedHost, entry = WowVision.graphHost, nil
            WowVision.graphHost = {
                openTextEntry = function(_, config)
                    entry = config
                end,
            }
            voice.onActivate()
            WowVision.graphHost = savedHost
            local savedSpeak = WowVision.speak
            WowVision.speak = function() end
            entry.onCommit("33")
            WowVision.speak = savedSpeak
            t:assertEqual(panel.voiceVolumeRow.current, 30, "the nearest step")

            panel.masterVolumeRow.canAdjust = function()
                return false
            end
            t:assertNotNil(index((draw(Settings.render)), "Master volume|41 percent|Disabled"))
            master.onAdjust(1, false)
            t:assertEqual(panel.masterVolumeRow.current, 41)
        end)
    end,

    ["an event sound is one row: the sound, Repeat, Play"] = function(t)
        withWindow("sounds", function(panel)
            panel.soundOptions = {
                {
                    key = "fullBagsSound",
                    title = "Full Bags Sound",
                    button = menu({ "Off", "Ping" }, 2),
                    loopButton = toggle("Repeat", "Off"),
                    playButton = button("Play"),
                },
            }
        end, function()
            local said = draw(Settings.render)
            local at = index(said, "Full Bags Sound|Ping")
            t:assertNotNil(at)
            t:assertEqual(said[at + 1], "Repeat|Unchecked")
            t:assertEqual(said[at + 2], "Play")
        end)
    end,

    ["the reset question: its buttons, Escape cancels, erasing everything is a window of its own"] = function(t)
        withWindow("general", function(_, addon)
            local shield = frame({ keyboard = true })
            function shield:IsKeyboardEnabled()
                return self.keyboard
            end
            function shield:EnableKeyboard(on)
                self.keyboard = on
            end
            shield.title, shield.message = fontString("Reset Forever Fishing"), fontString("Erases it all.", false)
            shield.cancel = button("Cancel")
            shield.cancel.click = function()
                shield.visible = false
            end
            shield.dismiss = shield.cancel
            shield.actions = { button("Reset Settings"), shield.cancel }
            addon.fishingResetConfirmation = shield
        end, function(_, addon)
            local shield = addon.fishingResetConfirmation
            t:assertEqual(Settings.question(), "settings")
            local config = Settings.questionConfig("settings")
            local said = draw(config.render)
            t:assertEqual(table.concat(said, ", "), "Reset Forever Fishing, Reset Settings, Cancel")
            t:assertFalse(shield.keyboard, "it would swallow every key")
            shield.allData, shield.message.shown, shield.title.text = true, true, "Clear all data?"
            t:assertEqual(Settings.question(), "all")
            t:assertEqual(#draw(config.render), 0, "the first question is over")
            t:assertEqual(draw(Settings.questionConfig("all").render)[1], "Clear all data? Erases it all.")
            config.onRequestClose()
            t:assertNil(Settings.question())
        end)
    end,

    ["assigning a key reads what Forever Fishing asks, and the key to confirm a replacement"] = function(t)
        withWindow("general", function(_, addon)
            addon.capture = frame({ visible = false })
            addon.captureTitle = fontString("Gear")
            addon.captureInstruction = fontString("Press a key")
            addon.captureScope = fontString("")
            addon.captureDetail = fontString("")
            addon.captureConfirm = button("Replace binding", { visible = false })
            addon.captureEscape = fontString("Esc to cancel")
        end, function(_, addon)
            t:assertFalse(Settings.capturing())
            addon.capture.visible = true
            t:assertTrue(Settings.capturing())
            t:assertEqual(draw(Settings.captureConfig().render)[1], "Gear. Press a key. Esc to cancel")
            addon.captureDetail.text = "F is assigned to Lure."
            addon.captureCanConfirm, addon.captureConfirm.visible = true, true
            t:assertTrue(Settings.captureText():find("Press Enter: Replace binding", 1, true) ~= nil)
            addon.captureGamepadMode = true
            addon.captureConfirm.label.text = "|A:pad:19:19|a \194\183 Replace binding"
            addon.captureEscape.text = "|A:pad:19:19|a or Esc to cancel"
            local text = Settings.captureText()
            t:assertTrue(text:find("Press Enter: Replace binding. Esc to cancel", 1, true) ~= nil, "no pictures in it")
        end)
    end,

    ["the bug report: its text, and what to press is said with the copy button"] = function(t)
        withWindow("general", function() end, function()
            local panel = frame()
            panel.copyStatus = fontString("")
            local title = fontString("Report a Bug")
            function panel:GetRegions()
                return title, self.copyStatus, { IsVisible = function() end }
            end
            panel.copyButton, panel.openButton = button("Copy Report"), button("Get Link")
            panel.closeButton = button(nil)
            rawset(_G, Settings.BUG_FRAME, panel)
            t:assertEqual(table.concat(draw(Settings.renderBugReport), ", "), "Report a Bug, Copy Report, Get Link, Close")
            panel.copyStatus.text = "Press Ctrl+C"
            t:assertEqual(draw(Settings.renderBugReport)[2], "Copy Report|Press Ctrl+C")
        end)
    end,

    ["a reset of Forever Fishing's settings does not bring the splash sound's silence back"] = function(t)
        withWindow("general", function(_, addon)
            addon.db = { soundFocus = true, uiSchemaVersion = 9 }
        end, function(_, addon)
            local savedNotify, savedCombat, savedHandled = Game.notify, Game.inCombat, ns.module.settings.splashFocusHandled
            local refreshed = 0
            function addon:RefreshSoundSettings()
                refreshed = refreshed + 1
            end
            Game.notify = function() end
            Game.inCombat = function()
                return false
            end
            ns.module.settings.splashFocusHandled = "9"
            ns.onSettingsReset()
            local after = addon.db.soundFocus
            -- refused in a fight: nothing was reset
            addon.db.soundFocus = true
            Game.inCombat = function()
                return true
            end
            ns.onSettingsReset()
            local inFight = addon.db.soundFocus
            -- everything erased: the new data only comes with the next login
            addon.dataResetPendingReload = true
            ns.onSettingsReset()
            local handled = ns.module.settings.splashFocusHandled
            Game.notify, Game.inCombat = savedNotify, savedCombat
            ns.module.settings.splashFocusHandled = savedHandled
            t:assertEqual(after, false)
            t:assertEqual(refreshed, 1, "the open window shows it")
            t:assertEqual(inFight, true)
            t:assertEqual(handled, "", "looked at again at the next login")
        end)
    end,
})
