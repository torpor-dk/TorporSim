-- TorporSim: the game's own calendar (holidays, battleground weekends, Darkmoon Faire, raid resets) -> progress.calendar.
-- calendar = { { title (<=80), kind = "holiday"|"pvp"|"raidreset"|"other", start, end (unix s), icon? } }, max 200, today-7 .. today+120 days.
-- Times are the client's calendar times converted with time{} (local clock of this computer, so the server/realm offset is not applied).
-- Personal PLAYER/GUILD events are never read (privacy). Cached in TorporSimDB.calendar. Every client call under pcall. Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = {}
ns.Calendar = C

local CAP, BACK, FWD, DAY = 200, 7, 120, 86400
local PVP = { "battleground", "call to arms", "warsong", "arathi", "alterac" }

local function kindOf(title, ct)
    if ct == "RAID_RESET" then return "raidreset" end
    if ct ~= "HOLIDAY" then return "other" end
    local l = title:lower()
    for _, w in ipairs(PVP) do if l:find(w, 1, true) then return "pvp" end end
    return "holiday"
end
local function stamp(t)
    if type(t) ~= "table" then return nil end
    return tonumber((select(2, pcall(_G.time or os.time, { year = t.year, month = t.month, day = t.monthDay, hour = t.hour or 0, min = t.minute or 0 }))))
end

local function scan()
    local K = _G.C_Calendar
    if type(K) ~= "table" or type(K.GetNumDayEvents) ~= "function" or type(K.GetDayEvent) ~= "function" then return nil end
    local nowT = (_G.time or os.time)()
    local cur = (_G.date or os.date)("*t", nowT)
    local out, open = {}, {}
    for d = -BACK, FWD do
        local day = (_G.date or os.date)("*t", nowT + d * DAY)
        local off = (day.year - cur.year) * 12 + (day.month - cur.month)
        local okN, n = pcall(K.GetNumDayEvents, off, day.day)
        for i = 1, okN and tonumber(n) or 0 do
            local ok, e = pcall(K.GetDayEvent, off, day.day, i)
            if ok and type(e) == "table" and type(e.title) == "string" and e.calendarType ~= "PLAYER" and e.calendarType ~= "GUILD_EVENT"
                and e.calendarType ~= "COMMUNITY_EVENT" and e.calendarType ~= "GUILD_ANNOUNCEMENT" then
                local s, f = stamp(e.startTime), stamp(e.endTime)
                if s then
                    f = f or s
                    local title, seq = e.title:sub(1, 80), e.sequenceType
                    local cur1 = open[title]
                    if (seq == "ONGOING" or seq == "END") and cur1 then
                        if f > cur1["end"] then cur1["end"] = f end
                        if seq == "END" then open[title] = nil end
                    else
                        cur1 = { title = title, kind = kindOf(title, e.calendarType), start = s, ["end"] = f, icon = e.iconTexture }
                        if cur1.kind == "pvp" and type(K.GetHolidayInfo) == "function" then -- the holiday text (Call to Arms: the honor bonus, if it says)
                            local okH, h = pcall(K.GetHolidayInfo, off, day.day, i)
                            if okH and type(h) == "table" and type(h.description) == "string" then cur1.desc = h.description:sub(1, 200) end
                        end
                        out[#out + 1] = cur1
                        open[title] = (seq == "START" or seq == "ONGOING") and cur1 or nil
                    end
                end
            end
        end
    end
    table.sort(out, function(a, b) return a.start < b.start end)
    while #out > CAP do out[#out] = nil end
    return out
end

local function done(event) -- one-shot: stop listening once the work is done
    local f = C.frame
    if f then pcall(f.UnregisterEvent, f, event) end
end

function C.Scan()
    local ok, list = pcall(scan)
    if not ok or type(list) ~= "table" then return end
    if #list > 0 then done("CALENDAR_UPDATE_EVENT_LIST") end -- empty = data may not be loaded yet
    local db = _G.TorporSimDB
    if type(db) ~= "table" then db = {}; _G.TorporSimDB = db end
    db.calendar = list
end

function C.Get()
    if ns.Settings and not ns.Settings.Get("calendarExport") then return nil end
    local db = _G.TorporSimDB
    local l = type(db) == "table" and db.calendar
    return (type(l) == "table" and #l > 0) and l or nil
end

function C.Command(arg)
    arg = (arg or ""):lower()
    local cfg = ns.Settings
    if cfg and (arg == "on" or arg == "off") then cfg.Set("calendarExport", arg == "on") end
    pcall(print, "|cffF0B938TorporSim:|r calendar export is " .. ((not cfg or cfg.Get("calendarExport")) and "on" or "off") .. " (/tsim calendar on|off)")
end

local opened
function C.OnEvent(event)
    if event == "PLAYER_ENTERING_WORLD" then
        if opened then return end
        local k = _G.C_Calendar
        if type(k) ~= "table" or type(k.OpenCalendar) ~= "function" then return end
        local okc, inCombat = pcall(function() return _G.InCombatLockdown and _G.InCombatLockdown() end)
        if okc and inCombat then return end
        opened = true
        done("PLAYER_ENTERING_WORLD")
        pcall(k.OpenCalendar)
    elseif event == "CALENDAR_UPDATE_EVENT_LIST" then
        C.Scan()
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "CALENDAR_UPDATE_EVENT_LIST" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", function(_, e) pcall(C.OnEvent, e) end)
    C.frame = f
end
