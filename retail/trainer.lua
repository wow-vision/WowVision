-- The trainer window (core/windows/training.lua) on Retail and WoW: Forever.
local module = WowVision.base.windows.training

-- WoW: Forever turns Train on only while it draws the selected row, so on
-- opening the window the first learnable service can be selected (or the
-- frame can have no selection at all) while Train stays off until that row
-- is clicked. One frame after the window opens, and after each purchase,
-- this finishes the game's own selection: a learnable selected row gets the
-- game's row click; no selection, or one that is no longer learnable after
-- a purchase, goes to the game's own nearest learnable service. Then Train
-- works straight away, and pressing it again and again learns them all.
--
-- Only with a trainer NPC open. The hunter's Beast Training on WoW: Forever
-- opens the same window with no NPC (camelot/petTraining.lua), and there the
-- game lets only its own UI buy: a selection made by this code is addon
-- code's, so the Train click that follows runs tainted and BuyTrainerService
-- is ADDON_ACTION_FORBIDDEN. In the pet's window the player selects with the
-- row's own click (a secure click), and Train buys that.
local purchasePending = false
local hookedTrainButton = nil

local function trainerNpcOpen()
    local manager = C_PlayerInteractionManager
    if manager == nil or manager.IsInteractingWithNpcOfType == nil then
        return false
    end
    if Enum == nil or Enum.PlayerInteractionType == nil or Enum.PlayerInteractionType.Trainer == nil then
        return false
    end
    local ok, interacting = pcall(manager.IsInteractingWithNpcOfType, Enum.PlayerInteractionType.Trainer)
    return ok and interacting == true
end
module.trainerNpcOpen = trainerNpcOpen

local function selectedRow(frame)
    local selected = frame.selectedService
    if selected == 0 then
        return frame.skillStepButton
    end
    return frame.ScrollBox:FindFrameByPredicate(function(row, elementData)
        elementData = module.servicePayload(elementData)
        return elementData ~= nil and elementData.displayIndex == selected
    end)
end

local function finishSelection(afterPurchase)
    local frame = ClassTrainerFrame
    if frame == nil or not frame:IsShown() or frame.ScrollBox == nil then
        return
    end
    if not trainerNpcOpen() then
        return
    end
    local trainButton = frame.TrainButton
    if trainButton == nil or trainButton:IsEnabled() then
        return
    end
    local row = frame.selectedService ~= nil and selectedRow(frame) or nil
    if row ~= nil and row.isAvailable then
        row:Click("LeftButton")
    elseif (frame.selectedService == nil or afterPurchase) and ClassTrainer_SelectNearestLearnableSkill ~= nil then
        ClassTrainer_SelectNearestLearnableSkill()
    end
end

-- The list out of step with the trainer. The game builds the service list when it hears TRAINER_UPDATE (and when a
-- service's name arrives) and keeps it until the next time. A row holds no service, only an index into the
-- trainer's live data, and training.lua reads every label from that live data. So when the live data changes and
-- the list is not rebuilt -- a service leaves or joins after a purchase -- the rows read one service off from
-- there on, and the last service has no row at all: it cannot be reached until something makes the game rebuild
-- its list, such as a name arriving for a row that scrolls into view.
--
-- The trainer screen calls module.watchServiceList on every render. Out of step means: the list holds another
-- number of services than the trainer has, or a row on screen shows another name than the trainer has under the
-- row's index. When that lasts longer than the game's own update could take, the game's ClassTrainerFrame_Update
-- rebuilds the list, keeping the scroll position. As with the selection below, only at a trainer NPC: in the
-- pet's window anything addon code touched makes the Train click forbidden, so there the case is only recorded.
-- Every case goes to the saved trail WowVisionDump.trainer (on disk after /reload or logout, the newest last).
local STALE_DELAY = 0.3
local MAX_REBUILDS = 20
local TRAIL_SIZE = 60
local staleSince = nil
local rebuilds = 0
local leftRecorded = false
local lastPurchase = nil
local lastUpdate = nil

local function now()
    return GetTime ~= nil and GetTime() or 0
end

local function trail(line)
    WowVisionDump = WowVisionDump or {}
    local lines = WowVisionDump.trainer
    if type(lines) ~= "table" then
        lines = {}
        WowVisionDump.trainer = lines
    end
    lines[#lines + 1] = (date ~= nil and date("%Y-%m-%d %H:%M:%S") or "") .. " " .. line
    while #lines > TRAIL_SIZE do
        table.remove(lines, 1)
    end
end

local function since(moment)
    if moment == nil then
        return "none"
    end
    return string.format("%.1f s ago", now() - moment)
end

-- How many services the game's list holds, folded categories included; nil when it cannot be told.
local function listedServices(scrollBox)
    local provider = scrollBox.GetDataProvider ~= nil and scrollBox:GetDataProvider() or nil
    if provider == nil then
        return nil
    end
    if provider.GetRootNode == nil then
        return provider.GetSize ~= nil and provider:GetSize() or nil
    end
    local count = 0
    for _, node in ipairs(provider:GetRootNode():GetNodes()) do
        local data = node:GetData()
        if type(data) == "table" and data.categoryInfo ~= nil then
            count = count + node:GetSize()
        else
            count = count + 1
        end
    end
    return count
end

-- What is out of step, as a line for the trail, or nil when the list matches the trainer. The profession's next
-- rank has its own button above the list and no row.
local function staleReason(frame)
    local listed = listedServices(frame.ScrollBox)
    if listed == nil then
        return nil
    end
    local live = GetNumTrainerServices() or 0
    if GetTrainerServiceStepIndex ~= nil and GetTrainerServiceStepIndex() ~= nil then
        live = live - 1
    end
    if listed ~= live then
        return string.format("the list holds %d services, the trainer has %d", listed, live)
    end
    local reason = nil
    if frame.ScrollBox.ForEachFrame ~= nil then
        frame.ScrollBox:ForEachFrame(function(row)
            if reason ~= nil or row.name == nil or row.name.GetText == nil or row.GetID == nil then
                return
            end
            local shown = row.name:GetText()
            local name = GetTrainerServiceInfo(row:GetID())
            if name ~= nil and shown ~= nil and shown ~= name then
                reason = string.format("row %d shows %s, the trainer has %s there", row:GetID(), shown, name)
            end
        end)
    end
    return reason
end

function module.watchServiceList()
    local frame = ClassTrainerFrame
    if frame == nil or frame.ScrollBox == nil or not frame:IsShown() then
        staleSince = nil
        return
    end
    local reason = staleReason(frame)
    if reason == nil then
        staleSince = nil
        return
    end
    if staleSince == nil then
        staleSince = now()
        return
    end
    if now() - staleSince < STALE_DELAY then
        return
    end
    staleSince = nil
    local canRebuild = trainerNpcOpen() and rebuilds < MAX_REBUILDS and ClassTrainerFrame_Update ~= nil
    if not canRebuild and leftRecorded then
        return
    end
    trail(
        reason
            .. "; last Train click "
            .. since(lastPurchase)
            .. ", the game's last list update "
            .. since(lastUpdate)
            .. "; "
            .. (canRebuild and "list rebuilt" or "left as it is")
    )
    if canRebuild then
        rebuilds = rebuilds + 1
        ClassTrainerFrame_Update(true)
        finishSelection(false)
    else
        leftRecorded = true
    end
end

module:registerEvent("event", "TRAINER_SHOW")
module:registerEvent("event", "TRAINER_UPDATE")

function module:onEvent(event)
    if event == "TRAINER_SHOW" then
        purchasePending = false
        staleSince, rebuilds, leftRecorded, lastPurchase, lastUpdate = nil, 0, false, nil, now()
        C_Timer.After(0, function()
            local trainButton = ClassTrainerFrame ~= nil and ClassTrainerFrame.TrainButton or nil
            if trainButton ~= nil and hookedTrainButton ~= trainButton then
                hookedTrainButton = trainButton
                trainButton:HookScript("OnClick", function()
                    purchasePending = true
                    lastPurchase = now()
                end)
            end
            finishSelection(false)
        end)
    elseif event == "TRAINER_UPDATE" then
        lastUpdate = now()
        local afterPurchase = purchasePending
        purchasePending = false
        C_Timer.After(0, function()
            finishSelection(afterPurchase)
        end)
    end
end
