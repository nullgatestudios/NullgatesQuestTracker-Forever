local addonName, ns = ...

-- Localized Lua & WoW API bindings for performance
local CreateFrame = CreateFrame
local IsShiftKeyDown = IsShiftKeyDown
local IsInGroup = IsInGroup

local API = ns.API

local QuestAutomationModule = {}
ns.QuestAutomationModule = QuestAutomationModule
ns:RegisterModule("QuestAutomationModule", QuestAutomationModule)

local eventFrame = CreateFrame("Frame")
QuestAutomationModule.eventFrame = eventFrame
QuestAutomationModule.isEnabled = false

local function GetConfig()
    return ns.db.questAutomation
end

local function IsBypassed(cfg)
    return cfg.shiftBypass ~= false and IsShiftKeyDown()
end

-- A quest offered by another player (party share) rather than by an NPC or object
local function IsSharedQuestOffer()
    return UnitExists("questnpc") and UnitIsPlayer("questnpc") and true or false
end

-- ===========================================================================
-- Quest Automation Handlers
-- ===========================================================================

-- Sharing a quest (QuestLogPushQuest) only works during a mouse click or key press; from a
-- timer or an event the game blocks it. Accepted quests wait here and are shared on the next
-- click in the game world.
local pendingShares = {}
local shareBlocked = false
local shareHooked = false

local function FlushPendingShares()
    if not next(pendingShares) then return end
    if shareBlocked or not (IsInGroup and IsInGroup()) then
        wipe(pendingShares)
        return
    end
    for questID in pairs(pendingShares) do
        pendingShares[questID] = nil
        if API.IsQuestInLog(questID) and API.IsQuestPushable(questID) then
            API.ShareQuest(questID)
        end
    end
end

local function OnQuestAccepted(questID)
    local cfg = GetConfig()
    if not cfg.autoShare or IsBypassed(cfg) or not questID or shareBlocked then return end
    if not (IsInGroup and IsInGroup()) then return end

    pendingShares[questID] = true
    if not shareHooked and WorldFrame and WorldFrame.HookScript then
        shareHooked = true
        WorldFrame:HookScript("OnMouseDown", FlushPendingShares)
    end
end

-- If the game still refuses the share, stop trying for this session instead of repeating the error
local function OnActionBlocked(blockedAddon, func)
    if blockedAddon ~= addonName or not (func and tostring(func):find("QuestLogPushQuest", 1, true)) then return end
    if shareBlocked then return end
    shareBlocked = true
    wipe(pendingShares)
    if ns.Print then
        ns.Print(ns.L["The game blocked auto-share; share quests with the tracker's Share button instead."])
    end
end

local function OnQuestDetail()
    local cfg = GetConfig()
    if IsBypassed(cfg) then return end
    if QuestFlagsPVP and QuestFlagsPVP() then return end -- PvP-flagging quests always need a confirmation

    -- Auto-accept quests are already accepted by the server; acknowledging just closes the dialog
    if QuestGetAutoAccept and QuestGetAutoAccept() then
        if cfg.autoAcceptNPC and AcknowledgeAutoAcceptQuest then
            AcknowledgeAutoAcceptQuest()
        end
        return
    end

    if IsSharedQuestOffer() then
        if cfg.autoAcceptShared then
            AcceptQuest()
        end
    elseif cfg.autoAcceptNPC then
        AcceptQuest()
    end
end

local function OnQuestProgress()
    local cfg = GetConfig()
    if not cfg.autoTurnIn or IsBypassed(cfg) then return end
    if IsQuestCompletable and IsQuestCompletable() then
        CompleteQuest()
    end
end

local function OnQuestComplete()
    local cfg = GetConfig()
    if not cfg.autoTurnIn or IsBypassed(cfg) then return end

    -- Quests that cost money ask for confirmation in Blizzard's UI; leave those to the player
    if GetQuestMoneyToGet and (GetQuestMoneyToGet() or 0) > 0 then return end

    -- Multiple reward choices: pause so the player can pick their reward
    local numChoices = (GetNumQuestChoices and GetNumQuestChoices()) or 0
    if numChoices > 1 then return end

    -- Matches Blizzard's QuestRewardCompleteButton: index 1 for a single choice, 0 when there is none
    GetQuestReward(numChoices == 1 and 1 or 0)
end

local function OnGossipShow()
    local cfg = GetConfig()
    if not cfg.autoAcceptNPC or IsBypassed(cfg) then return end
    if C_GossipInfo and C_GossipInfo.GetAvailableQuests then
        local available = C_GossipInfo.GetAvailableQuests()
        if available and #available == 1 and not available[1].isTrivial then
            C_GossipInfo.SelectAvailableQuest(available[1].questID)
        end
    end
end

local function OnQuestGreeting()
    local cfg = GetConfig()
    if not cfg.autoAcceptNPC or IsBypassed(cfg) then return end
    if GetNumAvailableQuests and GetNumAvailableQuests() == 1 then
        SelectAvailableQuest(1)
    end
end

-- ===========================================================================
-- Lifecycle & Event Handlers
-- ===========================================================================

local handlers = {
    QUEST_ACCEPTED = function(arg1, arg2)
        -- Modern clients pass questID; older clients pass (questLogIndex, questID)
        OnQuestAccepted(arg2 or arg1)
    end,
    QUEST_DETAIL = OnQuestDetail,
    QUEST_PROGRESS = OnQuestProgress,
    QUEST_COMPLETE = OnQuestComplete,
    GOSSIP_SHOW = OnGossipShow,
    QUEST_GREETING = OnQuestGreeting,
    ADDON_ACTION_BLOCKED = OnActionBlocked,
}

local function OnEvent(_, event, ...)
    local handler = handlers[event]
    if handler then handler(...) end
end

function QuestAutomationModule:Enable()
    if self.isEnabled then return end
    self.isEnabled = true
    for event in pairs(handlers) do
        eventFrame:RegisterEvent(event)
    end
    eventFrame:SetScript("OnEvent", OnEvent)
end

function QuestAutomationModule:Disable()
    if not self.isEnabled then return end
    self.isEnabled = false
    eventFrame:UnregisterAllEvents()
    eventFrame:SetScript("OnEvent", nil)
end

function QuestAutomationModule:Initialize()
    if not ns.IsModuleEnabled("questAutomation") then
        self:Disable()
        return
    end
    self:Enable()
end
