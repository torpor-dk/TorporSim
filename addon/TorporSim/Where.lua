-- TorporSim: "Where next" page, the addon side of the site's "Where should I go next?" card. Below 60: questing zones for your level
-- (ns.Zones, Zones.lua; updates on level up), dungeons ranked by the imported plan's runs (expected upgrade), BoEs and world drops
-- (the Drop list's third area). At 60: attunements, dungeons, Forever's raids, BoEs. Every card has "+ Plan" (Way.lua plans); the
-- active plan is listed on top as a checklist. W.WhereToQuest is a port of site/guild/zones.js
-- whereToQuest and must give the same results (tests/where_test.lua checks a fixture made by the JS).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local W = {}
ns.Where = W

local MAX_LV, EARLY = 60, 2
local ENEMY = { Alliance = "Horde", Horde = "Alliance" }

-- zones (ns.Zones rows) -> {endgame = true} at 60, else {zones = the best `max` for `level`}: the faction's own and contested zones,
-- never the enemy's; best = the level about a third into the zone's band, own faction beats contested by one level.
-- o = {faction = "Alliance", max = 4, zoneLevels = {dungeon = {minEnter, recMin, recMax}}}
function W.WhereToQuest(zones, level, o)
    o = o or {}
    local faction, max, zl = o.faction or "Alliance", o.max or 4, o.zoneLevels or {}
    level = tonumber(level)
    if not level or level <= 0 then return { zones = {} } end
    if level >= MAX_LV then return { endgame = true, zones = {} } end
    local cand = {}
    for _, z in ipairs(zones or {}) do
        if z.faction ~= ENEMY[faction] and z.min - EARLY <= level and level <= z.max then
            local s = math.abs(level - (z.min + (z.max - z.min) / 3)) + (z.faction == faction and 0 or 1)
            cand[#cand + 1] = { z = z, s = s }
        end
    end
    table.sort(cand, function(a, b)
        if a.s ~= b.s then return a.s < b.s end
        if a.z.min ~= b.z.min then return a.z.min < b.z.min end
        return a.z.name < b.z.name
    end)
    local out = {}
    for i = 1, math.min(max, #cand) do
        local z = cand[i].z
        local hub
        for j = #z.hubs, 1, -1 do if z.hubs[j][2] <= level + EARLY then hub = z.hubs[j]; break end end
        hub = hub or z.hubs[1]
        local why = (z.faction == faction and (faction .. " zone") or "Contested zone (PvP realm)") .. "; "
            .. (level < z.min and "a level or two early, still doable" or level >= z.max - 1 and "nearly outgrown: finish the quests here and move on" or "right at your level")
        local nearby = {}
        for _, d in ipairs(z.dungeons or {}) do
            local l = zl[d]
            if l and l[1] <= level and level <= l[3] then nearby[#nearby + 1] = d end
        end
        out[#out + 1] = { id = z.id, name = z.name, levels = { z.min, z.max }, faction = z.faction, hub = hub and hub[1] or nil,
            why = why, nearby = nearby, forever = z.forever or nil, continent = z.continent }
    end
    return { zones = out }
end

-- the plan's dungeons, best expected upgrade first: {{zone, name, gain}} (zone 0, an old plan's empty run, is not a dungeon)
function W.Dungeons(p)
    local out = {}
    for _, r in ipairs(type(p) == "table" and p.runs or {}) do
        if r[1] and r[1] ~= 0 then
            local inst = ns.Instances and ns.Instances[r[1]]
            local name = (p.names and p.names.zone and p.names.zone[r[1]]) or (inst and inst[1]) or L["Unknown dungeon"]
            out[#out + 1] = { zone = r[1], name = name, gain = tonumber(r[2]) or 0 }
        end
    end
    table.sort(out, function(a, b) if a.gain ~= b.gain then return a.gain > b.gain end return a.name < b.name end)
    return out
end

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return ns.NoSecret and ns.NoSecret(a) or a end end
-- PLAYER_LEVEL_UP carries the new level before UnitLevel returns it
local function level() local l = tonumber(pc(_G.UnitLevel, "player")); if l and W.newLevel and W.newLevel > l then return W.newLevel end return l end
local function faction() local f = pc(_G.UnitFactionGroup, "player"); return (f == "Horde" or f == "Alliance") and f or "Alliance" end
function W.Now() return W.WhereToQuest(ns.Zones, level(), { faction = faction() }) end

---------------------------------------------------------------- card models (the page draws them with JournalView's cards)
-- columns for a width: as many as fit at `min` px each, 1 to 3
function W.Cols(width, min) return math.max(1, math.min(3, math.floor((tonumber(width) or 0) / min))) end
-- the plan's dungeons as journal cards (image, LV, quests x/y, wanted badge) + "+40.8 EP expected"; insts = guild data instances
-- (nil without TorporSim_Guild: name and gain only), m = Panels.DropModel, delta = ns.Delta
function W.DungeonCards(p, insts, m, delta)
    local J = ns.Journal
    local out = {}
    for _, e in ipairs(W.Dungeons(p)) do
        local want, inst = J and J.NameKeys(e.name)[1]
        for _, i in ipairs(J and insts or {}) do
            local k = J.NameKeys(i.n)
            if not inst and (k[1] == want or k[2] == want) then inst = i end
        end
        local c = { key = inst and inst.n or e.name, name = inst and inst.n or e.name, lv = inst and inst.lv or "", kind = "dungeon", done = 0, total = 0,
            extra = string.format(L["+%.1f EP expected"], e.gain), gain = e.gain, plan = e.name, inst = inst }
        if inst then
            c.done, c.total = J.QuestCount(inst)
            c.complete = c.total > 0 and c.done == c.total
            c.wanted = J.WantedFor(inst, m, delta)
        end
        out[#out + 1] = c
    end
    return out
end
-- questing zones as cards: LV, hub + why as the small line, quest count from the guild data's zq when it has the zone
function W.ZoneCards(q, zq)
    local out = {}
    for _, z in ipairs(q and q.zones or {}) do
        local n = type(zq) == "table" and type(zq[z.name]) == "table" and #zq[z.name] or nil
        out[#out + 1] = { key = z.name, name = z.name, lv = string.format("%d-%d", z.levels[1], z.levels[2]), kind = "zone", quests = n,
            note = (z.hub and (z.hub .. "\n") or "") .. z.why:gsub("; ", " - "), zone = z,
            tip = { z.name, z.hub and string.format(L["Hub: %s"], z.hub) or nil, z.why, #z.nearby > 0 and ("Dungeons nearby: " .. table.concat(z.nearby, ", ")) or nil } }
    end
    return out
end
-- every unowned BoE / world drop of the plan (Drop list model, BoEs first) as item tiles: price = our AH scan, else TSM market
function W.ItemTiles(m, tsm)
    local out = {}
    for _, it in ipairs(m and m.world and m.world.items or {}) do
        if not it.owned then
            local t = { id = it.id, text = it.text, boe = it.boe, price = it.price, priceSrc = it.price and "AH" or nil }
            if not t.price and tsm then local v = tsm(it.id); if v and (v.market or v.minBuyout) then t.price, t.priceSrc = v.market or v.minBuyout, "TSM" end end
            out[#out + 1] = t
        end
    end
    return out
end

-- section order: below 60 questing zones, dungeons, BoEs; at 60 attunements, dungeons, raids (Forever's), BoEs
function W.Order(level)
    if (tonumber(level) or 0) >= MAX_LV then return { "attune", "dungeons", "raids", "boes" } end
    return { "zones", "dungeons", "boes" }
end
-- attunement chains (Attune.lua, Forever's) as cards: x/y progress and the next step; all = Attune.All() (nil: unknown)
function W.AttuneCards(chains, forever, all)
    local out = {}
    for _, c in ipairs(chains or {}) do
        local p = forever[c.id] and all and all[c.id]
        if p then
            out[#out + 1] = { key = "attune:" .. c.id, name = c.name, lv = "", kind = "attune", chain = c, progress = p, done = p.done,
                ctaNext = p.done and "Attuned" or string.format("%d/%d", p.step, p.of), note = not p.done and p.nextText and ("Next: " .. p.nextText) or nil,
                artKey = c.name, tip = { c.name .. " attunement", p.done and "Done" or string.format("Step %d of %d", p.step + 1, p.of), p.nextText } }
        end
    end
    table.sort(out, function(a, b) if (a.done and 1 or 0) ~= (b.done and 1 or 0) then return not a.done end return a.name < b.name end)
    return out
end
-- the active plan (Way's route) as checklist lines around the current step: { text, state = "done"|"current"|"next" }
function W.PlanLines(route, around)
    local out = {}
    if not route then return out end
    local from, to = math.max(1, route.i - 2), math.min(#route.pins, route.i + (around or 5))
    for i = from, to do
        local p = route.pins[i]
        out[#out + 1] = { text = string.format("%d. %s  |cff9aa0ad%s|r", i, p.label, p.zone or ""), state = i < route.i and "done" or i == route.i and "current" or "next" }
    end
    return out
end
-- one dungeon / raid's detail in Dungeons & Raids in one click: the journal's filters (search, wanted only, favourites) are cleared
-- first, or JournalView.Open would not find a card they hide and fall back to the overview
function W.OpenInstance(name)
    local GD, JV = ns.GD, ns.JournalView
    if GD and GD.state then
        GD.state.jf = GD.state.jf or {}
        GD.state.jf.q, GD.state.jf.fav = "", nil
        if type(GD.state.jv) == "table" then GD.state.jv.wanted = nil end
    end
    if JV and JV.Open then JV.Open(name) end
end

---------------------------------------------------------------- page: one scroll of sections, cards / tiles in 1-3 columns by width
local V = { pools = {} }

local function open(key) local U = ns.UI; if U and U.Open then U.Open(key) end end
local function pool(kind, make)
    local p = V.pools[kind] or { n = 0, list = {} }
    V.pools[kind] = p
    p.n = p.n + 1
    local o = p.list[p.n] or make()
    p.list[p.n] = o
    o:Show()
    return o
end
local function reset() for k, p in pairs(V.pools) do for _, o in ipairs(p.list) do o:Hide(); if k == "head" then o.line:Hide() end end; p.n = 0 end end

-- the world map at that zone (no hub coordinates in the data yet)
local function showZone(name)
    local id = ns.Way and ns.Way.MapByName and ns.Way.MapByName(name)
    local WM = _G.WorldMapFrame
    if not (id and WM) or (_G.InCombatLockdown and _G.InCombatLockdown()) then return end -- the world map is not opened in combat (as JournalView.ShowOnMap)
    pcall(function()
        if not WM:IsShown() then if _G.ToggleWorldMap then _G.ToggleWorldMap() elseif _G.ShowUIPanel then _G.ShowUIPanel(WM) end end
        WM:SetMapID(id)
    end)
end

local function itemTile(parent)
    local T = ns.Theme
    local b = T.Panel(parent, T.C.panel, T.C.border, "Button")
    local hl = T.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
    b.icon = T.Icon(b, 36); b.icon:SetPoint("TOPLEFT", 5, -6)
    b.name = T.Text(b, ""); b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 6, 0); b.name:SetPoint("RIGHT", -6, 0); b.name:SetWordWrap(false)
    b.sub = T.Text(b, "", T.C.muted); b.sub:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -2); b.sub:SetPoint("RIGHT", -6, 0); b.sub:SetWordWrap(false)
    b.val = T.Text(b, "", T.C.gold); b.val:SetPoint("TOPLEFT", b.sub, "BOTTOMLEFT", 0, -2); b.val:SetPoint("RIGHT", -6, 0); b.val:SetWordWrap(false)
    b:SetScript("OnEnter", function(self)
        local tt = _G.GameTooltip
        if not (tt and self.id) then return end
        tt:SetOwner(self, "ANCHOR_RIGHT")
        if not (tt.SetItemByID and pcall(tt.SetItemByID, tt, self.id)) then pcall(tt.SetHyperlink, tt, "item:" .. self.id) end
        tt:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    b:SetScript("OnClick", function(self)
        local sh = _G.IsShiftKeyDown
        if not (self.id and sh and sh()) then return end
        local P = ns.Panels
        local _, link = P and P.GetItem and P.GetItem(self.id)
        pcall(_G.ChatEdit_InsertLink, link or ("item:" .. self.id))
    end)
    return b
end
local function bindTile(b, t)
    local T, P = ns.Theme, ns.Panels
    b.id = t.id
    local name, _, icon, q = P.GetItem(t.id)
    b.icon:SetItem(icon, q)
    b.name:SetText(name or ("item " .. t.id)); T.SetColor(b.name, T.QualityColor(q or 1))
    local w = ns.Wanted and ns.Wanted(t.id)
    local parts = {}
    if w and ns.SlotName then parts[#parts + 1] = ns.SlotName(w.slot) end
    if t.boe then parts[#parts + 1] = "BoE" end
    if t.text then parts[#parts + 1] = t.text end
    b.sub:SetText(table.concat(parts, " \194\183 "))
    local v = {}
    if t.price then v[#v + 1] = (P.Money and P.Money(t.price) or tostring(t.price)) .. " |cff9aa0ad" .. t.priceSrc .. "|r" end
    local g = ns.Delta and ns.Delta(t.id)
    if g and g > 0 then v[#v + 1] = string.format("|cff4cc26a+%.1f EP|r", g) elseif w then v[#v + 1] = string.format("%.1f EP", w.ep) end
    b.val:SetText(table.concat(v, "   "))
end

local function section(y, text)
    local T = ns.Theme
    local h = pool("head", function() return T.Section(V.child, "", 0, 0) end)
    h:SetText(text); h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, -y); h.line:Show()
    return y + 22
end
local function note(y, text)
    local T = ns.Theme
    local fs = pool("note", function() local f = T.Text(V.child, "", T.C.muted); f:SetJustifyH("LEFT"); return f end)
    fs:SetText(text); fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 8, -y); fs:SetPoint("RIGHT", V.child, "RIGHT", -8, 0)
    return y + 18
end
local function grid(y, list, W0, minW, h, make, bind)
    local cols = W.Cols(W0, minW)
    local cw = math.floor((W0 - (cols - 1) * 6) / cols)
    for i, d in ipairs(list) do
        local o = make()
        o:ClearAllPoints(); o:SetSize(cw, h)
        o:SetPoint("TOPLEFT", ((i - 1) % cols) * (cw + 6), -(y + math.floor((i - 1) / cols) * (h + 6)))
        local JV = ns.JournalView
        if JV and JV.Try then JV.Try("Where card", bind, o, d) else bind(o, d) end -- one bad card is logged, the rest still draw
    end
    return y + math.ceil(#list / cols) * (h + 6) + 6
end

-- the shared journal card plus an "Add to plan" button (bound per card: d.addPlan)
function W.NewPlanCard(parent)
    local T = ns.Theme
    local c = ns.JournalView.NewCard(parent)
    c.addBtn = T.Button(c, "+ Plan", 48, function(self) if self.fn then self.fn() end end, false, 16)
    c.addBtn:SetPoint("BOTTOMRIGHT", -4, 24)
    c.addBtn:SetFrameLevel((tonumber(c:GetFrameLevel()) or 1) + 5)
    return c
end
local function planCard() return pool("card", function() return W.NewPlanCard(V.child) end) end
function W.BindPlanCard(o, d)
    ns.JournalView.BindCard(o, d)
    if o.addBtn then
        o.addBtn.fn = d.addPlan; o.addBtn:SetShown(d.addPlan and true or false)
        o.addBtn.tip = d.planTip or "Add to plan: the steps go on the map and the arrow walks you through them"
    end
end

local function side() local f = faction(); return f == "Horde" and "H" or "A" end
local function checklist(y)
    local T, Wy = ns.Theme, ns.Way
    local r = Wy and Wy.route
    if not r then return y end
    y = section(y, string.format(L["Your plan: %s"], r.title or L["route"]) .. string.format("  (%d/%d)", math.min(r.i, #r.pins), #r.pins))
    for _, l in ipairs(W.PlanLines(r)) do
        local mark = l.state == "done" and "|cff4cc26a+|r " or l.state == "current" and "|cfff0b938>|r " or "   "
        local fs = pool("note", function() local f = T.Text(V.child, "", T.C.muted); f:SetJustifyH("LEFT"); return f end)
        fs:SetText(mark .. l.text); fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 8, -y); fs:SetPoint("RIGHT", V.child, "RIGHT", -8, 0)
        T.SetColor(fs, l.state == "current" and T.C.white or T.C.muted)
        y = y + 16
    end
    local b1 = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
    b1:SetText(L["Next step"]); b1.fn = function() Wy.RouteNext(); W.Refresh() end
    b1:ClearAllPoints(); b1:SetPoint("TOPLEFT", 8, -y - 2)
    local b2 = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
    b2:SetText(L["Clear plan"]); b2.fn = function() Wy.RouteClear(); W.Refresh() end
    b2:ClearAllPoints(); b2:SetPoint("LEFT", b1, "RIGHT", 6, 0)
    return y + 28
end

function W.Refresh()
    if not V.pane then return end
    local GD, JV, P, Wy, J = ns.GD, ns.JournalView, ns.Panels, ns.Way, ns.Journal
    if not JV then return end -- the cards live in JournalView.lua (TOC: loaded after this file, always there in the game)
    reset()
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    local d = GD and GD.Installed and GD.Installed() and GD.Data() or nil
    local m = P and P.DropModel and P.DropEnv and P.DropModel(p, P.DropEnv()) or nil
    local W0 = math.max(240, JV.Width(V.sf, 548))
    V.child:SetWidth(W0)
    local CH = math.max(84, math.min(100, math.floor(W0 / W.Cols(W0, 250) * 0.34)))
    local lv = level()
    local y = checklist(0)
    local parts = {}
    function parts.dungeons()
        y = section(y + 4, L["Dungeons for your plan"])
        local dc = W.DungeonCards(p, d and GD.Instances(d, GD.Faction()) or nil, m, ns.Delta)
        for _, c in ipairs(dc) do
            c.onClick = function() W.OpenInstance(c.plan) end
            if c.inst and Wy then c.addPlan = function() Wy.PlanStart(c.name .. " quests", Wy.PlanDungeon(c.inst)) end; c.planTip = "Add to plan: every quest of " .. c.name .. " still to do, then the entrance and the turn-ins" end
        end
        if #dc == 0 then y = note(y, L["Import a plan from wowsim.torpor.dk to rank the dungeons for your gear."])
        else y = grid(y, dc, W0, 250, CH, planCard, W.BindPlanCard) end
    end
    function parts.zones()
        local q = W.Now()
        y = section(y + 4, lv and string.format(L["Questing zones for level %d"], lv) or L["Questing zones"])
        local zc = W.ZoneCards(q, d and d.zq)
        for _, c in ipairs(zc) do
            c.tiles = J and Wy and Wy.MapByName and J.MapTiles(Wy.MapByName(c.name)) or nil
            c.artKey = c.zone and c.zone.continent or nil -- no map art: the continent's loading screen
            c.onClick = function() showZone(c.name) end
            c.tip[#c.tip + 1] = "Click: open the world map at this zone"
            if Wy then c.addPlan = function() Wy.PlanStart("Travel to " .. c.name, Wy.PlanZone(c.name, c.zone.hub)) end; c.planTip = "Add to plan: the way there (boat or zeppelin when it is on the other continent), then the hub" end
        end
        if #zc == 0 then y = note(y, L["No zone data for your level."])
        else y = grid(y, zc, W0, 250, CH, planCard, W.BindPlanCard) end
    end
    function parts.attune()
        local A = ns.Attune
        y = section(y + 4, L["Attunements"])
        local ac = A and W.AttuneCards(A.CHAINS, A.FOREVER, A.All()) or {}
        for _, c in ipairs(ac) do
            c.onClick = function() open("attune") end
            if Wy and not c.done then c.addPlan = function() Wy.PlanStart(c.name .. " attunement", Wy.PlanAttune(c.chain, c.progress, side())) end; c.planTip = "Add to plan: the attunement's remaining steps" end
        end
        if #ac == 0 then y = note(y, L["The client cannot tell your attunement quests yet."])
        else y = grid(y, ac, W0, 250, CH, planCard, W.BindPlanCard) end
    end
    function parts.raids()
        y = section(y + 4, L["Raids"])
        local rc = d and J and J.Cards(GD.Instances(d, GD.Faction()), "raid", { model = m, delta = ns.Delta, raidsExtra = d.ri }) or {}
        for _, c in ipairs(rc) do
            c.onClick = function() W.OpenInstance(c.name) end
            if Wy and c.inst then c.addPlan = function() Wy.PlanStart(c.name, Wy.PlanDungeon(c.inst)) end; c.planTip = "Add to plan: the way to the entrance (and its quests)" end
        end
        if #rc == 0 then y = note(y, L["Install TorporSim_Guild for the raid cards."])
        else y = grid(y, rc, W0, 250, CH, planCard, W.BindPlanCard) end
    end
    function parts.boes()
        y = section(y + 4, L["BoEs and world drops"])
        local M = ns.Market
        local tiles = W.ItemTiles(m, M and M.TSM and function(id) local ok, v = pcall(M.TSM, id); return ok and v or nil end)
        if #tiles == 0 then y = note(y, L["Nothing from world drops on your list."])
        else y = grid(y, tiles, W0, 180, 52, function() return pool("tile", function() return itemTile(V.child) end) end, bindTile) end
    end
    for _, k in ipairs(W.Order(lv)) do parts[k]() end
    V.child:SetHeight(math.max(1, y))
end
W.Refresh = ns.Theme.Serial(W.Refresh) -- a resize mid-render reruns it after, never inside (doubled cards, 2026-12-09)

local function build(pane)
    local T = ns.Theme
    V.pane = pane
    local open1 = T.Button(pane, L["Drop list"], 80, function() open("liste") end); open1:SetPoint("TOPRIGHT", -22, 2)
    open1.tip = L["Quest, vendor and crafted items of your plan, Share wishes, Copy as text"]
    open1:SetFrameLevel((tonumber(pane.GetFrameLevel and pane:GetFrameLevel()) or 1) + 10)
    local ok, sf = pcall(_G.CreateFrame, "ScrollFrame", nil, pane, "UIPanelScrollFrameTemplate")
    if not ok then sf = _G.CreateFrame("ScrollFrame", nil, pane) end
    sf:SetPoint("TOPLEFT", 0, 0); sf:SetPoint("BOTTOMRIGHT", -22, 0)
    V.child = _G.CreateFrame("Frame", nil, sf); V.child:SetSize(540, 1)
    sf:SetScrollChild(V.child)
    V.sf = sf
    if pane.HookScript then
        pane:HookScript("OnSizeChanged", function() if pane:IsShown() then W.Refresh() end end)
        pane:HookScript("OnShow", function() local C = _G.C_Timer; if C and C.After then C.After(0, W.Refresh) end end) -- real width after the first layout
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LEVEL_UP")
    f:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("Where.OnEvent", function(_, _, newLevel)
        W.newLevel = tonumber(newLevel)
        if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    end))
end
local U = ns.UI
if U and U.AddTab then U.AddTab("where", L["Where next"], build, W.Refresh) end
