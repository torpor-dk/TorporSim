-- Planner.lua + GearSets.lua: the Gear Planner page: paper-doll slot mapping (rings, robes, two-handers), planned items and the stats bar, the item list tabs
-- (Suggested per slot and for all slots, Wishlist, Cheap upgrades by gain per gold, BiS list), level and search filters, and the page build.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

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
        return function(s) return s end
    end })
end

-- level 30 shaman wearing 200 (head) and 300 (main hand, one-hander)
local DATA = { "200;head;20;leather;;sta=5;Quest: A", "201;head;25;leather;;agi=30,sta=8;The Deadmines - Smite", "202;head;40;leather;;agi=60;World drop (BoE)",
    "203;finger;20;;;agi=10;Quest: Ring", "204;twoHand;28;axe;;str=40,dps=30;Crafted: Blacksmithing", "205;chest;22;leather;;agi=12;Quest: Robe",
    "300;oneHand;20;axe;;str=5,dps=10;Quest: Axe", "301;offHand;20;shield;;sta=10;Quest: Shield" }
local function setup(o)
    o = o or {}
    Mock.reset({ globals = { UnitLevel = function() return 30 end } })
    _G.TorporSimCharDB, _G.TorporSimDB, _G.GetItemStats = nil, nil, nil
    _G.GetInventoryItemLink = function(_, s) local id = ({ [1] = 200, [16] = 300 })[s]; return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:30|h[x]|h") end
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "Panels", "Data")
    ns.ItemData = DATA
    for _, f in ipairs({ "Level", "BiS", "ArmoryView", "Planner", "GearSets" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.Journal = { FavIds = function() return o.favs or {} end, IsFav = function() return false end }
    ns.Market = { Price = function(id) return (o.prices or {})[id] end }
    return ns
end

function T.test_slot_mapping_and_put()
    local ns = setup()
    local P = ns.Planner
    eq(table.concat(P.TargetsOf(203), ","), "11,12", "a ring fits both fingers")
    eq(P.Put(203, 12), 12, "the picked finger"); eq(P.Plan()[12], 203)
    eq(P.Put(205, 1), 5, "a chest piece picked on the head slot goes to the chest")
    P.Plan()[17] = 301
    eq(P.Put(204), 16); eq(P.Plan()[17], nil, "a two-hander clears the planned off-hand")
    eq(P.Put(999), nil, "unknown item: no slot")
    eq(#P.LEFT + #P.RIGHT + #P.BOTTOM, 17, "every paper-doll slot has a button")
    P.Reset(); eq(next(P.Plan()), nil)
end

function T.test_stats_bar_follows_the_plan()
    local ns = setup()
    local P = ns.Planner
    local s = P.Stats()
    eq(s[2][1], "agi"); eq(s[2][3], 120, "UnitStat agility"); eq(s[2][4], 0)
    P.Put(201, 1) -- agi 30 sta 8 replaces sta 5
    s = P.Stats()
    eq(s[2][4], 30); eq(s[3][4], 3, "stamina +8 -5")
    eq(select(2, P.SlotItem(1)), true, "planned"); eq(P.SlotItem(16), 300, "worn shows when nothing is planned")
end

function T.test_list_tabs_filters_and_search()
    local ns = setup({ favs = { 202, 203 }, prices = { [201] = 50000, [203] = 10000 } })
    local P = ns.Planner
    -- Suggested, all slots: per slot best at level 30 (Level.Flat), "Soon" header for the next levels
    local rows = P.Rows({ tab = "sug" })
    local ids = {}
    for _, r in ipairs(rows) do ids[#ids + 1] = r.itemId or ("#" .. r.name) end
    local s = table.concat(ids, ",")
    assert(s:find("201", 1, true) and s:find("204", 1, true), s)
    assert(not s:find("202", 1, true), "level 40 item not suggested at level 30 'My lvl'")
    -- one slot, and the level filter "All"
    eq(P.Rows({ tab = "sug", slot = 1 })[1].itemId, 201)
    eq(P.Rows({ tab = "sug", slot = 1, lvl = "all" })[1].itemId, 202, "All levels: the level 40 helm first")
    -- clicking a row plans it in the chosen slot
    P.Rows({ tab = "sug", slot = 1 })[1].fn(); eq(P.Plan()[1], 201)
    -- search on the source text
    eq(#P.Rows({ tab = "sug", slot = 1, q = "deadmines" }), 1); eq(#P.Rows({ tab = "sug", slot = 1, q = "nothing" }), 0)
    -- wishlist: the journal's stars, filtered by slot
    eq(#P.Rows({ tab = "wish" }), 2); eq(P.Rows({ tab = "wish", slot = 11 })[1].itemId, 203)
    -- cheap upgrades: gain per gold, only priced items
    rows = P.Rows({ tab = "cheap" })
    eq(rows[1].itemId, 203, "the ring: +10 agi for 1 g beats the helm for 5 g"); eq(rows[2].itemId, 201); eq(#rows, 2)
    assert(rows[1].val:find("per gold", 1, true), rows[1].val)
    -- BiS list from the imported plan
    eq(P.Rows({ tab = "bis" })[1].name:find("No BiS list", 1, true), 1)
    _G.TorporSimDB = { plan = { meta = { spec = "Enhancement" }, set = { ["1"] = 202, ["11"] = 203 }, pawn = "" } }
    ns.BiS.Invalidate() -- what the PLAN event does after an import
    rows = P.Rows({ tab = "bis" })
    eq(rows[1].itemId, 202); eq(rows[2].itemId, 203); eq(#P.Rows({ tab = "bis", slot = 11 }), 1)
end

function T.test_page_builds_and_spec_button_cycles()
    local ns = setup()
    _G.CreateFrame = function() return newFrame() end
    _G.UnitStat = function(_, i) return ({ 10, 20, 30, 40, 50 })[i] end
    local pane = newFrame()
    ns.Planner.Build(pane)
    ns.Planner.Put(201, 1); ns.Planner.Refresh()
    eq(ns.Level.SpecPick(), nil)
    ns.Level.SetSpecPick(1); eq(ns.Level.SpecName(), "Elemental"); eq(select(2, ns.Level.Weights()), "default caster weights")
    ns.Level.SetSpecPick(nil)
    _G.CreateFrame = nil
end

-- GearSets.lua: save the planner per spec, load back, tooltip compare, the page model
function T.test_gear_sets_save_load_compare_and_model()
    local ns = setup()
    local P, G = ns.Planner, ns.GearSets
    ns.OwnedItems = function() return { [200] = true, [300] = true } end
    P.Put(201, 1)
    local a = G.Save()
    eq(a.name, "Enhancement set 1"); eq(a.items[1], 201); eq(a.items[16], 300, "worn items come along")
    -- tooltip: an item in a set, and one compared against the set's item in that slot
    eq(G.TooltipLine(201), "In gear set Enhancement set 1")
    _G.GetItemInfo = function(id) return id == 201 and "Smite's Helm" or nil end
    local line = G.TooltipLine(200)
    assert(line and line:find("^Gear set Enhancement set 1: %-") and line:find("Smite's Helm", 1, true), tostring(line))
    eq(G.TooltipLine(203), nil, "a slot the set has nothing for")
    -- a set for another spec is not shown or compared
    ns.Level.SetSpecPick(1)
    eq(#G.ForSpec(ns.Level.SpecName()), 0); eq(G.TooltipLine(200), nil)
    local st = { }
    local m = G.Model(st)
    assert(m.empty and #m.left == 0, "no Elemental sets"); eq(m.btns[1][1], "Save the planner")
    st.all = true
    m = G.Model(st)
    eq(#m.left, 1); eq(st.sel, a, "first set selected"); eq(m.lines[2], "1 / 2 items owned")
    eq(m.right[1].itemId, 201); assert(m.right[1].val:find("+", 1, true), "better than the worn helm")
    eq(m.right[2].itemId, 300); assert(m.right[2].val:find("worn", 1, true))
    ns.Level.SetSpecPick(nil)
    -- load: the set goes on the planner, slots equal to what you wear stay unplanned
    P.Reset(); G.Load(a)
    eq(P.Plan()[1], 201); eq(P.Plan()[16], nil)
    G.Delete(a); eq(#G.All(), 0)
    _G.GetItemInfo = nil
end

function T.test_gear_set_rename_enter_saves_empty_is_default()
    local ns = setup()
    local G = ns.GearSets
    local st = {}
    local m = G.Model(st)
    m.btns[1][2]() -- Save the planner
    m = G.Model(st)
    assert(m.left[1].edit and m.left[1].focus, "the new set's name is an edit box with the cursor in it")
    m.left[1].edit("  Raid night  ")
    eq(G.All()[1].name, "Raid night"); eq(_G.TorporSimCharDB.gearSets[1].name, "Raid night", "kept per character")
    m = G.Model(st)
    eq(m.left[1].focus, nil, "focus only right after saving"); eq(m.title, "Raid night")
    m.left[1].edit("")
    eq(G.All()[1].name, "Enhancement set 1", "empty: the default name")
    G.Save(); local b = G.All()[2]
    G.Rename(b, " "); eq(b.name, "Enhancement set 2")
    -- only the selected set's row is editable
    st.sel = b
    m = G.Model(st)
    eq(m.left[1].edit, nil); assert(m.left[2].edit)
end

-- the row draws an edit box for d.edit; Enter calls it with the typed text
function T.test_row_edit_box_enter_saves()
    local ns = setup()
    _G.CreateFrame = function() return newFrame() end
    local AV = ns.ArmoryView
    local r = AV.MakeRow(newFrame(), 1)
    r.edit.HasFocus = function() return false end
    r.edit.GetParent = function() return r end
    local got
    AV.Bind(r, { name = "Old", edit = function(t) got = t end }, 1)
    eq(r.edit.shown, true); eq(r.edit.text, "Old"); eq(r.name.text, "")
    r.edit.text = "New"
    r.edit.scripts.OnEnterPressed(r.edit)
    eq(got, "New")
    AV.Bind(r, { name = "Plain" }, 2)
    eq(r.edit.shown, false); eq(r.name.text, "Plain")
    _G.CreateFrame = nil
end

function T.test_cheap_list_for_the_market()
    local ns = setup({ prices = { [201] = 50000, [203] = 10000 } })
    local l = ns.Planner.CheapList({})
    eq(#l, 2); eq(l[1].c.id, 203); eq(l[1].price, 10000); eq(l[1].slot, 11); eq(l[1].replaces, nil, "no ring worn")
    eq(l[2].c.id, 201); eq(l[2].slot, 1); eq(l[2].replaces, 200, "replaces the worn helm")
    assert(math.abs(l[1].per - l[1].g / 1) < 1e-9, "EP per gold")
    eq(#ns.Planner.CheapList({ slot = 1 }), 1)
end

-- a worn "of the X" item the client has not loaded: its slot is unknown (not 0), its data is asked for, the load event re-scores
function T.test_unloaded_suffix_item_is_unknown_not_zero()
    local ns = setup({ prices = { [201] = 50000, [203] = 10000 } })
    local asked
    _G.C_Item = { RequestLoadItemDataByID = function(id) asked = id end }
    _G.GetInventoryItemLink = function(_, s) local id = ({ [1] = 200, [16] = 300 })[s]; return id and ("|Hitem:" .. id .. ":0:0:0:0:0:" .. (s == 1 and "-12" or "0") .. ":0:30|h[x]|h") end
    ns.Level.Invalidate()
    local LV = ns.Level
    eq(LV.UnknownSlots()[1], true, "suffix helm not loaded: unknown"); eq(asked, 200, "its data requested")
    local l = ns.Planner.CheapList({})
    eq(#l, 1, "no gain counted against an unknown helm"); eq(l[1].c.id, 203)
    for _, r in ipairs(LV.Rows(30)) do if r.slot == 1 then eq(r.best, nil); eq(r.unknown, true) end end
    _G.GetItemStats = function() return { ITEM_MOD_STAMINA_SHORT = 5 } end
    eq(LV.OnItemLoaded(999), false, "another item: cache kept")
    eq(LV.OnItemLoaded(200), true)
    eq(LV.UnknownSlots()[1], nil, "loaded: scored again")
    eq(#ns.Planner.CheapList({}), 2)
    _G.C_Item, _G.GetItemStats = nil, nil
end

return T
