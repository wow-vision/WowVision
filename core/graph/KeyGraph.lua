local graph = WowVision.graph
local resolveText = graph.resolveText
local kinds = graph.kinds

-- The navigation engine: a directed graph of controls rebuilt from a render
-- callback on each operation, with focus persisting in an external state table
-- (graph.newState). The engine never speaks -- operations return results the
-- host announces. Two invariants:
--
-- Down-right total order (computeOrder): from the start node, go right until
-- stuck, queueing each down -- visits a planar UI in reading order. Nodes the
-- walk can't reach (later tab stops) append in declaration order.
--
-- Focus recovery on rebuild (reconcile): if the focused control vanished, land
-- on the nearest survivor rather than the start -- following the backing object
-- that moved (tier 1) or the structural key whose object was rebuilt (tier 2)
-- first. Focus stays in its tab stop for as long as the stop has anything in
-- it; only a stop that vanished whole hands focus to the stop before it.
-- That holds for stops the screen named; a numbered stop is a position, and
-- falls back to the nearest survivor before it (sameStopSurvivor).
local KeyGraph = WowVision.Class("KeyGraph")
graph.KeyGraph = KeyGraph

function KeyGraph:initialize(renderCallback, state)
    self.renderCallback = renderCallback
    self.state = state
    self.current = nil -- the most recent render, or nil if not rendered / empty
end

function KeyGraph:currentNode()
    if self.current == nil then
        return nil
    end
    return self.current:nodeAt(self.state.curKey)
end

-- Rebuild the render and reconcile focus into it. False when the callback
-- produced nothing (the caller should treat the graph as closed/empty).
function KeyGraph:rerender()
    local render = self.renderCallback()
    if render == nil or #render.order == 0 then
        self.current = nil
        return false
    end
    self.current = render
    KeyGraph.reconcile(render, self.state)
    return true
end

local function indexOf(order, id)
    for i, key in ipairs(order) do
        if key == id then
            return i
        end
    end
    return nil
end

local function rememberStop(state, node)
    if node.stopKey ~= nil then
        state.stopMemory[node.stopKey] = node.id
    end
    state.curStopKey = node.stopKey
end

-- The first node in a stop that reads as SELECTED -- carries a non-empty
-- selected-kind part (the checked radio, the current tab) -- or nil.
function KeyGraph.selectedNodeInStop(render, stopKey)
    for _, node in ipairs(render.order) do
        if node.stopKey == stopKey and node.vtable ~= nil and node.vtable.announcements ~= nil then
            for _, part in ipairs(node.vtable.announcements) do
                if part ~= nil and part.kind == kinds.selected then
                    -- a secret text cannot be compared; it has something to say
                    if WowVision.secrets.hasText(resolveText(part)) then
                        return node
                    end
                end
            end
        end
    end
    return nil
end

-- Where focus lands entering a stop with no active cursor: the remembered
-- position, else the selected member, else the stop's first node.
function KeyGraph.stopLanding(render, state, stopKey)
    local remembered = state.stopMemory[stopKey]
    if remembered ~= nil then
        local node = render:nodeAt(remembered)
        if node ~= nil and node.stopKey == stopKey then
            return node
        end
    end
    local selected = KeyGraph.selectedNodeInStop(render, stopKey)
    if selected ~= nil then
        return selected
    end
    for _, node in ipairs(render.order) do
        if node.stopKey == stopKey then
            return node
        end
    end
    return nil
end

-- Where focus goes inside its own stop when the focused node vanished and nothing before it in that stop is left:
-- the nearest node after it in the previous order that is still in the stop, else whatever the stop holds now (its
-- selected member, else its first node: the "Empty" or "No results" line a list leaves behind). Nil when the stop is
-- not in the render any more.
--
-- Only a stop the screen NAMED is its own stop across renders. A numbered stop (beginStop without a key) is a
-- position: the quest window's Continue button sits in the second stop of the progress page and Complete Quest in
-- the second stop of the reward page, and Continue must not hand focus to Complete Quest. And a name says nothing
-- either when not one node of the previous render is left: the screen turned to another page, which starts at its
-- start.
function KeyGraph.sameStopSurvivor(render, state, oldIndex)
    local stopKey = state.curStopKey
    if stopKey == nil or (render.autoStops ~= nil and render.autoStops[stopKey]) then
        return nil
    end
    for i = oldIndex + 1, #state.keyOrder do
        local survivor = render.nodes[state.keyOrder[i].key]
        if survivor ~= nil and survivor.stopKey == stopKey then
            return survivor
        end
    end
    for _, id in ipairs(state.keyOrder) do
        if render.nodes[id.key] ~= nil then
            return KeyGraph.stopLanding(render, state, stopKey)
        end
    end
    return nil
end

-- Move focus from state.curKey to a valid control in the render, then
-- recompute the traversal order.
function KeyGraph.reconcile(render, state)
    -- Honor a pending suggested move first, if its target still exists
    -- (consumed either way).
    if state.nextSuggestedMove ~= nil then
        local suggested = render:nodeAt(state.nextSuggestedMove)
        if suggested ~= nil then
            state.curKey = suggested.id
        end
        state.nextSuggestedMove = nil
    end

    local old = state.curKey
    local resolved = nil

    if old ~= nil then
        -- Tier 1: the same backing object, even if its structural key changed
        -- (the object moved).
        if old.reference ~= nil then
            for _, node in ipairs(render.order) do
                if node.id:referenceMatches(old.reference) then
                    resolved = node.id
                    break
                end
            end
        end

        -- Tier 2: the same structural key, even if the backing object was
        -- rebuilt.
        if resolved == nil then
            local structural = render.nodes[old.key]
            if structural ~= nil then
                resolved = structural.id
            end
        end

        -- Fallback: nearest survivor walking the previous order backward.
        -- The walk stays in the focused node's own stop while that stop has
        -- anything left (sameStopSurvivor): the first entry of a list going
        -- away, or the last one leaving an "Empty" line behind, must not
        -- throw focus into the stop before it. When the whole stop vanished
        -- (a bag closing) the walk crosses into a DIFFERENT stop, and enters
        -- it properly through its landing rules instead of its tail-edge node.
        if resolved == nil and state.keyOrder ~= nil then
            local oldIndex = indexOf(state.keyOrder, old)
            if oldIndex ~= nil then
                for i = oldIndex, 1, -1 do
                    local survivor = render.nodes[state.keyOrder[i].key]
                    if survivor ~= nil then
                        if survivor.stopKey ~= nil and survivor.stopKey ~= state.curStopKey then
                            local landing = KeyGraph.sameStopSurvivor(render, state, oldIndex)
                                or KeyGraph.stopLanding(render, state, survivor.stopKey)
                            if landing ~= nil then
                                survivor = landing
                            end
                        end
                        resolved = survivor.id
                        break
                    end
                end
                -- nothing before it survived at all: its own stop still comes before the start
                if resolved == nil then
                    local same = KeyGraph.sameStopSurvivor(render, state, oldIndex)
                    if same ~= nil then
                        resolved = same.id
                    end
                end
            end
        end
    end

    -- Nothing matched (or first render): the start node, preferring the
    -- SELECTED member of its stop -- unless the screen named its start.
    if resolved == nil then
        local startNode = render:nodeAt(render.startKey)
        local selected = nil
        if startNode ~= nil and not render.startNamed then
            selected = KeyGraph.selectedNodeInStop(render, startNode.stopKey)
        end
        resolved = (selected ~= nil and selected.id) or (startNode ~= nil and startNode.id) or render.startKey
    end

    state.curKey = resolved
    local node = render:nodeAt(resolved)
    if node ~= nil then
        rememberStop(state, node)
    end
    state.keyOrder = KeyGraph.computeOrder(render)
end

-- The down-right total order: go right until stuck (recording each node),
-- queue every down for a later pass, repeat -- then append any node the walk
-- never reached in declaration order, so the order is total. It walks from
-- the first declared node, not from where a fresh open lands (setStart,
-- setStartStop), so the stops before the landing keep their place.
function KeyGraph.computeOrder(render)
    local order = {}
    local seen = {}
    local first = render.order[1]
    local fringe = { first ~= nil and first.id or render.startKey }

    local i = 1
    while i <= #fringe do
        local key = fringe[i]
        while key ~= nil and not seen[key.key] do
            seen[key.key] = true
            tinsert(order, key)
            local node = render.nodes[key.key]
            if node == nil then
                break
            end
            local down = node.transitions.down
            if down ~= nil then
                tinsert(fringe, down.destination)
            end
            local right = node.transitions.right
            if right == nil then
                break
            end
            key = right.destination
        end
        i = i + 1
    end

    for _, node in ipairs(render.order) do
        if not seen[node.id.key] then
            seen[node.id.key] = true
            tinsert(order, node.id)
        end
    end
    return order
end

function KeyGraph:_setCurrent(node)
    self.state.curKey = node.id
    rememberStop(self.state, node)
end

-- Operation results are plain tables:
--   move result: { moved, from, to, transitionLabel }
--     not moved (at an edge / empty) -> to == from
--   tree result: { kind, move } where kind is "none" (not applicable; the
--     caller decides consume/bubble), "expanded", "collapsed", "emptyGroup",
--     "descended", "ascended", or "leaf"; move is set for descended/ascended.

-- One step in a direction. next/previous follow an explicit tab edge when the
-- node has one, else cycle tab stops (landing on the remembered position).
function KeyGraph:move(dir)
    local result = { moved = false }
    if not self:rerender() then
        return result
    end
    local node = self:currentNode()
    result.from = node
    result.to = node
    if node == nil then
        return result
    end

    local transition = node.transitions[dir]
    if transition == nil and (dir == "next" or dir == "previous") then
        return self:_moveStop(node, dir == "next" and 1 or -1, true)
    end

    local dest = transition ~= nil and self.current:nodeAt(transition.destination) or nil
    if dest == nil or dest == node then
        return result
    end
    self:_setCurrent(dest)
    result.to = dest
    result.moved = true
    result.transitionLabel = transition.label
    return result
end

-- Steps from the current node in a direction until there is no further step,
-- a node comes round again, or stopAt(node) ends the walk on that node. The
-- move result; transitionLabel (the last edge crossed) only when withLabel.
function KeyGraph:_walk(dir, stopAt, withLabel)
    local result = { moved = false }
    if not self:rerender() then
        return result
    end
    local node = self:currentNode()
    result.from = node
    result.to = node
    if node == nil then
        return result
    end

    local cur, label = node, nil
    local seen = { [node] = true }
    while true do
        local transition = cur.transitions[dir]
        if transition == nil then
            break
        end
        local dest = self.current:nodeAt(transition.destination)
        if dest == nil or seen[dest] then
            break
        end
        seen[dest] = true
        cur = dest
        label = transition.label
        if stopAt ~= nil and stopAt(cur) then
            break
        end
    end

    if cur ~= node then
        self:_setCurrent(cur)
        result.to = cur
        result.moved = true
        if withLabel then
            result.transitionLabel = label
        end
    end
    return result
end

-- As far as possible in a direction (home/end within a row or column).
function KeyGraph:moveToEdge(dir)
    return self:_walk(dir)
end

-- Whether a node reads as an empty slot (vtable.isEmpty: a bag or action bar slot holding nothing).
function KeyGraph.isEmpty(node)
    local isEmpty = node.vtable ~= nil and node.vtable.isEmpty or nil
    if isEmpty == nil then
        return false
    end
    local ok, empty = pcall(isEmpty)
    return ok and empty == true
end

-- A double press (doublePress.lua): one step in a direction, then on past every empty slot to the first filled one.
-- With none left the walk ends on the last node that way, which reads "Empty" there.
function KeyGraph:moveSkippingEmpty(dir)
    return self:_walk(dir, function(node)
        return not KeyGraph.isEmpty(node)
    end, true)
end

function KeyGraph:_stopOrder()
    local stops = {}
    local seen = {}
    for _, node in ipairs(self.current.order) do
        if node.stopKey ~= nil and not seen[node.stopKey] then
            seen[node.stopKey] = true
            tinsert(stops, node.stopKey)
        end
    end
    return stops
end

-- Cycle to the next/previous tab stop (declaration order), landing on the
-- stop's remembered position (else its selected member, else its first node).
function KeyGraph:moveStop(dir, wrap)
    local result = { moved = false }
    if not self:rerender() then
        return result
    end
    local node = self:currentNode()
    if node == nil then
        return result
    end
    return self:_moveStop(node, dir, wrap)
end

function KeyGraph:_moveStop(node, dir, wrap)
    local result = { moved = false, from = node, to = node }

    local stops = self:_stopOrder()
    if #stops <= 1 then
        return result
    end
    local idx = nil
    for i, stop in ipairs(stops) do
        if stop == node.stopKey then
            idx = i
            break
        end
    end
    if idx == nil then
        return result
    end
    local target = idx + dir
    if wrap then
        target = ((target - 1) % #stops) + 1
    end
    if target < 1 or target > #stops or target == idx then
        return result
    end

    local dest = KeyGraph.stopLanding(self.current, self.state, stops[target])
    if dest == nil then
        return result
    end
    self:_setCurrent(dest)
    result.to = dest
    result.moved = true
    return result
end

-- Move focus to a specific control (a node just revealed, a screen's chosen
-- landing). False when it isn't in the render.
function KeyGraph:focus(id)
    if id == nil or not self:rerender() then
        return false
    end
    local node = self.current:nodeAt(id)
    if node == nil then
        return false
    end
    self:_setCurrent(node)
    return true
end

-- Tier-1 focus sync from the game: if a node's backing object is `reference`,
-- move focus there. True if focus changed nodes.
function KeyGraph:focusByReference(reference)
    if reference == nil or self.current == nil then
        return false
    end
    for _, node in ipairs(self.current.order) do
        if node.id:referenceMatches(reference) then
            local changed = self.state.curKey ~= node.id
            self:_setCurrent(node)
            return changed
        end
    end
    return false
end

-- ---- tree operations (right/left semantics for expandable groups) ----

-- Is this node part of an expandable structure (itself a group, or under one)?
-- The host uses this to decide whether left/right get tree semantics.
function KeyGraph.inTree(node)
    local n = node
    while n ~= nil do
        if n.expandable then
            return true
        end
        n = n.parent
    end
    return false
end

-- Change a group's expansion: through its vtable override when declared, else
-- the persistent set.
function KeyGraph:_setExpanded(group, expanded)
    if expanded and group.vtable.onExpand ~= nil then
        group.vtable.onExpand()
        return
    end
    if not expanded and group.vtable.onCollapse ~= nil then
        group.vtable.onCollapse()
        return
    end
    if expanded then
        self.state.expanded[group.id.key] = true
    else
        self.state.expanded[group.id.key] = nil
    end
end

function KeyGraph:_firstChildOf(group)
    for _, node in ipairs(self.current.order) do
        if node.parent == group then
            return node
        end
    end
    return nil
end

-- Right on a group: expand (auto-recollapse when it turns out empty), or
-- descend into an expanded one. Right elsewhere in a tree: leaf (consume).
function KeyGraph:treeRight()
    local result = { kind = "none" }
    if not self:rerender() then
        return result
    end
    local node = self:currentNode()
    if node == nil then
        return result
    end

    if node.expandable and not node.expanded then
        self:_setExpanded(node, true)
        if not self:rerender() then
            return result
        end
        local header = self.current:nodeAt(node.id)
        if header == nil then
            return result
        end
        if self:_firstChildOf(header) == nil then
            -- A lazy drill-in that resolved to nothing: don't leave a silent
            -- empty-expanded node.
            self:_setExpanded(header, false)
            self:rerender()
            result.kind = "emptyGroup"
            return result
        end
        result.kind = "expanded"
        return result
    end

    if node.expandable and node.expanded then
        local child = self:_firstChildOf(node)
        if child == nil then
            result.kind = "leaf"
            return result
        end
        self:_setCurrent(child)
        result.kind = "descended"
        result.move = { moved = true, from = node, to = child }
        return result
    end

    result.kind = KeyGraph.inTree(node) and "leaf" or "none"
    return result
end

-- Left on an expanded group: collapse. Left elsewhere in a tree: ascend to the
-- nearest focusable ancestor.
function KeyGraph:treeLeft()
    local result = { kind = "none" }
    if not self:rerender() then
        return result
    end
    local node = self:currentNode()
    if node == nil then
        return result
    end

    if node.expandable and node.expanded then
        self:_setExpanded(node, false)
        self:rerender() -- focus stays on the header by identity
        result.kind = "collapsed"
        return result
    end

    local p = node.parent
    while p ~= nil do
        if p.focusable ~= false and self.current.nodes[p.id.key] ~= nil then
            local target = self.current:nodeAt(p.id)
            self:_setCurrent(target)
            result.kind = "ascended"
            result.move = { moved = true, from = node, to = target }
            return result
        end
        p = p.parent
    end

    result.kind = KeyGraph.inTree(node) and "leaf" or "none"
    return result
end

-- Home/end inside a tree: the first/last node sharing the focused node's
-- parent (its siblings at the current depth).
function KeyGraph:moveToSiblingEdge(first)
    local result = { moved = false }
    if not self:rerender() then
        return result
    end
    local node = self:currentNode()
    result.from = node
    result.to = node
    if node == nil then
        return result
    end

    local target = nil
    for _, n in ipairs(self.current.order) do
        if n.parent == node.parent then
            target = n
            if first then
                break
            end
        end
    end
    if target == nil or target == node then
        return result
    end
    self:_setCurrent(target)
    result.to = target
    result.moved = true
    return result
end

-- ---- letter navigation (typeAhead.lua) ----

-- The entries of the focused node's list, in order: the same list Home and End use -- the siblings in a tree, else
-- the row (left/right) or column (up/down) the node stands in.
function KeyGraph:listNodes(node)
    if KeyGraph.inTree(node) then
        local siblings = {}
        for _, n in ipairs(self.current.order) do
            if n.parent == node.parent then
                tinsert(siblings, n)
            end
        end
        return siblings
    end
    local back, forward = "up", "down"
    if node.transitions.left ~= nil or node.transitions.right ~= nil then
        back, forward = "left", "right"
    end
    local first, seen = node, { [node] = true }
    while first.transitions[back] ~= nil do
        local dest = self.current:nodeAt(first.transitions[back].destination)
        if dest == nil or seen[dest] then
            break
        end
        seen[dest] = true
        first = dest
    end
    local list, cur = { first }, first
    seen = { [first] = true }
    while cur.transitions[forward] ~= nil do
        local dest = self.current:nodeAt(cur.transitions[forward].destination)
        if dest == nil or seen[dest] then
            break
        end
        seen[dest] = true
        tinsert(list, dest)
        cur = dest
    end
    return list
end

-- The first node of the row a node sits in.
function KeyGraph:rowHead(node)
    local head, seen = node, { [node] = true }
    while head.transitions.left ~= nil do
        local dest = self.current:nodeAt(head.transitions.left.destination)
        if dest == nil or seen[dest] then
            break
        end
        seen[dest] = true
        head = dest
    end
    return head
end

-- A list of rows (a screen with config.rowList: the key bindings, one row per binding): the first node of every
-- row, top to bottom, and the index of the focused node's row. Rows are joined by their up and down edges.
function KeyGraph:rowHeads(node)
    local head = self:rowHead(node)
    local top, seen = head, { [head] = true }
    while top.transitions.up ~= nil do
        local dest = self.current:nodeAt(top.transitions.up.destination)
        if dest == nil or seen[dest] then
            break
        end
        dest = self:rowHead(dest)
        if seen[dest] then
            break
        end
        seen[dest] = true
        top = dest
    end
    local heads, current, cur = { top }, nil, top
    seen = { [top] = true }
    while cur.transitions.down ~= nil do
        local dest = self.current:nodeAt(cur.transitions.down.destination)
        if dest == nil then
            break
        end
        dest = self:rowHead(dest)
        if seen[dest] then
            break
        end
        seen[dest] = true
        tinsert(heads, dest)
        cur = dest
    end
    for i, h in ipairs(heads) do
        if h == head then
            current = i
        end
    end
    return heads, current
end

-- Home/end in a list of rows: the first node of the first or last row.
function KeyGraph:moveToRowEdge(first)
    local result = { moved = false }
    if not self:rerender() then
        return result
    end
    local node = self:currentNode()
    result.from = node
    result.to = node
    if node == nil then
        return result
    end
    local heads = self:rowHeads(node)
    local target = heads[first and 1 or #heads]
    if target ~= nil and target ~= node then
        self:_setCurrent(target)
        result.to = target
        result.moved = true
    end
    return result
end

-- The text a node is found by: its label announcement (the first one without another kind).
local function labelOf(node)
    for _, announcement in ipairs(node.vtable ~= nil and node.vtable.announcements or {}) do
        if announcement.kind == nil or announcement.kind == graph.kinds.label then
            local text = announcement.text
            if type(text) == "function" then
                local ok, value = pcall(text)
                text = ok and value or nil
            end
            if type(text) == "string" then
                return text
            end
        end
    end
    return nil
end

-- What a row is found by in a list of rows: the context it sits in (the binding's name), else its first node's label.
local function rowLabelOf(head)
    local parent = head.parent
    if parent ~= nil and parent.focusable == false then
        local label = labelOf(parent)
        if label ~= nil then
            return label
        end
    end
    return labelOf(head)
end

KeyGraph.labelOf = labelOf
KeyGraph.rowLabelOf = rowLabelOf

-- What a list filter on the focused entry's list covers (Builder:_applyListFilter), or nil where a list cannot be
-- filtered: a horizontal row, raw nodes. rowList: as for moveToText.
function KeyGraph:filterScope(rowList)
    if not self:rerender() then
        return nil
    end
    local node = self:currentNode()
    if node == nil or node.menuRow ~= true then
        return nil
    end
    if KeyGraph.inTree(node) then
        return { stopKey = node.stopKey, tree = true, parentKey = node.parent ~= nil and node.parent.id.key or nil }
    end
    if rowList then
        return { stopKey = node.stopKey, rowList = true }
    end
    if node.transitions.left ~= nil or node.transitions.right ~= nil then
        return nil
    end
    return { stopKey = node.stopKey }
end

-- Focus the entry of the current list that starts with text (cycle: the next one after the focused entry; else the
-- focused entry counts). A move result like move(); found is false when no entry starts with text. rowList: the
-- screen is a list of rows (config.rowList), searched by row (rowLabelOf), landing on a row's first node.
function KeyGraph:moveToText(text, cycle, rowList)
    local result = { moved = false, found = false }
    if not self:rerender() then
        return result
    end
    local node = self:currentNode()
    result.from = node
    result.to = node
    if node == nil then
        return result
    end
    local list, labels, current = nil, {}, nil
    local matchText = graph.typeAhead.matcher(text)
    if rowList and not KeyGraph.inTree(node) then
        list, current = self:rowHeads(node)
        for i, n in ipairs(list) do
            labels[i] = matchText(rowLabelOf(n))
        end
    else
        list = self:listNodes(node)
        for i, n in ipairs(list) do
            labels[i] = matchText(labelOf(n))
            if n == node then
                current = i
            end
        end
    end
    local index = graph.typeAhead.find(labels, current, text, cycle)
    if index == nil then
        return result
    end
    result.found = true
    local target = list[index]
    if target ~= node then
        self:_setCurrent(target)
        result.to = target
        result.moved = true
    end
    return result
end

-- ---- behavior invokers (the host announces fallbacks / state) ----

-- Run the focused control's primary activation. False = it has none.
function KeyGraph:activate()
    if not self:rerender() then
        return false
    end
    local node = self:currentNode()
    if node == nil or node.vtable.onActivate == nil then
        return false
    end
    node.vtable.onActivate()
    return true
end

-- Run the focused control's secondary activation. False = it has none.
function KeyGraph:secondary()
    if not self:rerender() then
        return false
    end
    local node = self:currentNode()
    if node == nil or node.vtable.onSecondary == nil then
        return false
    end
    node.vtable.onSecondary()
    return true
end

-- If the focused control adjusts horizontally (a slider), adjust and return
-- true; false = the caller should navigate instead.
function KeyGraph:tryAdjust(sign, large)
    if not self:rerender() then
        return false
    end
    local node = self:currentNode()
    if node == nil or node.vtable.onAdjust == nil then
        return false
    end
    node.vtable.onAdjust(sign, large)
    return true
end
