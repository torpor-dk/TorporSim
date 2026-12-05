-- TorporSim: BiS lists per spec and phase (the imported plans: their sim `set` plus the optional named `bis` lists, e.g. "Phase 1",
-- "Pre-BiS"), owned check marks, "x/16" progress, and the "BiS for <spec>" tooltip line. UX inspired by OneForAll by Smoergi.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local B = {}
ns.BiS = B

local PAPERDOLL = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }

local byItem
-- every list: {spec, name, set = {["slot"] = itemId}}; the active plan's spec first
local lists
function B.Lists()
    if lists then return lists end
    lists = {}
    local db = _G.TorporSimDB
    local cur = db and db.plan
    local plans, seen = {}, {}
    if cur then plans[1] = cur; seen[cur] = true end
    local keys = {}
    for k in pairs(type(db) == "table" and type(db.plans) == "table" and db.plans or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    local mine = ns.Level and ns.Level.PlayerClass and ns.Level.PlayerClass() or ""
    for _, k in ipairs(keys) do -- plans are keyed "class:spec": only your class's (the active plan is always first)
        local p = db.plans[k]
        local cls = type(k) == "string" and k:match("^([^:]*):") or nil
        if type(p) == "table" and not seen[p] and (mine == "" or not cls or cls == mine) then seen[p] = true; plans[#plans + 1] = p end
    end
    for _, p in ipairs(plans) do
        local spec = (p.meta and p.meta.spec) or "?"
        if type(p.set) == "table" and next(p.set) then lists[#lists + 1] = { spec = spec, name = L["Sim BiS"], set = p.set } end
        for _, b in ipairs(type(p.bis) == "table" and p.bis or {}) do lists[#lists + 1] = { spec = spec, name = b.name, set = b.set } end
    end
    return lists
end
local function invalidate() lists, byItem = nil, nil end
B.Invalidate = invalidate

-- rows in paper-doll order {slot, id, owned = "equipped"|"bags"|"bank"|nil} and progress have/total
function B.Progress(list)
    local own = ns.OwnedItems and ns.OwnedItems() or {}
    local eq = {}
    for slot = 1, 18 do
        local ok, l = pcall(_G.GetInventoryItemLink or function() end, "player", slot)
        l = ns.NoSecret and ns.NoSecret(l) or l
        local id = ok and type(l) == "string" and tonumber(l:match("item:(%d+)"))
        if id then eq[id] = true end
    end
    local bag, bank = {}, {} -- "bank": in the bank cache and not in your bags
    for _, it in ipairs(ns.ScanContainers and ns.ScanContainers(0, _G.NUM_BAG_SLOTS or 4, "bag") or {}) do bag[it.id] = true end
    local db = _G.TorporSimDB
    local ok, me = pcall(function() return (_G.UnitName("player") or "?") .. "-" .. (_G.GetRealmName() or "?") end)
    local cache = ok and type(db) == "table" and type(db.bank) == "table" and db.bank[me]
    for _, it in ipairs(type(cache) == "table" and type(cache.items) == "table" and cache.items or {}) do
        if type(it) == "table" and tonumber(it.id) then bank[tonumber(it.id)] = true end
    end
    local rows, have = {}, 0
    for _, slot in ipairs(PAPERDOLL) do
        local id = list and list.set[tostring(slot)]
        if id then
            local o = eq[id] and "equipped" or (own[id] and (bank[id] and not bag[id] and "bank" or "bags")) or nil
            if o then have = have + 1 end
            rows[#rows + 1] = { slot = slot, id = id, owned = o }
        end
    end
    return rows, have, #rows
end

-- "TorporSim: BiS for Enhancement (Phase 1)"; the first list that has the item, the active spec first
function B.TooltipLine(id)
    local ui = _G.TorporSimDB and _G.TorporSimDB.ui
    local mode = type(ui) == "table" and ui.tip or "on"
    if not id or mode == "off" then return nil end
    local LV = ns.Level
    if mode == "upgrades" and LV and LV.ValueLine and not LV.ValueLine(id) then return nil end -- "Only upgrades": same rule as the gear value line
    if not byItem then
        byItem = {}
        for _, l in ipairs(B.Lists()) do
            for _, v in pairs(l.set) do byItem[v] = byItem[v] or string.format(L["TorporSim: BiS for %s (%s)"], l.spec, l.name) end
        end
    end
    return byItem[id]
end

---------------------------------------------------------------- tab
local T = { sel = 1, rows = {} }

local function srcOf(id)
    local s = ns.Source and ns.Source(id)
    if s then return s end
    local rec = ns.Level and ns.Level.DB and ns.Level.DB()[id]
    return rec and rec.src ~= "" and rec.src or ""
end

function B.TabRefresh()
    if not T.list then return end
    local all = B.Lists()
    if T.sel > #all then T.sel = 1 end
    local l = all[T.sel]
    if not l then
        T.head:SetText(L["No BiS list yet: import a plan (TSIM-PLAN1) from wowsim.torpor.dk"]); T.btn:Hide()
        T.rows = {}; T.list.update(0); return
    end
    T.btn:Show()
    local rows, have, total = B.Progress(l)
    T.rows = rows
    T.btn:SetText(string.format("%s · %s  (%d/%d)", l.spec, l.name, T.sel, #all))
    T.head:SetText(string.format(L["Progress %d/%d"], have, total))
    T.list.update(#rows)
end

local function render(b, i)
    local r = T.rows[i]
    local slotName = ns.SlotName and ns.SlotName(r.slot) or tostring(r.slot)
    b:Set({ tag = slotName, left = r.id, sub = srcOf(r.id), status = r.owned and "equipped" or nil,
        gain = r.owned == "bags" and L["In your bags"] or (r.owned == "bank" and L["In your bank"]) or (r.owned and L["Owned"] or ""), gainColor = { 0.2, 1, 0.2 } })
end

local function build(pane)
    local P = ns.Panels
    T.btn = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
    T.btn:SetSize(300, 22); T.btn:SetPoint("TOPLEFT", 0, -2)
    T.btn:SetScript("OnClick", function() T.sel = T.sel % math.max(1, #B.Lists()) + 1; B.TabRefresh() end) -- next spec / phase
    T.head = pane:CreateFontString(nil, "OVERLAY", "GameFontNormal"); T.head:SetPoint("TOPLEFT", 310, -6)
    T.list = P.NewList(pane, "TorporSimBiSScroll", 8, 36, function(p) return P.Row(p) end, render, 0, -30, 552)
end

if ns.On then ns.On("PLAN", invalidate) end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("bis", L["BiS"], build, B.TabRefresh) end
