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
    local files = { "Json", "Settings", "GuildData", "Journal" }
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
    local function noBands(m) local o = {}; for _, r in ipairs(m.rows) do if not r.bandHead then o[#o + 1] = r end end; m.rows = o; return m end
    local m = GD.Model("dungeons")
    assert(m.rows[1].bandHead and m.rows[1].name == "Levels 10-19 - 2 dungeons" and not m.rows[2].bandHead and not m.rows[3].bandHead, "one level-band heading: " .. tostring(m.rows[1].name))
    m = noBands(m)
    assert(m.count == 2 and #m.rows == 2)
    assert(m.rows[1].key == "Hall of Thanes" and m.rows[1].hot, "instance for my level first")
    GD.state.exp["Hall of Thanes"] = true
    m = noBands(GD.Model("dungeons"))
    local kinds = {}
    for _, r in ipairs(m.rows) do kinds[#kinds + 1] = r.k end
    assert(table.concat(kinds, ",") == "inst,sec,prep,prep,boss,loot,loot,quest,inst", table.concat(kinds, ","))
    assert(m.rows[6].val == "12%" and m.rows[6].itemId == 270230 and m.rows[7].val == "", "drop rate on the loot row")
    assert(m.rows[5].tip[2] == "A fake boss story.")
    assert(m.rows[8].sub == "Pick up: Ghostly Attendant")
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
    GD.state.cal = nil
    local m = GD.CalendarModel(fake(), t, { { title = "Winter Veil", kind = "holiday", start = t + 86400 }, { title = "Far", kind = "holiday", start = t + 90 * 86400 } })
    assert(m.head:find("in 1d 19h", 1, true), m.head)
    local titles = {}
    for _, c in ipairs(m.grid.cells) do for _, it in ipairs(c.items) do titles[#titles + 1] = it.ev.title end end
    local s = table.concat(titles, "|")
    assert(s:find("Winter Veil", 1, true) and s:find("Raid night", 1, true) and not s:find("Far", 1, true), s)
end

-- month grid maths: Monday-first weekday of the 1st, days per month (leap years), always 6x7 cells
function T.test_month_grid_maths()
    local _, GD = setup(fake())
    assert(GD.FirstWeekday(2026, 12) == 2, "Dec 2026 starts on a Tuesday")
    assert(GD.FirstWeekday(2024, 1) == 1 and GD.FirstWeekday(2023, 1) == 7, "Jan 2024 Monday, Jan 2023 Sunday")
    assert(GD.DaysIn(2024, 2) == 29 and GD.DaysIn(2026, 2) == 28 and GD.DaysIn(2000, 2) == 29 and GD.DaysIn(1900, 2) == 28)
    assert(GD.DaysIn(2026, 12) == 31 and GD.DaysIn(2026, 4) == 30)
    local g = GD.MonthGrid(2026, 12)
    assert(#g.cells == 35 and g.rows == 5 and g.title == "December 2026", "no week wholly in January")
    assert(g.cells[1].d == 30 and g.cells[1].m == 11 and not g.cells[1].inMonth, "Mon 30 Nov first")
    assert(g.cells[2].key == 20261201 and g.cells[2].inMonth)
    assert(g.cells[32].key == 20261231 and g.cells[33].key == 20270101 and not g.cells[33].inMonth)
    assert(g.cells[35].key == 20270103)
    local f = GD.MonthGrid(2027, 2) -- 1 Feb 2027 is a Monday, 28 days: exactly 4 rows
    assert(f.cells[1].key == 20270201 and #f.cells == 28 and f.cells[28].key == 20270228)
    local a = GD.MonthGrid(2026, 8) -- 1 Aug 2026 is a Saturday: 6 rows
    assert(a.first == 6 and a.rows == 6 and #a.cells == 42 and a.cells[42].key == 20260906)
    -- navigation: back over the year, forward over the year, "today" selects today
    assert(table.concat({ GD.MonthShift(2026, 1, -1) }, ",") == "2025,12" and table.concat({ GD.MonthShift(2026, 12, 1) }, ",") == "2027,1")
    assert(table.concat({ GD.MonthShift(2026, 5, -17) }, ",") == "2024,12")
    local st = GD.CalNav({ view = "month" }, 0, os.time({ year = 2026, month = 12, day = 8, hour = 9 }))
    assert(st.y == 2026 and st.m == 12 and st.sel == 20261208)
    GD.CalNav(st, 1); assert(st.y == 2027 and st.m == 1 and st.sel == nil)
    GD.CalNav(st, -2); assert(st.y == 2026 and st.m == 11)
end

-- events grouped per local day: a 3-day holiday on each day, sorted by time, today marked, picked day listed below the grid
function T.test_calendar_events_per_day_and_today()
    local ns, GD = setup(fake())
    local function lt(d, h) return os.time({ year = 2026, month = 12, day = d, hour = h or 12 }) end
    local by = GD.ByDay({ { title = "Feast", kind = "holiday", start = lt(13, 10), ["end"] = lt(15, 22) }, { title = "Raid", start = lt(13, 20) },
        { title = "Early", start = lt(13, 8) }, { title = "Midnight end", start = lt(20, 18), ["end"] = lt(21, 0) } })
    assert(#by[20261213] == 3 and by[20261213][1].ev.title == "Early" and by[20261213][2].ev.title == "Feast", "sorted by start")
    assert(by[20261213][2].first and by[20261214][1].ev.title == "Feast" and not by[20261214][1].first and by[20261215] and not by[20261216])
    assert(GD.CalTime(by[20261214][1]) == "until 15 Dec" and GD.CalTime(by[20261213][1]) == "08:00")
    assert(by[20261220] and not by[20261221], "an event ending at midnight stays on its day")
    -- the page model: today gold, the EU reset marker on Wednesdays, the monthly renew on the 1st, site events with kind
    ns.Updates = { SiteEvents = function() return { { title = "First raid: Onyxia's Lair (10-man)", kind = "raid", start = lt(13, 20), desc = "Bring fire resist" },
        { title = "Raids open on Forever", kind = "event", start = lt(9, 19) } } end, CalendarRows = function(_, noEv) assert(noEv); return { { k = "sec", name = "News (site)" } } end }
    GD.state.cal = { view = "month" }
    local t = lt(8, 23)
    local m = GD.CalendarModel(fake(), t, { { title = "Feast of Winter Veil", kind = "holiday", start = lt(16, 10), ["end"] = lt(28, 10) } })
    local cell = {}
    for _, c in ipairs(m.grid.cells) do cell[c.key] = c end
    assert(cell[20261208].today and not cell[20261209].today and m.grid.sel == 20261208)
    local function kinds(c) local k = {}; for _, it in ipairs(c.items) do k[#k + 1] = it.ev.kind end; return table.concat(k, ",") end
    assert(kinds(cell[20261209]):find("reset", 1, true) and kinds(cell[20261216]):find("reset", 1, true), kinds(cell[20261209]))
    assert(kinds(cell[20270101]):find("renew", 1, true) and not kinds(cell[20261202]):find("renew", 1, true))
    assert(kinds(cell[20261209]):find("guild", 1, true) and kinds(cell[20261213]):find("raid", 1, true))
    local function all(c) local k = {}; for _, it in ipairs(c.all) do k[#k + 1] = it.ev.kind end; return table.concat(k, ",") end
    assert(all(cell[20261220]):find("holiday", 1, true) and all(cell[20261228]):find("holiday", 1, true), "Winter Veil on every day (tooltip)")
    assert(not kinds(cell[20261220]):find("holiday", 1, true), "but a week bar, not a chip")
    local w3 = m.grid.weeks[3].segs[1]
    assert(w3 and w3.ev.title == "Feast of Winter Veil" and w3.c0 == 3 and w3.c1 == 7 and w3.head and w3.lane == 1)
    GD.state.cal.sel = 20261213
    m = GD.CalendarModel(fake(), t, {})
    assert(m.rows[1].k == "sec" and m.rows[1].name == "Sunday 13 December 2026", m.rows[1].name)
    local ony
    for _, r in ipairs(m.rows) do if r.name:find("Onyxia", 1, true) then ony = r end end
    assert(ony and ony.val == "20:00" and ony.sub == "Raid - Bring fire resist", ony and ony.sub)
    assert(m.rows[#m.rows].k == "cal" and m.rows[#m.rows].kind, "the day popup holds that day's events only")
    assert(m.site[1].name == "News (site)", "the site's rows go to their own popup")
end

-- multi-day events as week bars: one segment per week row (wraps at Sunday), greedy lanes, cap 3 with the rest counted
function T.test_calendar_week_lanes()
    local _, GD = setup(fake())
    local function lt(d, h) return os.time({ year = 2026, month = 12, day = d, hour = h or 12 }) end
    local g = GD.MonthGrid(2026, 12)
    local function span(title, d0, d1) return { title = title, kind = "holiday", start = lt(d0, 10), ["end"] = lt(d1, 10) } end
    local by = GD.ByDay({ span("Long", 10, 22), span("A", 7, 8), span("B", 9, 9 + 1), span("C", 7, 13), span("D", 7, 9), span("E", 8, 11),
        { title = "One day", start = lt(8, 20) } })
    local w, cnt = GD.WeekLanes(g.cells, by, 3)
    assert(#w == 5 and cnt[by[20261208][#by[20261208]].ev] ~= nil)
    local function seg(wk, title) for _, sg in ipairs(w[wk].segs) do if sg.ev.title == title then return sg end end end
    -- week 2 (7-13 Dec): C (7-13) and D (7-9) and A (7-8) start Monday; longest first
    assert(seg(2, "C").lane == 1 and seg(2, "C").c0 == 1 and seg(2, "C").c1 == 7)
    assert(seg(2, "D").lane == 2 and seg(2, "A").lane == 3)
    assert(seg(2, "B").lane == 3 and seg(2, "B").c0 == 3, "B reuses lane 3 after A ends")
    assert(not seg(2, "E") and w[2].more == 1, "E (Tue-Fri) finds no free lane: +1")
    assert(seg(2, "Long").lane == 2 and seg(2, "Long").c0 == 4 and seg(2, "Long").head, "Long takes lane 2 once D has ended")
    assert(not seg(2, "One day"), "one-day events stay chips")
    local l3, l4 = seg(3, "Long"), seg(4, "Long")
    assert(l3.c0 == 1 and l3.c1 == 7 and not l3.head and l4.c0 == 1 and l4.c1 == 2 and w[4].more == 0, "Long wraps into weeks 3 and 4")
    assert(GD.ShortTitle("Call to Arms: Warsong Gulch") == "CtA: Warsong" and GD.ShortTitle("Feast of Winter Veil") == "Winter Veil"
        and GD.ShortTitle("Darkmoon Faire") == "Darkmoon Faire")
end

-- the default 2-week view: this week + next (Mon-Sun), week steps, range titles, bars wrapping inside the window, "Next up"
function T.test_calendar_two_week_window()
    local ns, GD = setup(fake())
    local function lt(d, h, mo) return os.time({ year = 2026, month = mo or 12, day = d, hour = h or 12 }) end
    local ws = GD.MondayOf(2026, 12, 8)
    assert(ws == GD.MondayOf(2026, 12, 13) and ws + 7 == GD.MondayOf(2026, 12, 14))
    local g = GD.WeekGrid(ws, 2)
    assert(#g.cells == 14 and g.rows == 2 and g.cells[1].key == 20261207 and g.cells[14].key == 20261220 and g.title == "7 - 20 Dec 2026", g.title)
    assert(GD.WeekGrid(ws - 7, 2).title == "30 Nov - 13 Dec 2026", GD.WeekGrid(ws - 7, 2).title)
    assert(GD.WeekGrid(ws + 21, 2).title == "28 Dec 2026 - 10 Jan 2027", GD.WeekGrid(ws + 21, 2).title)
    local st = GD.CalNav({ view = "weeks" }, 0, lt(8, 9))
    assert(st.ws == ws and st.sel == 20261208)
    GD.CalNav(st, 1); assert(st.ws == ws + 7 and st.sel == nil); GD.CalNav(st, -2); assert(st.ws == ws - 7)
    -- Winter Veil 16-28 Dec in the window 14-27 Dec: two segments (Wed-Sun, then Mon-Sun)
    local veil = { title = "Feast of Winter Veil", kind = "holiday", start = lt(16, 10), ["end"] = lt(28, 10) }
    local w = GD.WeekLanes(GD.WeekGrid(ws + 7, 2).cells, GD.ByDay({ veil }), 3)
    assert(#w == 2 and w[1].segs[1].c0 == 3 and w[1].segs[1].c1 == 7 and w[1].segs[1].head)
    assert(w[2].segs[1].c0 == 1 and w[2].segs[1].c1 == 7 and not w[2].segs[1].head and w[2].lanes == 1)
    -- next up: soonest first, resets left out; chip text = time + title
    local up = GD.NextUp({ { title = "EU raid reset", kind = "reset", start = lt(9, 8) }, { title = "Onyxia (10)", kind = "raid", start = lt(13, 19) },
        { title = "Past", start = lt(1) }, { title = "Raids open", kind = "guild", start = lt(9, 19) } }, lt(8, 23), 5)
    assert(#up == 2 and up[1].ev.title == "Raids open" and up[1].left == "in 20h 0m" and up[2].when:find("13 Dec 19:00", 1, true), up[1].left)
    assert(GD.ChipText({ ev = { title = "Onyxia (10)", start = lt(13, 19, 12) + 1800 } }) == "19:30 Onyxia (10)")
    assert(GD.ChipText({ ev = { title = "Raid night", start = lt(13), allDay = true } }) == "Raid night")
    -- the page model: weeks by default, the month grid when the setting says so
    GD.state.cal = nil
    local m = GD.CalendarModel(fake(), lt(8, 23), {})
    assert(m.grid.view == "weeks" and m.grid.rows == 2 and m.grid.cells[1].key == 20261207 and #m.grid.next > 0)
    ns.Settings.Set("calendarMonth", true); GD.state.cal = nil
    m = GD.CalendarModel(fake(), lt(8, 23), {})
    assert(m.grid.view == "month" and m.grid.title == "December 2026")
end

-- challenge cards: tiers in page order (unknown last), open before done, the period's order otherwise; tags per state
function T.test_challenge_grouping_and_done_last()
    local ns, GD = setup(fake())
    local rows = GD.ChalGroup({ { name = "g1", tier = "Guild" }, { name = "s1", tier = "Sweat", done = true }, { name = "q1", tier = "Quick", done = true },
        { name = "q2", tier = "Quick" }, { name = "x", tier = "Seasonal" }, { name = "q3", tier = "Quick" }, { name = "s2", tier = "Sweat" } })
    local names = {}
    for _, r in ipairs(rows) do names[#names + 1] = (r.k == "sec" and "#" or "") .. r.name end
    assert(table.concat(names, ",") == "#Quick,q2,q3,q1,#Sweat,s2,s1,#Guild,g1,#Seasonal,x", table.concat(names, ","))
    assert(rows[1].sub and rows[#rows - 1].sub == nil, "hints for the known tiers")
    assert(GD.ChalIcon({ type = "bgWins" }) == "INV_BannerPVP_01" and GD.ChalIcon({ type = "dungeonBosses" }) == "INV_Misc_Bone_HumanSkull_01"
        and GD.ChalIcon({ type = "instance" }) == "INV_Misc_Bone_HumanSkull_01" and GD.ChalIcon({ type = "exalted" }) == "Spell_Holy_HolyBolt"
        and GD.ChalIcon(nil) == "INV_Misc_QuestionMark")
    ns.UI = nil
    local GT = assert(loadfile(Mock.addon_dir .. "/GuildTabs.lua"))("TorporSim", ns)
    local function st(d) return table.concat({ GT.ChalStatus(d) }, ",") end
    assert(st({ state = "done" }) == "Done,green,gold" and st({ state = "site" }) == "SITE,muted,muted" and st({ state = "active" }) == "ACTIVE,gold,muted")
    assert(GT.ChalCols(546) == 2 and GT.ChalCols(800) == 3)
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
    assert(m.head:find("This week \194\183 resets in 6d", 1, true), m.head)
    assert(m.sum == "2 of 3 done \194\183 1 update from the site", m.sum)
    -- cards: Quick section first with its hint, the open site card before the done ones, progress and icon per card
    assert(m.rows[1].k == "sec" and m.rows[1].name == "Quick" and m.rows[1].sub:find("15-30 minutes", 1, true))
    assert(m.rows[2].name == "Fifty" and m.rows[2].state == "site" and m.rows[2].have == nil and m.rows[2].icon == "Ability_DualWield")
    assert(m.rows[3].name == "Boss Snack" and m.rows[3].done and m.rows[3].have == 3 and m.rows[3].need == 3 and m.rows[3].icon == "INV_Misc_Bone_HumanSkull_01")
    assert(m.rows[4].k == "sec" and m.rows[4].name == "Steady" and m.rows[5].name == "Magmatus x1" and m.rows[5].state == "done")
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

local function achCards(m) local l = {}; for _, r in ipairs(m.rows) do if r.k == "ach" then l[#l + 1] = r end end; return l end
function T.test_achievements_next_for_me_closest_first()
    local d = fake()
    local _, GD = setup(d)
    local cur = GD.Counters({ { zone = "Hall of Thanes", name = "Magmatus", n = 2 } }, 25, d.ri)
    local m = GD.AchModel(d, cur)
    -- category sections (unknown ones A-Z), cards with progress
    assert(m.rows[1].k == "sec" and m.rows[1].name == "Boss" and m.rows[2].name == "Magmatus" and m.rows[2].val == "2/3")
    assert(m.rows[3].k == "sec" and m.rows[3].name == "Level" and m.rows[4].name == "Thirty" and m.rows[4].val == "25/30" and m.rows[4].state == "active")
    assert(#achCards(m) == 2 and m.sum == "0 of 2 earned \194\183 1 more tracked on aggro.torpor.dk", m.sum)
    -- earned ones stay on the page, greyed and last in their section; points count in the summary
    d.ach[#d.ach + 1] = { id = "mag2", n = "Magmatus II", d = "Kill him twice.", c = "Boss", p = 7, r = { type = "bossKills", boss = "Magmatus", n = 2 } }
    m = GD.AchModel(d, GD.Counters({ { zone = "Hall of Thanes", name = "Magmatus", n = 5 } }, 3, d.ri))
    local c = achCards(m)
    assert(c[1].name == "Magmatus" and c[1].done and c[2].name == "Magmatus II" and c[2].done and c[3].name == "Thirty" and c[3].state == "active")
    assert(m.sum:find("^2 of 3 earned \194\183 12 points"), m.sum)
    m = GD.AchModel(d, GD.Counters({}, 3, d.ri))
    c = achCards(m)
    assert(c[1].state == "new" and c[1].val == "0/3")
    assert(GD.ACH_HINT.PvP and GD.ACH_CATS[1] == "Levelling")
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
    assert(#achCards(m) <= 60, "achievement cards capped: " .. #achCards(m))
    d.ach = { { id = "x", n = "NoPoints", d = "d", c = "c", r = { type = "level", n = 5 } } }
    assert(#achCards(GD.AchModel(d, GD.Counters({}, 1, d.ri))) == 1, "achievement without points does not error")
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

-- the calendar's week bars hang on the squares (first + last of the segment), so a pane that is 0 px wide at build and real later
-- cannot leave them as slivers; the bars' frame sits above the squares
function T.test_calendar_bars_span_squares_after_late_width()
    local ns = setup(fake())
    local made = {}
    local function rf(w)
        local f = { scripts = {}, points = {}, shown = true, w = w, lvl = 1 }
        made[#made + 1] = f
        return setmetatable(f, { __index = function(_, k)
            if k == "SetPoint" then return function(s, ...) s.points[#s.points + 1] = { ... } end end
            if k == "ClearAllPoints" then return function(s) s.points = {} end end
            if k == "SetWidth" then return function(s, x) s.setW = x end end
            if k == "GetWidth" then return function(s) return s.w or 0 end end
            if k == "GetHeight" then return function() return 380 end end
            if k == "SetScript" or k == "HookScript" then return function(s, n, fn) s.scripts[n] = s.scripts[n] or {}; table.insert(s.scripts[n], fn) end end
            if k == "GetScript" then return function() return nil end end
            if k == "SetFrameLevel" then return function(s, l) s.lvl = l end end
            if k == "GetFrameLevel" then return function(s) return s.lvl end end
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "SetShown" then return function(s, x) s.shown = x and true or false end end
            if k == "IsShown" then return function(s) return s.shown end end
            if k == "SetText" then return function(s, x) s.text = x end end
            if k:find("^Create") then return function() return rf() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return rf() end
    _G.UIParent = rf()
    ns.Panels = { NewList = function()
        local l = { sf = rf() }
        l.fill = function() return l end; l.show = function() end; l.update = function() end; l.scrollTo = function() end
        return l
    end }
    local builds = {}
    ns.UI = { AddTab = function(key, _, build, refresh) builds[key] = { build, refresh } end }
    assert(loadfile(Mock.addon_dir .. "/GuildTabs.lua"))("TorporSim", ns)
    _G.time = function() return os.time({ year = 2026, month = 12, day = 8, hour = 12 }) end
    _G.TorporSimDB.calendar = { { title = "Darkmoon Faire", kind = "holiday", start = os.time({ year = 2026, month = 12, day = 7, hour = 4 }), ["end"] = os.time({ year = 2026, month = 12, day = 14, hour = 4 }) } }
    ns.GD.state.cal = { view = "month" }
    local pane = rf(0)
    builds.gcalendar[1](pane); builds.gcalendar[2]()
    pane.w = 560
    for _, fn in ipairs(pane.scripts.OnSizeChanged or {}) do fn(pane) end
    local cells, over = {}, nil
    for _, f in ipairs(made) do if rawget(f, "chips") then cells[f] = true end end
    local spans = 0
    for _, f in ipairs(made) do
        if type(rawget(f, "text")) == "table" and f.points[2] and cells[f.points[1][2]] then -- a bar: on the squares
            assert(rawget(f, "setW") == nil, "no pixel width")
            assert(f.points[1][1] == "TOPLEFT" and f.points[2][1] == "TOPRIGHT" and cells[f.points[2][2]])
            if f.shown and f.points[1][2] ~= f.points[2][2] then spans = spans + 1 end
        end
    end
    local over
    for _, f in ipairs(made) do if f.lvl >= 4 and f.lvl < 10 then over = f end end
    assert(over, "the bars' frame is raised above the squares")
    assert(spans >= 1, "Darkmoon Faire (Mon-Sun) spans its week from square to square")
    for _, f in ipairs(made) do if rawget(f, "chips") then assert(f.lvl < 4, "squares below the bars") end end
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
    for _, r in ipairs(GD.Model("dungeons").rows) do if r.key then names[#names + 1] = r.key end end
    assert(table.concat(names, ",") == "Hall of Thanes,Ruins of Lordaeron,Deadmines", table.concat(names, ",")) -- Ruins of Lordaeron stays: the Alliance runs it
    assert(#GD.Instances(data, "Alliance") == 3 and #GD.Instances(data, "Horde") == 4)
    _G.UnitFactionGroup = function() return "Horde", "Horde" end
    local n = 0
    for _, r in ipairs(GD.Model("dungeons").rows) do if r.k == "inst" then n = n + 1 end end
    assert(n == 4, "a Horde player still sees them")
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
    GD.state.cal = nil
    local m = GD.CalendarModel(fake(), t, {})
    assert(m.head:find("^Raid reset %a%a%a %d%d:%d%d, in 1d 19h  \194\183  Challenges renew in %d+d"), m.head)
    local last = m.site[#m.site]
    assert(last.k == "sec" and last.name == "Guild events arrive with TorporSync or the next TorporSim_Guild download", last.name)
    -- with site events from the signed updates the line is not needed
    local ns = setup(fake())
    ns.Updates = { SiteEvents = function() return { { title = "First raid: Onyxia's Lair (10-man)", kind = "raid", start = t + 5 * 86400 } } end, CalendarRows = function() return {} end }
    local m2 = ns.GD.CalendarModel(fake(), t, {})
    for _, r in ipairs(m2.site) do assert(r.name ~= "Guild events arrive with TorporSync or the next TorporSim_Guild download") end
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
    ns.GD.state.cal = nil
    builds.gcalendar[1](frame()); builds.gcalendar[2]()
    local sec, reset = made[1], made[2] -- the picked day (today, a Wednesday) heads the list under the grid
    assert(sec.spec.k == "sec" and sec.name.width >= 500, "heading width " .. tostring(sec.name.width))
    assert(reset.spec.name == "EU raid reset" and reset.tip and reset.tip[3]:find("Wednesday 07:00 UTC", 1, true), "full text on hover")
    assert(reset.name.width == 210, "a normal row keeps its 210 px name column")
end

-- achievement card: tag text, tag colour and name colour per state; icon by category, edge by tier
function T.test_achievement_card_status_colours_and_icons()
    local ns = setup(fake())
    ns.UI = nil
    local GT = assert(loadfile(Mock.addon_dir .. "/GuildTabs.lua"))("TorporSim", ns)
    local function st(d) return table.concat({ GT.ChalStatus(d) }, ",") end
    assert(st({ state = "done" }) == "Done,green,gold" and st({ state = "failed" }) == "FAILED,red,red" and st({ state = "active" }) == "ACTIVE,gold,muted")
    assert(st({ state = "new" }) == ",muted,muted")
    assert(GT.AchIcon("PvP") == "Interface\\Icons\\INV_BannerPVP_02" and GT.AchIcon("nope") == "Interface\\Icons\\INV_Misc_QuestionMark")
    assert(GT.AchQuality("legend") == 5 and GT.AchQuality("first-steps") == 1 and GT.AchQuality(nil) == 1)
    -- the page draws the shared card per achievement (name in its state colour, tag, icon, bar) under category headings
    _G.CreateFrame = function() return frame() end
    _G.UIParent = frame()
    local builds, colours, cards = {}, {}, {}
    ns.Panels = { NewList = function() local l = {}; l.fill = function() return l end; l.show = function() end; l.update = function() end; return l end }
    ns.UI = { AddTab = function(key, _, build, refresh) builds[key] = { build, refresh } end }
    ns.Theme.SetColor = function(fs, c) colours[fs] = c end
    local panel = ns.Theme.Panel
    ns.Theme.Panel = function(...) local f = panel(...); cards[#cards + 1] = f; return f end
    _G.UnitLevel = function() return 25 end
    assert(loadfile(Mock.addon_dir .. "/GuildTabs.lua"))("TorporSim", ns)
    builds.gachievements[1](frame())
    local by = {}
    for _, c in ipairs(cards) do if rawget(c, "name") and rawget(c, "spec") then by[c.spec.name] = c end end
    local c = assert(by.Thirty, "a card for Thirty")
    assert(c.name.text == "Thirty" and c.tag.text == "ACTIVE  10 pts" and colours[c.tag] == "gold" and colours[c.name] == "muted", tostring(c.tag.text))
    assert(c.desc.text == "Reach 30." and by.Magmatus.tag.text == "  5 pts" and colours[by.Magmatus.name] == "muted")
    -- greyed (desaturated) until done, full colour with a gold title, check and gold edge once done
    local desat = {}
    for _, f in ipairs({ c, by.Magmatus }) do f.icon.tex.SetDesaturated = function(_, v) desat[f] = v end end
    _G.UnitLevel = function() return 30 end
    builds.gachievements[2]()
    by = {}
    for _, f in ipairs(cards) do if rawget(f, "name") and rawget(f, "spec") then by[f.spec.name] = f end end
    assert(by.Thirty.spec.done and colours[by.Thirty.name] == "gold" and by.Thirty.tag.text:find("^Done"), tostring(by.Thirty.tag.text))
    assert(desat[by.Thirty] == false and desat[by.Magmatus] == true, "done in colour, open greyed")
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

---------------------------------------------------------------- talents page: a tree per build
function T.test_talent_code_and_order_levels()
    local _, GD = setup(fake())
    assert(GD.CodeTalents("shaman/60/053503001-055030310051002051-03-12") == "053503001-055030310051002051-03")
    assert(GD.CodeTalents("paladin/60/05025210221001--0523302120130035-12") == "05025210221001--0523302120130035")
    assert(GD.CodeTalents("shaman/60/x") == nil and GD.CodeTalents(nil) == nil)
    local steps, lv = GD.OrderLevels({ "Thundering Strikes", 5, "Flurry", 1, "Thundering Strikes", 0 + 2 }, 10)
    assert(steps[1].range == "10-14" and steps[2].range == "15" and steps[3].range == "16-17")
    assert(lv["Thundering Strikes"] == "lvl 10-14, 16-17" and lv.Flurry == "lvl 15", tostring(lv["Thundering Strikes"]))
end

function T.test_talent_build_selection()
    local _, GD = setup(fake())
    -- PickBuild: the wanted key, else the row marked mine, else the first row with a string
    local rows = { { k = "sec" }, { key = "a", str = "1" }, { key = "b", str = "2", mine = true }, { key = "c" } }
    assert(GD.PickBuild(rows, "a").key == "a" and GD.PickBuild(rows, "zz").key == "b" and GD.PickBuild(rows, "c").key == "b")
    rows[3].mine = nil
    assert(GD.PickBuild(rows, nil).key == "a" and GD.PickBuild({}, "a") == nil)
    -- no plan, no spec: the first build (the first sim best row) is drawn and highlighted
    local m = GD.Model("talents")
    assert(m.build and m.build.name == "Elemental" and m.build.str == "A-B-C" and m.rows[2].selected and m.head:find("Showing: Elemental", 1, true))
    -- your spec: its sim best
    _G.TorporSimDB.plan = { meta = { spec = "shaman-enhancement" } }
    GD.state.talentSpec = nil
    m = GD.Model("talents")
    assert(m.build.name == "Enhancement" and m.build.str == "X-Y-Z", m.build.name)
    -- a click on a popular build selects it; its levelling order gives the level notes and the steps point at it
    local pop, n = nil, 0
    for _, r in ipairs(m.rows) do if r.name == "Popular build #1" then pop = r end; if r.selected then n = n + 1 end end
    assert(n == 1 and pop.str == nil and pop.fn == nil, "a code without a talent string: not selectable")
    local d = fake(); d.talents.pop.SHAMAN.Enhancement[1].code = "shaman/60/1-2-3-12"
    m = GD.TalentModel(d, "SHAMAN")
    for _, r in ipairs(m.rows) do if r.name == "Popular build #1" then pop = r end end
    pop.fn()
    m = GD.TalentModel(d, "SHAMAN")
    assert(m.build.name == "Popular build #1" and m.build.str == "1-2-3" and m.build.levels.Convection == "lvl 10-12", tostring(m.build.levels.Convection))
    local step
    for _, r in ipairs(m.rows) do if r.k == "step" and r.talent == "Flurry" then step = r end end
    assert(step and step.of == m.build.key and step.val == "lvl 13")
    -- Next spec keeps the selection (the build still sits under Other specs)
    m.btns[1][2]()
    m = GD.TalentModel(d, "SHAMAN")
    assert(m.build.name == "Popular build #1" and m.rows[1].name:find("Sim best"))
end

-- the page draws the selected build's trees (Talents.lua loaded) and a row click redraws them
function T.test_talents_page_draws_trees_for_the_selected_build()
    local ns = setup(fake())
    _G.CreateFrame = function() return frame() end
    for _, f in ipairs({ "TalentData", "TalentSpellIDs", "Talents" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    local sets = {}
    local real = ns.Talents.NewTrees
    ns.Talents.NewTrees = function(p) local v = real(p); local s = v.Set; v.Set = function(g) sets[#sets + 1] = g; s(g) end; return v end
    local made, render = {}, nil
    ns.Panels = { NewList = function(parent, name, n, h, makeRow, rnd)
        render = rnd
        local l = { sf = frame() }
        l.fill = function() return l end; l.show = function() end
        l.update = function(cnt) for i = 1, cnt do made[i] = made[i] or makeRow(parent); rnd(made[i], i) end end
        return l
    end }
    local builds = {}
    ns.UI = { AddTab = function(key, label, build, refresh) builds[key] = { build, refresh } end }
    local Th = ns.Theme
    Th.Text = function() return frame() end; Th.Button = function() return frame() end; Th.Heading = function() return frame() end; Th.Fill = function() return frame() end
    Th.Row = function() local r = frame(); r.icon, r.name, r.sub, r.val, r.bg = frame(), frame(), frame(), frame(), frame(); return r end
    Th.SetColor = function() end
    local d = fake(); d.talents.best.SHAMAN[1].str = "0535331321001351-055-05"; d.talents.pop.SHAMAN.Elemental[1].code = "shaman/60/5-5-12"
    _G.TorporSimGuildData = d
    assert(loadfile(Mock.addon_dir .. "/GuildTabs.lua"))("TorporSim", ns)
    builds.gtalents[1](frame())
    assert(#sets == 1 and sets[1][1].want == 36 and sets[1][1].cells[1].build, "Elemental sim best drawn")
    local row
    for _, r in ipairs(made) do if r.spec and r.spec.name == "Pop E" then row = r end end
    row.scripts.OnClick(row)
    assert(#sets == 2 and sets[2][1].want == 5 and sets[2][2].want == 5 and sets[2][1].cells[1].note == "lvl 10-14", "popular build drawn with its order")
    assert(row.spec.selected, "clicked row highlighted")
    _G.CreateFrame = nil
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
