-- TorporSim: the six guild pages of the main window (Dungeons, Talents, Levelling, Challenges, Achievements, Calendar). All drawing; the
-- numbers come from GuildData.lua (GD.Model). One shared page shape: head line, up to two buttons, a scroll list of T.Row rows. Without
-- TorporSim_Guild a page shows GD.INSTALL and nothing else. Pages are built on first show; refresh is event-driven (no OnUpdate).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local GT = {}
ns.GuildTabs = GT
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

local PAGES = {
    { "gdungeons", "Dungeons", "dungeons" }, { "gtalents", "Talents (guild)", "talents" }, { "glevel", "Levelling route", "level" },
    { "gchallenges", "Challenges", "challenges" }, { "gachievements", "Achievements", "achievements" }, { "gcalendar", "Calendar", "calendar" },
}
GT.PAGES = PAGES
local ROWH = 24
local views = {}

local function itemInfo(id) -- name, quality, icon (cached by the client; nil until then)
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local name, q, icon
    if type(f) == "function" then
        local ok, n, _, quality, _, _, _, _, _, _, tex = pcall(f, id)
        if ok then name, q, icon = n, quality, tex end
    end
    if not icon then
        local g = (_G.C_Item and _G.C_Item.GetItemIconByID) or _G.GetItemIcon
        if type(g) == "function" then local ok, tex = pcall(g, id); if ok then icon = tex end end
    end
    return name, q, icon
end

local function bind(row, d, i)
    local T = ns.Theme
    row.spec = d
    row.bg:SetShown(i % 2 == 0)
    local ind = (d.ind or 0) * 14
    row.icon:ClearAllPoints(); row.icon:SetPoint("LEFT", 8 + ind, 0)
    row.name:SetWidth(210 - ind)
    -- hover shows the full text of a row the columns cut short (a row's own tip wins)
    row.tip = d.tip or (((d.sub and d.sub ~= "") or #tostring(d.name) > 28) and { d.name, d.sub } or nil)
    if d.k == "sec" then -- a heading has no other columns: it takes the whole row
        row.icon:Hide(); row.sub:SetText(""); row.val:SetText("")
        row.name:SetWidth(math.max(210 - ind, (tonumber(row:GetWidth()) or 0) - 24 - ind))
        if not d.tip and #tostring(d.name) > 60 then row.tip = { d.name } end
        row.name:SetText(d.name); T.SetColor(row.name, T.C.gold); return
    end
    local c = T.C.text
    if d.k == "loot" and d.itemId then
        local name, q, tex = itemInfo(d.itemId)
        row.icon:Show(); row.icon:SetItem(tex, q)
        c = T.QualityColor(q or 1)
        row.name:SetText(name or d.name)
        if _G.C_Item and _G.C_Item.RequestLoadItemDataByID and not name then pcall(_G.C_Item.RequestLoadItemDataByID, d.itemId) end
    else
        row.icon:Hide()
        if d.k == "inst" then c = d.hot and T.C.gold or T.C.text elseif d.done then c = T.C.green end
        row.name:SetText((d.done and "+ " or "") .. d.name)
        if d.ind and d.ind > 0 and d.k ~= "loot" then row.name:ClearAllPoints(); row.name:SetPoint("LEFT", row, "LEFT", 8 + ind, 0) end
    end
    if d.k == "loot" then row.name:ClearAllPoints(); row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0) end
    T.SetColor(row.name, c)
    row.sub:SetText(d.sub or "")
    row.val:SetText(d.val or "")
end

local function refreshPage(v)
    local T = ns.Theme
    local GD = ns.GD
    local m = GD.Model(v.model)
    v.m = m
    if m.msg then -- TorporSim_Guild missing: this line and nothing else
        v.msg:SetText(m.msg); v.msg:Show(); v.head:SetText(""); v.list.show(false); v.b1:Hide(); v.b2:Hide()
        return
    end
    v.msg:Hide(); v.list.show(true)
    v.head:SetText(m.head or "")
    for i, b in ipairs({ v.b1, v.b2 }) do
        local def = m.btns and m.btns[i]
        if def then b:SetText(def[1]); b.fn = def[2]; b:Show() else b:Hide() end
    end
    v.list.update(#m.rows)
end

local function build(page)
    return function(pane)
        local T, GD = ns.Theme, ns.GD
        local v = { model = page[3], pane = pane }
        views[page[1]] = v
        v.head = T.Text(pane, "", T.C.muted, true); v.head:SetPoint("TOPLEFT", 0, -4); v.head:SetPoint("RIGHT", pane, "RIGHT", -190, 0); v.head:SetWordWrap(false)
        v.msg = T.Text(pane, "", T.C.muted, true); v.msg:SetPoint("TOPLEFT", 0, -8); v.msg:SetPoint("RIGHT", -8, 0); v.msg:SetWordWrap(true)
        local function click(self) if self.fn then self.fn(); refreshPage(v) end end
        v.b2 = T.Button(pane, "", 84, click, false, 20); v.b2:SetPoint("TOPRIGHT", 0, 0)
        v.b1 = T.Button(pane, "", 84, click, false, 20); v.b1:SetPoint("RIGHT", v.b2, "LEFT", -4, 0)
        local P = ns.Panels
        v.list = P.NewList(pane, "TorporSimGuild" .. page[1], 10, ROWH, function(p)
            local r = T.Row(p, ROWH)
            r:SetScript("OnClick", function(self)
                local d = self.spec
                if d and d.k == "inst" then GD.state.exp[d.key] = not GD.state.exp[d.key] or nil; refreshPage(v) end
            end)
            return r
        end, function(row, idx) bind(row, v.m.rows[idx], idx) end, 0, -30, 560).fill(22, 0)
        refreshPage(v)
    end
end

function GT.Refresh(key) local v = views[key]; if v then refreshPage(v) end end
local function count(page)
    return function()
        local GD = ns.GD
        if page[3] ~= "dungeons" or not GD then return nil end
        local d = GD.Data()
        return d and tostring(#GD.Instances(d, GD.Faction())) or nil
    end
end

local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList and ns.GD then
    for _, page in ipairs(PAGES) do
        U.AddTab(page[1], L[page[2]], build(page), function() GT.Refresh(page[1]) end, count(page))
    end
end
return GT
