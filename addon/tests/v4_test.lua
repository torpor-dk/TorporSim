-- addon v4: tab hide/reorder per character, tracker boss list, gear value + BiS tooltip lines, BiS progress, talents diff,
-- characters overview, combat defer; review round 3 (export sheet fields, string rules, Level cache, raid inspect retry, notices).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function newFrame()
    local f = { text = "", shown = false, scripts = {}, evset = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "RegisterEvent" then return function(s, e) s.evset[e] = true end end
        if k == "UnregisterEvent" then return function(s, e) s.evset[e] = nil end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end

local frames
-- files: addon files to load after the base set; data: replaces ns.ItemData; gear: slot -> item id
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.TorporSimCharDB, _G.GameTooltip, _G.C_Timer, _G.GetItemStats, _G.InCombatLockdown, _G.InspectFrame = nil, nil, nil, nil, nil, nil
    _G.GetInstanceInfo = nil
    frames = {}
    _G.CreateFrame = function(_, name) local f = newFrame(); frames[#frames + 1] = f; if name then _G[name] = f end; return f end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList = newFrame(), nil, {}, {}
    local level = o.level or 60
    _G.UnitLevel = function() return level end
    if o.gear then _G.GetInventoryItemLink = function(_, s) local id = o.gear[s]; return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h") end end
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Theme", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Data" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    if o.data then ns.ItemData = o.data end
    if o.sets then ns.ItemSets = o.sets end
    if o.instances then ns.Instances = o.instances end
    if o.before then o.before(ns) end -- runs where UI/Overlay subscribe: before Level.lua
    for _, f in ipairs({ "Level", "Raid", "BiS", "Tracker", "Chars", "Talents" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    _G.TorporSim = ns
    return ns
end

local function plan(extra)
    local p = { v = 1, meta = { char = "Torpor-Realm", spec = "Enhancement", at = "2026-12-05" }, set = {}, top = {}, drops = {}, runs = {},
        pawn = "", names = { z = {}, n = {} } }
    for k, v in pairs(extra or {}) do p[k] = v end
    return p
end
local function pack(ns, p) return ns.PackString("TSIM-PLAN1", ns.Json.encode(p)) end

---------------------------------------------------------------- 1. tabs
function T.test_tab_hide_and_reorder_persist_per_character()
    local ns = setup()
    local U = ns.UI
    U.Open("io")
    local keys = table.concat(U.TabKeys(), ",")
    assert(keys == "level,bis,gear,liste,chars,talents,io", keys)
    U.SetTabVisible("gear", false)
    U.MoveTab("talents", -1) -- talents before chars
    U.MoveTab("level", -1) -- already first: no change
    U.SetTabVisible("io", false) -- io can not be hidden
    assert(table.concat(U.TabKeys(), ",") == "level,bis,liste,talents,chars,io", table.concat(U.TabKeys(), ","))
    assert(TorporSimCharDB.tabs.gear == false and TorporSimCharDB.tabOrder[1] == "level")
    U.Open("bis"); assert(TorporSimCharDB.lastTab == "bis")
    -- next session: a fresh UI reads the same per-character table
    local saved = TorporSimCharDB
    ns = setup(); _G.TorporSimCharDB = saved
    assert(table.concat(ns.UI.TabKeys(), ",") == "level,bis,liste,talents,chars,io", table.concat(ns.UI.TabKeys(), ","))
    ns.UI.Open(); assert(TorporSimDB.ui.tab == "bis", TorporSimDB.ui.tab)
    -- a hidden last tab falls back to the first visible one; another character keeps the default order
    ns.UI.SetTabVisible("bis", false); ns.UI.Open(); assert(TorporSimCharDB.lastTab == "level", TorporSimCharDB.lastTab)
    _G.TorporSimCharDB = {}
    assert(table.concat(ns.UI.TabKeys(), ",") == "level,bis,gear,liste,chars,talents,io")
    ns.UI.ResetTabs()
end

function T.test_scale_slash_rejects_invalid_numbers()
    local ns = setup()
    local said = {}
    local oldPrint = print; _G.print = function(m) said[#said + 1] = m end
    ns.UI.Slash("scale 0.85")
    for _, bad in ipairs({ "scale 1.2.3", "scale abc", "scale ..", "scale -" }) do ns.UI.Slash(bad) end
    _G.print = oldPrint
    assert(TorporSimDB.ui.scale == 0.85, TorporSimDB.ui.scale)
    assert(#said == 5 and said[2]:find("must be a number", 1, true), table.concat(said, "|"))
end

function T.test_regen_runs_after_combat_and_pending_tab()
    local ns = setup()
    ns.UI.Open("io")
    ns.UI.frame:Show()
    local ran = false
    ns.UI.afterCombat, ns.UI.pendingTab = function() ran = true end, "bis"
    for _, f in ipairs(frames) do if f.evset.PLAYER_REGEN_ENABLED and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_REGEN_ENABLED") end end
    assert(ran and TorporSimDB.ui.tab == "bis", tostring(TorporSimDB.ui.tab))
end

function T.test_scale_slash_clamps_and_saves()
    local ns = setup()
    local oldPrint = print; _G.print = function() end
    ns.UI.Slash("scale 3"); assert(TorporSimDB.ui.scale == 1.5)
    ns.UI.Slash("scale 0.85"); assert(TorporSimDB.ui.scale == 0.85)
    _G.print = oldPrint
end

function T.test_window_waits_for_combat_end()
    local ns = setup()
    local oldPrint = print; _G.print = function() end
    _G.InCombatLockdown = function() return true end
    ns.UI.Open("level")
    assert(not ns.UI.frame, "no frame in combat")
    _G.InCombatLockdown = function() return false end
    for _, f in ipairs(frames) do if f.evset.PLAYER_REGEN_ENABLED and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_REGEN_ENABLED") end end
    _G.print = oldPrint
    assert(ns.UI.frame and TorporSimDB.ui.tab == "level")
end

---------------------------------------------------------------- 2. tracker
local INST = { [1581] = { "The Deadmines", { { 644, "Rhahk'Zor", { 501, 502 } }, { 639, "Edwin VanCleef", { 503, 504 } } } } }
local DATA = { "500;hands;10;leather;;agi=5;Quest: Old", "501;hands;15;leather;;agi=9;The Deadmines - Rhahk'Zor",
    "502;head;15;cloth;;int=9;The Deadmines - Rhahk'Zor", "503;chest;15;leather;;agi=20;The Deadmines - Edwin VanCleef",
    "504;feet;15;leather;;sta=1;The Deadmines - Edwin VanCleef" }

function T.test_tracker_lists_bosses_with_upgrades_and_checks_kills()
    local ns = setup({ level = 20, gear = { [10] = 500 }, data = DATA, instances = INST })
    local t = 1000
    _G.time = function() return t end
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    ns.Tracker.OnEvent("PLAYER_ENTERING_WORLD")
    local run = assert(ns.Tracker.Run())
    assert(run.zone == 1581 and TorporSimCharDB.run == run)
    local b = ns.Tracker.Bosses(1581)
    assert(#b == 2 and b[1].name == "Rhahk'Zor")
    assert(#b[1].items == 1 and b[1].items[1].id == 501 and b[1].items[1].pct > 0, #b[1].items) -- cloth head: no use to an enh shaman
    assert(#b[2].items == 1 and b[2].items[1].id == 503) -- sta-only feet: worth nothing with melee weights
    t = 1125
    ns.Tracker.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 0) -- wipe: not a kill
    assert(not run.kills[644])
    ns.Tracker.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    assert(run.kills[644] == 125)
    ns.Tracker.OnEvent("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:503::::::::20|h[Vest]|h|r.")
    ns.Tracker.OnEvent("CHAT_MSG_LOOT", "Bob receives loot: |cff1eff00|Hitem:504::::::::20|h[Boots]|h|r.")
    assert(run.loot[1].id == 504 and not run.loot[1].up and run.loot[2].up and run.loot[2].who == "You")
    local lines = ns.Tracker.Lines()
    assert(lines[1][1]:find("The Deadmines  2:05  1/2", 1, true), lines[1][1])
    assert(lines[2][1]:find("deaths", 1, true) and lines[3][1] == "Loot" and lines[4][1]:find("Bob: ", 1, true), lines[3][1]) -- the loot feed comes first
    assert(lines[6][1]:find("[2:05] Rhahk'Zor", 1, true), lines[6][1]) -- killed: grey with time
    assert(lines[7][1] == "> Edwin VanCleef", lines[7][1])
    -- the frame and its 1 s clock only exist inside; leaving drops the inner events
    assert(ns.Tracker.frame and ns.Tracker.frame.shown)
    _G.GetInstanceInfo = function() return "Elwynn", "none" end
    ns.Tracker.OnEvent("ZONE_CHANGED_NEW_AREA")
    assert(not ns.Tracker.frame.shown)
    -- coming back within the hour resumes the same run
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    ns.Tracker.OnEvent("PLAYER_ENTERING_WORLD")
    assert(ns.Tracker.Run() == run)
end

function T.test_tracker_forever_dungeon_by_name_and_death_line()
    local ns = setup({ level = 20, data = DATA, instances = { [16919] = { "The Hall of Thanes", { { 1, "Plunder", { 501, 503 } } } } } })
    _G.time = function() return 50 end
    _G.GetInstanceInfo = function() return "The Hall of Thanes", "party", 1, "Normal", 5, 0, false, 9999 end
    assert(ns.Tracker.Enter().zone == 16919)
    ns.Tracker.OnEvent("CHAT_MSG_COMBAT_HOSTILE_DEATH", "Plunder dies.")
    assert(ns.Tracker.Run().kills[1] == 0)
end

-- review round 4
local function inDeadmines() _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end end

function T.test_tracker_loot_ignores_roll_lines_and_uses_client_strings()
    local ns = setup({ level = 20, gear = { [10] = 500 }, data = DATA, instances = INST })
    _G.time = function() return 1000 end
    inDeadmines(); ns.Tracker.OnEvent("PLAYER_ENTERING_WORLD")
    local run = ns.Tracker.Run()
    local link = "|cff1eff00|Hitem:503::::::::20|h[Vest]|h|r"
    ns.Tracker.OnEvent("CHAT_MSG_LOOT", "Bob has selected Need for: " .. link)
    ns.Tracker.OnEvent("CHAT_MSG_LOOT", "Need Roll - 95 for " .. link .. " by Bob")
    ns.Tracker.OnEvent("CHAT_MSG_LOOT", "Bob passed on: " .. link)
    assert(#run.loot == 0, #run.loot)
    ns.Tracker.OnEvent("CHAT_MSG_LOOT", "Bob receives loot: " .. link .. "x2.")
    ns.Tracker.OnEvent("CHAT_MSG_LOOT", "You receive item: " .. link .. ".")
    assert(#run.loot == 2 and run.loot[2].who == "Bob" and run.loot[1].who == "You")
    -- the client's own strings win (here a German-style one with magic characters)
    _G.LOOT_ITEM_SELF = "Ihr erhaltet Beute (neu): %s."
    ns.Tracker.OnEvent("CHAT_MSG_LOOT", "Ihr erhaltet Beute (neu): " .. link .. ".")
    _G.LOOT_ITEM_SELF = nil
    assert(#run.loot == 3 and run.loot[1].who == "You")
end

function T.test_tracker_kills_from_slain_lines()
    local ns = setup({ level = 20, data = DATA, instances = INST })
    _G.time = function() return 50 end
    inDeadmines(); ns.Tracker.OnEvent("PLAYER_ENTERING_WORLD")
    local run = ns.Tracker.Run()
    ns.Tracker.OnEvent("CHAT_MSG_COMBAT_HOSTILE_DEATH", "You have slain Rhahk'Zor!")
    assert(run.kills[644], "SELFKILLOTHER")
    ns.Tracker.OnEvent("CHAT_MSG_COMBAT_HOSTILE_DEATH", "Edwin VanCleef is slain by Bob!")
    assert(run.kills[639], "PARTYKILLOTHER")
end

function T.test_tracker_lists_drops_only_under_next_boss_and_honours_cap()
    local inst = { [1581] = { "The Deadmines", {} } }
    local ids = {}
    for i = 1, 12 do inst[1581][2][i] = { 600 + i, "Boss" .. i, { 700 + i } } end
    local data = {}
    for i = 1, 12 do data[i] = (700 + i) .. ";hands;15;leather;;agi=" .. (5 + i) .. ";The Deadmines - Boss" .. i end
    local ns = setup({ level = 20, data = data, instances = inst })
    _G.time = function() return 50 end
    inDeadmines(); ns.Tracker.OnEvent("PLAYER_ENTERING_WORLD")
    for i = 1, 5 do ns.Tracker.OnEvent("CHAT_MSG_LOOT", "Bob receives loot: |cff1eff00|Hitem:" .. (800 + i) .. "::::::::20|h[x]|h|r.") end
    local lines = ns.Tracker.Lines()
    assert(#lines <= 22, #lines)
    assert(lines[3][1] == "Loot", lines[3][1])
    local at, later
    for i, l in ipairs(lines) do
        if l[1] == "> Boss1" then at = i end
        if l[1]:find("Boss2", 1, true) then later = l[1] end
    end
    assert(at and lines[at + 1][1]:find("^      "), "next boss lists its drop")
    assert(later == "   Boss2  1 upgrade", tostring(later))
    for i, l in ipairs(lines) do assert(not (i > at + 1 and l[1]:find("^      ")), "later bosses list no drops: " .. l[1]) end
end

function T.test_tracker_clock_stops_at_last_boss_and_no_stale_run_outside()
    local ns = setup({ level = 20, data = DATA, instances = INST })
    local t = 1000
    _G.time = function() return t end
    inDeadmines(); ns.Tracker.OnEvent("PLAYER_ENTERING_WORLD")
    local run = ns.Tracker.Run()
    t = 1100; ns.Tracker.OnEvent("BOSS_KILL", 1, "Rhahk'Zor")
    t = 1200; ns.Tracker.OnEvent("BOSS_KILL", 1, "Edwin VanCleef")
    assert(run.finished == 1200)
    t = 5000
    assert(ns.Tracker.Lines()[1][1]:find("The Deadmines  3:20  2/2", 1, true), ns.Tracker.Lines()[1][1])
    -- leaving: no run shown, the last one summarised; resuming refreshes run.last
    _G.GetInstanceInfo = function() return "Elwynn", "none" end
    ns.Tracker.OnEvent("ZONE_CHANGED_NEW_AREA")
    assert(ns.Tracker.Run() == nil)
    local lines = ns.Tracker.Lines()
    assert(lines[1][1] == "No active run" and lines[2][1] == "Last run: The Deadmines  3:20  2/2", lines[2] and lines[2][1])
    local oldPrint = print; _G.print = function() end
    ns.Tracker.Toggle(); _G.print = oldPrint
    assert(ns.Tracker.frame.shown)
    t = 5100; inDeadmines(); ns.Tracker.OnEvent("PLAYER_ENTERING_WORLD")
    assert(ns.Tracker.Run() == run and run.last == 5100)
end

---------------------------------------------------------------- 3. tooltip
function T.test_gear_value_and_bis_tooltip_lines()
    local ns = setup({ level = 20, gear = { [10] = 500, [1] = 502 }, data = DATA })
    local hooks, added = {}, {}
    local tip = { HookScript = function(_, ev, fn) hooks[ev] = fn end, AddLine = function(_, l) added[#added + 1] = l end,
        GetItem = function() return "x", "|Hitem:501:0:0:0:0:0:0:0:20|h[x]|h" end }
    _G.GameTooltip = tip
    ns.HookTooltip()
    assert(ns.ImportPlan(pack(ns, plan({ set = { ["10"] = 501 } }))))
    hooks.OnTooltipSetItem(tip)
    local all = table.concat(added, "\n")
    -- hands agi 5 -> 9 with melee weights (agi 1): +4 of a total 5 (hands) + 0 (cloth head) = +80% gear value
    assert(all:find("TorporSim: Gear value +80.0% (Enhancement)", 1, true), all)
    assert(all:find("TorporSim: BiS for Enhancement (Sim BiS)", 1, true), all)
    assert(ns.Level.ValueLine(500) == nil) -- the worn item changes nothing
    TorporSimDB.ui = { tip = "off" }
    assert(ns.Level.ValueLine(501) == nil and ns.BiS.TooltipLine(501) == nil)
    _G.GameTooltip = nil
end

function T.test_bis_bank_label_and_tooltip_only_upgrades()
    local ns = setup({ level = 20, gear = { [10] = 500 }, data = DATA })
    _G.TorporSimDB = { bank = { ["Torpor-Realm"] = { at = 1, items = { { id = 502, count = 1, loc = "bank" } } } } }
    assert(ns.ImportPlan(pack(ns, plan({ set = { ["1"] = 502, ["10"] = 501 } }))))
    local rows = ns.BiS.Progress(ns.BiS.Lists()[1])
    local by = {}
    for _, r in ipairs(rows) do by[r.id] = r.owned end
    assert(by[502] == "bank" and by[501] == nil, tostring(by[502]))
    -- 501 is an upgrade (+agi), 502 (cloth head, no weight) is not
    assert(ns.BiS.TooltipLine(502) and ns.BiS.TooltipLine(501))
    TorporSimDB.ui = { tip = "upgrades" }
    assert(ns.BiS.TooltipLine(501) and not ns.BiS.TooltipLine(502))
end

---------------------------------------------------------------- 4. BiS
function T.test_bis_progress_and_phase_lists()
    local ns = setup({ level = 60, gear = { [1] = 701 } })
    Mock.with_bags({ "|Hitem:702:0|h[b]|h" })
    local set = {}
    for i, s in ipairs({ 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 18 }) do set[tostring(s)] = 700 + i end
    assert(ns.ImportPlan(pack(ns, plan({ set = set, bis = { { n = "Pre-BiS", s = { ["1"] = 801 } }, { n = "Phase 1", s = set } } }))))
    local lists = ns.BiS.Lists()
    assert(#lists == 3 and lists[1].name == "Sim BiS" and lists[2].name == "Pre-BiS" and lists[3].spec == "Enhancement")
    local rows, have, total = ns.BiS.Progress(lists[1])
    assert(total == 16 and have == 2, have .. "/" .. total)
    assert(rows[1].owned == "equipped" and rows[2].owned == "bags" and rows[3].owned == nil)
    -- a second spec's plan joins the list; the first is kept
    assert(ns.ImportPlan(pack(ns, plan({ meta = { char = "Alt-Realm", spec = "Holy", at = "x" }, set = { ["1"] = 901 } }))))
    lists = ns.BiS.Lists()
    assert(lists[1].spec == "Holy" and #lists == 4, #lists)
    -- the tab renders "x/16"
    ns.UI.Open("bis")
    assert(TorporSimDB.ui.tab == "bis")
end

---------------------------------------------------------------- 5. talents, characters, planner
function T.test_talent_diff_and_paste()
    local ns = setup()
    assert(ns.ImportPlan(pack(ns, plan({ talents = "0530031-0530" }))))
    local rec, from = ns.Talents.Recommended()
    assert(rec == "0530031-0530" and from == "plan")
    local d = ns.Talents.Diff("0530031-0520", rec)
    assert(#d == 1 and d[1].tree == 2 and d[1].index == 3 and d[1].have == 2 and d[1].want == 3)
    assert(not ns.Talents.SetRecommended("abc") and ns.Talents.SetRecommended(" 5-5-5 "))
    rec, from = ns.Talents.Recommended(); assert(rec == "5-5-5" and from == "imported")
    assert(ns.Talents.PointsText("0530031-0530-05") == "12/8/5")
    ns.UI.Open("talents"); assert(TorporSimDB.ui.tab == "talents")
    -- a plan with a bad talent string keeps the rest
    assert(ns.ImportPlan(pack(ns, plan({ talents = "x|y" }))) and TorporSimDB.plan.talents == nil)
end

function T.test_characters_overview_and_export_time()
    local ns = setup()
    _G.time = function() return 100000 end
    _G.GetAverageItemLevel = function() return 57.25, 55.04 end
    TorporSimDB = { chars = { ["Alt-Realm"] = { name = "Alt", level = 70, class = "mage", export = 100000 - 3 * 86400 } } }
    ns.UI.Slash("export") -- export marks the time
    local me = TorporSimDB.chars["Torpor-Realm"]
    assert(me.level == 60 and me.class == "shaman" and me.ilvl == 55 and me.export == 100000 and me.spec == "Enhancement", tostring(me.ilvl))
    local rows = ns.Chars.Rows()
    assert(rows[1].key == "Alt-Realm" and rows[2].key == "Torpor-Realm")
    assert(ns.Chars.Ago(rows[1].e.export) == "3 d ago" and ns.Chars.Ago(nil) == "never")
    ns.Chars.Forget("Torpor-Realm"); assert(TorporSimDB.chars["Torpor-Realm"]) -- never yourself
    _G.GetAverageItemLevel = nil
end

function T.test_gear_planner_expanded_slot_set_marker()
    local ns = setup({ level = 20, gear = { [10] = 500 }, data = { "500;hands;10;leather;;agi=5;Quest: Old",
        "601;hands;15;leather;;agi=9;Quest: A;77", "602;hands;16;leather;;agi=7;Vendor: B", "603;hands;17;leather;;agi=3;Quest: C" },
        sets = { [77] = "Defias Leather;601,610" } })
    Mock.with_bags({ "|Hitem:610:0|h[b]|h" })
    local list = ns.Level.SlotList(10, 20, 5)
    assert(#list == 2 and list[1].id == 601 and list[2].id == 602, #list) -- 603 is worse than the worn gloves
    local name, n = ns.Level.SetInfo(list[1].set)
    assert(name == "Defias Leather" and n == 1)
    local flat = ns.Level.Flat(ns.Level.Rows(20), 20, { ["10"] = true })
    local cands = 0
    for _, it in ipairs(flat) do if it.kind == "cand" then cands = cands + 1 end end
    assert(cands == 2, cands)
end

---------------------------------------------------------------- review round 3
function T.test_export_sheet_has_ranged_healing_schools_mp5()
    local ns = setup()
    _G.UnitRangedAttackPower = function() return 500, 40, -10 end
    _G.UnitRangedDamage = function() return 2.8, 100, 150, 0, 0, 1 end
    _G.GetRangedCritChance = function() return 7.5 end
    _G.GetSpellBonusHealing = function() return 640 end
    _G.GetItemStats = function(link) if link:find("item:12345", 1, true) then return { ITEM_MOD_POWER_REGEN0_SHORT = 6 } end return {} end
    local t = ns.JsonDecode(ns.BuildExport({}))
    local s = t.sheet
    assert(s.rap == 530 and s.ranged.min == 100 and s.ranged.max == 150 and s.ranged.speed == 2.8 and s.rangedCrit == 7.5)
    assert(s.healing == 640 and s.mp5 == 6 and s.sp == 443)
    assert(s.spellDamage.nature == 443 and s.spellDamage.fire == 100 and s.spellDamage.holy == 100 and s.spellDamage.arcane == 100)
    _G.GetItemStats = nil
    _G.GetManaRegen = function() return 2, 1.5 end
    assert(ns.JsonDecode(ns.BuildExport({})).sheet.mp5 == 7.5)
    _G.UnitRangedAttackPower, _G.UnitRangedDamage, _G.GetRangedCritChance, _G.GetSpellBonusHealing, _G.GetManaRegen = nil, nil, nil, nil, nil
end

function T.test_strings_match_site_decoder_rules()
    local ns = setup()
    local json = '{"a":1}'
    local s = ns.PackString("TSIM-CHAR1", json)
    assert(s == "TSIM-CHAR1:eyJhIjoxfQ==." .. string.format("%08x", ns.crc32(json)), s) -- CRC of the JSON text
    assert(ns.UnpackString(s, { "TSIM-CHAR1" }) == json)
    assert(ns.UnpackString("  " .. s .. "\n", { "TSIM-CHAR1" }) == json) -- only the ends are trimmed
    local spaced = s:gsub("eyJh", "eyJh ")
    assert(ns.UnpackString(spaced, { "TSIM-CHAR1" }) == nil)
    local b = "a-_b"
    assert(ns.UnpackString("TSIM-CHAR1:" .. b .. "." .. string.format("%08x", ns.crc32(b)), { "TSIM-CHAR1" }) == nil) -- url-safe: no
    -- plan strings from the site carry the CRC of the base64 text: still accepted
    local b64 = s:match(":([^.]+)%.")
    assert(ns.UnpackString("TSIM-PLAN1:" .. b64 .. "." .. string.format("%08x", ns.crc32(b64)), { "TSIM-PLAN1" }) == json)
end

function T.test_plans_keyed_by_class_and_old_keys_migrate()
    local ns = setup()
    local pawn = function(c) return '( Pawn: v1: "x": Class=' .. c .. ', Strength=1 )' end
    assert(ns.ImportPlan(pack(ns, plan({ pawn = pawn("Priest"), meta = { char = "A-R", spec = "Holy", at = "x" }, set = { ["1"] = 901 } }))))
    assert(ns.ImportPlan(pack(ns, plan({ pawn = pawn("Paladin"), meta = { char = "B-R", spec = "Holy", at = "x" }, set = { ["1"] = 902 } }))))
    assert(TorporSimDB.plans["priest:Holy"].set["1"] == 901 and TorporSimDB.plans["paladin:Holy"].set["1"] == 902)
    assert(ns.ImportPlan(pack(ns, plan({ set = { ["1"] = 903 } })))) -- no pawn class: the importing class
    assert(TorporSimDB.plans["shaman:Enhancement"].set["1"] == 903)
    -- the BiS tab lists the active plan and your class's plans, not other classes'
    local specs = {}
    for _, l in ipairs(ns.BiS.Lists()) do specs[#specs + 1] = l.spec end
    assert(table.concat(specs, ",") == "Enhancement", table.concat(specs, ","))
    -- old spec-only keys: your class (or the pawn's) on load
    TorporSimDB.plans = { Enhancement = { meta = { spec = "Enhancement" }, set = { ["1"] = 5 } },
        Fire = { meta = { spec = "Fire" }, pawn = pawn("Mage"), set = { ["1"] = 6 } } }
    ns.Migrate()
    assert(TorporSimDB.plans["shaman:Enhancement"] and TorporSimDB.plans["mage:Fire"] and not TorporSimDB.plans.Enhancement and not TorporSimDB.plans.Fire)
end

function T.test_plan_talent_digits_only_0_to_5()
    local ns = setup()
    assert(ns.ImportPlan(pack(ns, plan({ talents = "0530031-0560" }))) and TorporSimDB.plan.talents == nil)
    assert(ns.ImportPlan(pack(ns, plan({ talents = "0530031-0550" }))) and TorporSimDB.plan.talents == "0530031-0550")
end

function T.test_spec_name_cached_with_weights_cache()
    local ns = setup()
    assert(ns.ImportPlan(pack(ns, plan({ pawn = '( Pawn: v1: "x": Class=Shaman, Strength=1 )' }))))
    assert(ns.Level.SpecName() == "Enhancement")
    TorporSimDB.plan.meta.spec = "Elemental"
    assert(ns.Level.SpecName() == "Enhancement", "cached")
    ns.Level.Invalidate()
    assert(ns.Level.SpecName() == "Elemental")
end

function T.test_bag_burst_is_coalesced_and_flat_scans_candidates_once()
    local ns = setup({ level = 30, gear = { [1] = 200 }, data = { "200;head;20;cloth;;int=5;Quest: A", "201;head;25;leather;;agi=30;Quest: B" } })
    local timers, fired = {}, 0
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    ns.On("OWNED", function() fired = fired + 1 end)
    for _ = 1, 4 do ns.frame.scripts.OnEvent(ns.frame, "BAG_UPDATE_DELAYED") end
    assert(fired == 0 and #timers == 1, fired .. "/" .. #timers)
    timers[1]()
    assert(fired == 1)
    -- bank open: a burst of bag events scans the bank once
    local lvf
    for _, f in ipairs(frames) do if f.evset.BANKFRAME_OPENED and not lvf then lvf = f end end -- Level.lua's (Chars.lua also watches the bank)
    local scans = 0
    local orig = ns.ScanContainers
    ns.ScanContainers = function(...) scans = scans + 1; return orig(...) end
    timers = {}
    lvf.scripts.OnEvent(lvf, "BANKFRAME_OPENED"); local base = scans
    for _ = 1, 4 do lvf.scripts.OnEvent(lvf, "BAG_UPDATE_DELAYED") end
    assert(scans == base and #timers == 1, scans .. "/" .. #timers)
    timers[1](); assert(scans == base + 1)
    -- Flat: one Candidates call for any number of expanded slots
    local rows, n, orig2 = ns.Level.Rows(30), 0, ns.Level.Candidates
    ns.Level.Candidates = function(...) n = n + 1; return orig2(...) end
    ns.Level.Flat(rows, 30, { ["1"] = true, ["2"] = true, ["3"] = true })
    ns.Level.Candidates = orig2
    assert(n == 1, n)
    _G.C_Timer = nil
end

function T.test_owned_event_drops_level_cache_before_ui_refresh()
    local src, ns
    ns = setup({ level = 30, gear = { [1] = 200 }, data = { "200;head;20;cloth;;int=5;Quest: A", "201;head;25;leather;;agi=30;Quest: B" },
        before = function(n) n.On("OWNED", function() src = n.Level.Rows(30)[1].best.src end) end })
    assert(ns.frame, "caches only live with an event frame")
    assert(ns.Level.Rows(30)[1].best.src == "Quest: B")
    Mock.with_bags({ "|Hitem:201:0|h[b]|h" })
    ns.frame.scripts.OnEvent(ns.frame, "BAG_UPDATE_DELAYED")
    assert(src == "In your bags", tostring(src)) -- the early subscriber already sees the new bag item
end

function T.test_raid_inspect_retries_uncached_items_and_keeps_inspect_frame()
    local ns = setup()
    _G.UnitName = function(u) return u == "party1" and "Bob" or "Torpor" end
    _G.GetNumGroupMembers = function() return 2 end
    _G.IsInRaid = function() return false end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.UnitIsConnected = function() return true end
    _G.CheckInteractDistance = function() return true end
    _G.CanInspect = function() return true end
    _G.UnitGUID = function(u) return "G-" .. u end
    _G.NotifyInspect = function() end
    local cleared, timers, printed = 0, {}, {}
    _G.ClearInspectPlayer = function() cleared = cleared + 1 end
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    _G.GetInventoryItemID = function(_, slot) if slot == 1 or slot == 16 or slot == 5 then return 1 end end -- chest not cached yet
    local oldPrint = print; _G.print = function(s) printed[#printed + 1] = s end
    _G.InspectFrame = newFrame(); _G.InspectFrame.shown = true
    ns.Raid.Start()
    ns.Raid.OnInspectReady("G-party1")
    local waiting = ns.Raid.Running().pending and #ns.Raid.Running().members == 1
    table.remove(timers, 1) -- the inspect timeout (stale now)
    local retry = table.remove(timers, 1)
    if retry then retry() end
    _G.print = oldPrint
    assert(waiting, "waits and reads again")
    assert(#ns.Raid.Running().members == 2 and not ns.Raid.Running().pending)
    assert(cleared == 0, "the open InspectFrame keeps its data")
    assert(table.concat(printed, "\n"):find("1/1 Bob (2 of 3 items, the rest did not load)", 1, true), table.concat(printed, "\n"))
    _G.InspectFrame, _G.GetInventoryItemID = nil, nil
end

-- the static item tables: Data.lua, plus TorporSim_Data/*.lua when they live in the Load-on-Demand addon
local function dataText()
    local t = {}
    for _, p in ipairs({ Mock.addon_dir .. "/Data.lua", Mock.addon_dir .. "/../TorporSim_Data/Items.lua", Mock.addon_dir .. "/../TorporSim_Data/Inst.lua" }) do
        local f = io.open(p, "rb"); if f then t[#t + 1] = f:read("*a"); f:close() end
    end
    return table.concat(t, "\n")
end
function T.test_data_has_no_atlasloot_chances()
    local s = dataText()
    assert(not s:find("%d%%%)"), "drop chance % in Data.lua")
    assert(not s:find("AtlasLoot", 1, true))
    local ns = setup()
    assert(ns.Instances[1581][1] == "The Deadmines" and #ns.Instances[1581][2] >= 5)
end

-- OneForAll data (tools/addon-data.mjs): a quest reward without a level requirement gets its quest's min level, not ilvl - 5
function T.test_quest_reward_gets_quest_level_from_oneforall()
    local ns = setup({ level = 14 })
    local rec = ns.Level.DB("shaman")[2041] -- Tunic of Westfall (ilvl 24, no requirement): The Defias Brotherhood, min 14, level 22
    assert(rec and rec.lvl == 14 and not rec.est, rec and rec.lvl)
    assert(rec.src == "Quest: The Defias Brotherhood (lvl 22)", rec.src)
    local s = dataText()
    assert(s:find("Data derived from OneForAll by Smoergi (GPL-3.0-or-later), modified", 1, true), "the OneForAll credit stays with the data")
    local staff = ns.Level.DB("shaman")[3738] -- Brewing Rod: no quest known, "~20" in Data.lua (an estimate)
    assert(staff and staff.est and staff.lvl == 20, staff and staff.lvl)
end

-- the tracker lists bosses in OneForAll's encounter order, not by item level
function T.test_tracker_boss_order_follows_encounter_order()
    local ns = setup()
    local names = {}
    for i, b in ipairs(ns.Tracker.Bosses(1581)) do names[i] = b.name end
    assert(table.concat(names, ",", 1, 8) == "Rhahk'Zor,Miner Johnson,Sneed's Shredder,Sneed,Gilnid,Mr. Smite,Captain Greenskin,Edwin VanCleef",
        table.concat(names, ","))
    assert(ns.Instances[16919][2][1][2] == "Faldrim Anvilmar" and ns.Instances[16919][2][4][2] == "Durgen Dirgehammer")
end

return T
