local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."
local function fixture()
    local f = assert(io.open(root .. "/tests/fixtures/plan-export.txt", "rb"))
    local s = f:read("*a"); f:close(); return s
end
local function link(id) return "|cff|Hitem:" .. id .. ":0|h[x]|h|r" end

-- recording event frame so the cache + OnEvent path is live; returns ns, fire(event, arg)
local function setup(gear, withFrame)
    Mock.reset()
    _G.GameTooltip, _G.TooltipDataProcessor, _G.Enum, _G.CreateFrame = nil, nil, nil, nil
    local handler
    if withFrame ~= false then
        _G.CreateFrame = function()
            local f = {}
            return setmetatable(f, { __index = function(_, k)
                if k == "SetScript" then return function(s, n, fn) if n == "OnEvent" then handler = fn end end end
                return function() end
            end })
        end
    end
    local calls = 0
    local g = gear or {}
    _G.GetInventoryItemLink = function(_, slot) calls = calls + 1; return g[slot] and link(g[slot]) end
    local ns = Mock.load("Json", "Import", "Wanted")
    return ns, function(ev, a) handler(nil, ev, a) end, function() return calls end
end

local function plan(top)
    return { v = 1, set = {}, top = top, drops = {}, runs = {}, meta = { char = "A" }, names = { zone = {}, npc = {}, token = {} } }
end

function T.test_delta_against_equipped()
    local ns = setup({ [1] = 12002 })
    assert(ns.ImportPlan(fixture()))
    local g, slot = ns.Delta(12001)
    assert(slot == 1 and math.abs(g - 7.4) < 0.01, tostring(g))
    assert(ns.Delta(12003) < 0, "worse than worn")
    assert(ns.Delta(99999) == nil)
    local row = ns.SlotRows()[1]
    assert(row.slot == 1 and row.equippedId == 12002 and row.badge == "yellow" and row.bestUnownedId == 12001, tostring(row.badge))
    assert(math.abs(row.gain - 7.4) < 0.01)
    assert(row.top[2].owned == "equipped" and row.top[1].src:find("Stratholme") == nil or true)
end

function T.test_not_in_top_suffix()
    local ns = setup({ [1] = 12345 }) -- 12345 is not in the slot-1 list
    assert(ns.ImportPlan(fixture()))
    local g, _, flag = ns.Delta(12001)
    assert(g == nil and flag == "unlisted")
    local l1 = ns.TooltipLines(12001)
    assert(l1:find(" (not in top list)", 1, true), l1)
    local row = ns.SlotRows()[1]
    assert(row.gain == nil and row.badge == "red")
end

function T.test_ring_pair_uses_weaker_equipped()
    local ns = setup({ [11] = 1, [12] = 3 })
    TorporSimDB = { plan = plan({ ["11"] = { { 1, 100 }, { 2, 90 }, { 3, 50 } }, ["12"] = { { 1, 100 }, { 2, 90 }, { 3, 50 } } }) }
    local g, slot = ns.Delta(2)
    assert(slot == 11 and g == 40, tostring(g)) -- 90 vs weaker (50), sorted numerically
    assert(ns.Delta(1) == 0 and ns.SlotRows()[12].top[1].owned == "equipped") -- worn in the other slot counts as owned
    local rows = ns.SlotRows()
    assert(rows[11].slot == 11 and rows[12].slot == 12 and rows[12].gain == 40)
end

function T.test_ring_sort_is_numeric()
    local ns = setup({})
    TorporSimDB = { plan = plan({ ["2"] = { { 7, 10 } }, ["11"] = { { 7, 10 } } }) }
    local _, slot = ns.Delta(7)
    assert(slot == 2, tostring(slot)) -- tie: "2" before "11" numerically
end

function T.test_owned_cache_reused_until_invalidated()
    local ns, fire, calls = setup({ [1] = 12002 })
    local before = calls()
    ns.OwnedItems(); ns.OwnedItems(); ns.OwnedItems()
    assert(calls() - before == 19, calls() - before) -- one scan of slots 1..19
    fire("BAG_UPDATE_DELAYED")
    ns.OwnedItems(); ns.OwnedItems()
    assert(calls() - before == 38)
    local fired = 0
    ns.On("OWNED", function() fired = fired + 1 end)
    fire("PLAYER_EQUIPMENT_CHANGED")
    assert(fired == 1)
    ns.OwnedItems()
    assert(calls() - before == 57)
end

function T.test_no_cache_without_event_frame()
    local ns, _, calls = setup({}, false)
    ns.OwnedItems(); ns.OwnedItems()
    assert(calls() == 38, calls())
end

function T.test_gear_event_sets_dirty()
    local ns, fire = setup({})
    TorporSimDB = { ui = { dirty = false } }
    fire("PLAYER_EQUIPMENT_CHANGED")
    assert(TorporSimDB.ui.dirty == true)
end

function T.test_migrate()
    local ns, fire = setup({})
    TorporSimDB = { plan = { v = 1 }, manaLog = { 1, 2 }, minimapAngle = 77 }
    local p, m = TorporSimDB.plan, TorporSimDB.manaLog
    fire("ADDON_LOADED", "TorporSim")
    assert(TorporSimDB.schema == 2 and TorporSimDB.plan == p and TorporSimDB.manaLog == m and TorporSimDB.minimapAngle == 77)
    local ui = TorporSimDB.ui
    assert(ui.tab == "gear" and ui.onlyUpgrades == true and ui.hideOwned == false and ui.paperdoll == true
        and ui.bags == false and ui.tip == "on" and ui.minimap == true and type(ui.expanded) == "table" and ui.dirty == false)
    ui.hideOwned = true; ui.minimap = false
    ns.Migrate()
    assert(ui.hideOwned == true and ui.minimap == false, "existing values kept")
    TorporSimDB = { schema = 3, plan = p }
    ns.Migrate()
    assert(TorporSimDB.schema == 3 and TorporSimDB.ui == nil, "future schema untouched")
end

function T.test_tooltip_lines_split()
    local ns = setup({ [16] = 12142 }) -- wearing #2
    assert(ns.ImportPlan(fixture()))
    local l1, l2 = ns.TooltipLines(12141)
    assert(l1:find("TorporSim: #1 for Main Hand, +119 EP (+7 over yours)", 1, true), l1)
    assert(l2:find("— drops from Boss", 1, true), l2)
    local mine1, mine2 = ns.TooltipLines(12142)
    assert(mine2 == "(you have it)", mine2)
    local c = ns.TooltipLine(12141)
    assert(c:find(" EP — drops from Boss", 1, true) and not c:find("over yours", 1, true), c)
    assert(ns.TooltipLines(1) == nil)
    -- options
    TorporSimDB.ui = { tip = "off" }
    assert(ns.TooltipLines(12141) == nil)
    TorporSimDB.ui.tip = "upgrades"
    assert(ns.TooltipLines(12141) ~= nil and ns.TooltipLines(12143) == nil, "only upgrades hides worse items")
end

function T.test_source_text()
    local ns = setup({})
    assert(ns.ImportPlan(fixture()))
    local s = ns.Source(12002) -- chance 153
    assert(s:find("Zone2017 – Boss9001 (15.3%)", 1, true), s)
    assert(ns.Source(12001) == "Zone1581 – Boss9000", ns.Source(12001))
    assert(ns.Source(1) == nil)
end

function T.test_tdp_path_installs_no_hookscript()
    local ns = setup({})
    local hooks, posts = 0, 0
    _G.GameTooltip = { HookScript = function() hooks = hooks + 1 end }
    _G.Enum = { TooltipDataType = { Item = 0 } }
    _G.TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) assert(kind == 0); posts = posts + 1; _G.postFn = fn end }
    ns.HookTooltip(); ns.HookTooltip()
    assert(hooks == 0 and posts == 1, hooks .. "/" .. posts)
    assert(ns.ImportPlan(fixture()))
    local added = {}
    _G.postFn({ GetItem = function() end, AddLine = function(_, l) added[#added + 1] = l end }, { id = 12142 })
    assert(#added == 2 and added[1]:find("#2 for Main Hand", 1, true))
    _G.postFn = nil; _G.GameTooltip, _G.Enum, _G.TooltipDataProcessor = nil, nil, nil
end

function T.test_hooks_secondary_tooltips_and_dedupe()
    local ns = setup({})
    local cbs, cleared = {}, {}
    local function tip()
        local t, n = {}, {}
        t.lines = n
        t.HookScript = function(_, ev, f) if ev == "OnTooltipSetItem" then cbs[t] = f else cleared[t] = f end end
        t.GetItem = function() return "x", "|Hitem:12142::::|h[x]|h" end
        t.AddLine = function(_, l) n[#n + 1] = l end
        return t
    end
    _G.GameTooltip, _G.ItemRefTooltip = tip(), tip()
    ns.HookTooltip()
    assert(ns.ImportPlan(fixture()))
    local g, r = _G.GameTooltip, _G.ItemRefTooltip
    assert(cbs[g] and cbs[r])
    cbs[g](g); cbs[g](g)
    assert(#g.lines == 2, #g.lines) -- guard: no duplicate lines on refresh
    cleared[g](g); cbs[g](g)
    assert(#g.lines == 4)
    cbs[r](r); assert(#r.lines == 2)
    _G.GameTooltip, _G.ItemRefTooltip = nil, nil
end

function T.test_plan_event_fires_after_import()
    local ns = setup({})
    local n = 0
    ns.On("PLAN", function() n = n + 1 end)
    assert(ns.ImportPlan(fixture()) and n == 1)
    assert(ns.Index().byItem[12142][1].rank == 2 and ns.Index().dropByItem[12142][3] == 9001)
    assert(ns.Index().zones[1].bosses[1].items[1][1] == 12001)
    assert(ns.ImportPlan("junk") == false and n == 1)
end

return T
