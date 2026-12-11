-- TorporSim: Crafts > Disenchant (owner 2026-12-09, layout ideas after another addon's Disenchanting screen; no code, text or art
-- taken). Three tabs: Auction House (items worth more disenchanted than their buyout), My Bags (sell or disenchant), Find a Material
-- (which items break into a dust, essence or shard, cheapest first); the right panel shows what the picked item breaks into.
-- What disenchanting gives: OneForAll's Data/Disenchant.lua (Smoergi, GPL-3.0-or-later; its own estimate from the well-known Classic
-- chances: green armor mostly dust, green weapons mostly essence, sometimes a shard; blue a shard; purple shards or a Nexus Crystal),
-- data only, rewritten here. The item-level brackets agree with the Forever client's ItemDisenchantLoot (wago.tools, build
-- 1.60.1.71309), whose SkillRequired is 0 everywhere: any enchanter can disenchant any of them. No "Salvager" price: Forever's
-- Arcane Salvager (an Enchanting camp item) says "more efficient disenchanting" without numbers, so it is not priced.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local D = {}
ns.Disenchant = D

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, min, max = math.floor, math.min, math.max
D.SPELL = 13262 -- Disenchant
D.MIN_ILVL = 5  -- ItemDisenchantLoot's lowest bracket

---------------------------------------------------------------- the table (data)
-- D.TABLE[quality] = {{top item level, armor = parts, weapon = parts (nil: as armor)}}; parts = {{item, chance, min, max}}
local DUST = { 10940, 10940, 10940, 11083, 11083, 11137, 11137, 11176, 11176, 16204, 16204 }
local ESS = { 10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175, 16202, 16203, 16203 }
local SHARD = { false, 10978, 10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 14344 }
local DMIN = { 1, 2, 4, 1, 2, 1, 2, 1, 2, 1, 2 }
local DMAX = { 2, 3, 6, 2, 5, 2, 5, 2, 5, 2, 5 }
local EMIN = { 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2 }
local EMAX = { 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3 }
local TOP = { 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 999 }
local green = {}
for i, top in ipairs(TOP) do
    local s = SHARD[i]
    local d, e = s and 0.75 or 0.8, 0.2
    local armor = { { DUST[i], d, DMIN[i], DMAX[i] }, { ESS[i], e, EMIN[i], EMAX[i] } }
    local weapon = { { DUST[i], e, DMIN[i], DMAX[i] }, { ESS[i], d, EMIN[i], EMAX[i] } }
    if s then armor[3] = { s, 0.05, 1, 1 }; weapon[3] = { s, 0.05, 1, 1 } end
    green[i] = { top, armor = armor, weapon = weapon }
end
D.TABLE = {
    [2] = green,
    [3] = { { 25, armor = { { 10978, 1, 1, 1 } } }, { 30, armor = { { 11084, 1, 1, 1 } } }, { 35, armor = { { 11138, 1, 1, 1 } } },
        { 40, armor = { { 11139, 1, 1, 1 } } }, { 45, armor = { { 11177, 1, 1, 1 } } }, { 50, armor = { { 11178, 1, 1, 1 } } },
        { 55, armor = { { 14343, 1, 1, 1 } } }, { 999, armor = { { 14344, 0.995, 1, 1 }, { 20725, 0.005, 1, 1 } } } },
    [4] = { { 45, armor = { { 11177, 1, 2, 4 } } }, { 50, armor = { { 11178, 1, 2, 4 } } }, { 55, armor = { { 14344, 1, 2, 4 } } },
        { 60, armor = { { 20725, 1, 1, 1 } } }, { 999, armor = { { 20725, 1, 1, 2 } } } },
}
-- the materials, with names for before the game has loaded them
D.NAMES = { [10940] = "Strange Dust", [11083] = "Soul Dust", [11137] = "Vision Dust", [11176] = "Dream Dust", [16204] = "Illusion Dust",
    [10938] = "Lesser Magic Essence", [10939] = "Greater Magic Essence", [10998] = "Lesser Astral Essence", [11082] = "Greater Astral Essence",
    [11134] = "Lesser Mystic Essence", [11135] = "Greater Mystic Essence", [11174] = "Lesser Nether Essence", [11175] = "Greater Nether Essence",
    [16202] = "Lesser Eternal Essence", [16203] = "Greater Eternal Essence", [10978] = "Small Glimmering Shard", [11084] = "Large Glimmering Shard",
    [11138] = "Small Glowing Shard", [11139] = "Large Glowing Shard", [11177] = "Small Radiant Shard", [11178] = "Large Radiant Shard",
    [14343] = "Small Brilliant Shard", [14344] = "Large Brilliant Shard", [20725] = "Nexus Crystal" }
D.MATS = {}
for id in pairs(D.NAMES) do D.MATS[id] = true end
D.MAT_ORDER = { 10940, 11083, 11137, 11176, 16204, 10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175, 16202, 16203,
    10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 20725 }

---------------------------------------------------------------- the sums (pure)
-- what an item breaks into: ilvl, quality (2 green, 3 blue, 4 purple), classID (2 weapon, 4 armor) -> parts | nil
function D.Breaks(ilvl, quality, classID)
    ilvl, quality, classID = num(ilvl), num(quality), num(classID)
    local t = quality and D.TABLE[quality]
    if not (t and ilvl and ilvl >= D.MIN_ILVL and (classID == 2 or classID == 4)) then return nil end
    for _, b in ipairs(t) do if ilvl <= b[1] then return classID == 2 and b.weapon or b.armor end end
end
-- expected copper from parts at price(id) (each); nil when no part has a price. -> value, partly (some part unpriced)
function D.Value(parts, price)
    if not parts then return nil end
    local v, any, partly = 0, false, false
    for _, p in ipairs(parts) do
        local each = price and num(price(p[1]))
        if each then v = v + p[2] * (p[3] + p[4]) / 2 * each; any = true else partly = true end
    end
    return any and floor(v + 0.5) or nil, partly
end
-- expected count of one material from parts
function D.Expect(parts, mat)
    local n = 0
    for _, p in ipairs(parts or {}) do if p[1] == mat then n = n + p[2] * (p[3] + p[4]) / 2 end end
    return n
end
-- an item's {ilvl, quality, classID} from the client (GetItemInfo: quality 3rd, item level 4th, classID 12th)
function D.Info(id)
    local G = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local ok, n, _, q, il, _, _, _, _, _, _, _, cls = pcall(G or error, id)
    if not ok or not n then return nil end
    return { name = n, quality = num(q), ilvl = num(il), class = num(cls) }
end
-- the disenchant value of an item by id (Crafts' Disenchant column)
function D.ItemValue(id, price)
    local i = D.Info(id)
    return i and (D.Value(D.Breaks(i.ilvl, i.quality, i.class), price))
end
-- Auction House deals. items {{id, buy (one, buyout), info = {ilvl, quality, class}, age}}; o = {price, minProfit, minMargin, mins
-- (Only deals over my minimums), can (Only ones I can disenchant), knows}. -> rows {id, buy, de, profit, margin, age, parts} by
-- profit, high first; totals {n, profit, buy}
function D.Deals(items, o)
    o = o or {}
    local out, tot = {}, { n = 0, profit = 0, buy = 0 }
    for _, it in ipairs(items) do
        local i = it.info or {}
        local parts = D.Breaks(i.ilvl, i.quality, i.class)
        local de = parts and D.Value(parts, o.price)
        local buy = num(it.buy)
        if de and buy and buy > 0 and de > buy and (not o.can or o.knows) then
            local profit = de - buy
            local margin = profit / buy
            if not o.mins or (profit >= (num(o.minProfit) or 0) and margin >= (num(o.minMargin) or 0)) then
                out[#out + 1] = { id = it.id, buy = buy, de = de, profit = profit, margin = margin, age = it.age, parts = parts }
                tot.n = tot.n + 1; tot.profit = tot.profit + profit; tot.buy = tot.buy + buy
            end
        end
    end
    table.sort(out, function(a, b) if a.profit ~= b.profit then return a.profit > b.profit end return a.id < b.id end)
    return out, tot
end
-- My Bags: {{id, n, info}} -> rows {id, have, sells (AH after the cut, else the vendor), de, diff (de - sells)}; o = {price, sellOf(id),
-- pays (only where disenchanting pays more)}
function D.Bags(items, o)
    o = o or {}
    local out = {}
    for _, it in ipairs(items) do
        local i = it.info or {}
        local parts = D.Breaks(i.ilvl, i.quality, i.class)
        if parts then
            local de = D.Value(parts, o.price)
            local sells = o.sellOf and num(o.sellOf(it.id)) or nil
            local diff = de and (de - (sells or 0)) or nil
            if not o.pays or (diff and diff > 0) then
                out[#out + 1] = { id = it.id, have = it.n or 1, de = de, sells = sells, diff = diff, parts = parts, bag = it.bag, slot = it.slot }
            end
        end
    end
    table.sort(out, function(a, b)
        if (a.diff == nil) ~= (b.diff == nil) then return a.diff ~= nil end
        if a.diff and a.diff ~= b.diff then return a.diff > b.diff end
        return a.id < b.id
    end)
    return out
end
-- Find a Material: items on the AH that break into mat, cheapest per expected one first. -> rows {id, buy, per, expect, parts}
function D.Find(mat, items)
    local out = {}
    for _, it in ipairs(items) do
        local i = it.info or {}
        local parts = D.Breaks(i.ilvl, i.quality, i.class)
        local e = D.Expect(parts, mat)
        local buy = num(it.buy)
        if e > 0 and buy and buy > 0 then out[#out + 1] = { id = it.id, buy = buy, expect = e, per = floor(buy / e + 0.5), parts = parts, age = it.age } end
    end
    table.sort(out, function(a, b) if a.per ~= b.per then return a.per < b.per end return a.id < b.id end)
    return out
end
function D.Knows() return (pc(_G.IsPlayerSpell, D.SPELL) or pc(_G.IsSpellKnown, D.SPELL)) and true or false end

---------------------------------------------------------------- client side
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
local function coin(c) local M = ns.Market; return c and M and M.CoinShort and M.CoinShort(floor(c + 0.5)) or (c and tostring(floor(c)) .. "c") or "-" end
local function nameOf(id) local M = ns.Market; return (M and M.Info and (M.Info(id))) or D.NAMES[id] or ("#" .. id) end
local function iconOf(id) local CP = ns.Compat; return CP and CP.ItemIcon and CP.ItemIcon(id) or "Interface\\Icons\\INV_Misc_QuestionMark" end
local function ahKey() local A = ns.AH; return (A and A.open and A.openKey) or (A and A.Mine and pc(A.Mine)) or "Alliance" end
-- the AH scan's items with what GetItemInfo knows (uncached items are left out until the game has them)
local function scanItems(key)
    local A = ns.AH
    local st = A and A.Latest and pc(A.Latest, key)
    local out = {}
    if type(st) ~= "table" or type(st.items) ~= "table" then return out, nil end
    local now = num(pc(_G.time)) or 0
    local age = num(st.at) and max(0, now - st.at) or nil
    for id, e in pairs(st.items) do
        local buy = type(e) == "table" and num(e.min)
        if buy then
            local i = D.Info(id)
            if i and (i.class == 2 or i.class == 4) and (i.quality or 0) >= 2 then out[#out + 1] = { id = id, buy = buy, info = i, age = age } end
        end
    end
    return out, st.at
end
local function bagItems()
    local CP, out = ns.Compat, {}
    if not CP then return out end
    for _, b in ipairs(ns.BagIDs()) do
        for s = 1, tonumber(CP.BagSlots(b)) or 0 do
            local link = CP.BagLink(b, s)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            local i = id and D.Info(id)
            if i then out[#out + 1] = { id = id, n = tonumber(CP.BagCount(b, s)) or 1, info = i, bag = b, slot = s } end
        end
    end
    return out
end

D.TABS = { { "ah", "Auction House" }, { "bags", "My Bags" }, { "find", "Find a Material" } }
D.COLS = { ah = { { "age", "Age", 40 }, { "buy", "Buy", 52 }, { "de", "Disenchant", 60 }, { "margin", "Margin", 48 }, { "profit", "Profit", 56 } },
    bags = { { "have", "Have", 36 }, { "sells", "Sells", 52 }, { "de", "Disenchant", 60 }, { "diff", "Difference", 60 } },
    find = { { "buy", "Buy", 52 }, { "expect", "Gives", 44 }, { "per", "Each", 56 } } }
function D.Build(parent)
    local Th, P, CB = ns.Theme, ns.Panels, ns.Crafts
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local c = cdb()
    c.deMin = type(c.deMin) == "table" and c.deMin or { profit = 1000, margin = 0.1 }
    local S = { tab = "ah", mins = false, can = false, pays = true, mat = 10940, rows = {} }
    f.S = S
    local LW = 470
    local x = 4
    local tabs = {}
    for _, t in ipairs(D.TABS) do
        local b = Th.Button(f, L[t[2]], 104, function() S.tab = t[1]; S.sel = nil; f:Refresh() end, false, 20)
        b:SetPoint("TOPLEFT", x, -2); x = x + 107; b.key = t[1]; tabs[#tabs + 1] = b
    end
    local function toggle(label, key, tip, x2)
        local b = Th.Button(f, "", 10, nil, false, 18)
        local function paint() b:SetText((S[key] and "|cff4CC26A[x]|r " or "[ ] ") .. L[label]); local fs = b:GetFontString(); b:SetWidth(math.floor((tonumber(fs and fs:GetStringWidth()) or (#label * 6 + 24)) + 12)) end
        b:SetScript("OnClick", function() S[key] = not S[key]; paint(); f:Refresh() end)
        b:SetPoint("TOPLEFT", x2, -26); b.tip = L[tip]; paint()
        return b
    end
    local tMins = toggle("Only deals over my minimums", "mins", "Profit and margin at least your minimums (below)", 4)
    local tCan = toggle("Only ones I can disenchant", "can", "Only when this character knows Disenchant (Forever needs no skill per item level)", 220)
    local tPays = toggle("Only where disenchanting pays more", "pays", "Only items worth more disenchanted than sold", 4)
    local matBtn = Th.Button(f, "", 200, nil, false, 18); matBtn:SetPoint("TOPLEFT", 4, -26)
    matBtn:SetScript("OnClick", function(self)
        local e = {}
        for _, id in ipairs(D.MAT_ORDER) do e[#e + 1] = { text = nameOf(id), on = S.mat == id, func = function() S.mat = id; f:Refresh() end } end
        if CB and CB.Menu then CB.Menu(self, e) end
    end)
    local minsTxt = Th.Text(f, "", Th.C.muted); minsTxt:SetPoint("TOPLEFT", 4, -48); minsTxt:SetWordWrap(false)
    local minBtn = Th.Button(f, L["Minimums"], 70, function()
        -- steps: 10s / 10%, 50s / 20%, 1g / 30%, 5s / 5%
        local steps = { { 1000, 0.1 }, { 5000, 0.2 }, { 10000, 0.3 }, { 500, 0.05 } }
        local m = cdb().deMin
        local nx = steps[1]
        for i, st in ipairs(steps) do if st[1] == m.profit then nx = steps[i % #steps + 1] end end
        m.profit, m.margin = nx[1], nx[2]; f:Refresh()
    end, false, 16)
    minBtn:SetPoint("TOPLEFT", 300, -46); minBtn.tip = L["Click: the next minimum profit and margin"]
    -- the list
    local heads = {}
    local function head(key)
        local t = Th.Text(f, "", Th.C.gold); t:SetJustifyH(key == "name" and "LEFT" or "RIGHT"); heads[key] = t; return t
    end
    head("name"):SetPoint("TOPLEFT", 30, -66)
    local keys = {}
    for _, set in pairs(D.COLS) do for _, col in ipairs(set) do if not heads[col[1]] then head(col[1]); keys[#keys + 1] = col[1] end end end
    local function cols() local out, r = {}, 22 + 2; local set = D.COLS[S.tab]; for i = #set, 1, -1 do out[set[i][1]] = { r = r, w = set[i][3], label = set[i][2] }; r = r + set[i][3] + 4 end return out end
    local function cell(row, k)
        if k == "age" then return row.age and (CB and CB.Ago and CB.Ago(row.age) or tostring(row.age)) or "-" end
        if k == "margin" then return CB and CB.PctText and CB.PctText(row.margin) or tostring(row.margin) end
        if k == "profit" or k == "diff" then local M = ns.Market; return row[k] and (M and M.Signed and M.Signed(row[k]) or coin(row[k])) or "-" end
        if k == "have" then return tostring(row.have or 0) end
        if k == "expect" then return string.format("%.2f", row.expect or 0) end
        return row[k] and coin(row[k]) or "-"
    end
    local function makeRow(p)
        local r = Th.Row(p, 22)
        r.val:Hide(); r.sub:Hide()
        r.cols = {}
        for _, k in ipairs(keys) do local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); r.cols[k] = t end
        r:SetScript("OnClick", function(self) if self.row then S.sel = self.row; f.Detail(); f.Render() end end)
        r:SetScript("OnEnter", function(self) local G = _G.GameTooltip; if self.row and G then G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. self.row.id); G:Show() end end)
        return r
    end
    local function render(r, i)
        local row = S.rows[i]
        r.row = row
        local M = ns.Market
        local _, ic, q
        if M and M.Info then _, ic, q = M.Info(row.id) end
        r.icon:SetItem(ic or iconOf(row.id), q)
        local R = ns.PriceRule -- AH deals under the vendor price: the green flip chip
        local chipT = S.tab == "ah" and row.buy and R and R.FlipChip and R.FlipChip(R.VendorPrice(row.id), row.buy, 1)
        r.name:SetText(nameOf(row.id) .. (chipT and ("  " .. chipT) or ""))
        local cc = cols()
        for _, k in ipairs(keys) do
            local t, cdef = r.cols[k], cc[k]
            if cdef then t:ClearAllPoints(); t:SetPoint("RIGHT", -(cdef.r - 22), 0); t:SetWidth(cdef.w); t:SetText(cell(row, k)); t:Show() else t:Hide() end
        end
        local used = 0
        for _, cdef in pairs(cc) do used = used + cdef.w + 4 end
        r.name:SetWidth(math.max(60, LW - 22 - 34 - used))
        if S.sel and S.sel.id == row.id then r.bg:Show() else r.bg:Hide() end
    end
    local left = _G.CreateFrame("Frame", nil, f)
    left:SetPoint("TOPLEFT", 0, -82); left:SetPoint("BOTTOMLEFT", 0, 22); left:SetWidth(LW)
    local list = P.NewList(left, "TorporSimDisenchantList", 12, 22, makeRow, render, 0, 0, LW).fill(22, 0)
    local foot = Th.Text(f, "", Th.C.text); foot:SetPoint("BOTTOMLEFT", 4, 4); foot:SetWordWrap(false); foot:SetWidth(LW)
    -- right: breaks into, value, the Disenchant button
    local right = _G.CreateFrame("Frame", nil, f)
    right:SetPoint("TOPLEFT", LW + 14, -26); right:SetPoint("BOTTOMRIGHT", -4, 4)
    Th.Section(right, L["Breaks into"], 0, 0)
    local rname = Th.Text(right, "", Th.C.text, true); rname:SetPoint("TOPLEFT", 0, -22); rname:SetWordWrap(false); rname:SetPoint("RIGHT", right, "RIGHT", 0, 0)
    local partsK = Th.Text(right, "", Th.C.text); partsK:SetPoint("TOPLEFT", 0, -46); partsK:SetJustifyV("TOP"); partsK:SetSpacing(3); partsK:SetWidth(200)
    local partsV = Th.Text(right, "", Th.C.text); partsV:SetPoint("TOPRIGHT", right, "TOPRIGHT", 0, -46); partsV:SetJustifyH("RIGHT"); partsV:SetJustifyV("TOP"); partsV:SetSpacing(3); partsV:SetWidth(120)
    local note = Th.Text(right, "", Th.C.muted); note:SetPoint("BOTTOMLEFT", 0, 34); note:SetPoint("RIGHT", right, "RIGHT", 0, 0)
    -- the secure button sits on UIParent, over its place in this page: a protected child would make the whole TorporSim window
    -- protected (no close, tab switch or page hide in combat). Moved, shown and hidden only out of combat; hidden on entering combat.
    local okS, deBtn = pcall(_G.CreateFrame, "Button", "TorporSimDisenchantButton", _G.UIParent, "SecureActionButtonTemplate,UIPanelButtonTemplate")
    if not okS then deBtn = nil end
    local spot = _G.CreateFrame("Frame", nil, right); spot:SetSize(140, 22); spot:SetPoint("BOTTOMLEFT", 0, 6)
    local want, atL, atB, atK, atW -- "bag slot" to disenchant (nil: hidden); where and for what it was put
    local function combat() return pc(_G.InCombatLockdown) end
    local function place()
        if not deBtn or combat() then return end
        if not (want and f:IsVisible()) then deBtn:Hide(); atW = nil; return end
        local l, b, us = num(spot:GetLeft()), num(spot:GetBottom()), num(_G.UIParent and _G.UIParent:GetEffectiveScale())
        if not (l and b and us and us > 0) then deBtn:Hide(); return end
        local k = (num(spot:GetEffectiveScale()) or 1) / us
        if l ~= atL or b ~= atB or k ~= atK or want ~= atW then
            atL, atB, atK, atW = l, b, k, want
            deBtn:ClearAllPoints(); deBtn:SetPoint("BOTTOMLEFT", _G.UIParent, "BOTTOMLEFT", l * k, b * k); deBtn:SetSize(140 * k, 22 * k)
            local bag, slot = want:match("^(%-?%d+) (%d+)$")
            pcall(deBtn.SetAttribute, deBtn, "target-bag", tonumber(bag)); pcall(deBtn.SetAttribute, deBtn, "target-slot", tonumber(slot))
        end
        deBtn:Show()
    end
    if deBtn then
        deBtn:Hide(); pcall(deBtn.SetFrameStrata, deBtn, "DIALOG"); pcall(deBtn.SetText, deBtn, L["Disenchant"]); pcall(deBtn.SetAttribute, deBtn, "type", "spell")
        pcall(deBtn.SetAttribute, deBtn, "spell", D.SPELL) -- by ID: no spell name, any client language; the click then targets target-bag/-slot
        f:SetScript("OnShow", place); f:SetScript("OnHide", place)
        f:SetScript("OnUpdate", function() if want then place() end end) -- follows the window when it is dragged
        local ev = _G.CreateFrame("Frame")
        pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_DISABLED"); pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_ENABLED")
        ev:SetScript("OnEvent", function(_, e) if e == "PLAYER_REGEN_DISABLED" then deBtn:Hide(); atW = nil else place() end end)
    end
    local cant = Th.Text(right, L["This character does not know Disenchant"], Th.C.muted); cant:SetPoint("BOTTOMLEFT", 0, 10)
    function f.Detail()
        pcall(function()
            local row = S.sel
            if not row then rname:SetText(L["Pick an item"]); partsK:SetText(""); partsV:SetText(""); want = nil; place(); return end
            rname:SetText(nameOf(row.id))
            local price = S.price or function() end
            local k, v = {}, {}
            for _, p in ipairs(row.parts or {}) do
                k[#k + 1] = string.format("|T%s:14|t %s", tostring(iconOf(p[1])), nameOf(p[1]))
                local each = price(p[1])
                v[#v + 1] = string.format("%d%%  %s  %s", floor(p[2] * 100 + 0.5), p[3] == p[4] and tostring(p[3]) or (p[3] .. "-" .. p[4]), each and coin(each) or "|cffD92B2B?|r")
            end
            local de = D.Value(row.parts, price)
            k[#k + 1] = ""; v[#v + 1] = ""
            k[#k + 1] = "|cffF0B938" .. L["Expected value"] .. "|r"; v[#v + 1] = de and coin(de) or "-"
            partsK:SetText(table.concat(k, "\n")); partsV:SetText(table.concat(v, "\n"))
            local knows = D.Knows()
            cant:SetShown(not knows)
            want = knows and row.bag and row.slot and (row.bag .. " " .. row.slot) or nil
            place()
            note:SetText(knows and not row.bag and L["Buy it first: the button works on items in your bags (My Bags)."] or "")
        end)
    end
    function f.Render() pcall(list.update, #S.rows) end
    function f.Refresh()
        pcall(function()
            for _, b in ipairs(tabs) do if b.SetBackdropBorderColor then local cc = b.key == S.tab and Th.C.gold or Th.C.border; b:SetBackdropBorderColor(cc[1], cc[2], cc[3], 1) end end
            tMins:SetShown(S.tab == "ah"); tCan:SetShown(S.tab == "ah"); tPays:SetShown(S.tab == "bags"); matBtn:SetShown(S.tab == "find")
            minsTxt:SetShown(S.tab == "ah"); minBtn:SetShown(S.tab == "ah")
            matBtn:SetText(L["Material"] .. ": " .. nameOf(S.mat) .. " v")
            local m = cdb().deMin
            minsTxt:SetText(string.format(L["My minimums: %s profit, %d%% margin"], coin(m.profit), floor(m.margin * 100 + 0.5)))
            local key = ahKey()
            local env = CB and CB.Env and CB.Env(CB.Data and CB.Data(), CB.MyRanks and CB.MyRanks() or {}, key)
            local price = env and function(id) return (CB.MatPrice(id, env)) end or function() end
            S.price = price
            local cc = cols()
            heads.name:SetText(L["Item"])
            for _, k in ipairs(keys) do
                local h, cdef = heads[k], cc[k]
                if cdef then h:ClearAllPoints(); h:SetPoint("TOPRIGHT", f, "TOPLEFT", LW - cdef.r + 22 - 22, -66); h:SetWidth(cdef.w); h:SetText(L[cdef.label]); h:Show() else h:Hide() end
            end
            local rows
            if S.tab == "bags" then
                rows = D.Bags(bagItems(), { price = price, pays = S.pays, sellOf = function(id)
                    local a = env and env.sell and env.sell(id)
                    local cut = env and env.cut or 0.05
                    local v = num(select(11, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id)))
                    return max(a and floor(a * (1 - cut)) or 0, v or 0)
                end })
                local n, gain = 0, 0
                for _, r in ipairs(rows) do if r.diff and r.diff > 0 then n = n + 1; gain = gain + r.diff * r.have end end
                foot:SetText(string.format(L["%d items pay more disenchanted, about %s more"], n, coin(gain)))
            else
                local items, at = scanItems(key)
                if S.tab == "find" then
                    rows = D.Find(S.mat, items)
                    foot:SetText(at and string.format(L["%d items break into %s"], #rows, nameOf(S.mat)) or L["Scan the auction house first"])
                else
                    local tot
                    rows, tot = D.Deals(items, { price = price, mins = S.mins, minProfit = m.profit, minMargin = m.margin, can = S.can, knows = D.Knows() })
                    foot:SetText(at and string.format(L["%d deals, about %s if you buy them all"], tot.n, coin(tot.profit)) or L["Scan the auction house first"])
                end
            end
            S.rows = rows
            if S.sel then local keep; for _, r in ipairs(rows) do if r.id == S.sel.id then keep = r end end; S.sel = keep end
            S.sel = S.sel or rows[1]
            list.update(#rows)
            f.Detail()
        end)
    end
    return f
end
return D
