-- TorporSim: one list + detail layout for the Gear tab's pages (Characters, Item sets, Reputation, Gear sets, Special quests).
-- Layout pattern after OneForAll's armory (filter row on top, list left, detail right); no code, art or text taken. Drawing only:
-- a page gives a model function, the numbers come from Armory.lua / Chars.lua. Built on first show, refreshed by events.
--   model() -> { chips = { {label, on, fn, tip} }, chips2 = {...}, left = rows, title, lines = { text }, bar = {have, total},
--               btns = { {label, fn, tip} }, right = rows, empty = text, msg = text (nothing else shows) }
--   row = { k = nil | "sec" | "grid" | "pair", name, edit = fn(text) (the name as an edit box), focus, alt (an item's name until the client has it), sub, val, color, itemId, icon, count, bar = {have, total}, fn (click),
--           show = fn (Show button), star = true | false (wishlist star; starFn), selected, ind, tip = { lines } }
--   grid: cells = { {itemId, count} } (up to AV.GRID); pair: a, b = { itemId, name, sub }
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local AV = {}
ns.ArmoryView = AV
AV.ROWH, AV.GRID, AV.LEFT_W = 24, 12, 214

-- items asked for and not cached yet: when the client has them (GET_ITEM_INFO_RECEIVED / ITEM_DATA_LOAD_RESULT) the Gear pages redraw once
local asked, tries, due = {}, {}, false
AV.asked = asked
local function redraw()
    due = false
    if AV.cur and AV.cur.Refresh then pcall(AV.cur.Refresh, AV.cur) end
    if ns.Chars and ns.Chars.TabRefresh then pcall(ns.Chars.TabRefresh) end
end
function AV.OnItemLoaded(id, ok)
    id = tonumber(id)
    if not (id and asked[id]) then return false end
    asked[id] = nil
    if ok == false then return false end -- ITEM_DATA_LOAD_RESULT(id, false): the client cannot load it; no redraw (that would ask again)
    if AV.cur and AV.cur.IsVisible and not AV.cur:IsVisible() then return true end -- a hidden page draws fresh when it shows
    if due then return true end
    due = true
    local T2 = _G.C_Timer
    if T2 and T2.After then T2.After(0.3, redraw) else redraw() end
    return true
end
-- name, quality, icon, item level of one item; the icon comes from GetItemIconByID (answers without the cache), else `icon` (the pack's
-- file id); an uncached item is requested and its rows redraw when it loads
local QMARK_ID, QMARK_PATH = 134400, "Interface\\Icons\\INV_Misc_QuestionMark"
local function itemInfo(id, icon)
    local CP = ns.Compat
    local name, _, q, il, _, _, _, _, _, tex = nil, nil, nil, nil, nil, nil, nil, nil, nil, nil
    if CP then name, _, q, il, _, _, _, _, _, tex = CP.ItemInfo(id) end
    if tex == QMARK_ID or tex == QMARK_PATH then tex = nil end -- the client's red "?" for an item it has not loaded: never over the pack's icon
    if not tex and not icon and CP then tex = CP.ItemIcon(id) end -- uncached, the client answers a red "?": the pack's icon wins
    if not name and CP and id and (tries[id] or 0) < 3 then tries[id] = (tries[id] or 0) + 1; asked[id] = true; CP.RequestItem(id) end -- an id that never loads stops being asked
    return name, q, tex or icon, il
end
AV.ItemInfo = itemInfo
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", function(_, _, id, ok) AV.OnItemLoaded(id, ok) end)
end
-- items another view asked for (Panels' bus) can be on a Gear page too: redraw the page once per burst when it shows
if ns.Panels and ns.Panels.OnItemLoaded then ns.Panels.OnItemLoaded(function() if AV.cur and AV.cur.IsVisible and AV.cur:IsVisible() then redraw() end end) end

local function itemTip(owner, id)
    local G = _G.GameTooltip
    if not (G and id) then return end
    pcall(function() G:SetOwner(owner, "ANCHOR_RIGHT"); G:SetHyperlink("item:" .. id); G:Show() end)
end
local function linesTip(owner, lines)
    local G = _G.GameTooltip
    if not (G and lines) then return end
    G:SetOwner(owner, "ANCHOR_RIGHT")
    for i, l in ipairs(lines) do if i == 1 then G:AddLine(l, 1, 1, 1, true) else G:AddLine(l, 0.6, 0.63, 0.68, true) end end
    G:Show()
end
local function hide() if _G.GameTooltip then _G.GameTooltip:Hide() end end

local function cell(parent, size)
    local T = ns.Theme
    local c = _G.CreateFrame("Button", nil, parent)
    c:SetSize(size, size)
    c.icon = T.Icon(c, size); c.icon:SetPoint("CENTER")
    c.n = c:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall"); c.n:SetPoint("BOTTOMRIGHT", -1, 1)
    c:SetScript("OnEnter", function(self) itemTip(self, self.id) end)
    c:SetScript("OnLeave", hide)
    c:SetScript("OnClick", function(self) if self.id and ns.Journal and ns.Journal.Click and _G.IsShiftKeyDown and _G.IsShiftKeyDown() then ns.Journal.Click(self.id, true) end end)
    return c
end

local function makeRow(p)
    local T = ns.Theme
    local r = T.Row(p, AV.ROWH)
    r.selbg = T.Fill(r, { T.C.gold[1], T.C.gold[2], T.C.gold[3], 0.14 }, "BACKGROUND"); r.selbg:SetAllPoints(); r.selbg:Hide()
    r.bar = T.Bar(r, 60, 3); r.bar:SetPoint("BOTTOMLEFT", 30, 2); r.bar:SetPoint("BOTTOMRIGHT", -8, 2); r.bar:Hide()
    r.star = T.Button(r, "*", 20, function(self) local d = self:GetParent().spec; if d and d.starFn then d.starFn(); if AV.cur then AV.cur:Refresh() end end end, false, 18)
    r.star:SetPoint("RIGHT", -4, 0); r.star:Hide()
    r.star.tip = L["Wishlist: star to want it"]
    r.show = T.Button(r, L["Show"], 44, function(self) local d = self:GetParent().spec; if d and d.show then d.show() end end, false, 18)
    r.show:SetPoint("RIGHT", r.star, "LEFT", -4, 0); r.show:Hide()
    -- d.check: a done tick (a texture: the font has no check glyph) in its own column left of the buttons
    r.check = r:CreateTexture(nil, "OVERLAY"); r.check:SetSize(14, 14); r.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready"); r.check:Hide()
    r.cells = {}
    for i = 1, AV.GRID do
        local c = cell(r, 20); c:SetPoint("LEFT", 8 + (i - 1) * 23, 0); c:Hide(); r.cells[i] = c
    end
    r.half = {}
    for i = 1, 2 do
        local h = _G.CreateFrame("Button", nil, r)
        h:SetHeight(AV.ROWH)
        h.icon = T.Icon(h, 16); h.icon:SetPoint("LEFT", 8, 0)
        h.name = h:CreateFontString(nil, "OVERLAY", "TorporBody"); h.name:SetPoint("LEFT", h.icon, "RIGHT", 4, 0); h.name:SetPoint("RIGHT", -2, 0)
        h.name:SetJustifyH("LEFT"); h.name:SetWordWrap(false)
        h:SetScript("OnEnter", function(self) itemTip(self, self.id) end); h:SetScript("OnLeave", hide)
        h:Hide(); r.half[i] = h
    end
    r.half[1]:SetPoint("LEFT", 0, 0); r.half[1]:SetPoint("RIGHT", r, "CENTER", 0, 0)
    r.half[2]:SetPoint("LEFT", r, "CENTER", 0, 0); r.half[2]:SetPoint("RIGHT", 0, 0)
    -- d.edit = fn(text): the name as an edit box (Enter saves, Escape leaves it); d.focus puts the cursor in it
    r.edit = _G.CreateFrame("EditBox", nil, r, "InputBoxTemplate")
    r.edit:SetHeight(18); r.edit:SetAutoFocus(false); r.edit:Hide()
    r.edit:SetScript("OnEnterPressed", function(self)
        local d = self:GetParent().spec
        self:ClearFocus()
        if d and d.edit then d.edit(self:GetText() or ""); if AV.cur then AV.cur:Refresh() end end
    end)
    r.edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    r:SetScript("OnEnter", function(self)
        local d = self.spec
        if not d then return end
        if d.itemId and not d.tip then itemTip(self, d.itemId) else linesTip(self, d.tip) end
    end)
    r:SetScript("OnClick", function(self)
        local d = self.spec
        if not d then return end
        if d.itemId and _G.IsShiftKeyDown and _G.IsShiftKeyDown() and ns.Journal and ns.Journal.Click then return ns.Journal.Click(d.itemId, true) end
        if d.fn then d.fn(); if AV.cur then AV.cur:Refresh() end end
    end)
    return r
end

-- one row spec -> the pooled row
function AV.Bind(r, d, i)
    local T = ns.Theme
    r.spec = d
    r.bg:SetShown(i % 2 == 0)
    r.selbg:SetShown(d.selected and true or false)
    for _, c in ipairs(r.cells) do c:Hide() end
    for _, h in ipairs(r.half) do h:Hide() end
    r.bar:Hide(); r.show:Hide(); r.star:Hide(); r.edit:Hide(); r.check:Hide()
    r.icon:Hide(); r.name:SetText(""); r.sub:SetText(""); r.val:SetText("")
    local ind = (d.ind or 0) * 12
    if d.k == "grid" then
        for k, cd in ipairs(d.cells or {}) do
            local c = r.cells[k]
            if not c then break end
            local _, q, tex = itemInfo(cd[1])
            c.id = cd[1]; c.icon:SetItem(tex, q); c.n:SetText((cd[2] or 1) > 1 and tostring(cd[2]) or ""); c:Show()
        end
        return
    end
    if d.k == "pair" then
        for k, half in ipairs({ d.a, d.b }) do
            local h = r.half[k]
            if half and half.itemId then
                local name, q, tex = itemInfo(half.itemId)
                h.id = half.itemId; h.icon:SetItem(tex, q)
                h.name:SetText((half.sub and (T.Hex("muted", half.sub .. " ")) or "") .. (name or half.name or ("item " .. half.itemId)))
                T.SetColor(h.name, T.QualityColor(q or 1)); h:Show()
            end
        end
        return
    end
    r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 8 + ind, 0)
    if d.k == "sec" then
        r.name:SetText(d.name or ""); T.SetColor(r.name, d.color or T.C.gold)
        r.name:ClearAllPoints(); r.name:SetPoint("LEFT", 8 + ind, 0); r.name:SetWidth(math.max(120, (tonumber(r:GetWidth()) or 300) - 110))
        r.val:SetText(d.val or "")
        return
    end
    local c, name = d.color, d.name
    if d.itemId then
        local iname, q, tex = itemInfo(d.itemId, d.icon)
        q = q or d.q
        name = name or iname or d.alt or ("item " .. d.itemId)
        r.icon:SetItem(tex, q); r.icon:Show()
        c = c or T.QualityColor(q or 1)
    elseif d.icon then r.icon:SetItem(d.icon, d.q); r.icon:Show() end
    r.name:ClearAllPoints()
    if r.icon:IsShown() then r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0) else r.name:SetPoint("LEFT", 8 + ind, 0) end
    local right = d.show and 74 or (d.star ~= nil and 24 or 0) -- Show always sits left of the star's place
    if d.check then r.check:ClearAllPoints(); r.check:SetPoint("RIGHT", -8 - right, 0); r.check:Show(); right = right + 18 end
    r.val:ClearAllPoints(); r.val:SetPoint("RIGHT", -8 - right, 0)
    r.name:SetWidth(d.wide and math.max(120, (tonumber(r:GetWidth()) or 300) - 140 - right) or (d.nameW or 150))
    r.name:SetText(name or ""); T.SetColor(r.name, c or T.C.text)
    if d.edit then
        r.name:SetText("")
        r.edit:ClearAllPoints(); r.edit:SetPoint("LEFT", r.name, "LEFT", 4, 0); r.edit:SetWidth(d.nameW or 150)
        if not (r.edit.HasFocus and r.edit:HasFocus()) then r.edit:SetText(name or "") end -- a redraw while you type keeps your text
        r.edit:Show()
        if d.focus then r.edit:SetFocus(); r.edit:HighlightText() end
    end
    r.sub:SetText(d.sub or ""); r.val:SetText(d.val or "")
    if d.bar then r.bar:Show(); r.bar:Set(d.bar[1], d.bar[2]) end
    if d.show then r.show:Show() end
    if d.star ~= nil then r.star:Show(); T.SetColor(r.star:GetFontString(), d.star and T.C.gold or T.C.muted) end
end

local chipIcon = setmetatable({}, { __mode = "k" }) -- button -> its icon texture (icon chips)
local function chipRow(v, parent, y)
    local T = ns.Theme
    local row = { btns = {} }
    function row.Set(list)
        local prev
        for i, c in ipairs(list or {}) do
            local b = row.btns[i]
            if not b then
                b = T.Button(parent, "", 60, function(self) if self.fn then self.fn(); v:Refresh() end end, false, 20)
                row.btns[i] = b
            end
            b:ClearAllPoints()
            if prev then b:SetPoint("LEFT", prev, "RIGHT", 3, 0) else b:SetPoint("TOPLEFT", 0, y) end
            b.fn = c[3]; b.tip = c[4]
            local fs = b:GetFontString()
            if c.icon then -- a square icon chip (class filter): 22 px icon, the colour edge when on, the name in the tooltip
                local ic = chipIcon[b]
                if not ic then ic = b:CreateTexture(nil, "ARTWORK"); ic:SetSize(22, 22); ic:SetPoint("CENTER"); chipIcon[b] = ic end
                ic:SetTexture(c.icon); ic:SetTexCoord(c.tc[1], c.tc[2], c.tc[3], c.tc[4]); ic:Show()
                b:SetText(""); b:SetSize(26, 26)
                local edge = c[2] and (c.color or T.C.gold) or T.C.border
                T.Backdrop(b, c[2] and T.C.panel2 or T.C.panel, edge)
            else
                if chipIcon[b] then chipIcon[b]:Hide() end
                b:SetText(c[1]); b:SetHeight(20)
                local w = tonumber(fs and fs.GetStringWidth and fs:GetStringWidth())
                b:SetWidth(math.max(28, math.floor((w or (#tostring(c[1]) * 6)) + 14)))
                T.Backdrop(b, c[2] and T.C.red or T.C.panel2, c[2] and T.C.gold or T.C.border)
            end
            if fs then T.SetColor(fs, c[2] and T.C.white or T.C.text) end
            b:Show(); prev = b
        end
        for i = #(list or {}) + 1, #row.btns do row.btns[i]:Hide() end
    end
    return row
end

AV.MakeRow, AV.Chips = makeRow, chipRow -- the Gear Planner (Planner.lua) builds its own layout from the same parts

-- the 3D character: a DressUpModel (PlayerModel when the client has none) above its parent's backdrop, with a real size. The client only draws
-- a unit set while the frame is shown, so SetUnit("player") runs again on every OnShow (plus RefreshUnit), then onShow(model) (e.g. TryOn).
function AV.Model(parent, w, h, onShow)
    local ok, m = pcall(_G.CreateFrame, "DressUpModel", nil, parent)
    if not ok or not m then ok, m = pcall(_G.CreateFrame, "PlayerModel", nil, parent) end
    if not ok or not m then return nil end
    m:SetSize(w, h)
    m:SetFrameLevel((tonumber(parent:GetFrameLevel()) or 1) + 5)
    function m.Load(self)
        pcall(self.SetUnit, self, "player")
        if self.RefreshUnit then pcall(self.RefreshUnit, self) end
        if onShow then pcall(onShow, self) end
    end
    m:SetScript("OnShow", function(self) self:Load() end)
    if m:IsShown() then m:Load() end
    return m
end
-- drag to turn the model, mouse wheel to zoom (the game's character frame does the same)
function AV.ModelControls(m)
    if not m then return end
    pcall(m.EnableMouse, m, true); pcall(m.EnableMouseWheel, m, true)
    m.rot, m.zoom = type(m.rot) == "number" and m.rot or 0, type(m.zoom) == "number" and m.zoom or 0
    m:SetScript("OnMouseDown", function(self) self.dragX = (_G.GetCursorPosition and _G.GetCursorPosition()) or 0 end)
    m:SetScript("OnMouseUp", function(self) self.dragX = nil end)
    m:SetScript("OnUpdate", function(self)
        if not self.dragX then return end
        local x = (_G.GetCursorPosition and _G.GetCursorPosition()) or 0
        self.rot = self.rot + (x - self.dragX) / 80
        self.dragX = x
        if self.SetFacing then pcall(self.SetFacing, self, self.rot) end
    end)
    m:SetScript("OnMouseWheel", function(self, d)
        self.zoom = math.max(0, math.min(0.8, self.zoom + (d or 0) * 0.1))
        if self.SetPortraitZoom then pcall(self.SetPortraitZoom, self, self.zoom) end
    end)
end
-- a class portrait (the round class icons) for characters the model cannot show (alts: SetUnit only knows units in the world)
local CLASS_TC = { WARRIOR = { 0, .25, 0, .25 }, MAGE = { .25, .5, 0, .25 }, ROGUE = { .5, .75, 0, .25 }, DRUID = { .75, 1, 0, .25 },
    HUNTER = { 0, .25, .25, .5 }, SHAMAN = { .25, .5, .25, .5 }, PRIEST = { .5, .75, .25, .5 }, WARLOCK = { .75, 1, .25, .5 }, PALADIN = { 0, .25, .5, .75 } }
-- a class's square icon from the class icon sheet, the cell's edge cut off (7 % each side) -> texture, {l, r, t, b}
function AV.ClassIconTex(cls)
    cls = tostring(cls or ""):upper()
    local c = (_G.CLASS_ICON_TCOORDS or {})[cls] or CLASS_TC[cls]
    if not c then return nil end
    local cw, ch = (c[2] - c[1]) * 0.07, (c[4] - c[3]) * 0.07
    return "Interface\\WorldStateFrame\\Icons-Classes", { c[1] + cw, c[2] - cw, c[3] + ch, c[4] - ch }
end
function AV.SetClassPortrait(tex, cls)
    cls = tostring(cls or ""):upper()
    local c = (_G.CLASS_ICON_TCOORDS or {})[cls] or CLASS_TC[cls]
    tex:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
    if c then tex:SetTexCoord(c[1], c[2], c[3], c[4]) else tex:SetTexCoord(0, 1, 0, 1) end
end

-- the page: v:Refresh() redraws from the model; v.state is the page's own selection/filter table
function AV.Split(pane, model, o)
    o = o or {}
    local T, P = ns.Theme, ns.Panels
    local v = { pane = pane, model = model, state = o.state or {} }
    v.msg = T.Text(pane, "", T.C.muted, true); v.msg:SetPoint("TOPLEFT", 0, -8); v.msg:SetPoint("RIGHT", -8, 0); v.msg:SetWordWrap(true)
    v.c1, v.c2 = chipRow(v, pane, 0), chipRow(v, pane, -24)
    local top = -(o.chips or 0) * 24 - ((o.chips or 0) > 0 and 4 or 0)
    v.top = top
    local lw = o.leftW or AV.LEFT_W
    local left = _G.CreateFrame("Frame", nil, pane)
    left:SetPoint("TOPLEFT", 0, top); left:SetPoint("BOTTOMLEFT", 0, 0); left:SetWidth(lw)
    local right = T.Panel(pane, { T.C.panel[1], T.C.panel[2], T.C.panel[3], 0.6 }, T.C.border)
    right:SetPoint("TOPLEFT", lw + 6, top); right:SetPoint("BOTTOMRIGHT", 0, 0)
    v.left, v.right = left, right
    v.title = T.Heading(right, "", 14); v.title:SetPoint("TOPLEFT", 8, -8); v.title:SetPoint("RIGHT", -8, 0); v.title:SetWordWrap(false)
    v.lines = {}
    for i = 1, 3 do
        local l = T.Text(right, "", T.C.muted); l:SetPoint("TOPLEFT", 8, -10 - i * 15); l:SetPoint("RIGHT", -8, 0); l:SetWordWrap(false)
        v.lines[i] = l
    end
    v.hbar = T.Bar(right, 100, 6); v.hbar:SetPoint("TOPLEFT", 8, -74); v.hbar:SetPoint("RIGHT", -8, 0); v.hbar:Hide()
    v.btns = {}
    for i = 1, 3 do
        local b = T.Button(right, "", 70, function(self) if self.fn then self.fn(); v:Refresh() end end, false, 20)
        if i == 1 then b:SetPoint("TOPRIGHT", -8, -6) else b:SetPoint("RIGHT", v.btns[i - 1], "LEFT", -4, 0) end
        b:Hide(); v.btns[i] = b
    end
    v.empty = T.Text(right, "", T.C.muted, true); v.empty:SetPoint("TOPLEFT", 8, -88); v.empty:SetPoint("RIGHT", -8, 0); v.empty:SetWordWrap(true)
    local name = o.name or "TorporSimArmory"
    v.llist = P.NewList(left, name .. "L", 10, AV.ROWH, makeRow, function(r, i) AV.Bind(r, v.m.left[i], i) end, 0, 0, lw - 22).fill(22, 0)
    v.rlist = P.NewList(right, name .. "R", 8, AV.ROWH, makeRow, function(r, i) AV.Bind(r, v.m.right[i], i) end, 4, -84, 300).fill(24, 4)
    function v.Refresh(self)
        AV.cur = self
        local ok, m = pcall(self.model, self.state)
        if not ok then m = { msg = tostring(m) } end
        m = type(m) == "table" and m or {}
        m.left, m.right = m.left or {}, m.right or {}
        self.m = m
        local on = not m.msg
        self.msg:SetText(m.msg or ""); self.msg:SetShown(not on)
        left:SetShown(on); right:SetShown(on)
        self.c1.Set(on and m.chips or nil); self.c2.Set(on and m.chips2 or nil)
        if not on then return end
        self.title:SetText(m.title or "")
        for i, l in ipairs(self.lines) do l:SetText(m.lines and m.lines[i] or "") end
        if m.bar then self.hbar:Show(); self.hbar:Set(m.bar[1], m.bar[2]) else self.hbar:Hide() end
        for i, b in ipairs(self.btns) do
            local d = m.btns and m.btns[i]
            if d then b:SetText(d[1]); b.fn = d[2]; b.tip = d[3]; b:Show() else b:Hide() end
        end
        self.empty:SetText(#m.right == 0 and (m.empty or "") or "")
        self.llist.update(#m.left); self.rlist.update(#m.right)
    end
    return v
end

return AV
