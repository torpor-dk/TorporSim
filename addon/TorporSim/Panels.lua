-- TorporSim: "Gear" and "Drop list" tabs for the main window (spec 2.1, 2.2). Registered through UI.AddTab.
-- No OnUpdate, no protected calls, no Blizzard-frame SetScript. Lists are FauxScrollFrame row pools.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local P = {}
ns.Panels = P

local ROWH = 36
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local GREEN, GOLD, GREY, WHITE = { 0.2, 1, 0.2 }, { 1, 0.82, 0 }, { 0.6, 0.6, 0.6 }, { 1, 1, 1 }
local BADGE = { green = { 0, 1, 0 }, yellow = { 1, 0.82, 0 }, red = { 1, 0.1, 0.1 } }

-- Wowhead zone id -> instance map id (GetInstanceInfo 8th return). Plan zone ids never equal map ids.
local MAP = { [2437] = 389, [718] = 43, [1581] = 36, [209] = 33, [719] = 48, [717] = 34, [721] = 90, [491] = 47,
    [796] = 189, [722] = 129, [1337] = 70, [1176] = 209, [2100] = 349, [1417] = 109, [1584] = 230, [1583] = 229,
    [2057] = 289, [2017] = 329, [2557] = 429, [2677] = 469, [2717] = 409, [2159] = 249, [1977] = 309,
    [3429] = 509, [3428] = 531, [3456] = 533 }
P.MapIds = MAP

local function plan() return _G.TorporSimDB and _G.TorporSimDB.plan end
local function ui() local d = _G.TorporSimDB; return d and type(d.ui) == "table" and d.ui or {} end
local function uiw()
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.ui) ~= "table" then d.ui = {} end
    if type(d.ui.expanded) ~= "table" then d.ui.expanded = {} end
    return d.ui
end
local function nm(kind, id)
    local p = plan()
    return (ns.Names and ns.Names[kind] and ns.Names[kind][id]) or (p and p.names and p.names[kind] and p.names[kind][id]) or L["Unknown"]
end
local function num(x) return string.format("%.1f", x) end
local function snum(x) return string.format("%+.1f", x) end
local function UIobj() return ns.UI or (_G.TorporSim and _G.TorporSim.UI) end

---------------------------------------------------------------- pure helpers
-- Dungeon order: plan.runs first, then zones that only appear in drops. Zone 0 (quest, vendor, crafted, world-drop sources; old
-- plans also had a run with an empty zone) is never a dungeon: ns.Index().other lists those items.
function P.ZoneOrder(p)
    local out, seen = {}, {}
    if type(p) ~= "table" then return out end
    for _, r in ipairs(p.runs or {}) do
        if r[1] and r[1] ~= 0 and not seen[r[1]] then seen[r[1]] = true; out[#out + 1] = r[1] end
    end
    for _, d in ipairs(p.drops or {}) do
        if d[2] and d[2] ~= 0 and not seen[d[2]] then seen[d[2]] = true; out[#out + 1] = d[2] end
    end
    return out
end

-- rows = ns.SlotRows(); opts = {onlyUpgrades, hideOwned, query, nameOf(id)}. Returns shallow row copies whose
-- `top` is filtered (`allTop` keeps the original). With a query, rows without a match are dropped.
function P.FilterRows(rows, o)
    o = o or {}
    local q = (o.query or ""):lower()
    local out = {}
    for _, r in ipairs(rows or {}) do
        local eqRank
        for _, e in ipairs(r.top or {}) do
            if e.owned == "equipped" and (not eqRank or e.rank > eqRank) then eqRank = e.rank end -- weaker of a pair
        end
        local keep = {}
        for _, e in ipairs(r.top or {}) do
            local ok = true
            if o.onlyUpgrades and eqRank and e.rank >= eqRank then ok = false end
            if ok and o.hideOwned and e.owned then ok = false end
            if ok and q ~= "" then
                local n = (o.nameOf and o.nameOf(e.id)) or ""
                ok = n:lower():find(q, 1, true) or (e.src or ""):lower():find(q, 1, true)
            end
            if ok then keep[#keep + 1] = e end
        end
        if q == "" or #keep > 0 then
            local c = {}
            for k, v in pairs(r) do c[k] = v end
            c.top, c.allTop = keep, r.top or {}
            out[#out + 1] = c
        end
    end
    return out
end

-- slots whose best unowned item is an upgrade (what the Sim plan tab shows in green); none behind a worn two-hander
function P.UpgradeCount(rows)
    local n = 0
    for _, r in ipairs(rows or {}) do
        if r.bestUnownedId and not r.behind2H and (r.gain == nil or r.gain > 0) then n = n + 1 end
    end
    return n
end

-- one header row per slot, plus one sub-row per entry when expanded (all rows the same height)
function P.Flatten(rows, expanded)
    local out = {}
    for _, r in ipairs(rows or {}) do
        out[#out + 1] = { kind = "slot", row = r }
        if expanded and expanded[tostring(r.slot)] then
            if #r.top == 0 then out[#out + 1] = { kind = "none", row = r } end
            for i, e in ipairs(r.top) do
                if i > 15 then break end
                out[#out + 1] = { kind = "entry", row = r, entry = e }
            end
        end
    end
    return out
end

-- "TorporSim wants: [link] [link]", never longer than 255 chars
function P.WishText(links)
    local s = L["TorporSim wants:"]
    for _, l in ipairs(links or {}) do
        if #s + 1 + #l > 255 then break end
        s = s .. " " .. l
    end
    return s
end

-- plan zone id of the dungeon the player is in, or nil. Match on instance map id, name only for unknown ids.
function P.CurrentZone(p)
    if not _G.GetInstanceInfo or type(p) ~= "table" then return nil end
    local ok, name, itype, _, _, _, _, _, mapId = pcall(_G.GetInstanceInfo)
    if not ok then return nil end
    local order = P.ZoneOrder(p)
    if mapId then for _, z in ipairs(order) do if MAP[z] == mapId then return z end end end
    if name and itype and itype ~= "none" then
        for _, z in ipairs(order) do if not MAP[z] and nm("zone", z) == name then return z end end
    end
end

---------------------------------------------------------------- item info (lazy, event-driven)
local ev, pending, tries = nil, {}, {}
local rendering = false
local renderVisible

local function request(id)
    if pending[id] or (tries[id] or 0) >= 3 then return end -- an id that never loads stops being requested
    tries[id] = (tries[id] or 0) + 1
    pending[id] = true
    local I = _G.Item
    if I and I.CreateFromItemID then
        local ok, it = pcall(I.CreateFromItemID, I, id)
        if ok and it and it.ContinueOnItemLoad
            and pcall(it.ContinueOnItemLoad, it, function() pending[id] = nil; if not rendering then renderVisible() end end) then
            return
        end
    end
    if ev then ev:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
end

-- name, link, icon, quality; name is nil while the item is uncached
local function getItem(id)
    local name, link, q, icon
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if f then
        local ok, n, l, qq = pcall(f, id)
        if ok then name, link, q = n, l, qq end
    end
    local fi = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
    if fi then
        local ok, _, _, _, _, ic = pcall(fi, id)
        if ok then icon = ic end
    end
    if not name then request(id) end
    return name, link, icon, q
end
P.GetItem = getItem

local function qcolor(q)
    if q and _G.GetItemQualityColor then
        local ok, r, g, b = pcall(_G.GetItemQualityColor, q)
        if ok and r then return r, g, b end
    end
    return 1, 1, 1
end

---------------------------------------------------------------- shared row (Sim plan, Drop list, BiS, Gear Planner)
local function fs(parent, font) return parent:CreateFontString(nil, "OVERLAY", font) end
local function TH() return ns.Theme end
local ARROW = "Interface\\MoneyFrame\\Arrow-Right-Up"

-- column widths (px) of a row `w` px wide. two: current item -> suggested item; noTag: no slot column. The parts
-- (pad, tag, icon, name1, [arrow, icon, name2], gap, gain, pad) add up to w, so a name never runs into the next column.
function P.Columns(w, two, noTag)
    w = tonumber(w) or 552
    local c = { pad = 4, tag = noTag and 0 or 64, icon = 19, arrow = 22, gap = 6, gain = two and 104 or 84 }
    local free = w - (c.pad * 2 + c.tag + c.icon + c.gap + c.gain + (two and (c.arrow + c.icon) or 0))
    free = math.max(free, 40)
    if two then c.name1 = math.floor(free * 0.42); c.name2 = free - c.name1 else c.name1, c.name2 = free, 0 end
    c.x1 = c.pad + c.tag          -- icon 1
    c.xa = c.x1 + c.icon + c.name1 -- arrow
    c.x2 = c.xa + c.arrow         -- icon 2
    return c
end

local function setItem(icon, name, id, text, star, grey, twoHand)
    if id then
        local n, _, ic, q = getItem(id)
        icon:SetTexture(ic or QMARK); icon:Show()
        name:SetText((star and "|cffffd100*|r " or "") .. (twoHand and "|cff9aa0ad2H|r " or "") .. (n or L["Loading..."]))
        local r, g, b = qcolor(q)
        if grey then r, g, b = 0.5, 0.5, 0.5 end
        name:SetTextColor(r, g, b)
    else
        icon:Hide(); name:SetText(text or ""); name:SetTextColor(0.6, 0.6, 0.6)
    end
end

-- place the columns for the row's current width (called on Set and when the window is resized)
local function layout(b)
    local d = b.d or {}
    local c = P.Columns(tonumber(b:GetWidth()), d.right ~= nil, d.tag == nil)
    b.tag:SetWidth(math.max(1, c.tag - 2))
    b.icon1:ClearAllPoints(); b.icon1:SetPoint("TOPLEFT", c.x1, -3)
    b.name1:ClearAllPoints(); b.name1:SetPoint("LEFT", b.icon1, "RIGHT", 3, 0); b.name1:SetWidth(c.name1)
    b.arrow:ClearAllPoints(); b.arrow:SetPoint("TOPLEFT", c.xa + 3, -3)
    b.icon2:ClearAllPoints(); b.icon2:SetPoint("TOPLEFT", c.x2, -3)
    b.name2:SetWidth(math.max(1, c.name2))
    b.gain:SetWidth(c.gain)
    b.sub:SetPoint("BOTTOMLEFT", c.x1, 3)
end

-- d = {tag (nil: no slot column), tagColor, left = itemId, leftText, leftStar, leftTwoHand, right = itemId, rightStar, rightTwoHand,
--      gain, gainColor, sub, grey, status = "equipped"|"bags", header, headerColor, selected, onClick}
local function setRow(b, d)
    b.d = d
    if d.header then -- section header: Cinzel in gold with a rule, counts on the right
        b.tag:SetText(""); b.icon1:Hide(); b.icon2:Hide(); b.arrow:Hide(); b.name1:SetText(""); b.name2:SetText(""); b.status:Hide()
        b.head:SetText(d.header); b.head:Show(); b.rule:Show()
        local c = d.headerColor or TH().C.gold
        b.head:SetTextColor(c[1], c[2], c[3])
        if d.selected then b.mark:Show() else b.mark:Hide() end
        b.sub:SetText(""); b.gain:SetText(d.gain or "")
        local m = TH().C.muted
        b.gain:SetTextColor(m[1], m[2], m[3])
        return
    end
    b.head:Hide(); b.rule:Hide(); b.mark:Hide()
    layout(b)
    local c = d.tagColor or GREY
    b.tag:SetText(d.tag or ""); b.tag:SetTextColor(c[1], c[2], c[3])
    setItem(b.icon1, b.name1, d.left, d.leftText, d.leftStar, d.grey, d.leftTwoHand)
    if d.right then
        b.arrow:Show(); b.icon2:Show()
        setItem(b.icon2, b.name2, d.right, nil, d.rightStar, d.grey, d.rightTwoHand)
    else
        b.arrow:Hide(); b.icon2:Hide(); b.name2:SetText("")
    end
    b.gain:SetText(d.gain or "")
    local gc = d.gainColor or WHITE
    b.gain:SetTextColor(gc[1], gc[2], gc[3])
    b.sub:SetText(d.sub or "")
    if d.status == "equipped" then b.status:SetTexture("Interface\\RAIDFRAME\\ReadyCheck-Ready"); b.status:Show()
    elseif d.status == "bags" then b.status:SetTexture("Interface\\Buttons\\Button-Backpack-Up"); b.status:Show()
    else b.status:Hide() end
end

function P.Row(parent)
    local Th = TH()
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(ROWH)
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    local line = Th.Fill(b, { 1, 1, 1, 0.04 }, "BACKGROUND"); line:SetHeight(1) -- faint row divider
    line:SetPoint("BOTTOMLEFT", 4, 0); line:SetPoint("BOTTOMRIGHT", -4, 0)
    b.tag = fs(b, "GameFontNormalSmall"); b.tag:SetPoint("TOPLEFT", 4, -5); b.tag:SetJustifyH("LEFT"); b.tag:SetWordWrap(false)
    b.icon1 = b:CreateTexture(nil, "ARTWORK"); b.icon1:SetSize(16, 16)
    b.name1 = fs(b, "GameFontHighlightSmall"); b.name1:SetJustifyH("LEFT"); b.name1:SetWordWrap(false)
    b.arrow = b:CreateTexture(nil, "ARTWORK"); b.arrow:SetSize(16, 16)
    local ok, set = pcall(b.arrow.SetTexture, b.arrow, ARROW)
    if not ok or set == false then b.arrow = fs(b, "GameFontNormalSmall"); b.arrow:SetText(">") end -- texture missing: a plain mark
    b.icon2 = b:CreateTexture(nil, "ARTWORK"); b.icon2:SetSize(16, 16)
    b.name2 = fs(b, "GameFontHighlightSmall"); b.name2:SetPoint("LEFT", b.icon2, "RIGHT", 3, 0)
    b.name2:SetJustifyH("LEFT"); b.name2:SetWordWrap(false)
    b.gain = fs(b, "GameFontNormalSmall"); b.gain:SetPoint("TOPRIGHT", -4, -5); b.gain:SetJustifyH("RIGHT"); b.gain:SetWordWrap(false)
    b.sub = Th.Text(b, "", Th.C.muted); b.sub:SetPoint("BOTTOMRIGHT", -24, 4); b.sub:SetWordWrap(false)
    b.status = b:CreateTexture(nil, "ARTWORK"); b.status:SetSize(14, 14); b.status:SetPoint("BOTTOMRIGHT", -4, 3)
    b.head = Th.Heading(b, nil, 11); b.head:SetPoint("BOTTOMLEFT", 8, 7); b.head:Hide()
    b.rule = Th.Fill(b, Th.C.border); b.rule:SetHeight(1); b.rule:Hide()
    b.rule:SetPoint("LEFT", b.head, "RIGHT", 6, 0); b.rule:SetPoint("RIGHT", b.gain, "LEFT", -6, 0)
    b.mark = Th.Accent(b, "LEFT", 2); b.mark:Hide()
    b.Set = setRow
    b:SetScript("OnSizeChanged", function(self) if self.d and not self.d.header then layout(self) end end)
    b:SetScript("OnEnter", function(self)
        local d = self.d
        local id = d and (d.right or d.left)
        if id and _G.GameTooltip then
            _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); _G.GameTooltip:SetHyperlink("item:" .. id)
            if d.right and d.left then -- the worn item's full name too (its column is cut short in the row)
                local n = getItem(d.left)
                if n then _G.GameTooltip:AddLine(string.format(L["Now: %s"], n), 0.6, 0.63, 0.68, true) end
            end
            if d.tip then _G.GameTooltip:AddLine(d.tip, 0.6, 0.63, 0.68, true) end
            _G.GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    b:SetScript("OnClick", function(self)
        local d = self.d
        if not d then return end
        local id = d.right or d.left
        if id and _G.HandleModifiedItemClick then
            local _, link = getItem(id)
            if link and _G.HandleModifiedItemClick(link) then return end
        end
        if d.onClick then d.onClick(self) end
    end)
    return b
end

---------------------------------------------------------------- scroll list (FauxScrollFrame + pooled rows)
local function newList(parent, name, nrows, rowH, makeRow, render, x, y, w)
    local sf = CreateFrame("ScrollFrame", name, parent, "FauxScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y); sf:SetSize(w, nrows * rowH)
    local list = { sf = sf, rows = {}, n = 0 }
    for i = 1, nrows do
        local r = makeRow(parent)
        r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * rowH)
        r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 0, -(i - 1) * rowH)
        list.rows[i] = r
    end
    function list.update(n)
        list.n = n or list.n
        if _G.FauxScrollFrame_Update then _G.FauxScrollFrame_Update(sf, list.n, nrows, rowH) end
        local off = _G.FauxScrollFrame_GetOffset and _G.FauxScrollFrame_GetOffset(sf) or 0
        for i, r in ipairs(list.rows) do
            local idx = off + i
            if i <= nrows and idx <= list.n then render(r, idx); r:Show() else r:Hide() end
        end
    end
    function list.scrollTo(off)
        if _G.FauxScrollFrame_SetOffset then _G.FauxScrollFrame_SetOffset(sf, off) end
        local sb = sf.ScrollBar or (name and _G[name .. "ScrollBar"])
        if type(sb) == "table" and sb.SetValue then sb:SetValue(off * rowH) end
        list.update()
    end
    function list.show(on)
        if on then sf:Show() else sf:Hide() end
        for _, r in ipairs(list.rows) do if not on then r:Hide() end end
    end
    -- stretch to the parent's right/bottom edges (insets in px; 22 leaves room for the scroll bar) and keep as many rows as fit:
    -- the list reflows when the window is resized. Rows are made on demand, never removed (a smaller window hides them).
    function list.fill(right, bottom)
        sf:ClearAllPoints()
        sf:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
        sf:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -(right or 22), bottom or 0)
        local function fit()
            local h = tonumber(sf:GetHeight()) or 0
            local want = math.max(1, math.floor(h / rowH))
            for i = #list.rows + 1, want do
                local r = makeRow(parent)
                r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * rowH)
                r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 0, -(i - 1) * rowH)
                list.rows[i] = r
            end
            if want ~= nrows then nrows = want; list.update() end
        end
        sf:SetScript("OnSizeChanged", fit)
        fit()
        return list
    end
    sf:SetScript("OnVerticalScroll", function(self, offset)
        if _G.FauxScrollFrame_OnVerticalScroll then _G.FauxScrollFrame_OnVerticalScroll(self, offset, rowH, function() list.update() end) end
    end)
    return list
end
P.NewList = newList

local function checkbox(parent, label, x, y, onClick)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24); cb:SetPoint("TOPLEFT", x, y)
    local t = fs(parent, "GameFontHighlightSmall")
    t:SetPoint("LEFT", cb, "RIGHT", 2, 0); t:SetText(label)
    cb:SetScript("OnClick", function(self) onClick(self:GetChecked() and true or false) end)
    return cb
end

local function button(parent, label, w, onClick) return TH().Button(parent, label, w, onClick) end

local function noPlanText(parent)
    local t = fs(parent, "GameFontNormal")
    t:SetPoint("TOPLEFT", 8, -40); t:SetWidth(540); t:SetJustifyH("LEFT")
    t:SetText(L["No plan yet. Export with /tsim, paste the string on wowsim.torpor.dk, then import the plan string (TSIM-PLAN1) under Import/Export. Gear for your level: the Upgrades tab."])
    local b = button(parent, L["Import/Export"], 130, function() local U = UIobj(); if U and U.Open then U.Open("io") end end)
    b:SetPoint("TOPLEFT", 8, -110)
    return t, b
end

---------------------------------------------------------------- Gear tab
local G = { query = "", flat = {} }

local function itemName(id) return (getItem(id)) end

local function slotData(r)
    local top = r.allTop or r.top or {}
    local set = plan() and plan().set or {}
    local sk = tostring(r.slot)
    local d = { tag = r.slotName, tagColor = BADGE[r.badge] or GREY, left = r.equippedId, leftText = "-",
        leftStar = r.equippedId and set[sk] == r.equippedId or nil }
    d.onClick = function()
        local e = uiw().expanded
        e[sk] = (not e[sk]) or nil
        P.GearRefresh()
    end
    if #top == 0 then
        d.sub = L["No suggestions for this slot"]; d.grey = true
    elseif r.bestUnownedId and (r.gain == nil or r.gain > 0) then
        local ent
        for _, e in ipairs(top) do if e.id == r.bestUnownedId then ent = e end end
        d.right, d.rightStar, d.rightTwoHand = r.bestUnownedId, set[sk] == r.bestUnownedId or nil, r.twoHand
        d.sub = ent and ent.src
        if r.gain then d.gain, d.gainColor = snum(r.gain) .. " EP", GREEN
        elseif r.behind2H then d.gain, d.gainColor = L["You wield a two-hander"], GREY
        elseif ent then d.gain = num(ent.ep) .. " EP*"; d.tip = num(ent.ep) .. " EP " .. L["(not in top list)"] end -- the column is 104 px: the long wording goes in the tooltip
    else
        d.gain, d.gainColor = L["Best"], GOLD
    end
    return d
end

P.SlotData = slotData

local function entryData(r, e)
    local set = plan() and plan().set or {}
    local eqEp
    for _, t in ipairs(r.allTop or r.top) do
        if t.owned == "equipped" and (not eqEp or t.ep < eqEp) then eqEp = t.ep end
    end
    local d = { tag = "#" .. e.rank, tagColor = e.rank == 1 and GOLD or GREY, left = e.id, sub = e.src or "",
        leftStar = set[tostring(r.slot)] == e.id or nil, leftTwoHand = e.twoHand, grey = e.owned ~= nil, status = e.owned }
    if r.behind2H then d.gain, d.gainColor = L["You wield a two-hander"], GREY
    elseif eqEp then
        local g = e.ep - eqEp
        d.gain, d.gainColor = snum(g) .. " EP", g > 0 and GREEN or GREY
    else d.gain = num(e.ep) .. " EP" end
    return d
end

local function renderGearRow(b, i)
    local it = G.flat[i]
    if it.kind == "slot" then b:Set(slotData(it.row))
    elseif it.kind == "entry" then b:Set(entryData(it.row, it.entry))
    else b:Set({ tag = "", left = nil, leftText = L["No suggestions for this slot"], grey = true }) end
end

local function gearRender()
    if not G.body then return end
    local p = plan()
    if not (p and type(p.top) == "table" and next(p.top)) then
        G.body:Hide(); G.empty:Show(); G.emptyBtn:Show(); return
    end
    G.empty:Hide(); G.emptyBtn:Hide(); G.body:Show()
    rendering = true
    G.list.update(#G.flat)
    rendering = false
end

function P.GearRefresh()
    if not G.body then return end
    local u = ui()
    local rows = ns.SlotRows and ns.SlotRows() or {}
    local f = P.FilterRows(rows, { onlyUpgrades = u.onlyUpgrades ~= false, hideOwned = u.hideOwned, query = G.query, nameOf = itemName })
    G.flat = P.Flatten(f, u.expanded)
    G.cbUp:SetChecked(u.onlyUpgrades ~= false); G.cbHide:SetChecked(u.hideOwned and true or false)
    gearRender()
end

local function buildGear(pane)
    G.pane = pane
    G.empty, G.emptyBtn = noPlanText(pane)
    local body = CreateFrame("Frame", nil, pane)
    body:SetPoint("TOPLEFT"); body:SetPoint("BOTTOMRIGHT")
    G.body = body
    G.cbUp = checkbox(body, L["Only upgrades"], 0, -2, function(v) uiw().onlyUpgrades = v; G.list.scrollTo(0); P.GearRefresh() end)
    G.cbHide = checkbox(body, L["Hide owned"], 170, -2, function(v) uiw().hideOwned = v; G.list.scrollTo(0); P.GearRefresh() end)
    local ok, sb = pcall(CreateFrame, "EditBox", nil, body, "SearchBoxTemplate")
    if not ok then sb = CreateFrame("EditBox", nil, body, "InputBoxTemplate") end
    sb:SetSize(170, 20); sb:SetPoint("TOPRIGHT", -26, -4); sb:SetAutoFocus(false)
    sb:HookScript("OnTextChanged", function(self) -- hook: SearchBoxTemplate has its own handler (placeholder, clear button)
        G.query = self:GetText() or ""
        G.list.scrollTo(0); P.GearRefresh()
    end)
    sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    G.search = sb
    G.list = newList(body, "TorporSimGearScroll", 8, ROWH, function(p) return P.Row(p) end, renderGearRow, 0, -32, 552).fill(22, 0)
end

-- open a slot expanded and scrolled into view (Overlay side-panel click)
function P.Focus(slot)
    if not slot then return end
    uiw().expanded[tostring(slot)] = true
    if not G.list then return end
    P.GearRefresh()
    for i, it in ipairs(G.flat) do
        if it.kind == "slot" and it.row.slot == slot then G.list.scrollTo(i - 1); return end
    end
end

---------------------------------------------------------------- Drop list tab
-- Three areas, like the site's "Where should I go next?": 1. dungeons and raids (by boss), 2. quests and other sources (by
-- questing zone once ns.ItemZone exists, else by kind: Quests, Vendors, Crafted, Reputation), 3. BoEs and world drops (also PvP)
-- (BoEs first, with the last AH scan's price). Zone 0 (old plans: a run with an empty zone) is never a dungeon.
local AREA2 = { quest = true, vendor = true, crafted = true, rep = true } -- pvp (battleground quartermasters), world and BoE drops: area 3

-- bindType (14th return of GetItemInfo) 2 = bind on equip; nil while the item is uncached
local function isBoE(id)
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if not f then return false end
    local r = { pcall(f, id) }
    return r[1] and r[15] == 2 or false
end

-- lowest buyout (copper) in this realm's last auction house scan, nil when the scan does not have the item
local function ahPrice(id)
    local A = ns.AH
    local ok, st = pcall(function() return A and A.Latest and A.Latest() end)
    local e = ok and type(st) == "table" and type(st.items) == "table" and st.items[id]
    return type(e) == "table" and tonumber(e.min) or nil
end

-- 123456 -> "12g 34s"
function P.Money(c)
    c = math.floor(tonumber(c) or 0)
    local g, s = math.floor(c / 10000), math.floor(c / 100) % 100
    if g > 0 then return string.format("%dg %ds", g, s) end
    if s > 0 then return string.format("%ds %dc", s, c % 100) end
    return string.format("%dc", c)
end

local function addItem(g, it, seen)
    g.items[#g.items + 1] = it
    g.total = g.total + 1
    if it.owned then g.have = g.have + 1 end
    seen[it.id] = seen[it.id] or it.owned and 1 or 2
end

-- owned items last, then BoEs first (area 3), else plan order
local function sortItems(items)
    for i, it in ipairs(items) do it.i = i end
    table.sort(items, function(a, b)
        if a.owned ~= b.owned then return b.owned end
        if (a.boe or false) ~= (b.boe or false) then return a.boe end
        return a.i < b.i
    end)
end

-- p = plan; env (tests replace any of it) = {own = {[id] = true}, ix = ns.Index(), isBoE(id), price(id), zoneOf(id) -> zone name}.
-- -> {instances = {{key = zoneId, name, have, total, bosses = {{key, name, have, total, items}}}}, groups = {{key, label, have, total,
--    items}}, world = {key = "world", label, have, total, items}, wanted = unique wanted items you do not own}
function P.DropModel(p, env)
    env = env or {}
    local own = env.own or {}
    local m = { instances = {}, groups = {}, world = { key = "world", label = L["BoEs and world drops"], items = {}, have = 0, total = 0 }, wanted = 0 }
    if type(p) ~= "table" then return m end
    local ix = env.ix or { zones = {}, other = {} }
    local seen = {} -- id -> 1 owned, 2 wanted
    local by = {}
    for _, z in ipairs(ix.zones or {}) do by[z.zone] = z end
    for _, zid in ipairs(P.ZoneOrder(p)) do
        local src = by[zid]
        local zone = { key = zid, name = src and src.name or nm("zone", zid), bosses = {}, total = 0, have = 0 }
        local zseen = {}
        for _, b in ipairs(src and src.bosses or {}) do
            local boss = { key = zid .. ":" .. b.npc, name = b.name, items = {}, total = 0, have = 0 }
            local bseen = {}
            for _, d in ipairs(b.items) do
                if not bseen[d[1]] then
                    bseen[d[1]] = true
                    local it = { id = d[1], d = d, owned = own[d[1]] and true or false }
                    addItem(boss, it, seen)
                    if not zseen[d[1]] then
                        zseen[d[1]] = true; zone.total = zone.total + 1
                        if it.owned then zone.have = zone.have + 1 end
                    end
                end
            end
            sortItems(boss.items)
            zone.bosses[#zone.bosses + 1] = boss
        end
        if zone.total > 0 then m.instances[#m.instances + 1] = zone end
    end
    local order = {}
    for i, k in ipairs(ns.SourceKinds or {}) do order[k] = i end
    local gi = {}
    for _, o in ipairs(ix.other or {}) do
        local it = { id = o.id, owned = own[o.id] and true or false, text = o.text, kind = o.kind }
        it.boe = env.isBoE and env.isBoE(o.id) or false
        it.price = env.price and env.price(o.id) or nil
        local g = m.world
        if not it.boe and AREA2[o.kind] then
            local zone = o.kind == "quest" and env.zoneOf and env.zoneOf(o.id) or nil
            local key = zone and ("z:" .. zone) or ("k:" .. o.kind)
            g = gi[key]
            if not g then
                g = { key = key, label = zone or L[(ns.SourceKindLabel or {})[o.kind] or o.kind], items = {}, have = 0, total = 0,
                    order = zone and 0 or (order[o.kind] or 99) }
                gi[key] = g; m.groups[#m.groups + 1] = g
            end
        end
        addItem(g, it, seen)
    end
    table.sort(m.groups, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.label < b.label end)
    for _, g in ipairs(m.groups) do sortItems(g.items) end
    sortItems(m.world.items)
    for _, v in pairs(seen) do if v == 2 then m.wanted = m.wanted + 1 end end
    return m
end

-- left column: "All", then a section per area with one entry per instance / group (have/total and a bar)
function P.DropLeft(m)
    local out, have, tot = {}, 0, 0
    local function sec(label, list)
        if #list == 0 then return end
        out[#out + 1] = { kind = "section", label = label }
        for _, e in ipairs(list) do
            out[#out + 1] = { kind = "entry", key = e.key, label = e.name or e.label, have = e.have, total = e.total }
            have, tot = have + e.have, tot + e.total
        end
    end
    sec(L["Dungeons and raids"], m.instances)
    sec(L["Quests and other sources"], m.groups)
    sec(L["Elsewhere"], m.world.total > 0 and { m.world } or {})
    table.insert(out, 1, { kind = "entry", key = nil, label = L["All"], have = have, total = tot })
    return out
end

-- right list for selection `sel` (nil = all): {kind = "head", label, have, total} | {kind = "boss", boss} | {kind = "item", item, boss}
function P.DropFlat(m, sel, hideOwned)
    local out = {}
    local function items(list, boss)
        local n = 0
        for _, it in ipairs(list) do
            if not (hideOwned and it.owned) then n = n + 1; out[#out + 1] = { kind = "item", item = it, boss = boss } end
        end
        return n
    end
    for _, z in ipairs(m.instances) do
        if sel == nil or sel == z.key then
            if sel == nil then out[#out + 1] = { kind = "head", label = z.name, have = z.have, total = z.total } end
            for _, b in ipairs(z.bosses) do
                local at = #out + 1
                out[at] = { kind = "boss", boss = b }
                if items(b.items, b) == 0 then table.remove(out, at) end
            end
        end
    end
    local gs = {}
    for _, g in ipairs(m.groups) do gs[#gs + 1] = g end
    if m.world.total > 0 then gs[#gs + 1] = m.world end
    for _, g in ipairs(gs) do
        if sel == nil or sel == g.key then
            local at = #out + 1
            out[at] = { kind = "head", label = g.label, have = g.have, total = g.total }
            if items(g.items) == 0 then table.remove(out, at) end
        end
    end
    return out
end

local function dropEnv()
    local zoneOf = ns.Zones and type(ns.ItemZone) == "function" and ns.ItemZone or nil -- hook: quest item -> questing zone name
    return { own = ns.OwnedItems and ns.OwnedItems() or {}, ix = ns.Index and ns.Index() or nil, isBoE = isBoE, price = ahPrice, zoneOf = zoneOf }
end

-- "unowned wanted items" for the page list
P.DropEnv = dropEnv -- Where.lua's "BoEs and world drops" uses the same model
function P.DropCount()
    local p = plan()
    if not p then return "" end
    return tostring(P.DropModel(p, dropEnv()).wanted)
end

local D = { flat = {}, left = {}, model = P.DropModel(nil) }

local function dropSub(it)
    local parts = {}
    local w = ns.Wanted and ns.Wanted(it.id)
    if w and ns.SlotName then parts[#parts + 1] = ns.SlotName(w.slot) end
    local d = it.d
    if d and d[5] then parts[#parts + 1] = string.format(L["token %s from %s"], nm("token", d[5]), nm("npc", d[3]))
    elseif d and d[4] and d[4] >= 0 then parts[#parts + 1] = string.format(L["%s%% drop"], num(d[4] / 10))
    elseif it.text then parts[#parts + 1] = it.text end
    if it.boe then parts[#parts + 1] = L["BoE"] end
    if it.price then parts[#parts + 1] = string.format(L["on the AH %s"], P.Money(it.price)) end
    if w and w.rank then parts[#parts + 1] = string.format(L["rank %d"], w.rank) end
    return table.concat(parts, " \194\183 "), w
end

local function dropItemData(it)
    local sub, w = dropSub(it)
    local d = { left = it.id, leftTwoHand = w and w.twoHand, sub = sub, grey = it.owned, status = it.owned and "equipped" or nil }
    if w and w.rank and ns.SlotName then d.tip = string.format(L["Rank %d for %s in your plan"], w.rank, ns.SlotName(w.slot)) end
    local g = ns.Delta and ns.Delta(it.id)
    if g then d.gain, d.gainColor = snum(g) .. " EP", g > 0 and TH().C.green or GREY
    elseif w then d.gain, d.gainColor = num(w.ep) .. " EP", TH().C.gold end
    return d
end

local function dropRebuild()
    D.model = P.DropModel(plan(), dropEnv())
    D.left = P.DropLeft(D.model)
    local ok = false
    for _, e in ipairs(D.left) do if e.kind == "entry" and e.key == D.sel then ok = true end end
    if not ok then D.sel = nil end
    D.flat = P.DropFlat(D.model, D.sel, ui().hideOwned)
    D.firstBoss = nil
    local shown = false
    for _, r in ipairs(D.flat) do
        if r.kind == "boss" then
            D.firstBoss = D.firstBoss or r.boss
            if r.boss.key == D.selBoss then shown = true end
        end
    end
    if not shown then D.selBoss = nil end
end

local function renderDropRow(b, i)
    local it = D.flat[i]
    if it.kind == "head" then
        b:Set({ header = it.label, headerColor = TH().C.text, gain = string.format("%d/%d", it.have, it.total) })
    elseif it.kind == "boss" then
        local bo = it.boss
        b:Set({ header = bo.name, gain = string.format("%d/%d", bo.have, bo.total),
            selected = (D.selBoss or (D.firstBoss and D.firstBoss.key)) == bo.key,
            onClick = function() D.selBoss = bo.key; P.DropRender() end })
    else
        b:Set(dropItemData(it.item))
    end
end

local LEFTW, LEFTH = 176, 26

local function renderLeft(b, i)
    local e = D.left[i]
    b.entry = e
    b:EnableMouse(e.kind == "entry")
    if e.kind == "section" then
        b.text:Hide(); b.count:Hide(); b.bar:Hide(); b.mark:Hide()
        b.head:SetText(e.label); b.head:Show(); b.rule:Show()
        return
    end
    b.head:Hide(); b.rule:Hide()
    b.text:SetText(e.label); b.text:Show()
    b.count:SetText(string.format("%d/%d", e.have, e.total)); b.count:Show()
    b.bar:Show(); b.bar:Set(e.have, e.total)
    local sel = e.key == D.sel
    TH().SetColor(b.text, sel and TH().C.gold or TH().C.text)
    if sel then b.mark:Show() else b.mark:Hide() end
end

local function leftRow(p)
    local Th = TH()
    local b = CreateFrame("Button", nil, p)
    b:SetHeight(LEFTH)
    local hl = Th.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
    b.mark = Th.Accent(b, "LEFT", 2); b.mark:Hide()
    b.head = Th.Heading(b, nil, 10); b.head:SetPoint("BOTTOMLEFT", 2, 5)
    b.rule = Th.Fill(b, Th.C.border); b.rule:SetHeight(1)
    b.rule:SetPoint("LEFT", b.head, "RIGHT", 4, 0); b.rule:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b.text = Th.Text(b); b.text:SetPoint("TOPLEFT", 8, -4); b.text:SetPoint("TOPRIGHT", -44, -4); b.text:SetWordWrap(false)
    b.count = Th.Text(b, "", Th.C.muted); b.count:SetPoint("TOPRIGHT", -2, -4); b.count:SetJustifyH("RIGHT")
    b.bar = Th.Bar(b, LEFTW - 12, 3); b.bar:SetPoint("BOTTOMLEFT", 8, 4)
    b:SetScript("OnClick", function(self)
        local e = self.entry
        if not e or e.kind ~= "entry" then return end
        D.sel, D.selBoss = e.key, nil
        D.list.scrollTo(0); P.DropRefresh()
    end)
    return b
end

function P.DropRender()
    if not D.body then return end
    local p = plan()
    if not p then D.body:Hide(); D.empty:Show(); D.emptyBtn:Show(); return end
    D.empty:Hide(); D.emptyBtn:Hide(); D.body:Show()
    rendering = true
    D.zoneList.update(#D.left)
    D.list.update(#D.flat)
    rendering = false
    if #D.flat == 0 then D.none:Show() else D.none:Hide() end
    D.cbHide:SetChecked(ui().hideOwned and true or false)
end

function P.DropRefresh()
    if not D.body then return end
    if not D.sel and D.autoZone then D.sel = D.autoZone end
    dropRebuild()
    P.DropRender()
end

-- links for the selected boss' unowned items (selected header, else the first boss shown); without bosses: the items shown
local function wishLinks()
    local key = D.selBoss or (D.firstBoss and D.firstBoss.key)
    local out = {}
    for _, r in ipairs(D.flat) do
        local it = r.kind == "item" and r.item
        if it and not it.owned and (not key or (r.boss and r.boss.key == key)) then
            local n, link = getItem(it.id)
            out[#out + 1] = link or ("[" .. (n or ("item:" .. it.id)) .. "]")
        end
    end
    return out
end

local function buildDrop(pane)
    D.pane = pane
    D.empty, D.emptyBtn = noPlanText(pane)
    local body = CreateFrame("Frame", nil, pane)
    body:SetPoint("TOPLEFT"); body:SetPoint("BOTTOMRIGHT")
    D.body = body
    local left = CreateFrame("Frame", nil, body)
    left:SetPoint("TOPLEFT"); left:SetPoint("BOTTOMLEFT"); left:SetWidth(LEFTW + 22)
    local right = CreateFrame("Frame", nil, body)
    right:SetPoint("TOPLEFT", LEFTW + 30, 0); right:SetPoint("BOTTOMRIGHT")
    D.zoneList = newList(left, "TorporSimDropZoneScroll", 12, LEFTH, leftRow, renderLeft, 0, 0, LEFTW).fill(22, 32)
    D.list = newList(right, "TorporSimDropScroll", 8, ROWH, function(p) return P.Row(p) end, renderDropRow, 0, 0, 340).fill(22, 32)
    D.none = TH().Text(right, L["No drops in the plan"], TH().C.muted, true); D.none:SetPoint("TOPLEFT", 8, -20)
    -- bottom bar: Hide owned on the left, the two actions on the right
    D.cbHide = checkbox(body, L["Hide owned"], 0, 0, function(v) uiw().hideOwned = v; D.list.scrollTo(0); P.DropRefresh() end)
    D.cbHide:ClearAllPoints(); D.cbHide:SetPoint("BOTTOMLEFT", 0, 2)
    local copy = button(body, L["Copy as text"], 110, function()
        local U = UIobj()
        if U and U.Show and ns.ListText then U.Show(ns.ListText()) end
    end)
    copy:SetPoint("BOTTOMRIGHT", -22, 4)
    copy.tip = L["The whole drop list as text to copy"]
    local share = button(body, L["Share wishes"], 110, function()
        if _G.ChatFrame_OpenChat then _G.ChatFrame_OpenChat(P.WishText(wishLinks())) end
    end)
    share:SetPoint("RIGHT", copy, "LEFT", -6, 0)
    share.tip = L["Post the selected boss' items you still want in chat"]
end

---------------------------------------------------------------- refresh plumbing + events
renderVisible = function()
    if G.pane and G.pane:IsShown() then gearRender() end
    if D.pane and D.pane:IsShown() then P.DropRender() end
end
P.RenderVisible = renderVisible

local function onEvent(_, event, arg1)
    if event == "GET_ITEM_INFO_RECEIVED" then
        if arg1 then pending[arg1] = nil end
        if not ((G.pane and G.pane:IsShown()) or (D.pane and D.pane:IsShown())) then
            pending = {} -- window closed: stop listening, a later render requests again
        end
        if next(pending) == nil and ev then ev:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
        renderVisible()
    else
        local z = P.CurrentZone(plan())
        if z ~= D.autoZone then
            D.autoZone = z
            if z then D.sel, D.selBoss = z, nil end
            if D.pane and D.pane:IsShown() then P.DropRefresh() end
        end
    end
end

if _G.CreateFrame then
    ev = _G.CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD"); ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    ev:SetScript("OnEvent", (ns.Guard or function(_, f) return f end)("Panels.OnEvent", onEvent))
end

local U = UIobj()
if U and U.AddTab then
    U.AddTab("gear", L["Sim plan"], buildGear, P.GearRefresh, function() return plan() and tostring(P.UpgradeCount(ns.SlotRows and ns.SlotRows())) or "" end)
    U.AddTab("liste", L["Drop list"], buildDrop, P.DropRefresh, P.DropCount)
end
