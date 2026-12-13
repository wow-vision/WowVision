-- Group invitations: /wv accept (popups.acceptInvite) on the plain invitation
-- popup, on the leader's confirmation of a suggested invitation or a request
-- to join, and on the invitation that asks for a role (LFGInvitePopup), and the
-- role popup screen's render on the invitation (title, warning, roles,
-- buttons). Also the popups window's render of a dialog's parts beside its
-- text and buttons (sub text, item, money, money input, extra and close
-- button). The harness in tools/headless-tests.lua loads popups.lua and
-- RolePoll.lua against a stand-in window module and hands over what they
-- registered.

local testRunner = WowVision.testing.testRunner
local harness = WowVision._popupsTestHarness
local popups = harness.popups

local function fakeButton(options)
    options = options or {}
    local button = {
        shown = options.shown ~= false,
        enabled = options.enabled ~= false,
        checked = options.checked or false,
        text = options.text,
        clicks = 0,
    }
    function button:IsShown()
        return self.shown
    end
    function button:IsEnabled()
        return self.enabled
    end
    function button:GetChecked()
        return self.checked
    end
    function button:GetText()
        return self.text
    end
    function button:Click()
        self.clicks = self.clicks + 1
    end
    return button
end

local function fakeFontString(text, shown)
    return {
        GetObjectType = function()
            return "FontString"
        end,
        GetText = function()
            return text
        end,
        IsShown = function()
            return shown ~= false
        end,
    }
end

-- A frame part of a dialog: shown unless said otherwise, with the given fields.
local function fakePart(fields, shown)
    local part = fields or {}
    function part:IsShown()
        return shown ~= false
    end
    return part
end

-- An edit box of the money input: its text, and the scripts set on it.
local function fakeEditBox(text)
    local editBox = fakePart({ scripts = {}, focused = false })
    function editBox:GetText()
        return text
    end
    function editBox:SetScript(name, func)
        self.scripts[name] = func
    end
    function editBox:SetFocus()
        self.focused = true
    end
    return editBox
end

-- The game's globals for one test: static popup dialogs (each { which,
-- buttons, parts = the dialog frame's other fields }), the game's dialog
-- definitions (game.dialogInfo), the invite popup with its role buttons, and
-- notify recorded.
-- Returns the spoken lines and a restore function. The restore also runs
-- after a test that throws (see the suite's wrapper at the end), so a failing
-- test never leaves the stand-ins for later suites.
local GLOBALS = {
    "StaticPopup_ForEachShownDialog",
    "StaticPopupDialogs",
    "C_CurrencyInfo",
    "LFGInvitePopup",
    "LFGInvitePopupText",
    "LFGInvitePopupAcceptButton",
    "LFGInvitePopupDeclineButton",
    "LFGInvitePopupCloseButton",
    "LFGInvitePopupRoleButtonTank",
    "LFGInvitePopupRoleButtonHealer",
    "LFGInvitePopupRoleButtonDPS",
}

local activeRestore = nil

local function installGame(game)
    local saved = {}
    for _, name in ipairs(GLOBALS) do
        saved[name] = _G[name]
        _G[name] = nil
    end
    local savedNotify = WowVision.notify
    local spoken = {}
    WowVision.notify = function(_, text)
        table.insert(spoken, text)
    end

    -- As in the game, the shown special popups (the role invitation) are in
    -- the same list as the static dialogs, without a `which`.
    local dialogs = game.dialogs or {}
    local invite = game.invite
    _G.StaticPopupDialogs = game.dialogInfo
    _G.C_CurrencyInfo = {
        GetCoinText = function(copper)
            return copper .. " copper"
        end,
    }
    _G.StaticPopup_ForEachShownDialog = function(func)
        for _, dialog in ipairs(dialogs) do
            local frame = {
                which = dialog.which,
                GetButtons = function()
                    return dialog.buttons
                end,
            }
            for key, part in pairs(dialog.parts or {}) do
                frame[key] = part
            end
            func(frame)
        end
        if invite ~= nil and invite.shown ~= false then
            func(_G.LFGInvitePopup)
        end
    end

    if invite ~= nil then
        -- The queue warning is an ARTWORK font string too, ahead of the
        -- title in region order: the title must come from its name.
        local warningString = invite.warning ~= nil and fakeFontString(invite.warning, invite.warningShown) or nil
        local regions = { warningString or fakeFontString("not the title") }
        _G.LFGInvitePopupText = fakeFontString(invite.title)
        _G.LFGInvitePopup = {
            special = true,
            GetName = function()
                return "LFGInvitePopup"
            end,
            QueueWarningText = warningString,
            IsShown = function()
                return invite.shown ~= false
            end,
            GetRegions = function()
                return unpack(regions)
            end,
        }
        _G.LFGInvitePopupAcceptButton = invite.accept
        _G.LFGInvitePopupDeclineButton = invite.decline
        for key, checkButton in pairs(invite.roles or {}) do
            _G["LFGInvitePopupRoleButton" .. key] = { checkButton = checkButton }
        end
    end

    local function restore()
        if activeRestore ~= restore then
            return
        end
        activeRestore = nil
        for _, name in ipairs(GLOBALS) do
            _G[name] = saved[name]
        end
        WowVision.notify = savedNotify
    end
    activeRestore = restore
    return spoken, restore
end

-- A builder that records the render: contexts, stops, item labels and the items' nodes.
local function recordingBuilder()
    local record = { contexts = {}, stops = {}, labels = {}, vtables = {} }
    local builder = {}
    function builder:pushContext(key, label)
        table.insert(record.contexts, { key = key, label = label })
    end
    function builder:popContext() end
    function builder:beginStop(key)
        table.insert(record.stops, key or "?")
    end
    function builder:addItem(_, vtable)
        local label = vtable.announcements[1].text
        if type(label) == "function" then
            label = label()
        end
        table.insert(record.labels, label)
        table.insert(record.vtables, vtable)
    end
    return builder, record
end

local tests = {
    ["accept clicks the plain invitation popup's first shown button"] = function(t)
        local hidden, accept = fakeButton({ shown = false }), fakeButton()
        local spoken, restore = installGame({
            dialogs = { { which = "PARTY_INVITE", buttons = { hidden, accept, fakeButton() } } },
        })
        local ok = popups.acceptInvite()
        restore()
        t:assertTrue(ok)
        t:assertEqual(accept.clicks, 1)
        t:assertEqual(hidden.clicks, 0)
        t:assertEqual(spoken[1], "Group invitation accepted")
    end,

    ["accept takes a suggested invitation or a request to join (the leader's confirmation)"] = function(t)
        local accept, decline = fakeButton(), fakeButton()
        local spoken, restore = installGame({
            dialogs = { { which = "GROUP_INVITE_CONFIRMATION", buttons = { accept, decline } } },
        })
        local ok = popups.acceptInvite()
        restore()
        t:assertTrue(ok)
        t:assertEqual(accept.clicks, 1)
        t:assertEqual(decline.clicks, 0)
        t:assertEqual(spoken[1], "Group invitation accepted")
    end,

    ["accept prefers the player's own invitation over a confirmation listed first"] = function(t)
        local confirm, own = fakeButton(), fakeButton()
        local _, restore = installGame({
            dialogs = {
                { which = "GROUP_INVITE_CONFIRMATION", buttons = { confirm } },
                { which = "PARTY_INVITE", buttons = { own } },
            },
        })
        local ok = popups.acceptInvite()
        restore()
        t:assertTrue(ok)
        t:assertEqual(own.clicks, 1)
        t:assertEqual(confirm.clicks, 0)
    end,

    ["accept takes the role invitation when a role is checked"] = function(t)
        local accept = fakeButton()
        local spoken, restore = installGame({ invite = { title = "Ann invites you", accept = accept } })
        local ok = popups.acceptInvite()
        restore()
        t:assertTrue(ok)
        t:assertEqual(accept.clicks, 1)
        t:assertEqual(spoken[1], "Group invitation accepted")
    end,

    ["accept on the role invitation without a checked role asks for one"] = function(t)
        local accept = fakeButton({ enabled = false })
        local spoken, restore = installGame({ invite = { title = "Ann invites you", accept = accept } })
        local ok = popups.acceptInvite()
        restore()
        t:assertFalse(ok)
        t:assertEqual(accept.clicks, 0)
        t:assertEqual(spoken[1], "Choose a role first")
    end,

    ["accept takes the plain invitation when the role invitation is listed too"] = function(t)
        local plain, roleAccept = fakeButton(), fakeButton()
        local spoken, restore = installGame({
            dialogs = { { which = "PARTY_INVITE", buttons = { plain } } },
            invite = { title = "Ann invites you", accept = roleAccept },
        })
        local ok = popups.acceptInvite()
        restore()
        t:assertTrue(ok)
        t:assertEqual(plain.clicks, 1)
        t:assertEqual(roleAccept.clicks, 0)
        t:assertEqual(spoken[1], "Group invitation accepted")
    end,

    ["the popups window leaves the special role invitation to its own window"] = function(t)
        local popupsWindow = harness.windows.popups
        local _, restore = installGame({ invite = { title = "Ann invites you", accept = fakeButton() } })
        local open = popupsWindow.isOpen(popupsWindow)
        local builder, record = recordingBuilder()
        popupsWindow.graphScreen.render(builder)
        restore()
        t:assertFalse(open)
        t:assertNil(record.contexts[1])
    end,

    ["the popups window still opens for a static dialog next to the role invitation"] = function(t)
        local popupsWindow = harness.windows.popups
        local _, restore = installGame({
            dialogs = { { which = "CONFIRM_LEAVE", buttons = {} } },
            invite = { title = "Ann invites you", accept = fakeButton() },
        })
        local open = popupsWindow.isOpen(popupsWindow)
        local builder, record = recordingBuilder()
        popupsWindow.graphScreen.render(builder)
        restore()
        t:assertTrue(open)
        t:assertEqual(#record.contexts, 1)
        t:assertEqual(record.contexts[1].key, "popup:CONFIRM_LEAVE")
    end,

    ["a dialog's money is a stop after its text (the cost of resetting talents)"] = function(t)
        local popupsWindow = harness.windows.popups
        local _, restore = installGame({
            dialogs = {
                {
                    which = "CONFIRM_TALENT_WIPE",
                    buttons = { fakeButton({ text = "Accept" }), fakeButton({ text = "Cancel" }) },
                    parts = {
                        text = fakeFontString("Do you want to unlearn all of your talents?"),
                        ConfirmText = fakeFontString(""),
                        SubText = fakeFontString("stale sub text", false),
                        ItemFrame = fakePart({ Text = fakeFontString("stale item") }, false),
                        MoneyFrame = fakePart({ staticMoney = 10000 }),
                        MoneyInputFrame = fakePart({ gold = fakeEditBox("7") }, false),
                        Dropdown = fakePart({}, false),
                        ExtraButton = fakeButton({ shown = false, text = "stale" }),
                        CloseButton = fakeButton({ shown = false }),
                    },
                },
            },
        })
        local builder, record = recordingBuilder()
        popupsWindow.graphScreen.render(builder)
        restore()
        t:assertEqual(record.labels[1], "Do you want to unlearn all of your talents?")
        t:assertEqual(record.labels[2], "10000 copper")
        t:assertEqual(record.labels[3], "Accept")
        t:assertEqual(record.labels[4], "Cancel")
        t:assertNil(record.labels[5])
        t:assertEqual(record.stops[2], "popup:CONFIRM_TALENT_WIPE:money")
    end,

    ["a dialog's parts are stops in the game's order: sub text, item, money input, buttons, extra, close"] = function(t)
        local popupsWindow = harness.windows.popups
        local gold, silver, copper = fakeEditBox("5"), fakeEditBox("50"), fakeEditBox("")
        local _, restore = installGame({
            dialogInfo = { TEST_PARTS = {} },
            dialogs = {
                {
                    which = "TEST_PARTS",
                    buttons = { fakeButton({ text = "Accept" }) },
                    parts = {
                        text = fakeFontString("Amount to deposit:"),
                        ConfirmText = fakeFontString('Type "DELETE" into the field to confirm.'),
                        SubText = fakeFontString("This cannot be undone."),
                        ItemFrame = fakePart({
                            Text = fakeFontString("Runecloth"),
                            Item = { Count = fakeFontString("20") },
                            link = "item:14047",
                        }),
                        MoneyFrame = fakePart({ staticMoney = 1 }, false),
                        MoneyInputFrame = fakePart({ gold = gold, silver = silver, copper = copper }),
                        ExtraButton = fakeButton({ text = "Open Invite Manager" }),
                        CloseButton = fakeButton(),
                    },
                },
            },
        })
        local builder, record = recordingBuilder()
        popupsWindow.graphScreen.render(builder)
        local linked = nil
        record.vtables[4].tooltip.populate({
            SetHyperlink = function(_, link)
                linked = link
            end,
        })
        restore()
        t:assertEqual(record.labels[1], "Amount to deposit:")
        t:assertEqual(record.labels[2], 'Type "DELETE" into the field to confirm.')
        t:assertEqual(record.labels[3], "This cannot be undone.")
        t:assertEqual(record.labels[4], "Runecloth x 20")
        t:assertEqual(record.labels[5], "Gold")
        t:assertEqual(record.labels[6], "Silver")
        t:assertEqual(record.labels[7], "Copper")
        t:assertEqual(record.labels[8], "Accept")
        t:assertEqual(record.labels[9], "Open Invite Manager")
        t:assertEqual(record.labels[10], "Close")
        t:assertNil(record.labels[11])
        t:assertEqual(record.stops[3], "popup:TEST_PARTS:subText")
        t:assertEqual(record.stops[4], "popup:TEST_PARTS:item")
        t:assertEqual(record.stops[5], "popup:TEST_PARTS:moneyInput:gold")
        t:assertEqual(record.stops[7], "popup:TEST_PARTS:moneyInput:copper")
        t:assertEqual(linked, "item:14047")
        -- Tab in a money box is WowVision's: it leaves the box for the next stop.
        t:assertTrue(gold.scripts.OnTabPressed ~= nil)
        t:assertTrue(copper.scripts.OnTabPressed ~= nil)
    end,

    ["a dialog that puts its item above the sub text reads them in that order"] = function(t)
        local popupsWindow = harness.windows.popups
        local _, restore = installGame({
            dialogInfo = { TEST_ITEM_FIRST = { itemFrameAboveSubtext = true } },
            dialogs = {
                {
                    which = "TEST_ITEM_FIRST",
                    buttons = {},
                    parts = {
                        text = fakeFontString("Purchase this item?"),
                        SubText = fakeFontString("It cannot be refunded."),
                        ItemFrame = fakePart({ Text = fakeFontString("Runecloth"), Item = { Count = fakeFontString("20", false) } }),
                    },
                },
            },
        })
        local builder, record = recordingBuilder()
        popupsWindow.graphScreen.render(builder)
        restore()
        t:assertEqual(record.labels[2], "Runecloth")
        t:assertEqual(record.labels[3], "It cannot be refunded.")
        t:assertNil(record.vtables[2].tooltip)
    end,

    ["accept without an invitation says so"] = function(t)
        local accept = fakeButton()
        local spoken, restore = installGame({
            dialogs = { { which = "CONFIRM_LEAVE", buttons = { fakeButton() } } },
            invite = { title = "Ann invites you", accept = accept, shown = false },
        })
        local ok = popups.acceptInvite()
        restore()
        t:assertFalse(ok)
        t:assertEqual(accept.clicks, 0)
        t:assertEqual(spoken[1], "No group invitation")
    end,

    ["the invitation screen: title without markup, warning, playable roles, buttons"] = function(t)
        local _, restore = installGame({
            invite = {
                title = "|A:QuestSharing-QuestLog-Replay:19:16|aAnn invites you to a group.",
                warning = "Accepting this invitation will remove you from all queues.",
                accept = fakeButton({ text = "Accept" }),
                decline = fakeButton({ text = "Decline" }),
                roles = {
                    Tank = fakeButton({ shown = false }),
                    Healer = fakeButton(),
                    DPS = fakeButton({ checked = true }),
                },
            },
        })
        local builder, record = recordingBuilder()
        harness.windows.LFGInvitePopup.graphScreen.render(builder)
        restore()
        t:assertEqual(record.contexts[1].label, "Ann invites you to a group.")
        t:assertEqual(record.stops[1], "warning")
        t:assertEqual(record.labels[1], "Accepting this invitation will remove you from all queues.")
        t:assertEqual(record.labels[2], "Healer")
        t:assertEqual(record.labels[3], "Damage Dealer")
        t:assertEqual(record.labels[4], "Accept")
        t:assertEqual(record.labels[5], "Decline")
        t:assertNil(record.labels[6])
    end,

    ["an empty warning is left out (the game shows the line with no text)"] = function(t)
        local _, restore = installGame({
            invite = {
                title = "Ann invites you to a group.",
                warning = "",
                accept = fakeButton({ text = "Accept" }),
                roles = { Healer = fakeButton() },
            },
        })
        local builder, record = recordingBuilder()
        harness.windows.LFGInvitePopup.graphScreen.render(builder)
        restore()
        t:assertEqual(record.stops[1], "roles")
        t:assertEqual(record.labels[1], "Healer")
    end,
}

-- Each test restores the game's globals even when it throws.
for name, test in pairs(tests) do
    tests[name] = function(t)
        local ok, err = pcall(test, t)
        if activeRestore ~= nil then
            activeRestore()
        end
        if not ok then
            error(err, 0)
        end
    end
end

testRunner:addSuite("GroupInvite", tests)
