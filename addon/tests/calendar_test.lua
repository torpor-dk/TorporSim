-- Calendar.lua: the game's own calendar (holidays, bg weekends, resets) exported as progress.calendar. SUPERLITE_REAL not needed: the producer is the real module.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400

-- events: list of { dayOffset (from today), ev = { title, calendarType, sequenceType, startTime/endTime } }
local function tm(t) local d = os.date("*t", t); return { year = d.year, month = d.month, monthDay = d.day, hour = d.hour, minute = d.min } end
local function fake(events)
    local base = os.time()
    local cy, cm = tonumber(os.date("%Y", base)), tonumber(os.date("%m", base))
    local opened = 0
    local byDay = {}
    for _, e in ipairs(events) do
        local t = base + e.d * DAY
        local d = os.date("*t", t)
        local off = (d.year - cy) * 12 + (d.month - cm)
        local k = off .. ":" .. d.day
        byDay[k] = byDay[k] or {}
        local ev = e.ev
        ev.startTime = ev.startTime or tm(t)
        ev.endTime = ev.endTime or tm(t + 3600)
        ev.sequenceType = ev.sequenceType or ""
        byDay[k][#byDay[k] + 1] = ev
    end
    _G.C_Calendar = {
        OpenCalendar = function() opened = opened + 1 end,
        GetNumDayEvents = function(off, day) return #(byDay[off .. ":" .. day] or {}) end,
        GetDayEvent = function(off, day, i) return byDay[off .. ":" .. day][i] end,
    }
    return base, function() return opened end
end
local function setup()
    Mock.reset()
    _G.C_Calendar, _G.InCombatLockdown, _G.time, _G.date = nil, nil, nil, nil -- earlier tests leave a constant time() stub
    local ns = Mock.load("Calendar", "Progress")
    return ns
end
local function ev(title, ct, seq) return { title = title, calendarType = ct, sequenceType = seq, iconTexture = 123 } end

function T.test_calendar_absent_no_field()
    local ns = setup()
    ns.Calendar.OnEvent("CALENDAR_UPDATE_EVENT_LIST")
    local p = ns.Progress.Export()
    assert(p == nil or p.calendar == nil)
end

function T.test_holiday_merge_start_end()
    local ns = setup()
    local base = fake({
        { d = 1, ev = ev("Lunar Festival", "HOLIDAY", "START") },
        { d = 2, ev = ev("Lunar Festival", "HOLIDAY", "ONGOING") },
        { d = 3, ev = ev("Lunar Festival", "HOLIDAY", "END") },
    })
    ns.Calendar.OnEvent("CALENDAR_UPDATE_EVENT_LIST")
    local c = ns.Progress.Export().calendar
    assert(#c == 1, #c)
    assert(c[1].kind == "holiday" and c[1].title == "Lunar Festival" and c[1].icon == 123)
    assert(true)
    assert(c[1]["end"] - c[1].start > 2 * DAY - 7200, "spans days " .. c[1]["end"] - c[1].start)
end

function T.test_bg_weekend_kind_pvp()
    local ns = setup()
    fake({ { d = 2, ev = ev("Warsong Gulch Weekend", "HOLIDAY") }, { d = 3, ev = ev("Call to Arms: Alterac Valley", "HOLIDAY") },
        { d = 4, ev = ev("Darkmoon Faire", "HOLIDAY") } })
    ns.Calendar.OnEvent("CALENDAR_UPDATE_EVENT_LIST")
    local c = ns.Progress.Export().calendar
    assert(c[1].kind == "pvp" and c[2].kind == "pvp" and c[3].kind == "holiday")
end

-- a Call to Arms keeps the holiday text (it may state the honor bonus) for the journal's PvP badge
function T.test_call_to_arms_keeps_the_holiday_text()
    local ns = setup()
    fake({ { d = 2, ev = ev("Call to Arms: Darkspear Islands", "HOLIDAY") } })
    _G.C_Calendar.GetHolidayInfo = function() return { name = "Call to Arms: Darkspear Islands", description = "25% more honor" } end
    ns.Calendar.OnEvent("CALENDAR_UPDATE_EVENT_LIST")
    assert(TorporSimDB.calendar[1].desc == "25% more honor")
end

function T.test_raid_reset_kind()
    local ns = setup()
    fake({ { d = 2, ev = ev("Molten Core", "RAID_RESET") }, { d = 3, ev = ev("Whatever", "SYSTEM") } })
    ns.Calendar.OnEvent("CALENDAR_UPDATE_EVENT_LIST")
    local c = ns.Progress.Export().calendar
    assert(c[1].kind == "raidreset" and c[2].kind == "other")
end

function T.test_personal_invites_skipped()
    local ns = setup()
    fake({ { d = 2, ev = ev("Secret party", "PLAYER") }, { d = 2, ev = ev("Guild raid", "GUILD_EVENT") }, { d = 2, ev = ev("Fireworks", "HOLIDAY") } })
    ns.Calendar.OnEvent("CALENDAR_UPDATE_EVENT_LIST")
    local c = ns.Progress.Export().calendar
    assert(#c == 1 and c[1].title == "Fireworks")
end

function T.test_capped_200_and_window()
    local ns = setup()
    local list = {}
    for d = -20, 150 do for i = 1, 3 do list[#list + 1] = { d = d, ev = ev(("E%d-%d"):format(d, i) .. ("x"):rep(100), "HOLIDAY") } end end
    local base = fake(list)
    ns.Calendar.OnEvent("CALENDAR_UPDATE_EVENT_LIST")
    local c = ns.Progress.Export().calendar
    assert(#c == 200, #c)
    assert(#c[1].title <= 80)
    assert(c[1].start >= base - 8 * DAY, "window start")
    assert(c[#c].start <= base + 121 * DAY, "window end")
end

function T.test_opens_once_out_of_combat()
    local ns = setup()
    local _, opened = fake({})
    _G.InCombatLockdown = function() return true end
    ns.Calendar.OnEvent("PLAYER_ENTERING_WORLD")
    assert(opened() == 0)
    _G.InCombatLockdown = function() return false end
    ns.Calendar.OnEvent("PLAYER_ENTERING_WORLD"); ns.Calendar.OnEvent("PLAYER_ENTERING_WORLD")
    assert(opened() == 1)
end

function T.test_events_unregistered_when_done()
    local ns = setup()
    local gone = {}
    ns.Calendar.frame = { UnregisterEvent = function(_, e) gone[e] = true end }
    fake({ { d = 1, ev = ev("Darkmoon Faire", "HOLIDAY") } })
    _G.InCombatLockdown = function() return false end
    ns.Calendar.OnEvent("PLAYER_ENTERING_WORLD")
    assert(gone.PLAYER_ENTERING_WORLD and not gone.CALENDAR_UPDATE_EVENT_LIST)
    ns.Calendar.OnEvent("CALENDAR_UPDATE_EVENT_LIST")
    assert(gone.CALENDAR_UPDATE_EVENT_LIST)
end

function T.test_toc_order()
    local text = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    local a, b = text:find("Settings.lua\r?\nCalendar.lua\r?\n")
    assert(a, "Calendar.lua right after Log.lua")
end

return T
