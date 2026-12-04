local testRunner = WowVision.testing.testRunner
local graph = WowVision.graph
local Builder = graph.Builder
local training = WowVision._trainingTestHarness.module

-- The trainer's service list (training.lua) on WoW: Forever: a tree-backed ScrollBox whose rows may sit under
-- category rows (the trainer's Categorize setting). The ScrollBox and the trainer API are stand-ins.

local GLOBALS = { "GetTrainerServiceInfo", "GetTrainerServiceCost", "ClassTrainerFrame" }

-- A tree node as the game's TreeDataProvider hands it out: the payload behind GetData, collapse state on the node.
local function treeNode(data, collapsed)
    return {
        data = data,
        GetData = function(self)
            return self.data
        end,
        IsCollapsed = function()
            return collapsed == true
        end,
    }
end

local function treeScrollBox(nodes)
    local provider = {
        GetRootNode = function() end,
        Find = function(_, index)
            return nodes[index]
        end,
    }
    return {
        GetDataProvider = function()
            return provider
        end,
        GetDataProviderSize = function()
            return #nodes
        end,
        FindFrame = function()
            return nil
        end,
    }
end

-- Renders the list over nodes with the game's API answering for skill indices 1 and 2 (WoW: Forever's return order).
local function renderList(nodes)
    local saved = {}
    for _, name in ipairs(GLOBALS) do
        saved[name] = _G[name]
    end
    local services = { [1] = "Bolt of Linen Cloth", [2] = "Brown Linen Vest" }
    GetTrainerServiceInfo = function(index)
        if index == nil then
            error("Usage: GetTrainerServiceInfo(index)")
        end
        return services[index], "available", 132149, 1, ""
    end
    GetTrainerServiceCost = function()
        return 0
    end
    ClassTrainerFrame = nil
    local ok, result = pcall(function()
        local builder = Builder:new()
        graph.nodes.scrollBoxList(builder, {
            scrollBox = treeScrollBox(nodes),
            key = "services",
            label = "Training",
            id = training.serviceId,
            emit = training.emitService,
        })
        local render = builder:build()
        local rows = {}
        for _, entry in ipairs(render.order) do
            local texts = {}
            for _, announcement in ipairs(entry.vtable.announcements or {}) do
                local text = graph.resolveText(announcement)
                if text ~= nil then
                    tinsert(texts, text)
                end
            end
            tinsert(rows, { key = entry.id.key, text = table.concat(texts, " | ") })
        end
        return rows
    end)
    for _, name in ipairs(GLOBALS) do
        _G[name] = saved[name]
    end
    if not ok then
        error(result, 0)
    end
    return result
end

testRunner:addSuite("Trainer services", {
    ["category rows read as headers and the services under them still read"] = function(t)
        local L = training.L
        local rows = renderList({
            treeNode({ categoryInfo = { name = "Cloth" } }),
            treeNode({ skillIndex = 1 }),
            treeNode({ categoryInfo = { name = "Armor" } }, true),
        })
        t:assertEqual(#rows, 3)
        t:assertEqual(rows[1].key, "services:category:Cloth")
        t:assertEqual(rows[1].text, "Cloth | " .. L["Expanded"])
        t:assertEqual(rows[2].key, "services:1")
        t:assertEqual(rows[2].text:sub(1, #"Bolt of Linen Cloth"), "Bolt of Linen Cloth")
        t:assertEqual(rows[3].text, "Armor | " .. L["Collapsed"])
    end,

    ["a list without categories reads its services as before"] = function(t)
        local rows = renderList({ treeNode({ skillIndex = 1 }), treeNode({ skillIndex = 2 }) })
        t:assertEqual(#rows, 2)
        t:assertEqual(rows[2].key, "services:2")
        t:assertEqual(rows[2].text:sub(1, #"Brown Linen Vest"), "Brown Linen Vest")
    end,

    ["a row with neither a service nor a category is left out"] = function(t)
        local rows = renderList({ treeNode({ skillIndex = 1 }), treeNode({}) })
        t:assertEqual(#rows, 1)
    end,
})
