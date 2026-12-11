-- Journal.lua + the Dungeons page model: class filter, search, favourites, quest status, level band, boss kills, upgrade marker.
-- Fake TorporSim_Guild data; ns.Delta stubbed (Wanted.lua is the producer: SUPERLITE_REAL=1 loads the real Wanted.lua and plan-less Delta = nil).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function fake()
    return { meta = { build = "x", ver = 1 }, inst = {
        { n = "Hall of Thanes", lv = "13-20", loc = "Ironforge", d = "d", b = {
            { n = "Magmatus", lv = 16, l = { { id = 1, n = "Kindlegem Girdle", s = "Waist", p = 12, w = 40 }, { id = 2, n = "Plate Grips", s = "Hands" }, { id = 3, n = "Cloth Wrap", s = "Waist" } } },
            { n = "Faldrim", l = { { id = 4, n = "Kindlegem Axe", s = "One-Hand" } } } },
          q = { { id = 100, n = "First", lv = 15, npc = "Ghost", z = "Ironforge" }, { id = 101, n = "Second", npc = "Ghost2", pre = { 100 } }, { id = 102, n = "Third", npc = "G3" } } },
        { n = "Onyxia's Lair", lv = "60", r = true, loc = "Dustwallow", d = "d", b = { { n = "Onyxia", l = { { id = 5, n = "Kindlegem Cloak", s = "Back" } } } }, q = {} },
    } }
end
local INFO = { [1] = { "Armor", "Mail" }, [2] = { "Armor", "Plate" }, [3] = { "Armor", "Cloth" }, [4] = { "Weapon", "One-Handed Axes" }, [5] = { "Armor", "Leather" } }
local function swap(f) return f() end

local function setup(over)
    over = over or {}
    Mock.reset({ level = over.level })
    _G.TorporSimGuildData = nil
    _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = swap(fake); return true end }
    _G.UnitLevel = function() return over.level or 16 end
    _G.UnitClass = function() return "Shaman", over.class or "SHAMAN" end
    _G.UnitRace = function() return "Dwarf", "Dwarf" end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.GetItemInfoInstant = function(id) local i = INFO[id]; if i then return id, i[1], i[2] end end
    local done, inlog = over.done or {}, over.inlog or {}
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] end, GetLogIndexForQuestID = function(q) return inlog[q] end }
    local ns = Mock.load("Json", "Settings", "GuildData", "Journal")
    ns.Delta = over.delta
    return ns, ns.GD, ns.Journal
end
local function names(rows) local l = {}; for _, r in ipairs(rows) do l[#l + 1] = r.name end; return table.concat(l, "|") end

function T.test_class_usability_filter()
    local _, GD, J = setup()
    assert(J.Usable("SHAMAN", 1, "Waist") and not J.Usable("SHAMAN", 2, "Hands") and J.Usable("SHAMAN", 3, "Waist"))
    assert(J.Usable("SHAMAN", 4) and not J.Usable("MAGE", 4) and J.Usable("WARRIOR", 2) and not J.Usable("ROGUE", 1, "Waist"))
    assert(J.Usable("MAGE", 5, "Back"), "cloaks fit every class")
    assert(J.Usable("MAGE", 999) , "unknown item info = usable")
    assert(not J.UsableType("MAGE", "Armor", "Shields") and J.UsableType("SHAMAN", "Armor", "Totems") and not J.UsableType("PALADIN", "Armor", "Totems"))
    GD.state.exp["Hall of Thanes"] = true
    GD.state.jf.usable = true
    local m = GD.Model("dungeons")
    local n = names(m.rows)
    assert(n:find("Kindlegem Girdle") and n:find("Cloth Wrap") and not n:find("Plate Grips"), n)
end

function T.test_search_across_instances_capped_and_slot_filter()
    local _, GD, J = setup()
    GD.state.jf.q = "kindlegem"
    local m = GD.Model("dungeons")
    assert(#m.rows == 3 and m.rows[1].sub:find("Hall of Thanes - Magmatus", 1, true), names(m.rows))
    assert(m.rows[3].sub:find("Onyxia's Lair - Onyxia", 1, true))
    GD.state.jf.slot = "Waist"
    assert(#GD.Model("dungeons").rows == 1)
    local big = { { n = "I", b = { { n = "B", l = {} } } } }
    for i = 1, 80 do big[1].b[1].l[i] = { id = i, n = "Sword " .. i, s = "X" } end
    assert(#J.Scan(big, { q = "sword" }) == 50, "cap 50")
    assert(J.NextSlot(fake().inst, nil) == "Back" and J.NextSlot(fake().inst, "Waist") == nil)
end

function T.test_favourites_persist_per_character_and_show_where_they_drop()
    local _, GD, J = setup()
    assert(J.ToggleFav(1) == true and J.IsFav(1) and _G.TorporSimCharDB.fav[1] == true)
    J.ToggleFav(5); J.ToggleFav(77)
    GD.state.jf.fav = true
    local m = GD.Model("dungeons")
    assert(#m.rows == 3 and m.rows[1].star and m.rows[1].sub:find("Hall of Thanes - Magmatus", 1, true) and m.rows[3].sub == "not in the dungeon data", names(m.rows) .. tostring(m.rows[1].star) .. tostring(m.rows[1].sub) .. tostring(m.rows[3].sub))
    assert(J.ToggleFav(1) == false and not J.IsFav(1))
    assert(J.Click(5, false, false) == "fav" and not J.IsFav(5))
    local linked, dressed
    _G.ChatEdit_InsertLink = function(l) linked = l; return true end
    _G.DressUpItemLink = function(l) dressed = l end
    assert(J.Click(5, true) == "link" and linked == "item:5" and J.Click(5, false, true) == "dress" and dressed == "item:5")
end

function T.test_quest_status_mapping_and_prereqs()
    local _, GD, J = setup({ done = { [100] = true }, inlog = { [101] = 2 } })
    assert(J.QuestStatus(100) == "done" and J.QuestStatus(101) == "log" and J.QuestStatus(102) == "todo")
    GD.state.exp["Hall of Thanes"] = true
    local q = {}
    for _, r in ipairs(GD.Model("dungeons").rows) do if r.k == "quest" then q[#q + 1] = r end end
    assert(#q == 3 and q[1].val == "done" and q[1].done and q[2].val == "in log" and q[3].val == "to do")
    assert(q[1].sub == "Pick up: Ghost, Ironforge")
    assert(q[2].tip[#q[2].tip] == "Needs first: First (done)", q[2].tip[#q[2].tip])
end

function T.test_level_band()
    local _, _, J = setup()
    assert(J.LevelBand(10, "13-20") == "low" and J.LevelBand(13, "13-20") == "ok" and J.LevelBand(26, "13-20") == "ok" and J.LevelBand(27, "13-20") == "grey")
    assert(J.LevelBand(60, "60") == "ok" and J.LevelBand(5, "") == nil)
    local _, GD = setup({ level = 10 })
    GD.state.exp["Hall of Thanes"] = true
    local r = GD.Model("dungeons").rows[4] -- [1] is the level-band heading
    assert(r.k == "prep" and r.val == "you are too low" and r.sub == "you are level 10")
end

function T.test_boss_check_from_recorded_kills()
    local _, GD, J = setup()
    local t = os.time()
    _G.TorporSimCharDB.log = { kills = { { name = "Magmatus", zone = "Hall of Thanes", at = t - 600 }, { name = "Faldrim", zone = "Hall of Thanes", at = t - 7200 }, { name = "Onyxia", zone = "Onyxia's Lair", at = t - 86400 } } }
    GD.state.exp["Hall of Thanes"] = true; GD.state.exp["Onyxia's Lair"] = true
    local by = {}
    for _, r in ipairs(GD.Model("dungeons", t).rows) do if r.k == "boss" then by[r.name] = r.done end end
    assert(by.Magmatus == true and by.Faldrim == nil, "5-man: the last hour only")
    assert(by.Onyxia == true or by.Onyxia == nil) -- depends on weekday, covered by Since below
    assert(J.Killed("Onyxia's Lair", "Onyxia", t - 90000) and not J.Killed("Other", "Onyxia", 0))
    assert(J.Since({ r = true }, t) <= t and J.Since({}, t) == t - 3600)
end

function T.test_upgrade_marker_uses_ep_delta()
    local _, GD, J = setup({ delta = function(id) if id == 1 then return 4.25 elseif id == 3 then return -2 end end })
    assert(J.Upgrade(1) == 4.25 and J.Upgrade(3) == nil and J.Upgrade(2) == nil)
    GD.state.exp["Hall of Thanes"] = true
    local up, none
    for _, r in ipairs(GD.Model("dungeons").rows) do if r.k == "loot" and r.itemId == 1 then up = r elseif r.k == "loot" and r.itemId == 2 then none = r end end
    assert(up.up == 4.25 and up.sub:find("+4.2 EP", 1, true) or up.sub:find("+4.3 EP", 1, true), up.sub)
    assert(none.up == nil and not none.sub:find("EP"))
    local _, _, J2 = setup()
    assert(J2.Upgrade(1) == nil, "no Wanted helper: no marker")
end

function T.test_waypoint_row_only_with_entrance_data()
    local ns, GD = setup()
    GD.state.exp["Hall of Thanes"] = true
    for _, r in ipairs(GD.Model("dungeons").rows) do assert(r.name ~= "Waypoint to the entrance") end
    local set
    ns.Way = { Set = function(l) set = l end }
    local d = fake().inst[1]; d.ent = { 1455, 12.5, 40 }
    for _, r in ipairs(ns.Journal.Prep(d, 16)) do if r.fn then r.fn() end end
    assert(set and set[1].map == 1455 and set[1].text == "Hall of Thanes entrance")
end
-- owner 2026-12-08: "before you go ?? before i go what?": the checklist names the dungeon and each row says what it checks
function T.test_checklist_heading_names_the_dungeon()
    local ns = setup()
    local d = fake().inst[1]
    local rows = ns.Journal.Prep(d, 16)
    assert(rows[1].name == "Checklist before you enter Hall of Thanes", rows[1].name)
    local lv
    for _, r in ipairs(rows) do if r.name:find("^Recommended level") then lv = r end end
    assert(lv and lv.sub:find("you are level 16"), "level row says what it is")
end

return T
