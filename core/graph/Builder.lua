local graph = WowVision.graph
local ControlId = graph.ControlId

-- Builds a render. Two construction styles, freely mixable in one build:
--
-- MENU MODE: rows of controls wired automatically -- left/right within a row,
-- up/down between consecutive rows of the same stop. Rows sharing a non-nil
-- row key get column-preserving vertical navigation. Items added outside an
-- explicit row become single-item rows (a plain vertical menu).
--
-- RAW MODE: addNode + connect for arbitrary topologies.
--
-- Orthogonal to both: beginStop groups nodes into tab stops (arrows never
-- cross a stop; tab cycles them), and the PARENT STACK builds the presentation
-- hierarchy: pushContext pushes a non-focusable structural level ("Categories,
-- list" -- announced when focus enters from outside), beginGroup pushes a
-- focusable, EXPANDABLE group header (a tree section) whose children only emit
-- while it is expanded. Nesting recurses; a collapsed ancestor suppresses
-- everything beneath it.
local Builder = WowVision.Class("GraphBuilder")
graph.Builder = Builder

-- `expansion` is the persistent expanded-group set (state.expanded); nil means
-- groups manage state via explicit expanded arguments only.
function Builder:initialize(expansion)
    self.expansion = expansion
    self.rows = {}
    self.currentRow = nil
    self.rawCount = 0
    self.rawEdges = {}
    self.declared = {} -- every node in declaration order, regardless of mode
    self.rowOf = {} -- node -> its menu row (absent for raw nodes)
    self.ids = {} -- structural key -> true, for duplicate detection
    self.start = nil
    self.startStop = nil
    self.stopKey = "stop#0"
    self.stopAuto = 1
    -- The stops that got a number in place of a name (beginStop without a
    -- key). A number is a position on the page, not an identity: focus
    -- recovery does not take the third stop of one page for the third
    -- stop of another.
    self.autoStops = { ["stop#0"] = true }
    -- The parent stack: structural levels (pushContext) and group headers
    -- (beginGroup). A frame whose group is collapsed suppresses every
    -- declaration beneath it (the stack stays balanced regardless).
    self.parents = {}
    -- Bindings every node of a stop carries (addStopBindings), and the page
    -- each paged stop showed at this render (setStopPage).
    self.stopBindings = {}
    self.stopPages = {}
end

function Builder:_currentParent()
    local top = self.parents[#self.parents]
    if top ~= nil then
        return top.node
    end
    return nil
end

function Builder:_isSuppressed()
    local top = self.parents[#self.parents]
    return top ~= nil and top.suppressed == true
end

-- ---- stops ----

-- Start a new tab stop; nodes added from here belong to it. The key must be
-- stable across rebuilds (it keys the stop's remembered position); nil
-- auto-assigns by index, which is stable when the screen builds its stops in a
-- fixed order. Name the stop of a list that can empty or lose its first
-- entry: only a named stop keeps focus when its focused entry goes away
-- (KeyGraph.sameStopSurvivor).
function Builder:beginStop(key)
    if self.currentRow ~= nil then
        error("Cannot begin a stop inside an open row")
    end
    if key == nil then
        key = "stop#" .. self.stopAuto
        self.autoStops[key] = true
    end
    self.stopKey = key
    self.stopAuto = self.stopAuto + 1
    return self
end

-- Bindings every node of the current stop carries, after its own: a node's
-- own binding for the same key wins (a scroll list's Page Up). The page keys
-- over a paged list (nodes.pageKeys) use this.
function Builder:addStopBindings(specs)
    local list = self.stopBindings[self.stopKey]
    if list == nil then
        list = {}
        self.stopBindings[self.stopKey] = list
    end
    for _, spec in ipairs(specs) do
        tinsert(list, spec)
    end
    return self
end

-- The page the current stop shows at this render (any comparable value). The
-- render keeps it, so a page key can tell afterwards whether its click
-- turned the page.
function Builder:setStopPage(page)
    self.stopPages[self.stopKey] = page
    return self
end

-- ---- the parent stack: contexts + groups ----

-- Push one NON-FOCUSABLE level of presentation hierarchy ("Categories",
-- "list") onto nodes added from here -- pure structure: never navigable,
-- announced when focus enters from outside. positions=false suppresses auto
-- positions on direct children. Close with popContext.
--
-- The key is REQUIRED and is the context's whole identity; the label plays
-- no part in it. Every context is distinct even when names repeat (two
-- identical bags), so sibling contexts must carry distinct keys or the
-- announcer reads them as one level.
function Builder:pushContext(key, label, role, positions)
    if key == nil then
        error("pushContext requires a key")
    end
    local parent = self:_currentParent()
    local announcements = { { text = label } }
    if role ~= nil and role ~= "" then
        tinsert(announcements, { text = role })
    end
    local parentKey = parent ~= nil and tostring(parent.id.key) or ""
    local node = {
        -- Stable synthetic identity (key-pathed) so cross-render chain
        -- diffs match up.
        id = ControlId.structural("ctx:" .. parentKey .. "/" .. tostring(key)),
        vtable = { announcements = announcements },
        transitions = {},
        parent = parent,
        focusable = false,
    }
    if positions == false then
        node.suppressChildPositions = true
    end
    tinsert(self.parents, { node = node, suppressed = self:_isSuppressed(), isContext = true })
    return self
end

-- Tally one vertical entry on a context, tracking whether its entries span
-- more than one tab stop (which promotes list to panel).
local function tallyEntry(parent, stopKey, multiStop)
    parent._vCount = (parent._vCount or 0) + 1
    if multiStop then
        parent._multiStop = true
    elseif parent._firstStop == nil then
        parent._firstStop = stopKey
    elseif parent._firstStop ~= stopKey then
        parent._multiStop = true
    end
end

function Builder:popContext()
    if #self.parents == 0 then
        error("No context/group to pop")
    end
    local entry = table.remove(self.parents)
    if entry.isContext then
        local node = entry.node
        self:_stampArrangementRole(node)
        -- A populated context is itself one vertical entry of its parent,
        -- so arrangement roles recurse: "Stats, list, Attributes, bar, ..."
        if node ~= nil and node.parent ~= nil and (node._vCount or 0) > 0 then
            tallyEntry(node.parent, node._firstStop, node._multiStop)
        end
    end
    return self
end

-- Contexts without a declared role get one from their shape, matching the
-- old framework's horizontal/vertical Lists: a context that is exactly one
-- multi-item row announces "bar" ("tabs, bar, Buy, button, 1 of 3"); any
-- other populated context announces "list", even when bars or child lists
-- sit inside it (a vertical list of bars was a list). Empty contexts stay
-- silent -- they hold no focusable children to announce through.
function Builder:_stampArrangementRole(node)
    if
        node == nil
        or node.focusable
        or node.vtable.announcements == nil
        or node.vtable.announcements[2] ~= nil
    then
        return
    end
    local count = node._vCount or 0
    local role = nil
    if count == 1 and node._hasBarRow then
        role = WowVision:getLocale()["Bar"]
    elseif count > 0 and node._multiStop then
        role = WowVision:getLocale()["Panel"]
    elseif count > 0 then
        role = WowVision:getLocale()["List"]
    end
    if role ~= nil then
        tinsert(node.vtable.announcements, { text = role })
    end
end

-- Push a FOCUSABLE, expandable group header (a tree section): the header
-- emits as a navigable node here, and the children declared before endGroup
-- emit only while the group is expanded. Expansion state: `expanded` when
-- given, else the persistent expansion set, else defaultExpanded. The engine's
-- tree operations expand/collapse via the vtable's onExpand/onCollapse
-- overrides when set, else by mutating the persistent set.
function Builder:beginGroup(id, vtable, expanded, defaultExpanded)
    if id == nil then
        error("beginGroup requires an id")
    end
    if self.currentRow ~= nil then
        error("Cannot begin a group inside an open row")
    end
    local isExpanded
    if expanded ~= nil then
        isExpanded = expanded == true
    elseif self.expansion ~= nil then
        isExpanded = self.expansion[id.key] == true
    else
        isExpanded = defaultExpanded == true
    end

    local header = nil
    if not self:_isSuppressed() then
        header = self:_makeNode(id, vtable)
        header.expandable = true
        header.expanded = isExpanded
        local row = { items = { header }, stopKey = self.stopKey }
        tinsert(self.rows, row)
        self.rowOf[header] = row
        if header.parent ~= nil then
            tallyEntry(header.parent, header.stopKey, false)
        end
    end
    tinsert(self.parents, {
        -- Suppressed subtree: keep chaining from the outer parent so the
        -- stack stays coherent.
        node = header or self:_currentParent(),
        suppressed = self:_isSuppressed() or not isExpanded,
    })
    return self
end

function Builder:endGroup()
    return self:popContext()
end

-- Whether a group id is expanded in the persistent set -- for screens that
-- must avoid even BUILDING a collapsed group's children (a lazy hierarchy).
-- Groups with an explicit expanded argument manage their own state instead.
function Builder:isExpanded(id)
    return self.expansion ~= nil and id ~= nil and self.expansion[id.key] == true
end

-- Focus starts here when the graph has no prior position (defaults to the
-- first node). A named start is exact: only the default start yields to its
-- stop's selected member.
function Builder:setStart(id)
    self.start = id
    return self
end

-- Focus starts in this tab stop (its first node) when the graph has no prior
-- position: a window landing on its content, whatever ids the content's list
-- helper gives its rows. An explicit setStart wins; a stop that declares
-- nothing falls back to the first node.
function Builder:setStartStop(stopKey)
    self.startStop = stopKey
    return self
end

-- ---- menu mode ----

-- Open a horizontal row. Rows sharing a non-nil rowKey with the row
-- above/below get column-preserving vertical navigation.
function Builder:startRow(rowKey)
    if self.currentRow ~= nil then
        error("Cannot start a row while another is open")
    end
    self.currentRow = { items = {}, key = rowKey, stopKey = self.stopKey }
    return self
end

function Builder:endRow()
    if self.currentRow == nil then
        error("No row to end")
    end
    if #self.currentRow.items == 0 and not self:_isSuppressed() then
        error("Row cannot be empty")
    end
    if #self.currentRow.items > 0 then
        tinsert(self.rows, self.currentRow)
        -- One vertical entry of the enclosing context, and a bar candidate
        -- when multi-item; popContext turns the tallies into a role word.
        local parent = self:_currentParent()
        if parent ~= nil then
            tallyEntry(parent, self.currentRow.stopKey, false)
            if #self.currentRow.items > 1 then
                parent._hasBarRow = true
            end
        end
    end
    self.currentRow = nil
    return self
end

-- Add a control -- into the open row, or as its own single-item row. A no-op
-- inside a collapsed group's subtree, and a no-op on a nil vtable (the proxy
-- factories yield nil for hidden targets).
function Builder:addItem(id, vtable)
    if self:_isSuppressed() or vtable == nil then
        return self
    end
    local node = self:_makeNode(id, vtable)
    if self.currentRow ~= nil then
        tinsert(self.currentRow.items, node)
        self.rowOf[node] = self.currentRow
    else
        local row = { items = { node }, stopKey = self.stopKey }
        tinsert(self.rows, row)
        self.rowOf[node] = row
        if node.parent ~= nil then
            tallyEntry(node.parent, node.stopKey, false)
        end
    end
    return self
end

-- Add a read-only line (label only; no actions). label may be a string or a
-- function.
function Builder:addLabel(id, label)
    return self:addItem(id, { announcements = { { text = label } } })
end

-- ---- raw mode ----

-- Add a node with no automatic wiring (wire with connect). A no-op inside a
-- collapsed group's subtree.
function Builder:addNode(id, vtable)
    if self:_isSuppressed() then
        return self
    end
    self:_makeNode(id, vtable)
    self.rawCount = self.rawCount + 1
    return self
end

-- Directed edge from -> to, with an optional spoken transition line ("lane
-- change"). Edges to/from undeclared nodes are dropped at build. dir may be
-- any direction, including the tab edges next/previous.
function Builder:connect(from, dir, to, label)
    if from == nil or to == nil then
        error("connect requires from and to")
    end
    if not graph.directions[dir] then
        error("Unknown direction: " .. tostring(dir))
    end
    tinsert(self.rawEdges, { from = from, dir = dir, to = to, label = label })
    return self
end

function Builder:_makeNode(id, vtable)
    if id == nil then
        error("A control requires an id")
    end
    if vtable == nil or vtable.announcements == nil or #vtable.announcements == 0 then
        error("A control must have at least one announcement")
    end
    if self.ids[id.key] ~= nil then
        error("Duplicate control id: " .. tostring(id.key))
    end
    self.ids[id.key] = true
    local node = {
        id = id,
        vtable = vtable,
        transitions = {},
        parent = self:_currentParent(),
        stopKey = self.stopKey,
    }
    tinsert(self.declared, node)
    return node
end

-- ---- list filter (letters typed quickly, Host.lua) ----

-- The "Filter: text" line a filtered list starts with: focus lands on it, the matches follow below it.
graph.LIST_FILTER_ID = ControlId.structural("listFilter:header")

local function matchesFilter(label, text)
    local ok, found = pcall(function()
        return graph.typeAhead.contains(graph.typeAhead.matcher(text)(label), text)
    end)
    return ok and found
end

local function rowMatches(row, filter)
    if filter.rowList then
        return matchesFilter(graph.KeyGraph.rowLabelOf(row.items[1]), filter.text)
    end
    for _, node in ipairs(row.items) do
        if matchesFilter(graph.KeyGraph.labelOf(node), filter.text) then
            return true
        end
    end
    return false
end

local function underDropped(node, dropped)
    local n = node
    while n ~= nil do
        if dropped[n] then
            return true
        end
        n = n.parent
    end
    return false
end

-- Run before the edges are wired, so a filtered list navigates as if the other entries were never declared. The list
-- is the rows of the filter's stop; in a tree, those under the filter's parent, a dropped group taking its children
-- along. filter (Screen.listFilter): { text, stopKey, tree, parentKey, rowList }; the build leaves on it matches, the
-- number of entries kept, and firstId, the list's first entry; stale when the list is gone.
function Builder:_applyListFilter()
    local filter = self.listFilter
    if filter == nil then
        return
    end
    local dropped, rows, firstRow = {}, {}, nil
    local matches = 0
    for _, row in ipairs(self.rows) do
        local head = row.items[1]
        local parentKey = head.parent ~= nil and head.parent.id.key or nil
        local inList = row.stopKey == filter.stopKey and (not filter.tree or parentKey == filter.parentKey)
        if underDropped(head, dropped) then
            for _, node in ipairs(row.items) do
                dropped[node] = true
            end
        elseif not inList then
            tinsert(rows, row)
        else
            if firstRow == nil then
                firstRow = row
                filter.firstId = head.id
                filter.headerRow = { items = {}, stopKey = row.stopKey }
                tinsert(rows, filter.headerRow)
            end
            if rowMatches(row, filter) then
                matches = matches + 1
                tinsert(rows, row)
            else
                for _, node in ipairs(row.items) do
                    dropped[node] = true
                end
            end
        end
    end
    if firstRow == nil then
        filter.stale = true
        return
    end
    filter.matches = matches

    local first = firstRow.items[1]
    local header = {
        id = graph.LIST_FILTER_ID,
        vtable = graph.nodes.text({
            label = WowVision:getLocale()["Filter"] .. ": " .. filter.text,
        }),
        transitions = {},
        parent = first.parent,
        stopKey = first.stopKey,
        menuRow = true,
    }
    filter.headerRow.items[1] = header
    self.rowOf[header] = filter.headerRow
    filter.headerRow = nil

    local declared = {}
    for _, node in ipairs(self.declared) do
        if node == first then
            tinsert(declared, header)
        end
        if not underDropped(node, dropped) then
            tinsert(declared, node)
        end
    end
    self.declared = declared
    self.rows = rows
end

-- ---- build ----

-- Finalize into a render, or nil when nothing was declared (treat as closed).
-- Menu rows and raw nodes/edges may coexist in one build: rows wire
-- themselves; raw edges may reference any node.
function Builder:build()
    if self.currentRow ~= nil then
        error("Unclosed row - call endRow()")
    end
    if self.rawCount == 0 and #self.rows == 0 then
        return nil
    end
    for _, row in ipairs(self.rows) do
        for _, node in ipairs(row.items) do
            node.menuRow = true
        end
    end
    self:_applyListFilter()

    local render = graph.newRender()
    for _, node in ipairs(self.declared) do
        render.nodes[node.id.key] = node
        tinsert(render.order, node)
        local stopBindings = self.stopBindings[node.stopKey]
        if stopBindings ~= nil then
            node.stopBindings = stopBindings
        end
    end
    render.stopPages = self.stopPages
    render.autoStops = self.autoStops

    self:_wireMenuEdges()
    for _, edge in ipairs(self.rawEdges) do
        local fromNode = render.nodes[edge.from.key]
        if fromNode ~= nil and render.nodes[edge.to.key] ~= nil then
            fromNode.transitions[edge.dir] = { destination = edge.to, label = edge.label }
        end
    end
    self:_stitchModeBoundaries()

    if self.start ~= nil and render.nodes[self.start.key] ~= nil then
        render.startKey = self.start
        render.startNamed = true
    else
        render.startKey = render.order[1].id
        if self.startStop ~= nil then
            for _, node in ipairs(render.order) do
                if node.stopKey == self.startStop then
                    render.startKey = node.id
                    render.startNamed = true
                    break
                end
            end
        end
    end
    self:_stampPositions()
    return render
end

-- Where vertical navigation from a position lands in the adjacent row: the
-- same position when the rows share a non-nil key (column nav) and it exists
-- there, else the first item.
local function verticalTarget(fromRow, toRow, pos)
    if fromRow.key ~= nil and toRow.key ~= nil and fromRow.key == toRow.key and pos <= #toRow.items then
        return toRow.items[pos].id
    end
    return toRow.items[1].id
end

-- Left/right within a row; up/down between consecutive rows OF THE SAME STOP
-- (arrows never cross a tab stop). Segments break where raw content
-- interleaves between menu rows -- the stitcher wires those seams; without the
-- break, menu edges would skip straight over the raw block and leave it an
-- unreachable island.
function Builder:_wireMenuEdges()
    local segments = {}
    local openSegment = {} -- stopKey -> its currently-open segment
    for _, node in ipairs(self.declared) do
        local row = self.rowOf[node]
        if row ~= nil then
            local segment = openSegment[node.stopKey]
            if segment == nil then
                segment = {}
                openSegment[node.stopKey] = segment
                tinsert(segments, segment)
            end
            if segment[#segment] ~= row then
                tinsert(segment, row)
            end
        else
            openSegment[node.stopKey] = nil -- raw node: close this stop's segment
        end
    end

    for _, rows in ipairs(segments) do
        for r, row in ipairs(rows) do
            for pos, node in ipairs(row.items) do
                if r > 1 then
                    node.transitions.up = { destination = verticalTarget(row, rows[r - 1], pos) }
                end
                if r < #rows then
                    node.transitions.down = { destination = verticalTarget(row, rows[r + 1], pos) }
                end
                if pos > 1 then
                    node.transitions.left = { destination = row.items[pos - 1].id }
                end
                if pos < #row.items then
                    node.transitions.right = { destination = row.items[pos + 1].id }
                end
            end
        end
    end
end

-- Where a stop mixes MENU rows with RAW content (filter controls above a
-- sheet), the two wiring systems don't see each other, leaving a vertical gap
-- arrows can't cross. Stitch each boundary in declaration order, filling only
-- MISSING edges -- the raw content's own wiring is never overridden.
function Builder:_stitchModeBoundaries()
    local byStop = {}
    local stops = {}
    for _, node in ipairs(self.declared) do
        local list = byStop[node.stopKey]
        if list == nil then
            list = {}
            byStop[node.stopKey] = list
            tinsert(stops, node.stopKey)
        end
        tinsert(list, node)
    end

    for _, stop in ipairs(stops) do
        local nodes = byStop[stop]
        for i = 2, #nodes do
            local prev = nodes[i - 1]
            local cur = nodes[i]
            local prevMenu = self.rowOf[prev] ~= nil
            local curMenu = self.rowOf[cur] ~= nil
            if prevMenu ~= curMenu then
                if prevMenu then
                    -- Menu row above raw content: the row's cells gain down
                    -- edges into the first raw node still missing an up edge,
                    -- and that node gains the up back.
                    if cur.transitions.up == nil then
                        local row = self.rowOf[prev]
                        for _, cell in ipairs(row.items) do
                            if cell.transitions.down == nil then
                                cell.transitions.down = { destination = cur.id }
                            end
                        end
                        cur.transitions.up = { destination = row.items[1].id }
                    end
                else
                    -- Raw content above a menu row: the latest raw node
                    -- (walking back) missing a down edge wires into the row,
                    -- and the row's cells wire back up.
                    local row = self.rowOf[cur]
                    local bottom = nil
                    local j = i - 1
                    while j >= 1 and self.rowOf[nodes[j]] == nil do
                        if nodes[j].transitions.down == nil then
                            bottom = nodes[j]
                            break
                        end
                        j = j - 1
                    end
                    if bottom ~= nil then
                        bottom.transitions.down = { destination = row.items[1].id }
                        for _, cell in ipairs(row.items) do
                            if cell.transitions.up == nil then
                                cell.transitions.up = { destination = bottom.id }
                            end
                        end
                    end
                end
            end
        end
    end
end

local function stamp(siblings)
    if #siblings < 2 then
        return
    end
    for i, node in ipairs(siblings) do
        node.positionIndex = i
        node.positionCount = #siblings
    end
end

-- Auto-stamp "n of m" positions: a multi-item row's members are positioned
-- within their row; single-item-row nodes among the siblings sharing their
-- parent -- a context or group declares one logical collection even when its
-- children sit in separate tab stops (a tab-cycled menu). Root nodes with no
-- parent group per stop. Raw nodes get none. Announced only when m > 1.
local ALL_STOPS = {}

function Builder:_stampPositions()
    local groups = {}
    local groupIndex = {} -- parent (or false) -> stopKey (or ALL_STOPS) -> sibling list
    for _, row in ipairs(self.rows) do
        if #row.items > 1 then
            stamp(row.items)
        else
            local node = row.items[1]
            if not (node.parent ~= nil and node.parent.suppressChildPositions) then
                local parentKey = node.parent or false
                local subKey = node.parent ~= nil and ALL_STOPS or node.stopKey
                local byStop = groupIndex[parentKey]
                if byStop == nil then
                    byStop = {}
                    groupIndex[parentKey] = byStop
                end
                local list = byStop[subKey]
                if list == nil then
                    list = {}
                    byStop[subKey] = list
                    tinsert(groups, list)
                end
                tinsert(list, node)
            end
        end
    end
    for _, list in ipairs(groups) do
        stamp(list)
    end
end
