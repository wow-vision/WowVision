local module = WowVision.base.windows:createModule("lfg")
local L = module.L
module:setLabel(L["Looking for Group"])

local graph = WowVision.graph
local nodes = graph.nodes
local ControlId = graph.ControlId
local kinds = graph.kinds

-- The TBC anniversary LFG tool: the listing tab (category or activity
-- selection, roles, comment, post) and the browse tab (filters, results
-- with data-first labels from the LFG list API, contact buttons).
--
-- WoW: Forever runs a newer build of the same Blizzard addon. Its client
-- folder replaces module.renderTabBar (side tabs instead of the bottom
-- ones), fills module.renderListingOptions (the controls only that build
-- has) and registers a third tab body with module.addTab
-- (camelot/lfg.lua).

module.tabs = {}

-- Register a tab body: render(builder) runs while that tab is selected.
function module.addTab(tabIndex, render)
    module.tabs[tabIndex] = render
end

-- Listing controls a client adds after the comment box; none here.
function module.renderListingOptions(builder) end

local function findCheckButton(parent)
    local children = { parent:GetChildren() }
    for _, child in ipairs(children) do
        if child:GetObjectType() == "CheckButton" then
            return child
        end
    end
end

local function findEditBox(parent)
    local children = { parent:GetChildren() }
    for _, child in ipairs(children) do
        if child:GetObjectType() == "EditBox" then
            return child
        end
    end
end

-- A list row's own table. Tree lists (the listing's activities, Forever's
-- browse results) hold tree nodes wrapping that table; flat lists (TBC's
-- browse results) hold the tables themselves. Browse rows are { resultID }
-- or, on WoW: Forever, the header { dividerType } of the collapsible solo
-- and group sections.
local function rowData(data)
    if type(data) == "table" and data.GetData ~= nil then
        return data:GetData()
    end
    return data
end

local function renderLockedView(builder)
    builder:beginStop("locked")
    builder:addItem(
        ControlId.structural("locked"),
        nodes.text({
            label = function()
                local text = ""
                for _, region in ipairs({ LFGListingFrameLockedView:GetRegions() }) do
                    if region:GetObjectType() == "FontString" and region:IsShown() then
                        local str = region:GetText()
                        if str ~= nil and str ~= "" then
                            if text ~= "" then
                                text = text .. " "
                            end
                            text = text .. str
                        end
                    end
                end
                return text
            end,
        })
    )
end

local function renderCategoryList(builder)
    builder:beginStop("categories")
    builder:pushContext("categories", L["Categories"])
    local emitted = 0
    for _, child in ipairs({ LFGListingFrameCategoryView:GetChildren() }) do
        if child:IsShown() and child:GetObjectType() == "Button" then
            builder:addItem(ControlId.forObject(child), nodes.proxyButton({ target = child }))
            emitted = emitted + 1
        end
    end
    if emitted == 0 then
        builder:addItem(ControlId.structural("categoriesEmpty"), nodes.text({ label = L["Empty"] }))
    end
    builder:popContext()
end

local function activityName(data)
    if data ~= nil and data.GetData ~= nil then
        local ok, inner = pcall(data.GetData, data)
        if ok and inner ~= nil and inner.name ~= nil then
            return inner.name
        end
    end
    if type(data) == "table" and data.name ~= nil then
        return data.name
    end
    return nil
end

-- An activity's suggested levels as the row shows them; nil for a group
-- and for an activity without levels.
local function activityLevels(row)
    if row == nil or row.activityID == nil then
        return nil
    end
    local minLevel, maxLevel = row.minLevel or 0, row.maxLevel or 0
    if minLevel == maxLevel or maxLevel == 0 then
        if minLevel == 0 then
            return nil
        end
        return format(LFD_LEVEL_FORMAT_SINGLE, minLevel)
    end
    return format(LFD_LEVEL_FORMAT_RANGE, minLevel, maxLevel)
end

-- The activity list is a tree: activities sit under activity groups
-- (dungeons, raids, ...). With several groups each folds; a group without
-- an activity at the player's level starts folded. A group's check box
-- selects its whole group; folding is its context menu's Expand/Collapse.
local function renderActivityList(builder)
    builder:beginStop("activities")
    nodes.scrollBoxList(builder, {
        scrollBox = LFGListingFrameActivityViewScrollBox,
        key = "activities",
        label = L["Activities"],
        id = function(data, index)
            local name = activityName(data)
            if name ~= nil then
                return ControlId.structural("activity:" .. name)
            end
            return ControlId.structural("activity:" .. index)
        end,
        button = function(rowFrame)
            return findCheckButton(rowFrame) or rowFrame
        end,
        row = function(data, index, helpers)
            local row = rowData(data)
            local isGroup = row ~= nil and row.activityGroupID ~= nil and row.activityID == nil
            local foldable = isGroup and row.showExpandCollapseButton and data.IsCollapsed ~= nil
            local expandButton = function()
                local check = helpers.target()
                local rowFrame = check ~= nil and check:GetParent() or nil
                return rowFrame ~= nil and rowFrame.ExpandOrCollapseButton or nil
            end
            return {
                controlType = graph.controlTypes.toggle,
                announcements = {
                    {
                        text = function()
                            return activityName(data)
                        end,
                        kind = kinds.label,
                    },
                    {
                        text = function()
                            return activityLevels(row)
                        end,
                        kind = kinds.value,
                    },
                    {
                        text = function()
                            local check = helpers.target()
                            if check ~= nil and check.GetChecked ~= nil then
                                return check:GetChecked() and L["Checked"] or L["Unchecked"]
                            end
                            return nil
                        end,
                        kind = kinds.value,
                        live = "focus",
                    },
                    {
                        text = function()
                            if foldable then
                                return data:IsCollapsed() and L["Collapsed"] or L["Expanded"]
                            end
                            return nil
                        end,
                        kind = kinds.value,
                        live = "focus",
                    },
                },
                bindings = {
                    { binding = "leftClick", type = "Click", emulatedKey = "LeftButton", target = helpers.target },
                },
                contextActions = foldable and function(add)
                    add({ label = L["Expand/Collapse"], click = { emulatedKey = "LeftButton", target = expandButton } })
                end or nil,
                onFocus = helpers.onFocus,
                onFocusTick = helpers.onFocusTick,
                onUnfocus = helpers.onUnfocus,
            }
        end,
    })
end

local function renderRoles(builder)
    builder:beginStop("roles")
    builder:pushContext("roles", L["Roles"])
    if LFGListingFrameSoloRoleButtons:IsShown() then
        local roles = {
            { frame = LFGListingFrameSoloRoleButtonsRoleButtonTank, label = L["Tank"] },
            { frame = LFGListingFrameSoloRoleButtonsRoleButtonHealer, label = L["Healer"] },
            { frame = LFGListingFrameSoloRoleButtonsRoleButtonDPS, label = L["Damage Dealer"] },
        }
        for _, role in ipairs(roles) do
            local check = findCheckButton(role.frame)
            if check ~= nil then
                builder:addItem(
                    ControlId.forObject(check),
                    nodes.proxyCheckButton({ target = check, label = role.label })
                )
            end
        end
    elseif LFGListingFrameGroupRoleButtons:IsShown() then
        builder:addItem(
            ControlId.forObject(LFGListingFrameGroupRoleButtonsRoleDropdown),
            nodes.proxyDropdown({ target = LFGListingFrameGroupRoleButtonsRoleDropdown })
        )
        builder:addItem(
            ControlId.forObject(LFGListingFrameGroupRoleButtonsInitiateRolePoll),
            nodes.proxyButton({ target = LFGListingFrameGroupRoleButtonsInitiateRolePoll })
        )
    end

    local newPlayerFriendly = findCheckButton(LFGListingFrameNewPlayerFriendlyButton)
    if newPlayerFriendly ~= nil then
        builder:addItem(
            ControlId.forObject(newPlayerFriendly),
            nodes.proxyCheckButton({ target = newPlayerFriendly, label = L["New Player Friendly"] })
        )
    end
    builder:popContext()
end

-- The options menu (top right of a tab): its one check box, "Ignore
-- suggested level", shows activities outside the player's level in both
-- tabs. TBC has it on both tabs, WoW: Forever on the browse tab only.
-- The stop is named after that check box and says its state (the console
-- variable the box reads); Enter still opens the game's menu, where the
-- box itself is ticked.
local function renderOptionsButton(builder, button)
    if button == nil or not button:IsShown() then
        return
    end
    local vtable = nodes.proxyDropdown({ target = button, label = LFG_LIST_IGNORE_SUGGESTED_LEVEL or L["Options"] })
    if vtable == nil then
        return
    end
    tinsert(vtable.announcements, {
        text = function()
            return GetCVarBool("disableSuggestedLevelActivityFilter") and L["Checked"] or L["Unchecked"]
        end,
        kind = kinds.value,
        live = "focus",
    })
    builder:beginStop("options")
    builder:addItem(ControlId.forObject(button), vtable)
end

local function renderListingTab(builder)
    if LFGListingFrameLockedView:IsShown() then
        renderLockedView(builder)
        return
    end

    renderOptionsButton(builder, LFGListingFrame.OptionsButton)

    if LFGListingFrameActivityView:IsShown() then
        renderActivityList(builder)
        if LFGListingFrameBackButton ~= nil and LFGListingFrameBackButton:IsShown() then
            builder:beginStop("back")
            builder:addItem(
                ControlId.forObject(LFGListingFrameBackButton),
                nodes.proxyButton({ target = LFGListingFrameBackButton })
            )
        end
    else
        renderCategoryList(builder)
    end

    renderRoles(builder)

    local commentBox = LFGListingComment ~= nil and (LFGListingComment.EditBox or findEditBox(LFGListingComment)) or nil
    if commentBox ~= nil then
        local vtable = nodes.proxyEditBox({ editBox = commentBox, label = L["Comment"] })
        if vtable ~= nil then
            -- The game turns the box off for an account that is not authenticated for the group finder (an
            -- authenticator is needed to type a comment) and only shows why when the box is clicked: its
            -- placeholder text says it, and its mouse down script opens an explaining popup. The reason is
            -- said with the box, and again on Enter, which would otherwise do nothing. The popup is left to the
            -- mouse: an edit box takes no secure click, and the script run from here would show the popup as
            -- the addon (tainted: its Activate button opens a web page, which the game may then refuse).
            tinsert(vtable.announcements, {
                text = function()
                    if commentBox:IsEnabled() then
                        return nil
                    end
                    return nodes.joinLabel(L["Disabled"], nodes.shownText(commentBox.Instructions))
                end,
                kind = kinds.enabled,
                live = "focus",
            })
            local typeIn = vtable.onActivate
            vtable.onActivate = function()
                if commentBox:IsEnabled() then
                    typeIn()
                    return
                end
                WowVision:speak(nodes.joinLabel(L["Disabled"], nodes.shownText(commentBox.Instructions)))
            end
            vtable.onTabFocus = function()
                if commentBox:IsEnabled() then
                    commentBox:SetFocus()
                end
            end
            vtable.onOpenFocus = vtable.onTabFocus
            builder:beginStop("comment")
            builder:addItem(ControlId.structural("comment"), vtable)
        end
    end

    module.renderListingOptions(builder)

    if LFGListingFramePostButton ~= nil and LFGListingFramePostButton:IsShown() then
        builder:beginStop("post")
        builder:addItem(
            ControlId.forObject(LFGListingFramePostButton),
            nodes.proxyButton({ target = LFGListingFramePostButton })
        )
    end
end

local function browseDividerLabel(dividerType)
    local types = LFGVanillaBrowseDividerType
    if types ~= nil and dividerType == types.CategorySolo then
        return LFG_LIST_CATEGORY_SOLO_PLAYERS
    elseif types ~= nil and dividerType == types.CategoryGroup then
        return LFG_LIST_CATEGORY_GROUPS
    end
    return GROUP
end

-- The search results' fields are SECRETS to addon code on the modern engine (WoW: Forever): comparing one throws, a
-- concatenation carries it into speech. So nothing below compares or measures a result's value; every read that may
-- refuse is tried under pcall and left out when it does.
local secrets = WowVision.secrets

local function try(fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then
        return result
    end
    return nil
end

-- The parts joined, the empty and the missing left out; secret strings carried.
local function joinParts(list, separator)
    local parts = {}
    for _, part in ipairs(list) do
        -- hasText leaves nil, false and "" out without comparing a secret
        if secrets.hasText(part) then
            tinsert(parts, part)
        end
    end
    if #parts == 0 then
        return nil
    end
    return secrets.join(parts, separator or ", ")
end

local function activityInfoOf(info)
    local ids = info.activityIDs
    local first = ids ~= nil and ids[1] or nil
    if first == nil then
        return nil
    end
    return C_LFGList.GetActivityInfoTable(first)
end

local function browseResultLabel(data)
    if data == nil or data.resultID == nil then
        return nil
    end
    local info = try(C_LFGList.GetSearchResultInfo, data.resultID)
    if info == nil then
        return nil
    end
    local actInfo = try(activityInfoOf, info)
    local members = try(function()
        if info.numMembers == nil then
            return nil
        end
        local maxPlayers = actInfo ~= nil and actInfo.maxNumPlayers ~= nil and ("/" .. actInfo.maxNumPlayers) or ""
        return info.numMembers .. maxPlayers .. " " .. L["Members"]
    end)
    local label = joinParts({
        try(function()
            return info.leaderName
        end),
        try(function()
            return actInfo ~= nil and actInfo.shortName or nil
        end),
        members,
        try(function()
            return info.comment
        end),
    }, " - ")
    return label or GROUP or "Group"
end

-- The role of a group member. Someone listed alone is listed with the roles they ticked (tank, healer, damage: any
-- of them); in a group each member has the one role the group gave them. The game's own window reads them the same
-- way, so a solo healer is not shown as the damage role every player is given by default.
local function roleText(member, solo)
    return try(function()
        local parts = {}
        local roles = member.lfgRoles
        if solo and roles ~= nil then
            if roles.tank then
                tinsert(parts, TANK)
            end
            if roles.healer then
                tinsert(parts, HEALER)
            end
            if roles.dps then
                tinsert(parts, DAMAGER)
            end
            if #parts > 0 then
                return table.concat(parts, " / ")
            end
            return nil
        end
        local assigned = member.assignedRole
        if assigned == "TANK" then
            return TANK
        elseif assigned == "HEALER" then
            return HEALER
        elseif assigned == "DAMAGER" then
            return DAMAGER
        end
        return nil
    end)
end

-- One member of a group: name, level, class and role.
local function memberLine(member, solo)
    local className = try(function()
        return LOCALIZED_CLASS_NAMES_MALE[member.classFilename]
    end)
    return joinParts({
        try(function()
            return member.name
        end),
        try(function()
            return LEVEL_ABBR .. " " .. member.level
        end),
        className,
        roleText(member, solo),
    })
end

-- What the group's hover window shows, as lines for the tooltip keys: who leads and who is in the group, how many
-- of each role, the comment, what they look for, the bosses already down. The game's own window is a
-- frame of its own that only its own mouse-over fills (as the game, not as the addon), so it cannot be read as a
-- game tooltip.
local function browseTooltipLines(resultID)
    local lines = {}
    local function add(text)
        if text ~= nil and secrets.hasText(text) then
            tinsert(lines, text)
        end
    end
    local info = try(C_LFGList.GetSearchResultInfo, resultID)
    if info == nil then
        return lines
    end
    if try(function()
        return info.isDelisted and true or false
    end) then
        add(L["Delisted"])
    end
    if try(function()
        return info.newPlayerFriendly and true or false
    end) then
        add(L["New Player Friendly"])
    end

    -- A second member means a group (the member count itself is a secret and cannot be compared).
    local solo = try(C_LFGList.GetSearchResultPlayerInfo, resultID, 2) == nil
    local leader = try(C_LFGList.GetSearchResultLeaderInfo, resultID)
    if leader ~= nil then
        add(joinParts({ LEADER, memberLine(leader, solo) }, ": "))
    end
    -- The members, until the game has no further one (the count itself cannot be compared).
    for index = 1, 40 do
        local member = try(C_LFGList.GetSearchResultPlayerInfo, resultID, index)
        if member == nil then
            break
        end
        if not try(function()
            return member.isLeader and true or false
        end) then
            add(memberLine(member, solo))
        end
    end

    local counts = try(C_LFGList.GetSearchResultMemberCounts, resultID)
    add(try(function()
        if info.numMembers == nil then
            return nil
        end
        local text = info.numMembers .. " " .. L["Members"]
        if counts ~= nil then
            text = text
                .. ": "
                .. TANK
                .. " "
                .. counts.TANK
                .. ", "
                .. HEALER
                .. " "
                .. counts.HEALER
                .. ", "
                .. DAMAGER
                .. " "
                .. counts.DAMAGER
        end
        return text
    end))

    add(try(function()
        return info.comment
    end))
    add(try(function()
        if GetGeneralPlaystyleString ~= nil and info.generalPlaystyle ~= nil then
            return GetGeneralPlaystyleString(info.generalPlaystyle)
        end
        return nil
    end))

    -- What they look for: every activity, the ones you listed for marked.
    local active = try(C_LFGList.GetActiveEntryInfo)
    local ids = info.activityIDs
    if ids ~= nil then
        for index = 1, 40 do
            local id = try(function()
                return ids[index]
            end)
            if id == nil then
                break
            end
            local name = try(function()
                local activity = C_LFGList.GetActivityInfoTable(id)
                return activity ~= nil and (activity.fullName or activity.shortName) or nil
            end)
            local matches = try(function()
                return active ~= nil and tContains(active.activityIDs, id)
            end)
            if name ~= nil and secrets.hasText(name) then
                add(matches and (name .. ", " .. L["selected"]) or name)
            end
        end
    end

    local encounters = try(C_LFGList.GetSearchResultEncounterInfo, resultID)
    if encounters ~= nil then
        for index = 1, 40 do
            local boss = try(function()
                return encounters[index]
            end)
            if boss == nil then
                break
            end
            add(L["Defeated Boss"] .. ": " .. boss)
        end
    end
    return lines
end

local function renderBrowseTab(builder)
    if LFGBrowseFrameCategoryDropdown ~= nil and LFGBrowseFrameCategoryDropdown:IsShown() then
        builder:beginStop("categoryFilter")
        builder:addItem(
            ControlId.forObject(LFGBrowseFrameCategoryDropdown),
            nodes.proxyDropdown({ target = LFGBrowseFrameCategoryDropdown })
        )
    end
    if LFGBrowseFrameActivityDropdown ~= nil and LFGBrowseFrameActivityDropdown:IsShown() then
        builder:beginStop("activityFilter")
        builder:addItem(
            ControlId.forObject(LFGBrowseFrameActivityDropdown),
            nodes.proxyDropdown({ target = LFGBrowseFrameActivityDropdown })
        )
    end
    if LFGBrowseFrameRefreshButton ~= nil and LFGBrowseFrameRefreshButton:IsShown() then
        builder:beginStop("refresh")
        builder:addItem(
            ControlId.forObject(LFGBrowseFrameRefreshButton),
            nodes.proxyButton({ target = LFGBrowseFrameRefreshButton, label = L["Search"] })
        )
    end
    renderOptionsButton(builder, LFGBrowseFrame.OptionsButton)

    builder:beginStop("groups")
    nodes.scrollBoxList(builder, {
        scrollBox = LFGBrowseFrameScrollBox,
        key = "groups",
        label = L["Browse Groups"],
        id = function(data, index)
            local row = rowData(data)
            if row ~= nil and row.resultID ~= nil then
                return ControlId.structural("group:" .. row.resultID)
            elseif row ~= nil and row.dividerType ~= nil then
                return ControlId.structural("groupHeader:" .. row.dividerType)
            end
            return ControlId.structural("group:" .. index)
        end,
        row = function(data, index, helpers)
            local row = rowData(data)
            local state
            if row ~= nil and row.dividerType ~= nil then
                state = {
                    text = function()
                        return data.collapsed and L["Collapsed"] or L["Expanded"]
                    end,
                    kind = kinds.value,
                    live = "focus",
                }
            else
                state = {
                    text = function()
                        local selection = LFGBrowseFrame.selectionBehavior
                        if selection ~= nil and selection:IsElementDataSelected(data) then
                            return L["selected"]
                        end
                        return nil
                    end,
                    kind = kinds.selected,
                    live = "focus",
                }
            end
            return {
                controlType = graph.controlTypes.button,
                announcements = {
                    {
                        text = function()
                            if row ~= nil and row.dividerType ~= nil then
                                return browseDividerLabel(row.dividerType)
                            end
                            return browseResultLabel(row)
                        end,
                        kind = kinds.label,
                    },
                    state,
                },
                bindings = {
                    { binding = "leftClick", type = "Click", emulatedKey = "LeftButton", target = helpers.target },
                    { binding = "rightClick", type = "Click", emulatedKey = "RightButton", target = helpers.target },
                },
                -- No hover: the game's mouse-over window for a result runs as the addon, which reads the result's
                -- secret fields and fails; the tooltip is built from the data instead.
                onFocus = function()
                    LFGBrowseFrameScrollBox:ScrollToElementDataIndex(index)
                end,
                onFocusTick = helpers.onFocusTick,
                tooltip = row ~= nil and row.resultID ~= nil and {
                    type = "Lines",
                    lines = function()
                        return browseTooltipLines(row.resultID)
                    end,
                } or nil,
            }
        end,
    })

    for _, button in ipairs({ LFGBrowseFrameSendMessageButton, LFGBrowseFrameGroupInviteButton }) do
        if button ~= nil and button:IsShown() then
            builder:beginStop()
            builder:addItem(ControlId.forObject(button), nodes.proxyButton({ target = button }))
        end
    end
end

module.addTab(1, renderListingTab)
module.addTab(2, renderBrowseTab)

-- The bottom tabs LFGParentFrameTab1..2, as real clicks.
function module.renderTabBar(builder)
    for i = 1, 2 do
        local tab = _G["LFGParentFrameTab" .. i]
        local tabIndex = i
        if tab ~= nil and tab:IsShown() then
            local vtable = nodes.proxyButton({ target = tab })
            if vtable ~= nil then
                tinsert(vtable.announcements, {
                    text = function()
                        if PanelTemplates_GetSelectedTab(LFGParentFrame) == tabIndex then
                            return L["selected"]
                        end
                        return nil
                    end,
                    kind = kinds.selected,
                })
                builder:addItem(ControlId.forObject(tab), vtable)
            end
        end
    end
end

local function render(builder, screen)
    if LFGParentFrame == nil or not LFGParentFrame:IsShown() then
        return
    end
    builder:pushContext("lfg", L["Looking for Group"])

    builder:beginStop("tabs")
    builder:pushContext("tabs", L["Tabs"])
    builder:startRow()
    module.renderTabBar(builder)
    builder:endRow()
    builder:popContext()

    local body = module.tabs[PanelTemplates_GetSelectedTab(LFGParentFrame) or 0]
    if body ~= nil then
        body(builder)
    end

    builder:popContext()
end

module:registerWindow({
    type = "FrameWindow",
    name = "lfg",
    frameName = "LFGParentFrame",
    graphScreen = { render = render },
})

-- The play style and voice chat menus open from addon code (proxyDropdown:
-- these dropdowns open only on a real mouse press), so the game counts
-- their picks as WowVision's. After a post the game's own handler reads
-- them and its follow-up search (C_LFGList.Search, restricted) is blocked;
-- the browse frame then believes a search is still running and keeps its
-- Search button disabled until a reload. The block itself is only "Blocked:
-- Search()", so the way out is said after it.
module:registerEvent("event", "ADDON_ACTION_BLOCKED")

function module:onEvent(event, addon, func)
    if event == "ADDON_ACTION_BLOCKED" and addon == "WowVision" and func == "Search()" then
        WowVision:notify(L["Group search blocked, reload to search again"])
    end
end
