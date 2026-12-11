-- Gear, Drop list and Upgrades tabs: pure helpers, wish text, instance detection, and a build/refresh smoke test with the fixture plan.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."
local function fixture() local f = assert(io.open(root .. "/tests/fixtures/plan-export.txt", "rb")); local s = f:read("*a"); f:close(); return s end

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "GetChecked" then return function() return false end end
        if k == "ScrollBar" then return nil end
        return function(s) return s end
    end })
end

local function setup(gear)
    Mock.reset()
    _G.GameTooltip, _G.GetInstanceInfo, _G.ChatFrame_OpenChat, _G.Item = nil, nil, nil, nil
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList = newFrame(), nil, {}, {}
    local g = gear or {}
    _G.GetInventoryItemLink = function(_, slot) return g[slot] and ("|cff|Hitem:" .. g[slot] .. ":0|h[x]|h|r") or nil end
    return Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels")
end

local function row(slot, top) return { slot = slot, slotName = "S" .. slot, top = top } end

function T.test_load_registers_tabs_and_helpers()
    local ns = setup()
    assert(ns.Panels and ns.Panels.FilterRows and ns.Panels.ZoneOrder and ns.Panels.Row)
    ns.UI.Open("gear"); ns.UI.Open("liste") -- empty states without a plan: no error
end

function T.test_filter_rows()
    local ns = setup()
    local P = ns.Panels
    local rows = { row(1, { { id = 10, rank = 1, src = "Stratholme" }, { id = 11, rank = 2, owned = "equipped" },
        { id = 12, rank = 3, owned = "bags" } }), row(2, { { id = 20, rank = 1 } }) }
    local out = P.FilterRows(rows, { onlyUpgrades = true })
    assert(#out == 2 and #out[1].top == 1 and out[1].top[1].id == 10 and #out[1].allTop == 3 and out[2].top[1].id == 20)
    out = P.FilterRows(rows, { hideOwned = true })
    assert(#out[1].top == 1 and out[1].top[1].id == 10)
    out = P.FilterRows(rows, {})
    assert(#out[1].top == 3)
    out = P.FilterRows(rows, { query = "strat" })
    assert(#out == 1 and out[1].slot == 1 and #out[1].top == 1)
    out = P.FilterRows(rows, { query = "axe", nameOf = function(id) return id == 20 and "Big Axe" or nil end })
    assert(#out == 1 and out[1].slot == 2)
    local flat = P.Flatten(P.FilterRows(rows, {}), { ["1"] = true })
    assert(#flat == 2 + 3 and flat[1].kind == "slot" and flat[2].kind == "entry" and flat[5].row.slot == 2)
end

function T.test_zone_order_runs_first_then_leftovers()
    local ns = setup()
    local p = { runs = { { 20, 1 }, { 10, 2 }, { 20, 3 } }, drops = { { 1, 30, 1, 1 }, { 2, 10, 1, 1 }, { 3, 40, 1, 1 }, { 4, 30, 1, 1 } } }
    local o = ns.Panels.ZoneOrder(p)
    assert(table.concat(o, ",") == "20,10,30,40", table.concat(o, ","))
    assert(#ns.Panels.ZoneOrder(nil) == 0)
end

function T.test_wish_text_capped_at_255()
    local ns = setup()
    local links = {}
    for i = 1, 40 do links[i] = "|cff1eff00|Hitem:" .. (10000 + i) .. ":0|h[Item number " .. i .. "]|h|r" end
    local s = ns.Panels.WishText(links)
    assert(#s <= 255 and s:find("^TorporSim wants: |c"), #s)
    assert(ns.Panels.WishText({ "[a]", "[b]" }) == "TorporSim wants: [a] [b]")
end

function T.test_instance_detection()
    local ns = setup()
    assert(ns.ImportPlan(fixture()))
    local P, p = ns.Panels, TorporSimDB.plan
    assert(P.CurrentZone(p) == nil, "GetInstanceInfo nil must not error")
    _G.GetInstanceInfo = function() return "Whatever", "party", 1, "", 5, 0, false, 329 end
    assert(P.CurrentZone(p) == 2017, "map id 329 is plan zone 2017")
    _G.GetInstanceInfo = function() return "Zone1581", "party", 1, "", 5, 0, false, 9999 end
    assert(P.CurrentZone(p) == nil, "id 1581 is in the table, no name fallback")
    _G.GetInstanceInfo = function() return "Zone329", "none", 0, "", 0, 0, false, 1 end
    assert(P.CurrentZone(p) == nil, "outside an instance")
    _G.GetInstanceInfo = function() error("boom") end
    assert(P.CurrentZone(p) == nil)
    _G.GetInstanceInfo = nil
end

function T.test_tabs_build_and_refresh_with_plan()
    local ns = setup({ [1] = 12002 })
    assert(ns.ImportPlan(fixture()))
    ns.UI.Open("gear")
    ns.UI.Open("liste")
    ns.Panels.Focus(1)
    assert(TorporSimDB.ui.expanded["1"] == true)
    ns.UI.Open("gear")
    local opened
    _G.ChatFrame_OpenChat = function(t) opened = t end
    ns.UI.Slash("liste")
    ns.Fire("OWNED"); ns.Fire("PLAN")
    _G.ChatFrame_OpenChat = nil
    local rows = ns.SlotRows()
    local f = ns.Panels.FilterRows(rows, { onlyUpgrades = true })
    assert(#f == #rows and f[1].top[1].id == 12001, "only #1 ranks above worn #2")
end

-- frames that record events and hooks, to observe Panels' wiring
local function recSetup(over)
    local evs, regs, hooks, sets = {}, {}, {}, {}
    local ns = setup(over)
    _G.CreateFrame = function()
        local f = newFrame()
        f.RegisterEvent = function(s, e) rawset(s, "evset", rawget(s, "evset") or {}); s.evset[e] = true; regs[e] = (regs[e] or 0) + 1 end
        f.UnregisterEvent = function(s, e) local t = rawget(s, "evset"); if t then t[e] = nil end end
        f.HookScript = function(s, n) hooks[n] = true end
        local ss = f.SetScript
        f.SetScript = function(s, n, fn) sets[n] = true; ss(s, n, fn) end
        evs[#evs + 1] = f
        return f
    end
    ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels")
    local ev
    for _, f in ipairs(evs) do local t = rawget(f, "evset"); if t and t.ZONE_CHANGED_NEW_AREA then ev = f end end
    return ns, ev, regs, hooks, sets
end

function T.test_search_box_hooks_not_replaces_handler()
    local ns, _, _, hooks, sets = recSetup()
    ns.UI.Open("gear")
    assert(hooks.OnTextChanged and not sets.OnTextChanged)
end

function T.test_item_load_errors_do_not_break_render()
    local ns = recSetup()
    _G.Item = { CreateFromItemID = function() return { ContinueOnItemLoad = function() error("nope") end } end }
    assert(ns.ImportPlan(fixture()))
    ns.UI.Open("gear")
    _G.Item = nil
end

function T.test_item_info_listener_is_bounded()
    local ns, ev, regs = recSetup()
    local asked
    _G.GetItemInfo = function(id) asked = asked or id end
    assert(ns.ImportPlan(fixture()))
    ns.UI.Open("gear")
    assert(asked and ev.evset.GET_ITEM_INFO_RECEIVED)
    local r0 = regs.GET_ITEM_INFO_RECEIVED
    for _ = 1, 10 do ev.scripts.OnEvent(ev, "GET_ITEM_INFO_RECEIVED", asked) end
    assert(regs.GET_ITEM_INFO_RECEIVED - r0 <= 2, regs.GET_ITEM_INFO_RECEIVED - r0) -- retries per id are capped
    ns.UI.Open("io") -- window shows no list: stop listening
    ev.scripts.OnEvent(ev, "GET_ITEM_INFO_RECEIVED", asked)
    assert(not ev.evset.GET_ITEM_INFO_RECEIVED)
    _G.GetItemInfo = nil
end

-- Upgrades tab (Level.lua): builds and renders without errors (UI swallows build errors into geterrorhandler)
function T.test_upgrades_tab_builds_and_renders()
    local ns = setup({ [1] = 12002 })
    for _, f in ipairs({ "Overlay", "Data", "Level", "Raid", "ArmoryView", "Planner" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    local errs = {}
    _G.geterrorhandler = function() return function(e) errs[#errs + 1] = e end end
    _G.UnitLevel = function() return 24 end
    ns.UI.Slash("upgrades")
    ns.Fire("GEAR"); ns.UI.Open("level")
    _G.geterrorhandler = nil
    assert(#errs == 0, tostring(errs[1]))
    assert(TorporSimDB.ui.tab == "level")
    local flat = ns.Level.Flat(ns.Level.Rows(24), 24)
    assert(#flat >= 17 and flat[18].kind == "header" and flat[18].text == "Soon (levels 25-29)", tostring(flat[18] and flat[18].text))
end

function T.test_list_fill_grows_rows_with_height()
    local ns = setup()
    local h = 180
    local made = 0
    local list = ns.Panels.NewList(newFrame(), nil, 3, 36, function() made = made + 1; return newFrame() end, function(r, i) r.text = i end, 0, 0, 300)
    local sf = list.sf
    sf.GetHeight = function() return h end
    list.fill(22, 30)
    assert(#list.rows == 5 and made == 5, #list.rows)
    list.update(20)
    local shown = 0
    for _, r in ipairs(list.rows) do if r.shown then shown = shown + 1 end end
    assert(shown == 5, shown)
    h = 72; sf.scripts.OnSizeChanged(sf)
    shown = 0
    for _, r in ipairs(list.rows) do if r.shown then shown = shown + 1 end end
    assert(shown == 2 and #list.rows == 5, shown)
end

return T
