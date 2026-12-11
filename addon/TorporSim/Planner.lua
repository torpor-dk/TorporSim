-- TorporSim: the Gear Planner page (Gear tab): your character on a paper doll (3D model + slot buttons), the planned items tried on, a stats bar
-- that follows the plan, and the item list beside it: Suggested (Level.lua's upgrades at your level), Wishlist (the journal's stars), Cheap upgrades
-- (gain per gold from our market prices) and the BiS list (the imported plan). Layout pattern after OneForAll's armory planner; no OneForAll code,
-- art or text. The plan lives per character in TorporSimCharDB.planner = { [inventory slot] = item id }.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local P = {}
ns.Planner = P

local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end

-- paper-doll slot buttons: left column, right column, weapons at the bottom
P.LEFT, P.RIGHT, P.BOTTOM = { 1, 2, 3, 15, 5, 9 }, { 10, 6, 7, 8, 11, 12, 13, 14 }, { 16, 17, 18 }
P.EMPTY = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [15] = "Chest", [5] = "Chest", [9] = "Wrists", [10] = "Hands", [6] = "Waist", [7] = "Legs",
    [8] = "Feet", [11] = "Finger", [12] = "Finger", [13] = "Trinket", [14] = "Trinket", [16] = "MainHand", [17] = "SecondaryHand", [18] = "Ranged" }
P.STATS = { { "str", "Str" }, { "agi", "Agi" }, { "sta", "Sta" }, { "int", "Int" }, { "spi", "Spi" } }
P.TABS = { { "sug", "Suggested" }, { "wish", "Wishlist" }, { "cheap", "Cheap upgrades" }, { "bis", "BiS List" } }

function P.Plan()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.planner) ~= "table" then c.planner = {} end
    return c.planner
end
function P.Worn(inv) return idOf(call(_G.GetInventoryItemLink, "player", inv)) end
-- what a slot shows: the planned item, else the worn one
function P.SlotItem(inv) local p = P.Plan()[inv]; if p then return p, true end; return P.Worn(inv), false end

-- the inventory slots an item can go in: the item table's slot word, else the client's equip location
function P.TargetsOf(id)
    local LV = ns.Level
    local rec = LV and LV.DB and LV.DB()[id]
    local word = rec and rec.slot
    if not word and LV then
        local loc = select(9, call(ns.Compat and ns.Compat.ItemInfo, id))
        word = loc and LV.EQUIPLOC[loc]
    end
    return word and LV.INV[word] or {}
end
function P.Fits(id, inv)
    for _, t in ipairs(P.TargetsOf(id)) do if t == inv then return true end end
    return false
end
-- plan an item: into `inv` when it fits there, else its first slot; a two-hander clears the planned off-hand. -> the slot, or nil
function P.Put(id, inv)
    local t = P.TargetsOf(id)
    if not (inv and P.Fits(id, inv)) then inv = t[1] end
    if not inv then return nil end
    local plan = P.Plan()
    plan[inv] = id
    local rec = ns.Level and ns.Level.DB()[id]
    if rec and rec.slot == "twoHand" then plan[17] = nil end
    return inv
end
function P.Reset() _G.TorporSimCharDB.planner = {} end

-- an item's five base stats (item table, else the client's GetItemStats)
local MAP = { ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta", ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi" }
function P.ItemStats(id)
    if not id then return {} end
    local rec = ns.Level and ns.Level.DB()[id]
    if rec and rec.stats then return rec.stats end
    local f = (_G.C_Item and _G.C_Item.GetItemStats) or _G.GetItemStats
    local t, out = call(f, "item:" .. id), {}
    for k, v in pairs(type(t) == "table" and t or {}) do if MAP[k] then out[MAP[k]] = (out[MAP[k]] or 0) + v end end
    return out
end
-- the stats bar: { {key, label, now, delta} } = your stats now and what the planned items change
function P.Stats()
    local out = {}
    for i, s in ipairs(P.STATS) do
        local d = 0
        for inv, id in pairs(P.Plan()) do
            local worn = P.Worn(inv)
            if worn ~= id then d = d + (P.ItemStats(id)[s[1]] or 0) - (P.ItemStats(worn)[s[1]] or 0) end
        end
        out[i] = { s[1], s[2], tonumber((call(_G.UnitStat, "player", i))) or 0, d }
    end
    return out
end

---------------------------------------------------------------- the item list
local function name(id) local CP = ns.Compat; return CP and CP.ItemInfo(id) or nil end
local function matches(id, q, extra)
    if not q or q == "" then return true end
    q = q:lower()
    return tostring(name(id) or ""):lower():find(q, 1, true) ~= nil or tostring(extra or ""):lower():find(q, 1, true) ~= nil
end
local function slotLabel(inv) return ns.Level and ns.Level.SlotName and ns.Level.SlotName(inv) or tostring(inv) end
local function row(id, inv, sub, val, st)
    local J = ns.Journal
    return { itemId = id, nameW = 170, sub = sub, val = val, fn = function() local at = P.Put(id, st.slot or inv); if at then st.slot = at end end,
        star = J and J.IsFav and J.IsFav(id) or false, starFn = function() if J and J.ToggleFav then J.ToggleFav(id) end end }
end

-- rows of the chosen tab, filtered by slot (st.slot, nil = all), level ("mine" or "all") and the search text
function P.Rows(st)
    local LV, out = ns.Level, {}
    local level = st.lvl == "all" and 60 or LV.PlayerLevel()
    if st.tab == "sug" then
        if st.slot then
            for _, c in ipairs(LV.SlotList(st.slot, level, 30, LV.Candidates(level, LV.PlayerClass()))) do
                if matches(c.id, st.q, c.src) then out[#out + 1] = row(c.id, st.slot, LV.CandSub(c), LV.ValueText(c.gain, c.pct), st) end
            end
        else
            for _, it in ipairs(LV.Flat(LV.Rows(level), level)) do
                local r, c = it.row, it.cand or (it.row and (it.kind == "soon" and it.row.soon or it.row.best))
                if it.kind == "header" then out[#out + 1] = { k = "sec", name = it.text }
                elseif c and matches(c.id, st.q, c.src) then
                    out[#out + 1] = row(c.id, r.slot, r.slotName .. " · " .. (it.kind == "soon" and (string.format(L["level %s"], c.lvl) .. " · ") or "") .. LV.CandSub(c), LV.ValueText(c.gain, c.pct), st)
                end
            end
        end
    elseif st.tab == "wish" then
        for _, id in ipairs(ns.Journal and ns.Journal.FavIds and ns.Journal.FavIds() or {}) do
            local t = P.TargetsOf(id)
            if (not st.slot or P.Fits(id, st.slot)) and matches(id, st.q) then
                local g = LV.DB()[id] and LV.GainOf({ id = id, slot = LV.DB()[id].slot, score = LV.Score(LV.DB()[id].stats, LV.DB()[id].slot, LV.Weights()) })
                out[#out + 1] = row(id, t[1], (t[1] and slotLabel(t[1]) or "") .. ((ns.OwnedItems and ns.OwnedItems()[id]) and (" · " .. L["owned"]) or ""),
                    g and g > 0 and LV.ValueText(g) or "", st)
            end
        end
    elseif st.tab == "cheap" then
        for _, x in ipairs(P.CheapList(st)) do
            out[#out + 1] = row(x.c.id, x.slot, (x.slot and slotLabel(x.slot) or "") .. " · " .. (ns.Panels and ns.Panels.Money(x.price) or x.price),
                string.format(L["%+.1f · %.1f per gold"], x.g, x.per), st)
        end
        if #out == 0 then out[1] = { name = L["No priced upgrades: scan the auction house (Market) first"], wide = true, color = ns.Theme.C.muted } end
    elseif st.tab == "bis" then
        local B = ns.BiS
        local list = B and B.Lists and B.Lists()[1]
        if not list then out[1] = { name = L["No BiS list: import a plan from wowsim.torpor.dk"], wide = true, color = ns.Theme.C.muted } end
        for _, inv in ipairs(LV.PAPERDOLL) do
            local id = list and tonumber(list.set[tostring(inv)])
            if id and (not st.slot or st.slot == inv) and matches(id, st.q) then
                local own = ns.OwnedItems and ns.OwnedItems()[id]
                out[#out + 1] = row(id, inv, slotLabel(inv) .. " · " .. (list.name or ""), own and ns.Theme.Hex("green", L["owned"]) or "", st)
            end
        end
    end
    return out
end

-- cheap upgrades (also the Market's): every upgrade you can wear with a market price, most EP per gold first, at most 40.
-- st = { lvl = "all" | nil (your level), slot = inventory slot | nil, q = search | nil } -> { { c = candidate, g = EP gain, price (copper),
-- per = EP per gold, slot = first inventory slot it fits, replaces = item id worn there | nil } }
function P.CheapList(st)
    st = st or {}
    local LV, M, list = ns.Level, ns.Market, {}
    local level = st.lvl == "all" and 60 or LV.PlayerLevel()
    for _, c in ipairs(LV.Candidates(level, LV.PlayerClass())) do
        local price = M and M.Price and tonumber((call(M.Price, c.id))) or nil
        if price and price > 0 and (not st.slot or P.Fits(c.id, st.slot)) then
            local g = LV.GainOf(c)
            if g and g > 0.05 and matches(c.id, st.q, c.src) then
                local slot = st.slot or P.TargetsOf(c.id)[1]
                list[#list + 1] = { c = c, g = g, price = price, per = g / math.max(price / 10000, 0.01), slot = slot, replaces = slot and P.Worn(slot) or nil }
            end
        end
    end
    table.sort(list, function(a, b) if a.per ~= b.per then return a.per > b.per end return a.c.id < b.c.id end)
    for i = #list, 41, -1 do list[i] = nil end
    return list
end

---------------------------------------------------------------- page
local V
function P.Refresh()
    if not V then return end
    ns.ArmoryView.cur = V -- row and chip clicks redraw this page
    local st = V.state
    local T = ns.Theme
    V.c1.Set((function()
        local l = {}
        for _, t in ipairs(P.TABS) do l[#l + 1] = { L[t[2]], st.tab == t[1], function() st.tab = t[1] end } end
        return l
    end)())
    V.c2.Set({ { L["All slots"], not st.slot, function() st.slot = nil end }, st.slot and { slotLabel(st.slot), true, function() end } or nil })
    V.c3.Set({ { L["My lvl"], st.lvl ~= "all", function() st.lvl = nil end }, { L["All"], st.lvl == "all", function() st.lvl = "all" end } })
    V.rows = P.Rows(st)
    V.list.update(#V.rows)
    local LV = ns.Level
    local _, cls = call(_G.UnitClass, "player")
    V.name:SetText(tostring(call(_G.UnitName, "player") or "") .. "  " .. T.Hex("muted", string.format(L["Level %d %s"], LV.PlayerLevel(), tostring(call(_G.UnitClass, "player") or ""))))
    T.SetColor(V.name, T.ClassColor(cls))
    V.spec:SetText(LV.SpecName() .. " v")
    local parts = {}
    for _, s in ipairs(P.Stats()) do
        parts[#parts + 1] = L[s[2]] .. " " .. T.Hex("gold", s[3] + s[4]) .. (s[4] ~= 0 and (" " .. T.Hex(s[4] > 0 and "green" or "red", string.format("(%+d)", s[4]))) or "")
    end
    V.stats:SetText(table.concat(parts, "   "))
    for inv, b in pairs(V.slots) do
        local id, planned = P.SlotItem(inv)
        if id then
            local _, q, tex = ns.ArmoryView.ItemInfo(id)
            b.icon:SetItem(tex, q)
        else
            b.icon:SetItem("Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. P.EMPTY[inv], nil)
        end
        b.id, b.planned = id, planned
        b.mark:SetShown(planned and true or false)
        if st.slot == inv then T.Backdrop(b.icon, T.C.bg, T.C.gold) end
    end
    if V.model and V.model:IsShown() then V.model:Load() end -- shown: SetUnit + the plan tried on; hidden: OnShow does it
end

local function slotButton(parent, inv)
    local T = ns.Theme
    local b = _G.CreateFrame("Button", nil, parent)
    b:SetSize(30, 30)
    b.icon = T.Icon(b, 30); b.icon:SetPoint("CENTER")
    b.plus = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.plus:SetPoint("BOTTOMRIGHT", -1, 1); b.plus:SetText("+")
    b.mark = T.Fill(b, T.C.gold, "OVERLAY"); b.mark:SetSize(5, 5); b.mark:SetPoint("TOPLEFT", 2, -2); b.mark:Hide()
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, btn)
        local st = V.state
        if btn == "RightButton" then P.Plan()[inv] = nil -- back to what you wear
        else st.slot = st.slot ~= inv and inv or nil; st.tab = st.tab or "sug" end
        P.Refresh()
    end)
    b:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if not G then return end
        G:SetOwner(self, "ANCHOR_RIGHT")
        if self.id then pcall(G.SetHyperlink, G, "item:" .. self.id) else G:AddLine(slotLabel(inv), 1, 1, 1) end
        G:AddLine(self.planned and L["Planned. Right-click: back to what you wear"] or L["Click: pick an item for this slot"], 0.6, 0.63, 0.68, true)
        G:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return b
end

function P.Build(pane)
    local T, AV = ns.Theme, ns.ArmoryView
    V = { state = { tab = "sug" }, slots = {} }
    V.Refresh = function() P.Refresh() end
    AV.cur = V
    -- header: portrait, name + level + class, spec button, Reset; the stats bar below
    V.portrait = pane:CreateTexture(nil, "ARTWORK"); V.portrait:SetSize(32, 32); V.portrait:SetPoint("TOPLEFT", 0, 0)
    pcall(_G.SetPortraitTexture, V.portrait, "player")
    V.name = T.Heading(pane, "", 13); V.name:SetPoint("TOPLEFT", 38, -2)
    V.spec = T.Button(pane, "", 110, function()
        local LV = ns.Level
        local cur = LV.SpecPick()
        LV.SetSpecPick(cur == nil and 1 or (cur < 3 and cur + 1 or nil))
        P.Refresh()
    end, false, 18)
    V.spec:SetPoint("TOPLEFT", 38, -18)
    V.spec.tip = L["Spec for the suggestions: the plan's weights, then each tree's default weights"]
    local reset = T.Button(pane, L["Reset"], 60, function() P.Reset(); P.Refresh() end, false, 18); reset:SetPoint("LEFT", V.spec, "RIGHT", 4, 0)
    reset.tip = L["Clear the planned items: back to what you wear"]
    V.reset = reset
    V.stats = T.Text(pane, "", T.C.text); V.stats:SetPoint("TOPLEFT", 0, -40); V.stats:SetPoint("RIGHT", pane, "RIGHT", 0, 0); V.stats:SetWordWrap(false)
    -- paper doll: slot columns around the model, weapons below
    local doll = _G.CreateFrame("Frame", nil, pane)
    doll:SetPoint("TOPLEFT", 0, -58); doll:SetSize(196, 8 * 32 + 36)
    for i, inv in ipairs(P.LEFT) do local b = slotButton(doll, inv); b:SetPoint("TOPLEFT", 0, -(i - 1) * 32); V.slots[inv] = b end
    for i, inv in ipairs(P.RIGHT) do local b = slotButton(doll, inv); b:SetPoint("TOPRIGHT", 0, -(i - 1) * 32); V.slots[inv] = b end
    for i, inv in ipairs(P.BOTTOM) do local b = slotButton(doll, inv); b:SetPoint("BOTTOMLEFT", 48 + (i - 1) * 34, 0); V.slots[inv] = b end
    V.model = AV.Model(doll, 196 - 68, 8 * 32 + 36 - 40, function(m) for _, id in pairs(P.Plan()) do m:TryOn("item:" .. id) end end)
    if V.model then V.model:SetPoint("TOP", 0, 0) end
    -- the list: tabs, slot / level filters + search, rows
    local right = _G.CreateFrame("Frame", nil, pane)
    right:SetPoint("TOPLEFT", 206, -58); right:SetPoint("BOTTOMRIGHT", 0, 0)
    V.c1 = AV.Chips(V, right, 0)
    V.c2 = AV.Chips(V, right, -24)
    local lvl = _G.CreateFrame("Frame", nil, right); lvl:SetPoint("TOPLEFT", 150, -24); lvl:SetSize(100, 20)
    V.c3 = AV.Chips(V, lvl, 0)
    local okS, sb = pcall(_G.CreateFrame, "EditBox", nil, right, "SearchBoxTemplate")
    if not okS then sb = _G.CreateFrame("EditBox", nil, right, "InputBoxTemplate") end
    sb:SetSize(110, 20); sb:SetPoint("TOPRIGHT", -4, -24); sb:SetAutoFocus(false)
    if sb.HookScript then sb:HookScript("OnTextChanged", function(self) V.state.q = self:GetText() or ""; P.Refresh() end) end
    sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    V.search = sb
    V.list = ns.Panels.NewList(right, "TorporSimPlannerList", 8, AV.ROWH, AV.MakeRow, function(r, i) AV.Bind(r, V.rows[i], i) end, 0, -50, 300).fill(22, 0)
    P.Refresh()
end

if ns.On then ns.On("GEAR", function() if V and ns.UI and ns.UI.Refresh then ns.UI.Refresh() end end) end

return P
