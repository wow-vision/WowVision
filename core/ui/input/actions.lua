-- Action strategies for the input activator: each entry is a pair of functions
-- configuring and clearing one pooled secure frame. What happens on a keypress
-- is decided entirely by the action spec the requester passes -- keymaps (the
-- named, user-rebindable bindings) never own behavior.
--
-- A spec is a plain table: { binding = "leftClick", type = "Click", ... } plus
-- whatever fields its action type needs. emulatedKey may be set per spec; when
-- absent the keymap's default applies (leftClick defaults to LeftButton).
local actions = WowVision.Registry:new()
WowVision.inputActions = actions

-- Secure click-through to a protected Blizzard frame: the emulated mouse
-- button is passed through, so Enter on a proxy node is a true left click.
-- target may be a function resolved at engage time -- scroll adapters bind
-- rows whose frames only exist after scrolling them into view.
-- spec: { target = frame|function }
actions:register("Click", {
    configure = function(frame, spec, emulatedKey)
        local target = spec.target
        if type(target) == "function" then
            target = target()
        end
        frame:SetAttribute("type", "click")
        frame:SetAttribute("clickbutton", target)
        frame:SetAttribute("button", emulatedKey)
    end,
    clear = function(frame, spec)
        frame:SetAttribute("clickbutton", nil)
        frame:SetAttribute("button", nil)
    end,
})

-- Insecure Lua callback, with the speech-interrupt and TTS-delay handling the
-- old Function binding type carried.
-- spec: { func = function, interruptSpeech = bool?, delay = seconds? }
actions:register("Function", {
    configure = function(frame, spec, emulatedKey)
        local func = spec.func
        local delay = spec.delay
        if delay == nil then
            delay = WowVision.consts.UI_DELAY or 0
        end
        if delay > 0 then
            local inner = func
            if spec.interruptSpeech then
                func = function()
                    WowVision.base.speech:stop()
                    C_Timer.After(delay, inner)
                end
            else
                func = function()
                    C_Timer.After(delay, inner)
                end
            end
        elseif spec.interruptSpeech then
            local inner = func
            func = function()
                WowVision.base.speech:stop()
                inner()
            end
        end
        frame.func = func
        frame:SetAttribute("type", "macro")
        frame:SetAttribute("macrotext", "/run " .. frame:GetName() .. ".func()")
    end,
    clear = function(frame, spec)
        frame.func = nil
        frame:SetAttribute("macrotext", nil)
    end,
})

-- Secure unit targeting.
-- spec: { unit = unitId }
actions:register("Target", {
    configure = function(frame, spec, emulatedKey)
        frame:SetAttribute("type", "target")
        frame:SetAttribute("unit", spec.unit)
    end,
    clear = function(frame, spec)
        frame:SetAttribute("unit", nil)
    end,
})

-- A game key binding command (a Bindings.xml name such as
-- "TOGGLECOLLECTIONSTOYBOX"), run as if its own key were pressed: the
-- binding's code runs secure, where calling it from the addon would taint
-- everything it touches. The input binds straight to the command; the pooled
-- frame only owns the override, which its release clears.
-- spec: { command = bindingName }
actions:register("Command", {
    configure = function(frame, spec, emulatedKey) end,
    clear = function(frame, spec) end,
    bind = function(frame, spec, input)
        SetOverrideBinding(frame, true, input, spec.command)
    end,
})

-- The game's secure raid target action, for when the menu row that sets a
-- marker cannot (see dropdownMenu.lua). Marker 0 clears; any other toggles,
-- as the row does.
-- spec: { marker = 0 to 8, unit = token, after = function? }
actions:register("RaidTarget", {
    configure = function(frame, spec, emulatedKey)
        frame:SetAttribute("type", "raidtarget")
        frame:SetAttribute("marker", spec.marker)
        frame:SetAttribute("action", spec.marker == 0 and "clear" or "toggle")
        frame:SetAttribute("unit", spec.unit)
        frame:SetAttribute("button", emulatedKey)
        frame:SetScript("PostClick", spec.after)
    end,
    clear = function(frame, spec)
        frame:SetAttribute("marker", nil)
        frame:SetAttribute("action", nil)
        frame:SetAttribute("unit", nil)
        frame:SetAttribute("button", nil)
        frame:SetScript("PostClick", nil)
    end,
})

-- A spell cast by its id, through the game's secure spell action.
-- spec: { spell = spellID }
actions:register("Spell", {
    configure = function(frame, spec, emulatedKey)
        frame:SetAttribute("type", "spell")
        frame:SetAttribute("spell", spec.spell)
    end,
    clear = function(frame, spec)
        frame:SetAttribute("spell", nil)
    end,
})

-- The game's secure action that puts a totem in a slot of the shaman totem bar (SetMultiCastSpell, which the
-- game's own flyout calls): action is the slot's action id, spell the totem's spell id, 0 to empty the slot.
-- spec: { action = actionID, spell = spellID }
actions:register("MultiSpell", {
    configure = function(frame, spec, emulatedKey)
        frame:SetAttribute("type", "multispell")
        frame:SetAttribute("action", spec.action)
        frame:SetAttribute("spell", spec.spell)
    end,
    clear = function(frame, spec)
        frame:SetAttribute("action", nil)
        frame:SetAttribute("spell", nil)
    end,
})

-- Raw macro text.
-- spec: { script = macrotext }
actions:register("Script", {
    configure = function(frame, spec, emulatedKey)
        frame:SetAttribute("type", "macro")
        frame:SetAttribute("macrotext", spec.script)
    end,
    clear = function(frame, spec)
        frame:SetAttribute("macrotext", nil)
    end,
})
