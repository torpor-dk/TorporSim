-- TorporSim: /tsim session. This login's time played, XP (rate, time to level, rested %), levels, quests, kills, gold, loot (uncommon+),
-- deaths in a small movable panel; per-character records ("New record!"); a parent timer (/tsim session 30); lastSession + a 60-entry
-- history (sessions >= 2 min, {start, durationS, xp}) in TorporSimCharDB.session, exported by Progress.lua. Every client call under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.Session = S

local HIST, LOOTCAP, MINHIST, MINXPH = 60, 20, 120, 300
local QUAL = { ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4, ["ff8000"] = 5 }
local st -- the running session

local function now() return (_G.time or os.time)() end
local function call(name, ...)
    local f = _G[name]
    if type(f) ~= "function" then return nil end
    local ok, a = pcall(f, ...)
    if ok then return a end
end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.session) ~= "table" then d.session = {} end
    d.session.records = type(d.session.records) == "table" and d.session.records or {}
    return d.session
end

function S.Begin()
    local cur = tonumber(call("UnitXP", "player")) or 0
    st = { start = now(), xp = 0, lastXP = cur, lastMax = tonumber(call("UnitXPMax", "player")) or 0, levels = 0, quests = 0, kills = 0,
        gain = 0, spent = 0, loot = {}, deaths = 0, money = tonumber(call("GetMoney")), announced = {} }
    return st
end

function S.Stats()
    if not st then return nil end
    local dur = math.max(0, now() - st.start)
    local r = { dur = dur, xp = st.xp, levels = st.levels, quests = st.quests, kills = st.kills, gain = st.gain, spent = st.spent,
        net = st.gain - st.spent, loot = #st.loot, deaths = st.deaths }
    if dur >= 60 then r.xph = math.floor(st.xp / dur * 3600) end
    local cur, max = tonumber(call("UnitXP", "player")), tonumber(call("UnitXPMax", "player"))
    if cur and max and max > 0 then
        r.pct = math.floor(cur / max * 100)
        if r.xph and r.xph > 0 then r.ttl = math.floor((max - cur) / r.xph * 3600) end
        local rest = tonumber(call("GetXPExhaustion"))
        if rest then r.rested = math.floor(rest / max * 100) end
    end
    return r
end

local function hm(sec)
    if sec >= 3600 then return string.format("%dh%02dm", sec / 3600, sec % 3600 / 60) end
    return string.format("%dm", sec / 60)
end
local function gold(c) local T = ns.Theme; return T and T.Coin and T.Coin(c) or tostring(c) end -- the coin colours

function S.Text()
    local r = S.Stats()
    if not r then return "No session yet" end
    local l = { "Played " .. hm(r.dur) }
    l[#l + 1] = "XP " .. r.xp .. (r.xph and (" (" .. r.xph .. "/h)") or "") .. (r.levels > 0 and (", +" .. r.levels .. " lvl") or "")
    if r.ttl then l[#l + 1] = "Next level in ~" .. hm(r.ttl) end
    if r.rested then l[#l + 1] = "Rested " .. r.rested .. "% of level" end
    l[#l + 1] = string.format("Quests %d  Kills %d  Deaths %d", r.quests, r.kills, r.deaths)
    l[#l + 1] = "Gold +" .. gold(r.gain) .. " / -" .. gold(r.spent) .. "  Loot " .. r.loot
    local fl = ns.Fights and ns.Fights.Text()
    if fl and fl ~= "" then l[#l + 1] = fl end
    local tl = S.TimerLeft()
    if tl then l[#l + 1] = "Timer: " .. hm(math.max(0, tl)) .. " left" end
    return table.concat(l, "\n")
end

-- records: announce once per kind per session when a stored (non-zero) record is beaten; first value is stored silently
function S.CheckRecords()
    local r = S.Stats()
    if not r then return end
    local rec = db().records
    local function try(kind, v, label)
        if not v or v <= 0 then return end
        local old = rec[kind]
        if old and v > old then
            rec[kind] = v
            if not st.announced[kind] then st.announced[kind] = true; say("New record! " .. label .. ": " .. v) end
        elseif not old then rec[kind] = v end
    end
    if r.dur >= MINXPH then try("xph", r.xph, "best XP/hour") end
    try("gold", st.gain, "most gold in a session (copper)")
    try("longest", r.dur, "longest session (seconds)")
end

function S.Last()
    local r = S.Stats()
    if not r or r.dur < 60 then return nil end
    local loot = {}
    for i = 1, math.min(#st.loot, LOOTCAP) do loot[i] = { id = st.loot[i].id, q = st.loot[i].q } end
    return { start = st.start, durationS = r.dur, xp = r.xp, levels = r.levels, quests = r.quests, kills = r.kills, goldCopper = r.net, loot = loot, deaths = r.deaths }
end

function S.Finish()
    if not st or st.finished then return end
    st.finished = true
    S.CheckRecords()
    local d = db()
    d.last = S.Last()
    local r = S.Stats()
    if r.dur >= MINHIST then
        d.history = type(d.history) == "table" and d.history or {}
        d.history[#d.history + 1] = { start = st.start, durationS = r.dur, xp = r.xp }
        while #d.history > HIST do table.remove(d.history, 1) end
    end
end

function S.History() local h = db().history; return (type(h) == "table" and #h > 0) and h or nil end
function S.LastSession() local l = db().last; return type(l) == "table" and l or nil end

-- parent timer
function S.SetTimer(min)
    if not st then S.Begin() end
    if not min or min <= 0 then st.timerEnd = nil; return end
    st.timerEnd, st.warned = now() + min * 60, min <= 5
end
function S.TimerLeft() return st and st.timerEnd and (st.timerEnd - now()) or nil end
local function banner(msg)
    say(msg)
    if _G.UIErrorsFrame then pcall(_G.UIErrorsFrame.AddMessage, _G.UIErrorsFrame, msg, 1, 0.82, 0.2, 1) end
end
function S.Tick()
    local left = S.TimerLeft()
    if left then
        if left <= 0 then
            st.timerEnd = nil
            banner("Time's up, hero - your partner's aggro table is waiting. Safe travels!")
        elseif left <= 300 and not st.warned then
            st.warned = true
            banner("5 minutes left on your session timer - good time to find a safe spot and wrap up.")
        end
    end
    if S.Last() then
        S.CheckRecords()
        db().last = S.Last()
    end
    if S.frameText then pcall(S.frameText.SetText, S.frameText, S.Text()) end
end

function S.OnEvent(e, a)
    if e == "PLAYER_ENTERING_WORLD" then
        if not st then S.Begin() end
        local cfg = ns.Settings
        if cfg and not st.panelAuto and cfg.Get("sessionPanel") then st.panelAuto = true; S.Toggle(true) end
        return
    end
    if e == "PLAYER_LOGOUT" then return S.Finish() end
    if not st then return end
    if e == "PLAYER_XP_UPDATE" then
        local cur, max = tonumber(call("UnitXP", "player")), tonumber(call("UnitXPMax", "player"))
        if not cur then return end
        st.xp = st.xp + (cur >= st.lastXP and cur - st.lastXP or math.max(0, st.lastMax - st.lastXP) + cur)
        st.lastXP, st.lastMax = cur, max or st.lastMax
    elseif e == "PLAYER_LEVEL_UP" then st.levels = st.levels + 1
    elseif e == "QUEST_TURNED_IN" then st.quests = st.quests + 1
    elseif e == "CHAT_MSG_COMBAT_XP_GAIN" then if type(a) == "string" and a:find(" dies", 1, true) then st.kills = st.kills + 1 end
    elseif e == "PLAYER_DEAD" then st.deaths = st.deaths + 1
    elseif e == "PLAYER_MONEY" then
        local m = tonumber(call("GetMoney"))
        if m and st.money then
            if m > st.money then st.gain = st.gain + m - st.money else st.spent = st.spent + st.money - m end
        end
        st.money = m or st.money
    elseif e == "CHAT_MSG_LOOT" then
        if type(a) ~= "string" or a:find("receives", 1, true) then return end
        local col, id = a:match("|cff(%x%x%x%x%x%x)|Hitem:(%d+)")
        local q = col and QUAL[col:lower()]
        if q then
            st.loot[#st.loot + 1] = { id = tonumber(id), q = q }
            if #st.loot > LOOTCAP then table.remove(st.loot, 1) end
        end
    end
end

-- panel (built on first /tsim session, position saved)
function S.Toggle(forceShow)
    if not _G.CreateFrame then return say("panel not available") end
    local d = db()
    if not S.panel then
        local f = _G.CreateFrame("Frame", "TorporSimSessionPanel", _G.UIParent)
        pcall(function()
            f:SetSize(190, 110); f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton"); f:SetClampedToScreen(true)
            local p = d.panel or { "CENTER", "CENTER", 300, 0 }
            f:SetPoint(p[1], _G.UIParent, p[2], p[3], p[4])
            f:SetScript("OnDragStart", f.StartMoving)
            f:SetScript("OnDragStop", function(s)
                s:StopMovingOrSizing()
                local a, _, b, x, y = s:GetPoint()
                d.panel = { a, b, math.floor(x or 0), math.floor(y or 0) }
            end)
            local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            t:SetPoint("TOPLEFT", 6, -6); t:SetJustifyH("LEFT")
            S.frameText = t
        end)
        S.panel = f
    end
    local f = S.panel
    local ok, shown = pcall(f.IsShown, f)
    if ok and shown and not forceShow then pcall(f.Hide, f); d.shown = false else pcall(f.Show, f); d.shown = true; S.Tick() end
end

function S.Command(arg)
    arg = (arg or ""):lower()
    local n = tonumber(arg)
    if arg == "off" or arg == "stop" then S.SetTimer(0); return say("Session timer off.") end
    if arg == "timer" then n = ns.Settings and ns.Settings.Get("timerDefault") or 30 end
    if n then
        S.SetTimer(n)
        return say(n > 0 and string.format("Session timer set: %d minutes. I'll nudge you at 5 minutes left.", n) or "Session timer off.")
    end
    if not st then S.Begin() end
    S.Toggle()
    say((S.Text():gsub("\n", " | ")))
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT", "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "QUEST_TURNED_IN", "CHAT_MSG_COMBAT_XP_GAIN",
            "PLAYER_DEAD", "PLAYER_MONEY", "CHAT_MSG_LOOT" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a) pcall(S.OnEvent, e, a) end)
        local acc = 0
        f:SetScript("OnUpdate", function(_, dt) acc = acc + (tonumber(dt) or 0); if acc >= 1 then acc = 0; pcall(S.Tick) end end)
        S.frame = f
    end)
end
