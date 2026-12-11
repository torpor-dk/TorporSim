-- TorporSim: Gear Sets page (Gear tab): named sets saved per spec. You pick an item per slot on the Gear Planner's paper doll, then Save it
-- here as a set; Load puts a set back on the planner. Item tooltips compare against your sets for the spec you play.
-- Pattern after OneForAll's gear sets; no OneForAll code, art or text. Saved per character in TorporSimCharDB.gearSets = { {name, spec, items} }.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local G = {}
ns.GearSets = G

function G.All()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.gearSets) ~= "table" then c.gearSets = {} end
    return c.gearSets
end
local function spec() return ns.Level and ns.Level.SpecName and ns.Level.SpecName() or "?" end
function G.ForSpec(s)
    local out = {}
    for _, set in ipairs(G.All()) do if not s or set.spec == s then out[#out + 1] = set end end
    return out
end
-- what the paper doll shows now: worn items with the planned ones on top
function G.FromPlanner()
    local P, items = ns.Planner, {}
    for _, inv in ipairs(ns.Level.PAPERDOLL) do items[inv] = (P.SlotItem(inv)) end
    return items
end
-- a new set of the planner for the current spec: "<Spec> set N"
function G.Save()
    local s, n = spec(), #G.ForSpec(spec()) + 1
    local set = { name = string.format(L["%s set %d"], s, n), spec = s, items = G.FromPlanner() }
    table.insert(G.All(), set)
    return set
end
-- a name you type, kept per character; empty = "<Spec> set N" (N = its place among the spec's sets)
function G.Rename(set, text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then
        local n = 1
        for i, x in ipairs(G.ForSpec(set.spec)) do if x == set then n = i end end
        text = string.format(L["%s set %d"], set.spec, n)
    end
    set.name = text
end
function G.Update(set) set.items = G.FromPlanner() end
function G.Delete(set) for i, x in ipairs(G.All()) do if x == set then table.remove(G.All(), i); return end end end
-- put a set on the planner (slots where it matches what you wear stay unplanned)
function G.Load(set)
    local P = ns.Planner
    local plan = P.Plan()
    for k in pairs(plan) do plan[k] = nil end
    for inv, id in pairs(set.items or {}) do if P.Worn(inv) ~= id then plan[inv] = id end end
end

local function scoreOf(id, slot)
    local LV = ns.Level
    local rec = id and LV.DB()[id]
    return rec and LV.Score(rec.stats, slot or rec.slot, LV.Weights()) or nil
end
-- "Set Enhancement set 1: +4.2 over <item>" / "In set Enhancement set 1": the first of your current spec's sets with a different item in that slot
function G.TooltipLine(id)
    local sets = G.ForSpec(spec())
    if #sets == 0 or not ns.Planner then return nil end
    local targets = ns.Planner.TargetsOf(id)
    for _, set in ipairs(sets) do
        for _, inv in ipairs(targets) do
            local have = set.items and set.items[inv]
            if have == id then return string.format(L["In gear set %s"], set.name) end
        end
    end
    local set, inv = sets[1], targets[1]
    local have = inv and set.items and set.items[inv]
    local a, b = scoreOf(id), scoreOf(have)
    if not (a and b) then return nil end
    local name = ns.Compat and ns.Compat.ItemInfo(have) or ("item " .. have)
    return string.format(L["Gear set %s: %+.1f vs %s"], set.name, a - b, name)
end

---------------------------------------------------------------- page
function G.Model(st)
    local T, LV, own = ns.Theme, ns.Level, ns.OwnedItems and ns.OwnedItems() or {}
    local cur = spec()
    local m = { chips = { { string.format(L["%s sets"], cur), not st.all, function() st.all = nil end }, { L["All specs"], st.all, function() st.all = true end } },
        left = {}, right = {} }
    local list = G.ForSpec(not st.all and cur or nil)
    local sel
    for _, set in ipairs(list) do if st.sel == set then sel = set end end
    sel = sel or list[1]
    st.sel = sel
    for i, set in ipairs(list) do -- the selected set's name is an edit box: type, Enter saves
        m.left[#m.left + 1] = { name = set.name, sub = set.spec, selected = sel == set, fn = function() st.sel = set end, nameW = 150, ind = i,
            edit = sel == set and function(text) G.Rename(set, text) end or nil, focus = sel == set and st.fresh == set or nil }
    end
    st.fresh = nil
    local saveBtn = { L["Save the planner"], function() st.sel = G.Save(); st.fresh = st.sel end, L["Save what the Gear Planner shows as a new set for this spec, then type its name"] }
    if not sel then
        m.btns = { saveBtn }
        m.title = L["Gear Sets"]
        m.empty = L["No sets yet: pick items on the Gear Planner, then Save the planner here"]
        return m
    end
    m.title = sel.name
    local n, have = 0, 0
    for _, id in pairs(sel.items or {}) do n = n + 1; if own[id] then have = have + 1 end end
    m.lines = { sel.spec, string.format(L["%d / %d items owned"], have, n) }
    m.bar = n > 0 and { have, n } or nil
    m.btns = { saveBtn, { L["Load"], function() G.Load(sel); if ns.UI and ns.UI.Open then ns.UI.Open("level") end end, L["Put this set on the Gear Planner"] },
        { L["Update"], function() G.Update(sel) end, L["Replace this set with what the Gear Planner shows"] },
        { L["Delete"], function() G.Delete(sel); st.sel = nil end } }
    for _, inv in ipairs(LV.PAPERDOLL) do
        local id = sel.items and sel.items[inv]
        if id then
            local worn = ns.Planner.Worn(inv)
            local d = worn ~= id and scoreOf(id) and scoreOf(worn) and (scoreOf(id) - scoreOf(worn)) or nil
            m.right[#m.right + 1] = { itemId = id, nameW = 190, sub = LV.SlotName(inv) .. (own[id] and "" or (" · " .. T.Hex("muted", L["not owned"]))),
                val = worn == id and T.Hex("green", L["worn"]) or (d and T.Hex(d >= 0 and "green" or "red", string.format("%+.1f", d)) or "") }
        end
    end
    return m
end

local view
local function build(pane) view = ns.ArmoryView.Split(pane, G.Model, { name = "TorporSimGearSets", leftW = 200 }); view:Refresh() end
local U = ns.UI
if U and U.AddTab and ns.ArmoryView then
    U.AddTab("gsets", L["Gear Sets"], build, function() if view then ns.ArmoryView.cur = view; view:Refresh() end end, function() return tostring(#G.ForSpec(spec())) end)
end

return G
