-- TorporSim: CharacterFrame badges + side panel, loot/roll/bag highlight, upgrade notice (spec 3, 5), quest reward picker.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local O = {}
ns.Overlay = O

local SLOTBTN = { [1] = "CharacterHeadSlot", [2] = "CharacterNeckSlot", [3] = "CharacterShoulderSlot", [15] = "CharacterBackSlot",
    [5] = "CharacterChestSlot", [9] = "CharacterWristSlot", [10] = "CharacterHandsSlot", [6] = "CharacterWaistSlot",
    [7] = "CharacterLegsSlot", [8] = "CharacterFeetSlot", [11] = "CharacterFinger0Slot", [12] = "CharacterFinger1Slot",
    [13] = "CharacterTrinket0Slot", [14] = "CharacterTrinket1Slot", [16] = "CharacterMainHandSlot",
    [17] = "CharacterSecondaryHandSlot", [18] = "CharacterRangedSlot" }
local COLORS = { green = { 0, 1, 0, 1 }, yellow = { 1, 0.82, 0, 1 }, red = { 1, 0.1, 0.1, 1 } }

local function ui() local d = _G.TorporSimDB; return d and d.ui or {} end
local function opt(k, default) local v = ui()[k]; if v == nil then return default end return v end
local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...) local ok, a, b, c, d, e, g, h = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d), NS(e), NS(g), NS(h) end end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function fmt(g) return string.format("%+.1f", g) end

-- green: wearing #1; yellow: wearing a listed item; red: unlisted/empty with an upgrade; nil: no data.
function O.BadgeFor(row)
    if not row then return nil end
    if row.badge then return row.badge end
    local top = row.top
    if not top or #top == 0 then return nil end
    for _, e in ipairs(top) do
        if e.owned == "equipped" then return e.rank == 1 and "green" or "yellow" end
    end
    return "red"
end

-- Light text for a wanted item: "TorporSim: #N for <slot>, +EP" (line 1 of the tooltip, owned by Task A).
local function lineFor(id)
    local l1
    if ns.TooltipLines then l1 = ns.TooltipLines(id) end
    if not l1 and ns.TooltipLine then l1 = ns.TooltipLine(id) end
    return l1
end
-- in the plan (or a leveling upgrade you can wear now) and not owned
local function wantedUnowned(id)
    if not id then return false end
    local wanted = (ns.Wanted and ns.Wanted(id)) or (ns.Level and ns.Level.UpgradeGain(id))
    if not wanted then return false end
    local own = ns.OwnedItems and ns.OwnedItems() or {}
    return not own[id]
end

---------------------------------------------------------------- paper doll
local badges = setmetatable({}, { __mode = "k" })
function O.RefreshBadges()
    if not _G.CharacterFrame or not _G.CreateFrame or not ns.SlotRows then return end
    local on = opt("paperdoll", true)
    local rows = on and ns.SlotRows() or {}
    local by = {}
    for _, r in ipairs(rows) do by[r.slot] = r end
    for slot, name in pairs(SLOTBTN) do
        local b = _G[name]
        if b then
            local bd = badges[b]
            local color = COLORS[O.BadgeFor(by[slot]) or ""]
            if color and not bd then
                bd = { tex = b:CreateTexture(nil, "OVERLAY"), txt = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall") }
                bd.tex:SetSize(8, 8); bd.tex:SetPoint("TOPRIGHT", b, "TOPRIGHT", -1, -1)
                bd.txt:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -1, 2)
                badges[b] = bd
            end
            if bd then
                if color then
                    bd.tex:SetColorTexture(color[1], color[2], color[3], color[4]); bd.tex:Show()
                    local g = by[slot].gain
                    bd.txt:SetText(g and g > 0 and fmt(g) or ""); bd.txt:Show()
                else bd.tex:Hide(); bd.txt:Hide() end
            end
        end
    end
end

---------------------------------------------------------------- side panel
local panel
local function panelRefresh()
    if not panel or not ns.SlotRows then return end
    local rows = ns.SlotRows()
    for i, line in ipairs(panel.lines) do
        local r = rows[i]
        if r then
            local g = r.gain and r.gain > 0 and (" " .. fmt(r.gain) .. " EP") or ""
            line.slot = r.slot
            line.text:SetText((r.slotName or "") .. g)
            line:Show()
        else line:Hide() end
    end
end
function O.TogglePanel()
    if not _G.CharacterFrame or not _G.CreateFrame then return end
    if not panel then
        local f = _G.CreateFrame("Frame", "TorporSimSidePanel", _G.CharacterFrame, "BasicFrameTemplateWithInset")
        f:SetSize(300, 440); f:SetPoint("TOPLEFT", _G.CharacterFrame, "TOPRIGHT", -32, 0)
        f.lines = {}
        for i = 1, 17 do
            local b = _G.CreateFrame("Button", nil, f)
            b:SetSize(270, 20); b:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -30 - (i - 1) * 22)
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            b.text:SetPoint("LEFT", b, "LEFT", 0, 0)
            b:SetScript("OnClick", function(self)
                local UI = ns.UI or (_G.TorporSim and _G.TorporSim.UI)
                if UI and UI.Open then UI.Open("gear"); if ns.Panels and ns.Panels.Focus then ns.Panels.Focus(self.slot) end end
            end)
            f.lines[i] = b
        end
        panel = f
        f:Hide()
    end
    if panel:IsShown() then panel:Hide() else panelRefresh(); panel:Show() end
end

---------------------------------------------------------------- loot / roll / bags
local borders = setmetatable({}, { __mode = "k" })
local function border(btn)
    local b = borders[btn]
    if b then return b end
    b = { label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") }
    b.label:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -2, -2)
    for i, a in ipairs({ "TOPLEFT", "BOTTOMLEFT", "TOPLEFT", "TOPRIGHT" }) do
        local t = btn:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(0, 1, 0, 1)
        if i <= 2 then t:SetPoint(a, btn, a, 0, 0); t:SetPoint(i == 1 and "TOPRIGHT" or "BOTTOMRIGHT", btn, i == 1 and "TOPRIGHT" or "BOTTOMRIGHT", 0, 0); t:SetHeight(2)
        else t:SetPoint(a, btn, a, 0, 0); t:SetPoint(i == 3 and "BOTTOMLEFT" or "BOTTOMRIGHT", btn, i == 3 and "BOTTOMLEFT" or "BOTTOMRIGHT", 0, 0); t:SetWidth(2) end
        b[i] = t
    end
    borders[btn] = b
    return b
end
local function setBorder(btn, on, text)
    local b = on and border(btn) or borders[btn]
    if not b then return end
    for i = 1, 4 do if on then b[i]:Show() else b[i]:Hide() end end
    b.label:SetText(on and text or "")
end

function O.RefreshLoot()
    if not _G.GetLootSlotLink then return end
    for i = 1, 4 do
        local btn = _G["LootButton" .. i]
        if btn then
            local slot = btn.slot
            local id = slot and idOf(pc(_G.GetLootSlotLink, slot))
            local on = wantedUnowned(id)
            local w = on and ns.Wanted and ns.Wanted(id)
            setBorder(btn, on, w and ("#" .. w.rank) or (on and "+" or ""))
        end
    end
end
function O.ClearLoot() for btn in pairs(borders) do setBorder(btn, false) end end

local rollText = setmetatable({}, { __mode = "k" })
function O.RefreshRoll(frame)
    if not frame or not _G.GetLootRollItemLink then return end
    -- John's badge (Rolls.lua) says it all, plan rank included: no second line then
    local john = ns.Rolls and pc(ns.Rolls.Paint, frame)
    if john then if rollText[frame] then rollText[frame]:SetText("") end return end
    local id = idOf(pc(_G.GetLootRollItemLink, frame.rollID))
    local fs = rollText[frame]
    if not fs then
        if not id then return end
        fs = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 8, 2)
        rollText[frame] = fs
    end
    fs:SetText(id and ns.Wanted and ns.Wanted(id) and lineFor(id) or "")
end

local bagMarks = setmetatable({}, { __mode = "k" })
function O.RefreshBags(frame)
    if not opt("bags", false) or not frame then return end
    local C = _G.C_Container
    local getlink = (C and C.GetContainerItemLink) or _G.GetContainerItemLink
    if not getlink then return end
    local name = pc(frame.GetName, frame)
    local bag = pc(frame.GetID, frame)
    for i = 1, tonumber(frame.size) or 0 do
        local btn = name and _G[name .. "Item" .. i]
        if btn then
            local id = idOf(pc(getlink, bag, pc(btn.GetID, btn)))
            local gain = id and ns.Wanted and ns.Wanted(id) and ns.Delta and ns.Delta(id)
            if not gain and id and ns.Level then gain = ns.Level.UpgradeGain(id) end
            local t = bagMarks[btn]
            if gain and gain > 0 then
                if not t then t = btn:CreateTexture(nil, "OVERLAY"); t:SetAllPoints(btn); bagMarks[btn] = t end
                t:SetColorTexture(0, 1, 0, 0.25); t:Show()
            elseif t then t:Hide() end
        end
    end
end

---------------------------------------------------------------- upgrade notice
local prev, notified = nil, {}
-- Scan bags (not equipped) for listed items that are an upgrade; notice once per item id. prime: no notice.
function O.Scan(prime)
    if not (ns.OwnedItems and ns.Wanted) then return end
    local own, cur = ns.OwnedItems(), {}
    for id in pairs(own) do cur[id] = true end
    if prev and not prime then
        for id in pairs(cur) do
            if not prev[id] and not notified[id] then
                local w = ns.Wanted(id)
                local gain, _, flag
                if w and ns.Delta then gain, _, flag = ns.Delta(id) end
                -- unlisted equipped item: gain unknown, show the absolute EP (never invent a delta)
                if w and (not ns.Delta or (gain and gain > 0) or flag == "unlisted") then
                    notified[id] = true
                    local link = select(2, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo or function() end, id)) or ("item:" .. id)
                    print(string.format(L["TorporSim: %s is #%d for %s, %s EP - equip it"], link, w.rank,
                        ns.SlotName and ns.SlotName(w.slot) or tostring(w.slot), fmt(gain or w.ep or 0)))
                end
            end
        end
    end
    prev = cur
end

---------------------------------------------------------------- quest reward picker (marks a choice; never selects one)
local function inCombat() return _G.InCombatLockdown and _G.InCombatLockdown() end
local function sellPrice(id)
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if not info then return nil end
    local r = { pcall(info, id) } -- sellPrice is GetItemInfo's 11th value
    return r[1] and tonumber(NS(r[12])) or nil
end

-- items[i] = {id, price} -> index, "upgrade"|"vendor", gear % | nil. A plan item (highest EP gain) beats a gear upgrade
-- (Level.lua score: plan Pawn weights, class/armor rules), which beats the highest vendor price.
function O.QuestPick(items)
    local best, bk, bv, bpct
    for i, it in ipairs(items) do
        local id = it.id
        local d = id and ns.Wanted and ns.Wanted(id) and ns.Delta and ns.Delta(id)
        local g = id and ns.Level and ns.Level.UpgradeGain and ns.Level.UpgradeGain(id)
        local k, v
        if type(d) == "number" and d > 0 then k, v = 3, d
        elseif g then k, v = 2, g
        elseif (it.price or 0) > 0 then k, v = 1, it.price end
        if k and (not bk or k > bk or (k == bk and v > bv)) then
            best, bk, bv = i, k, v
            bpct = g and ns.Level.GearPct and ns.Level.GearPct(g) or nil
        end
    end
    if not best then return nil end
    return best, bk > 1 and "upgrade" or "vendor", bk > 1 and bpct or nil
end

local questMarks, tipHooked = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local function questButtons(log)
    local f = _G.QuestInfoRewardsFrame
    if f and type(f.RewardButtons) == "table" and #f.RewardButtons > 0 then return f.RewardButtons end
    local out = {}
    for i = 1, 10 do
        local b = _G["QuestInfoRewardsFrameQuestInfoItem" .. i] or _G[(log and "QuestLogItem" or "QuestRewardItem") .. i]
        if not b then break end
        out[i] = b
    end
    return out
end
local function questTip(btn)
    local t, tip = questMarks[btn], _G.GameTooltip
    if t and tip and pc(tip.IsOwned, tip, btn) ~= false then tip:AddLine(t, 0.2, 1, 0.2); tip:Show() end
end

-- log: the quest log's choices (else the quest giver's: detail or reward panel)
function O.RefreshQuest(log)
    local btns = questButtons(log)
    for _, b in ipairs(btns) do if questMarks[b] then questMarks[b] = nil; setBorder(b, false) end end
    if not opt("questReward", true) or inCombat() then return end
    local num, link = _G.GetNumQuestChoices, _G.GetQuestItemLink
    if log then num, link = _G.GetNumQuestLogChoices, _G.GetQuestLogItemLink end
    local n = tonumber((pc(num))) or 0
    if n < 2 then return end
    local items = {}
    for i = 1, n do
        local id = idOf(pc(link, "choice", i))
        items[i] = { id = id, price = id and sellPrice(id) }
    end
    local best, kind, pct = O.QuestPick(items)
    if not best then return end
    local btn
    for _, b in ipairs(btns) do if b.type == "choice" and pc(b.GetID, b) == best then btn = b end end
    if not btn and btns[best] and btns[best].type == nil then btn = btns[best] end
    if not btn then return end
    if kind == "upgrade" then
        questMarks[btn] = pct and string.format(L["TorporSim: best for you (%+.1f%%)"], pct) or L["TorporSim: best for you"]
        setBorder(btn, true, pct and string.format("%+.1f%%", pct) or "+")
    else
        questMarks[btn] = L["TorporSim: best vendor value"]
        setBorder(btn, true, "|TInterface\\MoneyFrame\\UI-GoldIcon:0|t")
    end
    if btn.HookScript and not tipHooked[btn] then tipHooked[btn] = true; btn:HookScript("OnEnter", questTip) end
    return btn
end

---------------------------------------------------------------- hooking (PLAYER_LOGIN only)
local hooked = {}
function O.Install()
    if _G.CharacterFrame and not hooked.char and _G.CharacterFrame.HookScript then
        hooked.char = true
        _G.CharacterFrame:HookScript("OnShow", O.RefreshBadges)
        if _G.CreateFrame then
            local b = _G.CreateFrame("Button", "TorporSimCharButton", _G.CharacterFrame, "UIPanelButtonTemplate")
            b:SetSize(70, 20); b:SetPoint("TOPRIGHT", _G.CharacterFrame, "TOPRIGHT", -40, -34)
            b:SetText("TorporSim")
            b:SetScript("OnClick", O.TogglePanel)
        end
    end
    if _G.hooksecurefunc then
        if _G.LootFrame_Update and not hooked.loot then hooked.loot = true; _G.hooksecurefunc("LootFrame_Update", O.RefreshLoot) end
        for i = 1, 4 do
            local f = _G["GroupLootFrame" .. i]
            if f and f.HookScript and not hooked["roll" .. i] then
                hooked["roll" .. i] = true
                f:HookScript("OnShow", function(self) O.RefreshRoll(self) end)
            end
        end
        -- quest rewards: QuestInfo (giver detail/reward and the log), the classic quest log, the reward panel
        if _G.QuestInfo_Display and not hooked.questInfo then
            hooked.questInfo = true
            _G.hooksecurefunc("QuestInfo_Display", Guard("Overlay.QuestInfo", function()
                local qi = _G.QuestInfoFrame
                O.RefreshQuest(qi and qi.questLog and true or false)
            end))
        end
        if _G.QuestLog_UpdateQuestDetails and not hooked.questLog then
            hooked.questLog = true
            _G.hooksecurefunc("QuestLog_UpdateQuestDetails", Guard("Overlay.QuestLog", function() O.RefreshQuest(true) end))
        end
    end
    local rp = _G.QuestFrameRewardPanel
    if rp and rp.HookScript and not hooked.questPanel then
        hooked.questPanel = true
        rp:HookScript("OnShow", Guard("Overlay.QuestPanel", function() O.RefreshQuest(false) end))
    end
    O.InstallBags() -- no snapshot here: bags are still empty at PLAYER_LOGIN; the first OWNED/BAG_UPDATE_DELAYED scan primes
end
function O.InstallBags()
    if opt("bags", false) and _G.hooksecurefunc and _G.ContainerFrame_Update and not hooked.bags then
        hooked.bags = true
        _G.hooksecurefunc("ContainerFrame_Update", O.RefreshBags)
    end
end

function O.OnEvent(event)
    if event == "PLAYER_LOGIN" then O.Install()
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then O.RefreshBadges(); panelRefresh()
    elseif event == "BAG_UPDATE_DELAYED" and not ns.On then O.Scan()
    elseif event == "LOOT_OPENED" then O.RefreshLoot()
    elseif event == "LOOT_CLOSED" then O.ClearLoot()
    elseif event == "QUEST_COMPLETE" then -- after Blizzard has laid out the reward buttons
        local T = _G.C_Timer
        if T and T.After then T.After(0, Guard("Overlay.QuestComplete", function() O.RefreshQuest(false) end)) else O.RefreshQuest(false) end
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "LOOT_OPENED", "LOOT_CLOSED", "QUEST_COMPLETE" }) do f:RegisterEvent(e) end
    f:SetScript("OnEvent", Guard("Overlay.OnEvent", function(_, e) O.OnEvent(e) end))
end
if ns.On then
    ns.On("PLAN", function() O.RefreshBadges(); panelRefresh() end)
    -- OWNED fires after Wanted.lua drops its owned cache, so the scan never reads stale bags
    ns.On("OWNED", function() O.RefreshBadges(); panelRefresh(); O.Scan() end)
    ns.On("OPTIONS", function() O.InstallBags(); O.RefreshBadges() end)
end
