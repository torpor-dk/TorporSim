-- TorporSim: the Drop list's "All" view as the Dungeons table (JournalView's rows through JV.Canvas): sources grouped under collapsible
-- headings (World drops by zone, Dungeons, Raids, Quests and other sources, BoEs and world drops), one row per source with its banner,
-- level, zone, owned x / N, the best EP in it, the EP of everything you still need and + Plan; click a row for its items (icon, slot, EP,
-- boss / quest / vendor, "#N in your plan", wishlist star, Plan). Sort by EP (default), name, level or owned; search, Usable, Slot and
-- Favourites filters on top. The model is Panels.lua's P.DropModel; this file only groups, filters, sorts and draws it.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local DT = {}
ns.DropTable = DT

local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return a, b, c, d end end
DT.GROUPS = { { "zone", "World drops by zone", "zone", "zones" }, { "dungeon", "Dungeons", "dungeon", "dungeons" }, { "raid", "Raids", "raid", "raids" },
    { "group", "Quests and other sources", "source", "sources" }, { "world", "BoEs and world drops", "source", "sources" } }

-- the per-character plan list: { [source key] = true } (+ Plan also starts the Way route there)
function DT.Plan()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.dropPlan) ~= "table" then c.dropPlan = {} end
    return c.dropPlan
end
function DT.InPlan(key) return DT.Plan()[tostring(key)] == true end
-- add (true) or remove (false) a source; adding starts the route (route(row) -> pins started); -> in plan now
function DT.SetPlan(row, on, route)
    DT.Plan()[tostring(row.key)] = on and true or nil
    if on and route then pcall(route, row) end
    return DT.InPlan(row.key)
end

local function lvLow(lv) return tonumber(tostring(lv or ""):match("(%d+)")) or 999 end

-- P.DropModel -> { { key, label, unit, rows = { row } } } with row = { key, name, kind, lv, zone, have, total, best, need, items }
-- env: { delta(id) -> EP gain, wanted(id) -> {slot, rank}, slotName(slot), itemName(id), inst(name) -> guild instance {lv, loc, raid},
-- usable(id) -> false when you can never use it, fav(id), q, usable_only, slot, fav_only, hideOwned }
function DT.Rows(m, env)
    env = env or {}
    local function keep(it)
        local w = env.wanted and env.wanted(it.id)
        if env.hideOwned and it.owned then return false end
        if env.usableOnly and env.usable and env.usable(it.id) == false then return false end
        if env.slot and not (w and w.slot == env.slot) then return false end
        if env.favOnly and not (env.fav and env.fav(it.id)) then return false end
        return true
    end
    local q = env.q and env.q ~= "" and env.q:lower() or nil
    local function row(key, name, kind, list, lv, zone)
        local r = { key = key, name = name, kind = kind, lv = lv or "", zone = zone or "", have = 0, total = 0, best = 0, need = 0, items = {} }
        local nameHit = q and tostring(name):lower():find(q, 1, true)
        for _, x in ipairs(list) do
            local it = x.it
            local iname = env.itemName and env.itemName(it.id) or nil
            if keep(it) and (not q or nameHit or (iname and iname:lower():find(q, 1, true))) then
                local w = env.wanted and env.wanted(it.id)
                local g = env.delta and env.delta(it.id) or nil
                r.total = r.total + 1
                if it.owned then r.have = r.have + 1
                elseif g and g > 0 then r.need = r.need + g; if g > r.best then r.best = g end end
                r.items[#r.items + 1] = { id = it.id, owned = it.owned, ep = g, rank = w and w.rank, slot = w and env.slotName and env.slotName(w.slot) or nil, detail = x.detail }
            end
        end
        table.sort(r.items, function(a, b)
            if a.owned ~= b.owned then return b.owned end
            if (a.ep or -1e9) ~= (b.ep or -1e9) then return (a.ep or -1e9) > (b.ep or -1e9) end
            return a.id < b.id
        end)
        return r.total > 0 and r or nil
    end
    local by = {}
    for _, g in ipairs(DT.GROUPS) do by[g[1]] = { key = g[1], label = L[g[2]], one = g[3], many = g[4], rows = {} } end
    local function put(k, r) if r then table.insert(by[k].rows, r) end end
    for _, z in ipairs(m.instances or {}) do
        local list = {}
        for _, b in ipairs(z.bosses or {}) do for _, it in ipairs(b.items) do list[#list + 1] = { it = it, detail = b.name } end end
        local gi = env.inst and env.inst(z.name)
        local kind = z.world and "zone" or (gi and gi.raid and "raid" or "dungeon")
        put(kind, row(z.key, z.name, kind, list, gi and gi.lv, gi and gi.loc or (z.world and z.name) or nil))
    end
    for _, g in ipairs(m.groups or {}) do
        local list = {}
        for _, it in ipairs(g.items) do list[#list + 1] = { it = it, detail = it.text } end
        put("group", row(g.key, g.label, "group", list))
    end
    if m.world and m.world.total > 0 then
        local list = {}
        for _, it in ipairs(m.world.items) do list[#list + 1] = { it = it, detail = it.text or (it.boe and L["BoE"]) or nil } end
        put("world", row(m.world.key, m.world.label, "world", list))
    end
    local out = {}
    for _, g in ipairs(DT.GROUPS) do
        local G = by[g[1]]
        if env.hideOwned then local k = {}; for _, r in ipairs(G.rows) do if r.have < r.total then k[#k + 1] = r end end; G.rows = k end
        if #G.rows > 0 then DT.Sort(G.rows, env.sort, env.desc); out[#out + 1] = G end
    end
    return out
end

-- the Drop list's numbers per instance name (Dungeons & Raids' Wanted / EP / EP left columns): { [name] = row }, no filters
function DT.ByName(m, env)
    local out = {}
    if not m then return out end
    local e = { delta = env and env.delta, wanted = env and env.wanted, inst = env and env.inst }
    for _, g in ipairs(DT.Rows(m, e)) do if g.key ~= "zone" then for _, r in ipairs(g.rows) do out[r.name] = r end end end
    return out
end

-- sort: "ep" (the EP you still need, high first: the default), "name", "level", "owned" (share owned, high first); desc reverses
function DT.Sort(rows, sort, desc)
    sort = sort or "ep"
    local function key(r)
        if sort == "name" then return tostring(r.name):lower() end
        if sort == "level" then return lvLow(r.lv) end
        if sort == "owned" then return -(r.total > 0 and r.have / r.total or 0) end
        return -r.need
    end
    table.sort(rows, function(a, b)
        local ka, kb = key(a), key(b)
        if ka ~= kb then if desc then return ka > kb end return ka < kb end
        return tostring(a.name) < tostring(b.name)
    end)
end

function DT.CountText(g)
    local n = #g.rows
    return n .. " " .. L[n == 1 and g.one or g.many]
end
local function ep(v) return v and v > 0 and string.format("+%.1f EP", v) or "" end
DT.EP = ep

---------------------------------------------------------------- the view (inside Panels' Drop list page)
local S = { sort = "ep", coll = {}, open = {} }
DT.state = S
local STAR = "Interface\\Common\\ReputationStar"

local function env()
    local LV, J, W, GD = ns.Level, ns.Journal, ns.Wanted, ns.GD
    local insts = {}
    local d = GD and GD.Installed and GD.Installed() and GD.Data and GD.Data()
    for _, x in ipairs(d and d.inst or {}) do insts[x.n] = x end
    local ui = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.ui) == "table" and _G.TorporSimDB.ui or {}
    return { delta = ns.Delta, wanted = W, slotName = ns.SlotName, itemName = function(id) return (call(ns.Panels and ns.Panels.GetItem, id)) end,
        inst = function(n) return insts[n] end, usable = LV and LV.CanEverUse, fav = J and J.IsFav,
        q = S.q, usableOnly = S.usable, slot = S.slot, favOnly = S.fav, hideOwned = ui.hideOwned, sort = S.sort, desc = S.desc }
end
DT.Env = env

-- the route for a source: a dungeon's quests and entrance, a zone's way in; nil when there is nothing to route
function DT.Route(r)
    local Wy, J, GD = ns.Way, ns.Journal, ns.GD
    if not Wy then return end
    if r.kind == "zone" then return Wy.PlanStart(L["Travel to"] .. " " .. r.name, Wy.PlanZone(r.name)) end
    if r.kind == "dungeon" or r.kind == "raid" then
        local d = GD and GD.Installed and GD.Installed() and GD.Data()
        for _, x in ipairs(d and d.inst or {}) do
            if x.n == r.name then return Wy.PlanStart(r.name .. " " .. L["quests"], Wy.PlanDungeon(x)) end
        end
    end
end

local SLOTS = { "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet", "finger", "trinket", "mainHand", "offHand", "twoHand", "ranged" }
local function draw(D)
    local T, c = ns.Theme, D.canvas
    c.reset()
    local W = math.max(400, (tonumber(D.cardsSF:GetWidth()) or 600) - 4)
    local groups = DT.Rows(D.model, env())
    local cols = { { "name", L["Source"], W - 72 - 56 - 120 - 64 - 76 - 76 - 70 }, { "level", L["Level"], 56 }, { "zone", L["Zone"], 120 },
        { "owned", L["Owned"], 64 }, { "best", L["Best"], 76 }, { "ep", L["EP to gain"], 76 }, { "plan", "", 70 } }
    cols[1][3] = cols[1][3] + 72
    local y, x = 0, 0
    for _, col in ipairs(cols) do
        if col[2] ~= "" and col[1] ~= "zone" then
            local key = col[1] == "best" and "ep" or col[1]
            local on = S.sort == key
            local b = c.button(x, y, col[2] .. (on and (S.desc and " ^" or " v") or ""), math.max(30, col[3] - 4), function()
                if S.sort == key then S.desc = not S.desc or nil else S.sort, S.desc = key, nil end
            end)
            b.tip = L["Sort by"] .. " " .. col[2]
        else c.text(x, y + 3, col[3], col[2], T.C.muted, 11) end
        x = x + col[3]
    end
    y = y + 24
    local rowH, n = 34, 0
    for _, g in ipairs(groups) do
        local open = not S.coll[g.key]
        y = c.line({ x = 0, y = y, w = W, h = 22, size = 12, text = (open and "-  " or "+  ") .. g.label, color = T.C.gold, bg = { 1, 1, 1, 0.07 },
            right = DT.CountText(g), click = function() S.coll[g.key] = open or nil; DT.Render(D) end }) + 2
        if open then
            for _, r in ipairs(g.rows) do
                n = n + 1
                local isOpen = S.open[tostring(r.key)]
                c.line({ x = 0, y = y, w = W, h = rowH, sel = isOpen, click = function() S.open[tostring(r.key)] = not isOpen or nil; DT.Render(D) end,
                    enter = function(self)
                        local G = _G.GameTooltip
                        if not G then return end
                        G:SetOwner(self, "ANCHOR_RIGHT"); G:AddLine(r.name, 1, 1, 1)
                        G:AddLine(string.format(L["%d of %d wanted items owned"], r.have, r.total), 0.8, 0.8, 0.8)
                        if r.need > 0 then G:AddLine(string.format(L["%.1f EP to gain from the ones you lack"], r.need), 0.3, 0.8, 0.4) end
                        G:AddLine(L["Click: its items"], 0.6, 0.6, 0.6); G:Show()
                    end })
                local cx = 0
                for _, col in ipairs(cols) do
                    local k, w = col[1], col[3]
                    if k == "name" then
                        c.tile(cx + 3, y + 3, 72, rowH - 6, (r.kind == "dungeon" or r.kind == "raid") and r.name or "Kalimdor")
                        c.text(cx + 80, y + 10, w - 84, r.name, T.C.gold, 12)
                    elseif k == "level" then c.text(cx, y + 11, w, r.lv ~= "" and r.lv or "-", T.C.text, 11)
                    elseif k == "zone" then c.text(cx, y + 11, w - 4, r.zone ~= "" and r.zone or "-", T.C.muted, 11)
                    elseif k == "owned" then c.text(cx, y + 11, w, r.have .. " / " .. r.total, r.have == r.total and T.C.green or T.C.text, 11)
                    elseif k == "best" then c.text(cx, y + 11, w, ep(r.best), T.C.green, 11)
                    elseif k == "ep" then c.text(cx, y + 11, w, ep(r.need), T.C.green, 11)
                    elseif k == "plan" then
                        local inP = DT.InPlan(r.key)
                        local b = c.button(cx, y + 8, inP and L["In plan"] or L["+ Plan"], w - 6, function() DT.SetPlan(r, not inP, DT.Route) end)
                        b.tip = inP and L["In your plan: click to take it out"] or L["Add to plan: the route there (quests and entrance, or the way to the zone)"]
                    end
                    cx = cx + w
                end
                y = y + rowH + 2
                if isOpen then
                    for _, it in ipairs(r.items) do
                        local name, _, icon, q = call(ns.Panels and ns.Panels.GetItem, it.id)
                        local fav = ns.Journal and ns.Journal.IsFav and ns.Journal.IsFav(it.id)
                        local sub = table.concat((function()
                            local p = {}
                            if it.slot then p[#p + 1] = it.slot end
                            if it.detail then p[#p + 1] = it.detail end
                            if it.rank then p[#p + 1] = string.format(L["#%d in your plan"], it.rank) end
                            if it.owned then p[#p + 1] = L["owned"] end
                            return p
                        end)(), " · ")
                        c.line({ x = 24, y = y, w = W - 24 - 70, h = 30, icon = icon, quality = q, text = name or ("item " .. it.id), sub = sub,
                            right = ep(it.ep), rightColor = T.C.green, grey = it.owned,
                            enter = function(self) local G = _G.GameTooltip; if G then G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. it.id); G:Show() end end,
                            btnTex = STAR, btnTip = { fav and L["On your wishlist: click to remove"] or L["Add to your wishlist"] },
                            btnClick = function() if ns.Journal and ns.Journal.ToggleFav then ns.Journal.ToggleFav(it.id) end; DT.Render(D) end })
                        local inP = DT.InPlan(r.key)
                        local b = c.button(W - 66, y + 6, inP and L["In plan"] or L["+ Plan"], 62, function() DT.SetPlan(r, not inP, DT.Route) end)
                        b.tip = L["Add this item's source to your plan"]
                        y = y + 32
                    end
                end
            end
        end
    end
    D.cardsChild:SetSize(W, math.max(1, y + 8))
    return n
end

-- the top bar: search, Usable, Slot (cycles through the slots), Favourites
function DT.Attach(D, right)
    local T = ns.Theme
    local bar = _G.CreateFrame("Frame", nil, right)
    bar:SetPoint("TOPLEFT", 0, 0); bar:SetPoint("TOPRIGHT", -22, 0); bar:SetHeight(24)
    local ok, box = pcall(_G.CreateFrame, "EditBox", nil, bar, "InputBoxTemplate")
    if ok and box then
        box:SetSize(180, 20); box:SetPoint("LEFT", 6, 0); box:SetAutoFocus(false)
        box:SetScript("OnTextChanged", function(self) S.q = self:GetText() or ""; DT.Render(D) end)
        box:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
        box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    end
    local function toggle(label, key, x, tipText)
        local b
        b = T.Button(bar, label, 84, function() S[key] = not S[key] or nil; DT.Render(D) end, false, 20)
        b:SetPoint("LEFT", x, 0); b.tip = tipText
        D.dtButtons = D.dtButtons or {}
        D.dtButtons[key] = b
        return b
    end
    toggle(L["Usable"], "usable", 194, L["Only items your class can use"])
    local slotB = T.Button(bar, L["Slot: all"], 110, function()
        local i = 0
        for k, s in ipairs(SLOTS) do if s == S.slot then i = k end end
        S.slot = SLOTS[i + 1]
        DT.Render(D)
    end, false, 20)
    slotB:SetPoint("LEFT", 282, 0); slotB.tip = L["Click: the next slot"]
    D.dtSlot = slotB
    toggle(L["Favourites"], "fav", 396, L["Only your wishlist (journal stars)"])
    D.cardsSF:ClearAllPoints(); D.cardsSF:SetPoint("TOPLEFT", 0, -28); D.cardsSF:SetPoint("BOTTOMRIGHT", -22, 32)
    D.dtBar = bar
    D.canvas = ns.JournalView.Canvas(D.cardsChild, function() DT.Render(D) end)
end

function DT.Render(D)
    if not (D and D.canvas) then return 0 end
    local T = ns.Theme
    for k, b in pairs(D.dtButtons or {}) do T.Backdrop(b, S[k] and T.C.red or T.C.panel2, S[k] and T.C.gold or T.C.border) end
    if D.dtSlot then D.dtSlot:SetText(S.slot and (L["Slot"] .. ": " .. (ns.SlotName and ns.SlotName(S.slot) or S.slot)) or L["Slot: all"]) end
    if D.dtBar then D.dtBar:SetShown(D.cardsSF:IsShown()) end
    return draw(D)
end

return DT
