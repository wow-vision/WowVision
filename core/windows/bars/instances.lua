local module = WowVision.base.windows.bars
local L = module.L

WowVision.components.createComponent("bars", {
    key = "mainActionBar",
    type = "MainActionBar",
    label = L["Action Bar"],
})

WowVision.components.createComponent("bars", {
    key = "petActionBar",
    type = "PetActionBar",
    label = L["Pet Bar"],
})

WowVision.components.createComponent("bars", {
    key = "stanceBar",
    type = "StanceBar",
    label = L["Stance Bar"],
})

-- The shaman totem bar: only on the clients whose interface has one (the frame is made by the game's own files
-- before any addon loads, so it is there now or never).
if MultiCastActionBarFrame ~= nil then
    WowVision.components.createComponent("bars", {
        key = "totemBar",
        type = "TotemBar",
        label = L["Totem Bar"],
    })
end

WowVision.components.createComponent("bars", {
    key = "bottomLeftBar",
    type = "GenericActionBar",
    label = L["Bottom Left Bar"],
    frame = MultiBarBottomLeft,
})

WowVision.components.createComponent("bars", {
    key = "bottomRightBar",
    type = "GenericActionBar",
    label = L["Bottom Right Bar"],
    frame = MultiBarBottomRight,
})

WowVision.components.createComponent("bars", {
    key = "rightBar",
    type = "GenericActionBar",
    label = L["Right Bar"],
    frame = MultiBarRight,
})

WowVision.components.createComponent("bars", {
    key = "rightBar2",
    type = "GenericActionBar",
    label = L["Right Bar 2"],
    frame = MultiBarLeft,
})

-- Action Bars 6, 7 and 8 (the frames MultiBar5, 6 and 7), named as the game's options name them. A client without
-- the frames has no such bars; one that has them lists each while the game shows it.
local MORE_BARS = {
    { key = "actionBar6", label = L["Action Bar 6"], frame = MultiBar5 },
    { key = "actionBar7", label = L["Action Bar 7"], frame = MultiBar6 },
    { key = "actionBar8", label = L["Action Bar 8"], frame = MultiBar7 },
}
for _, bar in ipairs(MORE_BARS) do
    if bar.frame ~= nil then
        WowVision.components.createComponent("bars", {
            key = bar.key,
            type = "GenericActionBar",
            label = bar.label,
            frame = bar.frame,
        })
    end
end
