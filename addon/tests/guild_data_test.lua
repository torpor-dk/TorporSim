-- GuildData.lua + GuildTabs.lua: TorporSim_Guild absent/installed/loaded, page gating, challenge progress maths (the site's rules over killTotals),
-- EU reset and Danish month maths, tooltip/quest/lore line formats, size caps. Fake data tables only: no real pack text. The producer of the data
-- (tools/build-guild-addon.mjs) is covered by tests/build-guild-addon.test.js; SUPERLITE_REAL=1 loads the built addon from TORPOR_GUILD_DIR instead of the fake.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local combat

local function fake()
    return {
        meta = { build = "2026-12-07", ver = 1, nights = { "Sun", "Mon" } },
        inst = {
            { n = "Hall of Thanes", lv = "13-20", loc = "Ironforge", d = "A fake crypt.", b = { { n = "Magmatus", lv = 16, l = { { id = 270230, n = "Kindlegem Girdle", s = "Waist", p = 12, w = 40 }, { id = 270231, n = "Flamefist Grips", s = "Hands" } } } },
                q = { { id = 96395, n = "An Ancient Grudge", lv = 15, npc = "Ghostly Attendant", o = "Put the spirit to rest." } } },
            { n = "Deadmines", lv = "17-24", loc = "Westfall", d = "Fake mines.", b = { { n = "Edwin VanCleef", lv = 20, l = {} } }, q = {} },
        },
        ri = { ["Hall of Thanes"] = { b = { "Faldrim", "Magmatus" } }, ["Onyxia's Lair"] = { raid = 1, b = { "Onyxia" } }, ["Deadmines"] = { b = { "Edwin VanCleef" } } },
        drops = { [117] = { { s = "Fake Boar", p = 12.4, w = 40 }, { s = "Fake Chest", p = 3, w = 9 } }, [118] = { { s = "Solo", p = 100, w = 3 } } },
        chains = { ony = { n = "Onyxia chain", item = "Fake Amulet", s = { { q = 4182, n = "Dragonkin", t = "Kill fake dragonkin", z = "Burning Steppes" }, { q = 4183, n = "Masters", t = "Take the report to Solomon" }, { q = 4184, n = "Plea", t = "Last stop" } } } },
        qchain = { [4182] = { "ony", 1 }, [4183] = { "ony", 2 }, [4184] = { "ony", 3 } },
        qstart = { [96395] = { "Hall of Thanes", "Ghostly Attendant" } },
        qgist = { [4183] = "A gist of the quest text." },
        lore = { zones = { ["Elwynn Forest"] = "A fake intro." }, bosses = { Magmatus = "A fake boss story." } },
        talents = { best = { SHAMAN = { { t = 0, n = "Elemental", str = "A-B-C", pts = { 31, 20, 0 }, m = 100 }, { t = 1, n = "Enhancement", str = "X-Y-Z", pts = { 12, 34, 5 }, m = 200 } } },
            pop = { SHAMAN = { Enhancement = { { n = "Popular build #1", pts = { 12, 34, 5 }, code = "shaman/60/x", sum = "fake summary", f = 10, o = { "Convection", 3, "Flurry", 1 } } }, Elemental = { { n = "Pop E", pts = { 31, 20, 0 }, code = "c", sum = "s", f = 10, o = { "Convection", 5 } } } } } },
        route = { { id = "speedrun-1-6-fake", n = "1-6 Fake", lo = 1, hi = 6, k = "speedrun", s = { "Accept: One (A)", "Do: Two", "Turn in: One (A)" } },
            { id = "speedrun-1-6-nightelf-only", n = "1-6 NE", lo = 1, hi = 6, k = "speedrun", s = { "Do: ne" } },
            { id = "speedrun-6-11-x-not-dwarf", n = "6-11 not dwarf", lo = 6, hi = 11, k = "speedrun", s = { "Do: nd" } } },
        chal = { pool = { a = { n = "Boss Snack", d = "Kill 3 bosses.", t = "Quick", r = { type = "bosses", n = 3 } }, b = { n = "Fifty", d = "50 HK.", t = "Quick", r = { type = "hk", n = 50 } },
                c = { n = "Magmatus x1", d = "Kill Magmatus.", t = "Steady", r = { type = "boss", name = "Magmatus", n = 1 } } }, week = { [362] = { "a", "b", "c" } }, month = { [24323] = { "a" } } },
        ach = { { id = "lvl30", n = "Thirty", d = "Reach 30.", c = "Level", p = 10, r = { type = "level", n = 30 } }, { id = "mag", n = "Magmatus", d = "Kill him 3 times.", c = "Boss", p = 5, r = { type = "bossKills", boss = "Magmatus", n = 3 } },
            { id = "hk", n = "HK", d = "100 HK", c = "PvP", p = 5, r = { type = "hk", n = 100 } } },
    }
end
local function real()
    local dir = os.getenv("TORPOR_GUILD_DIR") or ((os.getenv("HOME") or "") .. "/.cache/claude-tmp/torporsim-guild/TorporSim_Guild")
    _G.TorporSimGuildData = nil
    for _, f in ipairs({ "Meta", "Inst", "Drops", "Chains", "Talents", "Route", "Lore", "Challenges" }) do assert(loadfile(dir .. "/" .. f .. ".lua"))() end
    return _G.TorporSimGuildData
end

-- ns with GuildData loaded; data = nil leaves TorporSim_Guild absent
local function setup(data, opts)
    opts = opts or {}
    Mock.reset({ level = opts.level })
    combat = false
    _G.InCombatLockdown = function() return combat end
    _G.TorporSimGuildData = nil
    _G.C_AddOns = nil
    _G.GetAddOnInfo = nil
    if data then
        _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = data; return true end }
    end
    _G.UnitLevel = function() return opts.level or 25 end
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.UnitRace = function() return "Dwarf", "Dwarf" end
    _G.IsInInstance = function() return false end
    _G.GetRealZoneText = function() return opts.zone or "Elwynn Forest" end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local files = { "Json", "Settings", "GuildData" }
    local ns = Mock.load((unpack or table.unpack)(files))
    return ns, ns.GD
end
local function swap(f) if os.getenv("SUPERLITE_REAL") == "1" then return real() end return f() end

function T.test_absent_every_page_says_install_and_nothing_else()
    local _, GD = setup(nil)
    assert(GD.Data() == nil and GD.Installed() == false)
    for _, k in ipairs({ "dungeons", "talents", "level", "challenges", "achievements", "calendar" }) do
        local m = GD.Model(k)
        assert(m.msg == "Install TorporSim_Guild from aggro.torpor.dk (guild members)", k)
        assert(#m.rows == 0 and not m.head, k)
    end
    assert(GD.DropLine(117) == nil and GD.QuestLines(4182) == nil and GD.Lore("Elwynn Forest") == nil)
    assert(GD.ZoneToast("Elwynn Forest") == false)
end

function T.test_installed_loads_on_demand_never_in_combat()
    local _, GD = setup(swap(fake)) -- SUPERLITE_REAL=1: the data is the built TorporSim_Guild
    _G.TorporSimGuildData = nil
    combat = true
    assert(GD.Data() == nil, "no loading in combat")
    combat = false
    assert(GD.Installed() == true)
    local d = GD.Data()
    assert(d and d.meta.build, "loaded after combat")
    assert(GD.Meta().build == d.meta.build)
end

function T.test_installed_via_getaddoninfo_reason_missing()
    local _, GD = setup(nil)
    _G.GetAddOnInfo = function() return "TorporSim_Guild", "t", "n", false, "MISSING" end
    assert(GD.Installed() == false)
    _G.GetAddOnInfo = function() return "TorporSim_Guild", "t", "n", true, nil end
    assert(GD.Installed() == true)
end

function T.test_dungeon_rows_expand_with_loot_rates_and_quest_starts()
    local _, GD = setup(fake(), { level = 15 })
    local m = GD.Model("dungeons")
    assert(m.count == 2 and #m.rows == 2)
    assert(m.rows[1].key == "Hall of Thanes" and m.rows[1].hot, "instance for my level first")
    GD.state.exp["Hall of Thanes"] = true
    m = GD.Model("dungeons")
    local kinds = {}
    for _, r in ipairs(m.rows) do kinds[#kinds + 1] = r.k end
    assert(table.concat(kinds, ",") == "inst,boss,loot,loot,quest,inst", table.concat(kinds, ","))
    assert(m.rows[3].val == "12%" and m.rows[3].itemId == 270230 and m.rows[4].val == "", "drop rate on the loot row")
    assert(m.rows[2].tip[2] == "A fake boss story.")
    assert(m.rows[5].sub == "Start: Ghostly Attendant")
end

function T.test_talents_sim_first_then_popular_with_point_order()
    local _, GD = setup(fake())
    local m = GD.Model("talents")
    assert(m.rows[1].k == "sec" and m.rows[1].name:find("Sim best"), "sim best first")
    assert(m.rows[2].name == "Elemental" and m.rows[2].val == "31/20/0")
    local pop
    for i, r in ipairs(m.rows) do if r.k == "sec" and r.name:find("Popular build %(Talents Forever%)") then pop = i end end
    assert(pop and pop > 3, "popular build after the sim rows")
    assert(m.rows[pop].name:find("Elemental"), "defaults to the first sim tree: " .. m.rows[pop].name)
    m.btns[1][2]() -- Next spec
    m = GD.Model("talents")
    local found
    for _, r in ipairs(m.rows) do if r.k == "step" and r.name == "Convection x3" and r.val == "lvl 10-12" then found = true end end
    assert(found, "point order runs with levels")
end

function T.test_levelling_route_for_level_and_race()
    local _, GD = setup(fake(), { level = 3 })
    local m = GD.Model("level")
    assert(m.head:find("1-6 Fake", 1, true) and #m.rows == 3 and m.rows[1].sub == "Accept" and m.rows[1].name == "One (A)", m.head)
    assert(GD.SectionFits("speedrun-1-6-nightelf-only", "Dwarf", "SHAMAN") == false)
    assert(GD.SectionFits("speedrun-1-6-nightelf-only", "NightElf", "DRUID") == true)
    assert(GD.SectionFits("speedrun-6-11-x-not-dwarf", "Dwarf", "SHAMAN") == false)
    assert(GD.SectionFits("dungeon-11-13-loch-modan-hunter", "Dwarf", "HUNTER") == true)
    assert(GD.SectionFits("elwynn-dwarf-gnome-not-hunter", "Dwarf", "HUNTER") == false)
    m.btns[2][2](); -- Next 10: clamps to the last step
    assert(GD.Model("level").rows[1].val == "3")
end

-- week/month numbers and resets must equal the site's (server/challenges.js weekNo/monthOf), checked against values computed by it
function T.test_reset_and_period_maths_match_the_site()
    local _, GD = setup(nil)
    local cases = { -- t, weekNo, next reset, monthNo, month end
        { 1796644800, 361, 1796799600, 24323, 1798758000 }, { 1796799600, 362, 1797404400, 24323, 1798758000 }, { 1796799599, 361, 1796799600, 24323, 1798758000 },
        { 1774744200, 325, 1775026800, 24314, 1774994400 }, { 1792889999, 355, 1793170800, 24321, 1793487600 }, { 1798759800, 365, 1799218800, 24324, 1801436400 },
        { 1796081400, 360, 1796194800, 24323, 1798758000 } }
    for _, c in ipairs(cases) do
        assert(GD.WeekNo(c[1]) == c[2], "weekNo " .. c[1])
        assert(GD.NextReset(c[1]) == c[3], "reset " .. c[1])
        assert(GD.MonthNo(c[1]) == c[4], "monthNo " .. c[1])
        assert(GD.MonthEnd(c[1]) == c[5], "monthEnd " .. c[1] .. " got " .. GD.MonthEnd(c[1]))
    end
    assert(GD.Dur(2 * 86400 + 5 * 3600) == "2d 5h" and GD.Dur(3 * 3600 + 120) == "3h 2m" and GD.Dur(10) == "1m")
end

function T.test_raid_nights_and_calendar_page()
    local _, GD = setup(fake())
    local t = 1796644800 -- Monday 2026-12-07 12:00 UTC
    local n = GD.NextNights({ "Sun", "Mon" }, t, 3)
    assert(#n == 3 and n[1].t == t, "today is a raid night (Monday), then Sunday, then Monday")
    local m = GD.CalendarModel(fake(), t, { { title = "Winter Veil", kind = "holiday", start = t + 86400 }, { title = "Far", kind = "holiday", start = t + 90 * 86400 } })
    assert(m.rows[1].name == "EU raid reset" and m.rows[1].val == "in 1d 19h", m.rows[1].val)
    local titles = {}
    for _, r in ipairs(m.rows) do titles[#titles + 1] = r.name end
    local s = table.concat(titles, "|")
    assert(s:find("Winter Veil", 1, true) and not s:find("Far", 1, true), s)
end

-- the kill-counter maths of server/challenges.js: bosses, per-boss, full clears, deltas against the period baseline
function T.test_challenge_progress_counts_from_killtotals()
    local d = fake()
    local _, GD = setup(d)
    local base = GD.Counters({ { zone = "Hall of Thanes", name = "Faldrim", n = 1 } }, 20, d.ri)
    local cur = GD.Counters({ { zone = "Hall of Thanes", name = "Faldrim", n = 3 }, { zone = "Hall of Thanes", name = "Magmatus", n = 2 }, { zone = "Onyxia's Lair", name = "Onyxia", n = 1 } }, 22, d.ri)
    assert(cur.bosses == 6 and cur.dungeonBosses == 5 and cur.raidBosses == 1 and cur.kills["Hall of Thanes"] == 2 and cur.bossKills.magmatus == 2)
    local h, need = GD.Have({ type = "bosses", n = 3 }, cur, base, d.ri); assert(h == 5 and need == 3)
    h = GD.Have({ type = "boss", name = "Magmatus", n = 1 }, cur, base, d.ri); assert(h == 2)
    h = GD.Have({ type = "instance", name = "Hall of Thanes", n = 1 }, cur, base, d.ri); assert(h == 2, "full clears (least-killed boss: 2, baseline 0): " .. tostring(h))
    h = GD.Have({ type = "dungeons", n = 1 }, cur, base, d.ri); assert(h == 2)
    h = GD.Have({ type = "raidClears", n = 1 }, cur, base, d.ri); assert(h == 1)
    h = GD.Have({ type = "level", n = 1 }, cur, base, d.ri); assert(h == 2)
    h = GD.Have({ type = "bossSet", names = { "Faldrim", "Magmatus" }, n = 1 }, cur, base, d.ri); assert(h == 2, "min over the set (3-1, 2-0): " .. tostring(h))
    assert(GD.Have({ type = "hk", n = 50 }, cur, base, d.ri) == nil, "not countable in game: the site shows it")
end

function T.test_challenge_page_progress_or_site_sync()
    local d = fake()
    local _, GD = setup(d, { level = 25 })
    local t = 1796644800
    _G.TorporSim.Log = { KillTotals = function() return { { zone = "Hall of Thanes", name = "Magmatus", n = 4 } } end }
    local cur = GD.Counters(GD.Ents(), 25, d.ri)
    local base = { week = { no = 362 - 1, lvl = 25, e = {} } }
    local m = GD.ChallengeModel(d, "week", t + 2 * 86400 + 7 * 3600, cur, base) -- t = the new week: no 362, baseline is of last week -> not counted
    local vals = {}
    for _, r in ipairs(m.rows) do if r.k == "chal" then vals[r.name] = r.val end end
    assert(vals["Boss Snack"] == "site sync", "stale baseline never shows wrong numbers")
    base.week.no = 362
    m = GD.ChallengeModel(d, "week", t + 2 * 86400 + 7 * 3600, cur, base)
    vals = {}
    for _, r in ipairs(m.rows) do if r.k == "chal" then vals[r.name] = r.val end end
    assert(vals["Boss Snack"] == "3/3" and vals["Magmatus x1"] == "1/1" and vals["Fifty"] == "site sync", vals["Boss Snack"] .. "," .. vals["Magmatus x1"] .. "," .. vals["Fifty"])
    assert(m.head:find("This week - resets in 6d", 1, true), m.head)
    m = GD.ChallengeModel(d, "week", 1700000000, cur, base)
    assert(m.head:find("update TorporSim_Guild", 1, true) and #m.rows == 0, "period outside the data")
end

function T.test_baseline_saved_per_period_only_when_installed()
    local d = fake()
    local _, GD = setup(nil)
    GD.EnsureBase(1796799600)
    assert(not _G.TorporSimCharDB.guild or not _G.TorporSimCharDB.guild.base, "nothing stored without TorporSim_Guild")
    local _, GD2 = setup(d)
    _G.TorporSim.Log = { KillTotals = function() return { { zone = "Hall of Thanes", name = "Magmatus", n = 4 } } end }
    GD2.EnsureBase(1796799600)
    local b = _G.TorporSimCharDB.guild.base
    assert(b.week.no == 362 and b.month.no == 24323 and b.week.e[1].n == 4 and b.week.lvl == 25)
    _G.TorporSim.Log = { KillTotals = function() return { { zone = "Hall of Thanes", name = "Magmatus", n = 9 } } end }
    GD2.EnsureBase(1796799600 + 3600)
    assert(b.week.e[1].n == 4, "baseline stays for the whole period")
    GD2.EnsureBase(1796799600 + 7 * 86400)
    assert(_G.TorporSimCharDB.guild.base.week.no == 363 and _G.TorporSimCharDB.guild.base.week.e[1].n == 9, "new week: new baseline")
end

function T.test_achievements_next_for_me_closest_first()
    local d = fake()
    local _, GD = setup(d)
    local cur = GD.Counters({ { zone = "Hall of Thanes", name = "Magmatus", n = 2 } }, 25, d.ri)
    local m = GD.AchModel(d, cur)
    assert(m.rows[1].name == "Thirty" and m.rows[1].val == "25/30" and m.rows[2].name == "Magmatus" and m.rows[2].val == "2/3")
    assert(m.rows[3].k == "sec" and m.rows[3].name:find("1 more", 1, true), "the rest is tracked on the site")
end

function T.test_tooltip_line_formats()
    local _, GD = setup(fake())
    assert(GD.DropLine(117) == "Drop: 12% from Fake Boar (n=40), 3% from Fake Chest", GD.DropLine(117))
    assert(GD.DropLine(118) == "Drop: 100% from Solo (n=3)")
    assert(GD.DropLine(999) == nil)
    local q = GD.QuestLines(4183)
    assert(q[1] == "Chain: Onyxia chain, step 2/3" and q[2] == "Starts: Dragonkin (Burning Steppes)" and q[3] == "Next: Plea - Last stop" and q[4] == "A gist of the quest text.", table.concat(q, "|"))
    assert(GD.QuestLines(4184)[3] == "Last step: Fake Amulet")
    assert(GD.QuestLines(96395)[1] == "Dungeon quest: Hall of Thanes, starts with Ghostly Attendant")
    assert(GD.QuestLines(1) == nil)
end

function T.test_item_tooltip_respects_setting_and_adds_one_line()
    local ns, GD = setup(fake())
    local lines = {}
    local tip = { AddLine = function(_, l) lines[#lines + 1] = l end, Show = function() end }
    GD.AddItemLine(tip, 117)
    assert(#lines == 1 and lines[1]:find("Drop: 12%% from Fake Boar"))
    ns.Settings.Set("guildDrops", false)
    GD.AddItemLine(tip, 117)
    assert(#lines == 1, "setting off: no line")
end

function T.test_zone_lore_toast_once_per_zone_and_setting()
    local ns, GD = setup(fake())
    local shown = {}
    ns.Theme.Toast = function(title, text, reduce) shown[#shown + 1] = { title, text, reduce } end
    assert(GD.ZoneToast("Elwynn Forest") == true and shown[1][1] == "Elwynn Forest" and shown[1][2] == "A fake intro.")
    assert(GD.ZoneToast("Elwynn Forest") == false, "once per zone per character")
    assert(GD.ZoneToast("Nowhere") == false, "no lore, no toast")
    ns.Settings.Set("guildLore", false)
    _G.TorporSimCharDB.guild.zones = {}
    assert(GD.ZoneToast("Elwynn Forest") == false and #shown == 1, "toggle off")
end

function T.test_lore_toast_waits_for_combat_and_skips_instances()
    local ns, GD = setup(fake())
    local shown = 0
    ns.Theme.Toast = function() shown = shown + 1 end
    combat = true
    GD.OnEvent("ZONE_CHANGED_NEW_AREA"); assert(shown == 0)
    combat = false
    GD.OnEvent("PLAYER_REGEN_ENABLED"); assert(shown == 1, "shown after combat")
    _G.TorporSimCharDB.guild.zones = {}
    _G.IsInInstance = function() return true end
    GD.OnEvent("ZONE_CHANGED_NEW_AREA"); assert(shown == 1, "never inside instances")
end

function T.test_size_caps_in_models_and_lines()
    local d = fake()
    d.ach = {}
    for i = 1, 200 do d.ach[i] = { id = "a" .. i, n = "A" .. i, d = "d", c = "c", p = 1, r = { type = "level", n = 100 + i } } end
    local _, GD = setup(d)
    local m = GD.AchModel(d, GD.Counters({}, 1, d.ri))
    assert(#m.rows <= 60, "achievement rows capped: " .. #m.rows)
    d.ach = { { id = "x", n = "NoPoints", d = "d", c = "c", r = { type = "level", n = 5 } } }
    assert(#GD.AchModel(d, GD.Counters({}, 1, d.ri)).rows == 1, "achievement without points does not error")
    local long = string.rep("word ", 100)
    d.chains.ony.s[2].t = long
    assert(#GD.QuestLines(4183)[3] <= #"Next: Plea - " + 90, "next-step text trimmed")
    d.lore.zones.Big = long
    local ns = _G.TorporSim
    local text
    ns.Theme.Toast = function(_, t) text = t end
    GD.ZoneToast("Big")
    assert(#text <= 133, "toast text trimmed: " .. #text)
end

-- pages register in the main window and gate on the data
function T.test_tabs_registered_and_counted()
    local ns = setup(fake())
    local added = {}
    ns.UI = { AddTab = function(key, label, build, refresh, count) added[#added + 1] = { key, label, count } end }
    ns.Panels = { NewList = function() end }
    assert(loadfile(Mock.addon_dir .. "/GuildTabs.lua"))("TorporSim", ns)
    local keys = {}
    for _, a in ipairs(added) do keys[#keys + 1] = a[1] end
    assert(table.concat(keys, ",") == "gdungeons,gtalents,glevel,gchallenges,gachievements,gcalendar", table.concat(keys, ","))
    assert(added[1][3]() == "2", "dungeon count in the page list")
    assert(added[2][3]() == nil)
    _G.TorporSimGuildData = nil; ns.GD.loadFailed = false
    _G.C_AddOns = nil
    assert(added[1][3]() == nil, "absent: no count")
end

-- every page builds and refreshes on catch-all fake frames: absent shows the install line only, present fills rows
local function frame()
    local f = { texts = {}, shown = true, scripts = {} }
    return setmetatable(f, { __index = function(t, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetShown" then return function(s, v) s.shown = v end end
        if k:find("^Get") and k:find("Width") or k:find("Height") then return function() return 100 end end
        return function(s, ...) if k:find("^Create") or k:find("^SetPoint$") == nil and k:find("Region") then return frame() end; return s end
    end })
end
function T.test_pages_build_and_refresh_on_fake_frames()
    for _, present in ipairs({ false, true }) do
        local ns = setup(present and fake() or nil, { level = 3 })
        _G.CreateFrame = function() return frame() end
        _G.UIParent = frame()
        _G.time = function() return 1796799600 + 3600 end -- inside the fake data's week
        local lists, builds = {}, {}
        ns.Panels = { NewList = function(parent, name, n, h, makeRow, render)
            local rows = {}
            local l = { shown = nil, rows = rows }
            l.fill = function() return l end
            l.show = function(on) l.shown = on end
            l.update = function(cnt) l.n = cnt; for i = 1, math.min(cnt, 3) do local r = makeRow(parent); render(r, i); rows[i] = r end end
            lists[#lists + 1] = l
            return l
        end }
        ns.UI = { AddTab = function(key, label, build, refresh) builds[#builds + 1] = { key, build, refresh } end }
        local Th = ns.Theme
        Th.Text = function() return frame() end; Th.Button = function() return frame() end; Th.Row = function() local r = frame(); r.icon, r.name, r.sub, r.val, r.bg = frame(), frame(), frame(), frame(), frame(); return r end
        Th.SetColor = function() end; Th.QualityColor = function() return { 1, 1, 1 } end
        assert(loadfile(Mock.addon_dir .. "/GuildTabs.lua"))("TorporSim", ns)
        assert(#builds == 6)
        for _, b in ipairs(builds) do b[2](frame()); b[3]() end
        for _, l in ipairs(lists) do local _ = "list"
            if present then assert(l.shown == true and (l.n or 0) > 0, "rows drawn " .. tostring(l.shown) .. " " .. tostring(l.n) .. " " .. _) else assert(l.shown == false, "absent: list hidden") end
        end
    end
end

---------------------------------------------------------------- 4.15.0 in-game fixes
local function withWhere(ns) -- Zones + Where-next, as in the game (the levelling page uses them above our route)
    for _, f in ipairs({ "Zones", "Where" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
end

-- an Alliance player never sees the instances inside Orgrimmar / Undercity, in the list or the page count
function T.test_horde_only_instances_hidden_for_alliance()
    local data = fake()
    table.insert(data.inst, { n = "Ragefire Chasm", lv = "13-18", loc = "Orgrimmar", d = "Horde", b = {}, q = {} })
    table.insert(data.inst, { n = "Ruins of Lordaeron", lv = "15-22", loc = "Undercity", d = "Horde", b = {}, q = {} })
    local _, GD = setup(data, { level = 15 })
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    local names = {}
    for _, r in ipairs(GD.Model("dungeons").rows) do names[#names + 1] = r.key end
    assert(table.concat(names, ",") == "Hall of Thanes,Ruins of Lordaeron,Deadmines", table.concat(names, ",")) -- Ruins of Lordaeron stays: the Alliance runs it
    assert(#GD.Instances(data, "Alliance") == 3 and #GD.Instances(data, "Horde") == 4)
    _G.UnitFactionGroup = function() return "Horde", "Horde" end
    assert(#GD.Model("dungeons").rows == 4, "a Horde player still sees them")
    _G.UnitFactionGroup = nil
end

-- the first popular build is the player's own spec (the plan's "shaman-enhancement"), the rest sit under "Other specs"
function T.test_talents_own_spec_first_from_the_plan_then_other_specs()
    local _, GD = setup(fake())
    _G.TorporSimDB.plan = { meta = { spec = "shaman-enhancement" } }
    local m = GD.Model("talents")
    assert(m.rows[2].name == "Enhancement", "sim best: own tree first, got " .. m.rows[2].name)
    local pop, other
    for i, r in ipairs(m.rows) do
        if r.k == "sec" and r.name:find("Popular build", 1, true) then pop = i end
        if r.k == "sec" and r.name == "Other specs" then other = i end
    end
    assert(m.rows[pop].name:find("Enhancement", 1, true) and not m.rows[pop].name:find("Elemental", 1, true), m.rows[pop].name)
    assert(m.rows[pop + 1].name == "Popular build #1" and other and other > pop, "own builds, then the others")
    local seen = {}
    for i = other + 1, #m.rows do seen[#seen + 1] = m.rows[i].name end
    assert(table.concat(seen, ","):find("Elemental", 1, true) and table.concat(seen, ","):find("Pop E", 1, true), table.concat(seen, ","))
    -- a plan for another class does not decide: fall back as before
    GD.state.talentSpec = nil
    _G.TorporSimDB.plan = { meta = { spec = "warrior-arms" } }
    assert(GD.Model("talents").rows[2].name == "Elemental")
    -- the summary no longer repeats the points the value column shows
    GD.state.talentSpec = nil
    local d = fake(); d.talents.pop.SHAMAN.Enhancement[1].sum = "12/34/5 (Elemental/Enhancement/Restoration), 67 variants, opened 3981x, saved 117x, as of 2026-12-06 (since a hotfix)."
    _G.TorporSimDB.plan = { meta = { spec = "shaman-enhancement" } }
    local row = GD.TalentModel(d, "SHAMAN").rows
    for _, r in ipairs(row) do if r.name == "Popular build #1" then assert(r.sub == "67 variants, opened 3981x, saved 117x", r.sub); assert(r.tip[2]:find("as of", 1, true)) end end
end

-- above our route (1-21 in the real data): where-next zones plus up to 10 quests, never an empty page
function T.test_levelling_beyond_the_route_lists_zones_and_quests()
    local data = fake()
    local qs = {}
    for i = 1, 14 do qs[#qs + 1] = { 44 - (i % 3), 40, "Quest " .. i, "Giver " .. i, "Do thing " .. i } end
    qs[#qs + 1] = { 45, 50, "Too early", "Nobody", "x" } -- min level above the player
    qs[#qs + 1] = { 30, 20, "Too grey", "Nobody", "x" }
    data.zq = { ["Stranglethorn Vale"] = qs, ["Tanaris"] = qs, ["The Barrens"] = qs }
    local ns, GD = setup(data, { level = 45 })
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    withWhere(ns)
    local m = GD.Model("level")
    assert(m.head == "Our route covers 1-11; for your level:", m.head)
    local zones, quests = {}, 0
    for _, r in ipairs(m.rows) do
        if r.k == "zone" then zones[#zones + 1] = r.name end
        if r.k == "quest" then quests = quests + 1; assert(r.name ~= "Too early" and r.name ~= "Too grey") end
    end
    assert(#zones >= 1 and #zones <= 4, table.concat(zones, ","))
    assert(quests == 10, "up to 10 quests in all: " .. quests)
    assert(not m.btns, "no paging buttons for the zone list")
    -- no quest data (an older TorporSim_Guild): still the zones, and a line saying how to get quests
    data.zq = nil
    local last = GD.Model("level").rows
    assert(last[#last].name:find("Update TorporSim_Guild", 1, true), last[#last].name)
    _G.UnitFactionGroup = nil
end

-- the calendar: short local-time wording (full text in the tooltip) and a line saying where the guild events come from
function T.test_calendar_short_reset_wording_and_guild_events_line()
    local _, GD = setup(fake())
    local t = 1796644800
    local m = GD.CalendarModel(fake(), t, {})
    assert(m.rows[1].sub:find("^%a%a%a %d%d:%d%d local %(07:00 UTC%)$"), m.rows[1].sub)
    assert(#m.rows[1].sub <= 28 and m.rows[1].tip[2]:find("Wednesday 07:00 UTC = ", 1, true))
    local last = m.rows[#m.rows]
    assert(last.k == "sec" and last.name == "Guild events arrive with TorporSync or the next TorporSim_Guild download", last.name)
    -- with site events from the signed updates the line is not needed
    local ns = setup(fake())
    ns.Updates = { CalendarRows = function() return { { k = "sec", name = "Guild events (site)" }, { k = "cal", name = "First raid: Onyxia's Lair (10-man)", sub = "raid", val = "13 Dec" } } end }
    local m2 = ns.GD.CalendarModel(fake(), t, {})
    for _, r in ipairs(m2.rows) do assert(r.name ~= "Guild events arrive with TorporSync or the next TorporSim_Guild download") end
end

-- a cut-off column keeps its full text for the tooltip, and a heading takes the whole row
function T.test_page_rows_get_tooltips_and_headings_use_the_full_row()
    local ns = setup(fake(), { level = 3 })
    _G.CreateFrame = function() return frame() end
    _G.UIParent = frame()
    local made = {}
    local function fs() local o = { width = nil }; o.SetWidth = function(_, w) o.width = w end; o.SetText = function(_, x) o.text = x end
        o.ClearAllPoints = function() end; o.SetPoint = function() end; return o end
    ns.Panels = { NewList = function(parent, _, _, _, makeRow, render)
        local l = { show = function() end }
        l.fill = function() return l end
        l.update = function(cnt) for i = 1, cnt do local r = makeRow(parent); render(r, i); made[i] = r end end
        return l
    end }
    local builds = {}
    ns.UI = { AddTab = function(key, _, build, refresh) builds[key] = { build, refresh } end }
    local Th = ns.Theme
    Th.Text = function() return frame() end; Th.Button = function() return frame() end; Th.SetColor = function() end; Th.QualityColor = function() return { 1, 1, 1 } end
    Th.Row = function() local r = frame(); r.icon, r.bg = frame(), frame(); r.name, r.sub, r.val = fs(), fs(), fs(); r.GetWidth = function() return 560 end; return r end
    assert(loadfile(Mock.addon_dir .. "/GuildTabs.lua"))("TorporSim", ns)
    _G.time = function() return 1796799600 + 3600 end
    builds.gcalendar[1](frame()); builds.gcalendar[2]()
    local reset = made[1]
    assert(reset.tip and reset.tip[2]:find("Wednesday 07:00 UTC", 1, true), "full text on hover")
    local sec
    for _, r in ipairs(made) do if r.spec and r.spec.k == "sec" then sec = r end end
    assert(sec and sec.name.width >= 500, "heading width " .. tostring(sec and sec.name.width))
    assert(made[1].name.width == 210, "a normal row keeps its 210 px name column")
end

-- seam: SUPERLITE_REAL=1 runs every page model over the built addon (the real producer output)
function T.test_every_page_model_runs_on_the_built_data()
    if os.getenv("SUPERLITE_REAL") ~= "1" then return end
    local d = real()
    local _, GD = setup(d, { level = 15 })
    for _, k in ipairs({ "dungeons", "talents", "level", "challenges", "achievements", "calendar" }) do
        local m = GD.Model(k)
        assert(not m.msg and type(m.head) == "string" and #m.rows > 0, k)
    end
    GD.state.exp[d.inst[1].n] = true
    assert(#GD.Model("dungeons").rows > #d.inst)
end

function T.test_settings_toggles_and_api_fallback()
    local ns = setup(nil)
    local S = ns.Settings
    assert(S.Get("guildLore") == true and S.Get("guildDrops") == true and S.Get("guildQuests") == true and S.Get("reduceMotion") == false)
    S.Set("guildLore", false); assert(S.Get("guildLore") == false)
    assert(S.Set("fontScale", 120) == 115 and S.Get("fontScale") == 115 and S.Set("fontScale", 10) == 90)
end

-- every test replaces globals; snapshot _G shallowly and restore it afterwards so later files see a clean environment
for k, f in pairs(T) do
    T[k] = function()
        local snap = {}
        for g, v in pairs(_G) do snap[g] = v end
        local ok, err = pcall(f)
        for g in pairs(_G) do if snap[g] == nil then _G[g] = nil end end
        for g, v in pairs(snap) do _G[g] = v end
        if not ok then error(err, 0) end
    end
end

return T
