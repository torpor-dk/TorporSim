-- Drop list in three areas (instances, quests/other sources, BoEs and world drops), row column widths, live page counts.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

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

local function setup(files)
    Mock.reset()
    _G.GameTooltip, _G.GetInstanceInfo, _G.ChatFrame_OpenChat, _G.Item, _G.TorporSimCharDB = nil, nil, nil, nil, nil
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList = newFrame(), nil, {}, {}
    _G.GetInventoryItemLink = function() return nil end
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels")
    for _, f in ipairs(files or {}) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    return ns
end

-- one instance (Scholomance, one boss), an old empty-zone run, five off-instance items
local function fixture()
    local ix = {
        zones = { { zone = 2017, name = "Scholomance", bosses = { { npc = 5, name = "Gandling", items = { { 101, 2017, 5, 120 }, { 102, 2017, 5, 50 } } } } } },
        other = { { id = 103, kind = "quest", text = "Quest: A (lvl 50)" }, { id = 104, kind = "vendor", text = "Vendor: B" },
            { id = 105, kind = "world", text = "World drop" }, { id = 106, kind = "crafted", text = "Crafted: C" }, { id = 107, kind = "unknown" },
            { id = 108, kind = "quest", text = "Quest: D" } } }
    local p = { runs = { { 0, 1 }, { 2017, 2 } }, drops = { { 101, 2017, 5, 120 }, { 102, 2017, 5, 50 }, { 103, 0, 0, -1 } } }
    return p, ix
end

function T.test_three_areas()
    local ns = setup()
    local P = ns.Panels
    local p, ix = fixture()
    local m = P.DropModel(p, { ix = ix, own = { [102] = true, [104] = true },
        isBoE = function(id) return id == 106 or id == 105 end, price = function(id) return id == 106 and 123456 or nil end })
    -- 1. instances only (the zone-0 run is not one), owned items last
    assert(#m.instances == 1 and m.instances[1].key == 2017 and m.instances[1].have == 1 and m.instances[1].total == 2)
    local b = m.instances[1].bosses[1]
    assert(b.items[1].id == 101 and b.items[2].id == 102 and b.items[2].owned)
    -- 2. kind groups in SourceKinds order; the BoE crafted item is not here
    assert(#m.groups == 2 and m.groups[1].label == "Quests" and m.groups[2].label == "Vendors", m.groups[1].label)
    assert(m.groups[1].total == 2 and m.groups[2].have == 1)
    -- 3. BoEs first (plan order among them), then the rest; AH price on the BoE that has one
    local w = m.world.items
    assert(#w == 3 and w[1].id == 105 and w[2].id == 106 and w[3].id == 107, w[1].id .. w[2].id .. w[3].id)
    assert(w[2].price == 123456 and w[1].price == nil and w[2].boe)
    assert(m.wanted == 6, m.wanted)
    -- left column: All, then a section per area
    local left = P.DropLeft(m)
    local kinds = {}
    for _, e in ipairs(left) do kinds[#kinds + 1] = e.kind == "section" and ("[" .. e.label .. "]") or e.label end
    assert(table.concat(kinds, ",") == "All,[Quests and other sources],Quests,Vendors,[Elsewhere],BoEs and world drops",
        table.concat(kinds, ","))
    assert(left[1].total == 8 and left[1].have == 2)
    -- right list: all, one instance, one group, hide owned
    local flat = P.DropFlat(m, nil, false)
    -- dungeons: one line that opens Dungeons & Raids (the loot lives there now)
    assert(flat[1].kind == "jump" and flat[1].label == "Scholomance" and flat[1].have == 1 and flat[2].kind == "head")
    flat = P.DropFlat(m, "world", false)
    assert(#flat == 4 and flat[1].label == "BoEs and world drops")
    flat = P.DropFlat(m, "k:vendor", true)
    assert(#flat == 0, "the only vendor item is owned: no header either")
    flat = P.DropFlat(m, 2017, true)
    assert(#flat == 0, "an instance is no Drop list selection any more")
end

-- "All" as cards: dungeons, outdoor zones (world drops / rares: no "open in Dungeons") and source groups, most EP to gain first
function T.test_drop_cards_gain_best_and_zones()
    local ns = setup()
    local P = ns.Panels
    local p, ix = fixture()
    table.insert(ix.zones, { zone = 357, name = "Feralas", bosses = { { npc = 9, name = "Rare Yeti", items = { { 109, 357, 9, 500 } } } } })
    table.insert(p.drops, { 109, 357, 9, 500 })
    local m = P.DropModel(p, { ix = ix, own = { [102] = true }, isZone = function(n) return n == "Feralas" end })
    assert(#m.instances == 2 and m.instances[2].world and not m.instances[1].world)
    local gains = { [101] = 10, [102] = 50, [103] = 4, [109] = 20 }
    local cards = P.DropCards(m, function(id) return gains[id] end)
    local s = {}
    for _, c in ipairs(cards) do s[#s + 1] = c.name .. "=" .. c.gain end
    assert(table.concat(s, ","):find("^Feralas=20,Scholomance=10,Quests=4,"), table.concat(s, ","))
    assert(cards[1].kind == "zone" and cards[1].best.id == 109 and math.abs(cards[1].exp - 10) < 1e-9, "50% drop: half the EP expected")
    assert(cards[2].kind == "instance" and cards[2].best.id == 101 and cards[2].have == 1, "the owned item gains nothing")
    -- the zone is a left-column entry with its own item list; "All" never offers to open it in Dungeons
    local left = P.DropLeft(m)
    assert(left[2].kind == "section" and left[2].label == "World drops by zone" and left[3].key == 357)
    for _, r in ipairs(P.DropFlat(m, nil, false)) do assert(not (r.kind == "jump" and r.label == "Feralas")) end
    local flat = P.DropFlat(m, 357, false)
    assert(flat[1].kind == "head" and flat[1].label == "Feralas: Rare Yeti" and flat[2].item.id == 109)
end

function T.test_pvp_quartermaster_items_are_in_boes_and_world_drops()
    local ns = setup()
    local ix = { zones = {}, other = { { id = 201, kind = "pvp", text = "PvP: Warsong Gulch (Silverwing Sentinels)" },
        { id = 202, kind = "world", text = "World drop (BoE)" }, { id = 203, kind = "quest", text = "Quest: Q" } } }
    local m = ns.Panels.DropModel({ runs = {}, drops = {} }, { ix = ix, isBoE = function(id) return id == 202 end })
    local ids = {}
    for _, it in ipairs(m.world.items) do ids[#ids + 1] = it.id end
    assert(table.concat(ids, ",") == "202,201", table.concat(ids, ","))
    assert(#m.groups == 1 and m.groups[1].label == "Quests")
end

function T.test_quest_items_group_by_zone_with_the_hook()
    local ns = setup()
    local p, ix = fixture()
    local m = ns.Panels.DropModel(p, { ix = ix, zoneOf = function(id) return id == 103 and "Elwynn Forest" or nil end })
    assert(m.groups[1].label == "Elwynn Forest" and m.groups[1].total == 1 and m.groups[2].label == "Quests" and m.groups[2].items[1].id == 108)
end

-- an old plan with a zone-0 run, through the real index: nothing reads "zone 0", "npc 0" or "Unknown" as a dungeon
function T.test_zone0_run_maps_to_area3_without_placeholder_names()
    local ns = setup()
    _G.TorporSimDB = { plan = { top = { ["6"] = { { 101, 46 }, { 201, 40 } } }, set = {}, runs = { { 0, 1 }, { 2017, 2 } },
        drops = { { 101, 2017, 5, 177 }, { 201, 0, 0, -1 }, { 202, 0, 0, -1 } }, names = { zone = { [2017] = "Scholomance" }, npc = { [5] = "Gandling" } } } }
    local P = ns.Panels
    local m = P.DropModel(TorporSimDB.plan, { ix = ns.Index() })
    assert(#m.instances == 1 and m.world.total == 2, m.world.total)
    local texts = {}
    for _, e in ipairs(P.DropLeft(m)) do texts[#texts + 1] = e.label end
    for _, r in ipairs(P.DropFlat(m, nil, false)) do texts[#texts + 1] = r.label or (r.boss and r.boss.name) or "" end
    local s = table.concat(texts, "|")
    assert(not s:find("zone 0", 1, true) and not s:find("npc 0", 1, true) and not s:find("Unknown", 1, true) and not s:find("^%d"), s)
    assert(ns.UI.CountOf("liste") == "3", ns.UI.CountOf("liste"))
    -- the tab builds and renders without errors
    local errs = {}
    _G.geterrorhandler = function() return function(e) errs[#errs + 1] = e end end
    ns.UI.Open("liste")
    _G.geterrorhandler = nil
    assert(#errs == 0, tostring(errs[1]))
end

function T.test_columns_fit_the_row()
    local ns = setup()
    for _, w in ipairs({ 524, 546, 584, 900 }) do
        for _, o in ipairs({ { true, false }, { false, false }, { false, true } }) do
            local c = ns.Panels.Columns(w, o[1], o[2])
            local sum = c.pad * 2 + c.tag + c.icon + c.name1 + c.gap + c.gain + (o[1] and (c.arrow + c.icon + c.name2) or 0)
            assert(sum <= w, w .. ": " .. sum)
            assert(c.name1 >= 100 and (not o[1] or c.name2 >= 140), w .. ": " .. c.name1 .. "/" .. c.name2)
            assert(not o[1] or c.x2 + c.icon + c.name2 <= w - c.pad - c.gain - c.gap, "the upgrade name ends before the gain column")
        end
    end
    local a, b = ns.Panels.Columns(546, true), ns.Panels.Columns(800, true)
    assert(b.name2 > a.name2 and b.name1 > a.name1, "names grow with the window")
    local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    assert(plain(ns.Panels.Money(123456)) == "12g 34s" and plain(ns.Panels.Money(250)) == "2s 50c" and plain(ns.Panels.Money(7)) == "7c")
    assert(ns.Panels.Money(123456):find("|cffF0B93812g|r", 1, true), "the coin colours")
end

function T.test_live_counts()
    local ns = setup({ "Data", "Level", "BiS" })
    local P = ns.Panels
    assert(P.UpgradeCount({ { bestUnownedId = 1, gain = 2 }, { bestUnownedId = 2, gain = -1 }, { bestUnownedId = 3 },
        { bestUnownedId = 4, behind2H = true }, {} }) == 2)
    assert(ns.UI.CountOf("liste") == "" and ns.UI.CountOf("gear") == "" and ns.UI.CountOf("bis") == "", "no plan: no counts")
    _G.TorporSimDB = { plan = { top = { ["6"] = { { 101, 46 } } }, set = { ["6"] = 101, ["1"] = 300 }, runs = {}, drops = { { 101, 2017, 5, 177 } },
        meta = { spec = "Enhancement" }, names = {} } }
    _G.GetInventoryItemLink = function(_, s) return s == 1 and "|Hitem:300:0|h[x]|h" or nil end
    ns.Fire("PLAN"); ns.Fire("GEAR")
    assert(ns.UI.CountOf("gear") == "1", ns.UI.CountOf("gear"))
    assert(ns.UI.CountOf("bis") == "1/2", ns.UI.CountOf("bis"))
    assert(ns.UI.CountOf("liste") == "1")
    assert(ns.UI.CountOf("level"):match("^%d+$"), ns.UI.CountOf("level"))
end

-- leave no frame mocks behind: later test files load Wanted without CreateFrame
local out = {}
for k, f in pairs(T) do
    out[k] = function()
        local ok, err = pcall(f)
        _G.CreateFrame, _G.UIParent, _G.UISpecialFrames, _G.SlashCmdList, _G.geterrorhandler = nil, nil, nil, nil, nil
        _G.TorporSimDB, _G.TorporSimCharDB = nil, nil
        assert(ok, err)
    end
end
return out
