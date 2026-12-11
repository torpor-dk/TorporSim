-- TorporSim: guild activity feed (opt-in, consent key "activity"). Short notes to guildmates' TorporSim over Comm kind "A":
-- level-ups, dungeon clears, profession milestones, /tsim lfg. Body "1;<type>;<unix ts>;<text <= 80>" (ts in the body, so a note that
-- waits in combat/instances is still dated right). Receivers (guild roster already checked by Comm) validate strictly and keep a small
-- in-memory feed: last 20, entries older than 30 min (lfg: 15 min) dropped, max 3 per sender per 10 min, newest lfg per sender.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local A = {}
ns.Activity = A

A.MAX_TEXT, A.KEEP, A.TTL, A.LFG_TTL, A.FUTURE = 80, 20, 1800, 900, 300
A.PER_SENDER, A.PER_WINDOW = 3, 600
A.TYPES = { lvl = true, clear = true, prof = true, lfg = true }
A.MILESTONES = { 75, 150, 225, 300 }
local feed, seen = {}, {}   -- feed: { who, type, ts, text }; seen: sender key -> { receive times }
A.feed = feed

local function wall() return (_G.time or os.time)() end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function pc(f, ...) if type(f) ~= "function" then return end; local r = { pcall(f, ...) }; if r[1] then return r[2], r[3], r[4], r[5] end end
local function key(n) return (tostring(n or ""):lower():gsub("%-.*$", "")) end

-- drops colour/link/texture escapes and anything else with a pipe or a control byte
function A.Clean(s)
    s = tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "")
    s = s:gsub("|", ""):gsub("[%z\1-\31\127]", "")
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function A.Encode(typ, text, ts)
    if not A.TYPES[typ] then return nil end
    text = A.Clean(text):sub(1, A.MAX_TEXT)
    if text == "" and typ ~= "lfg" then return nil end
    return string.format("1;%s;%d;%s", typ, ts or wall(), text)
end

-- -> { type, ts, text } | nil, reason. Strict: any deviation drops the note.
function A.Parse(body, now)
    if type(body) ~= "string" or #body > 140 then return nil, "size" end
    local typ, ts, text = body:match("^1;(%l+);(%d+);(.*)$")
    if not typ or not A.TYPES[typ] then return nil, "format" end
    ts = tonumber(ts); now = now or wall()
    if #text > A.MAX_TEXT then return nil, "long" end
    if text:find("[%z\1-\31\127|]") then return nil, "chars" end
    if ts > now + A.FUTURE then return nil, "future" end
    if now - ts > (typ == "lfg" and A.LFG_TTL or A.TTL) then return nil, "old" end
    if text == "" and typ ~= "lfg" then return nil, "empty" end
    if typ == "lvl" and not text:match("^reached level %d%d?$") then return nil, "lvl" end
    return { type = typ, ts = ts, text = text }
end

local function prune(now)
    for i = #feed, 1, -1 do
        local e = feed[i]
        if now - e.ts > (e.type == "lfg" and A.LFG_TTL or A.TTL) then table.remove(feed, i) end
    end
end

-- syncer only: TorporSimDB.activityOut = newest 40 notes (deduped who+type+ts, < 24 h) for TorporSync to post to the site
A.OUT_KEEP, A.OUT_TTL = 40, 86400
function A.Out(who, typ, ts, text)
    pcall(function()
        if not (ns.Comm and ns.Comm.SyncerFlag and ns.Comm.SyncerFlag()) or text == "" then return end
        if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
        local out = _G.TorporSimDB.activityOut
        if type(out) ~= "table" then out = {}; _G.TorporSimDB.activityOut = out end
        who = tostring(who):gsub("%-.*$", "")
        local now, dup = wall(), false
        for i = #out, 1, -1 do
            local e = out[i]
            if type(e) ~= "table" or now - (tonumber(e.ts) or 0) > A.OUT_TTL then table.remove(out, i)
            elseif e.who == who and e.type == typ and e.ts == ts then dup = true end
        end
        if dup or now - ts > A.OUT_TTL then return end
        out[#out + 1] = { who = who, type = typ, ts = ts, text = text }
        table.sort(out, function(a, b) return a.ts < b.ts end)
        while #out > A.OUT_KEEP do table.remove(out, 1) end
    end)
end

-- Comm handler: returns true when stored
function A.OnNote(sender, body)
    local now = wall()
    local e, why = A.Parse(body, now)
    if not e then return false, why end
    local k = key(sender)
    if k == "" then return false, "sender" end
    local s = seen[k] or {}
    local keep = {}
    for _, t in ipairs(s) do if now - t < A.PER_WINDOW then keep[#keep + 1] = t end end
    if #keep >= A.PER_SENDER then seen[k] = keep; return false, "rate" end
    keep[#keep + 1] = now; seen[k] = keep
    if e.type == "lfg" then -- newest lfg per sender; an empty one clears
        for i = #feed, 1, -1 do if feed[i].type == "lfg" and feed[i].k == k then table.remove(feed, i) end end
        if e.text == "" then return true end
    end
    e.who, e.k = (tostring(sender):gsub("%-.*$", "")), k
    A.Out(e.who, e.type, e.ts, e.text)
    feed[#feed + 1] = e
    prune(now)
    table.sort(feed, function(a, b) return a.ts < b.ts end)
    while #feed > A.KEEP do table.remove(feed, 1) end
    if ns.Fire then ns.Fire("ACTIVITY") end
    if ns.Theme and ns.Theme.Notice then pcall(ns.Theme.Notice, e.who, e.type == "lfg" and ("looking: " .. e.text) or e.text, ns.Theme.MEDIA .. "page_guild.tga") end
    return true
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.A = 1 end -- one frame, like the hello
if ns.Comm then ns.Comm.Register("A", A.OnNote, "activity") end

local function ago(s)
    if s < 60 then return "now" end
    if s < 3600 then return math.floor(s / 60) .. "m" end
    return math.floor(s / 3600) .. "h"
end
-- "UBRS tank" / "need healer" / "dd" -> the role a looking-for-group note asks for
local function lfgRole(t)
    t = " " .. tostring(t):lower() .. " "
    if t:find("%Wtank") then return "TANK" elseif t:find("%Wheal") then return "HEALER" elseif t:find("%Wdps%W") or t:find("%Wdd%W") then return "DAMAGER" end
end
-- newest first, at most n: { { who, type, text, line } }
function A.List(n)
    local now = wall()
    prune(now)
    local all, ingame = {}, {}
    for i = #feed, 1, -1 do
        local e = feed[i]
        if e.type == "lfg" then ingame[e.k] = true end
        all[#all + 1] = { who = e.who, type = e.type, text = e.text, ts = e.ts }
    end
    local U = ns.Updates
    if U and U.SiteLfg then
        local ok, site = pcall(U.SiteLfg, now)
        for _, s in ipairs(ok and type(site) == "table" and site or {}) do
            if type(s) == "table" and s.who and s.text and not ingame[key(s.who)] then
                all[#all + 1] = { who = tostring(s.who), type = "lfg", site = true, text = "(site) " .. tostring(s.text),
                    ts = (tonumber(s.untilTs) or now) - A.LFG_TTL }
            end
        end
        table.sort(all, function(a, b) return a.ts > b.ts end)
    end
    local out = {}
    for _, e in ipairs(all) do
        local role = e.type == "lfg" and ns.Theme and ns.Theme.RoleTag and lfgRole(e.text)
        e.line = (role and ns.Theme.RoleTag(role, 12) or "") .. e.who .. " \194\183 " .. (e.type == "lfg" and "looking: " or "") .. e.text .. " \194\183 " .. ago(math.max(0, now - e.ts))
        out[#out + 1] = e
        if #out >= (n or 8) then break end
    end
    return out
end
function A.Command()
    local l = A.List(20)
    if #l == 0 then return say("no guild activity in the last 30 minutes") end
    say("recent guild activity (last 30 min):")
    for _, e in ipairs(l) do say("  " .. e.line) end
end

---------------------------------------------------------------- sending
-- false + reason when "activity" was not allowed (Comm.Send checks the same)
function A.Post(typ, text, ts)
    if not (ns.Consent and ns.Consent.Get("activity")) then return false, "consent" end
    local body = A.Encode(typ, text, ts)
    if not body then return false, "body" end
    if not ns.Comm then return false, "no comm" end
    local mid, why = ns.Comm.Send("A", body)
    if mid ~= nil then
        local t, x = body:match("^1;(%l+);%d+;(.*)$")
        A.Out(ns.UnitFullName("player") or "?", t, tonumber(body:match("^1;%l+;(%d+);")), x)
    end
    return mid ~= nil, why
end

-- /tsim lfg <text> sets a note that lasts 15 minutes; /tsim lfg alone clears it
function A.Lfg(text)
    text = A.Clean(text):sub(1, A.MAX_TEXT)
    if not (ns.Consent and ns.Consent.Get("activity")) then
        return say("activity notes are off: allow them with /tsim comms activity on")
    end
    local ok, why = A.Post("lfg", text)
    if not ok then return say("could not send the note (" .. tostring(why) .. ")") end
    say(text == "" and "looking-for-group note cleared" or ("looking-for-group note sent for 15 minutes: " .. text))
end

function A.OnLevel(level)
    level = tonumber(level)
    if level then A.Post("lvl", "reached level " .. level) end
end

-- boss kills during one instance visit; the note goes out after leaving
local visit
function A.OnKill(name)
    local z = pc(_G.GetRealZoneText) or pc(_G.GetZoneText) or "?"
    if not visit then visit = { zone = tostring(z), n = 0 } end
    visit.n = visit.n + 1
end
function A.OnWorld()
    local inst = pc(_G.IsInInstance)
    if visit and not inst then
        local v = visit; visit = nil
        A.Post("clear", string.format("cleared %s (%d boss%s)", v.zone, v.n, v.n == 1 and "" or "es"))
    end
end

-- skill lines reaching 75/150/225/300; the first scan only sets the baseline
function A.ScanSkills()
    local list = ns.Compat.Professions()
    if #list == 0 then return end
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local db = _G.TorporSimCharDB
    local base = db.activitySkills
    local first = type(base) ~= "table"
    if first then base = {}; db.activitySkills = base end
    for _, p in ipairs(list) do
        local name, rank = p.name, p.rank
        if rank then
            local m = 0
            for _, v in ipairs(A.MILESTONES) do if rank >= v then m = v end end
            if not first and m > (base[name] or 0) and m > 0 then A.Post("prof", name .. " reached " .. m) end
            base[name] = m
        end
    end
end

function A.OnEvent(e, ...)
    if e == "PLAYER_LEVEL_UP" then A.OnLevel((...))
    elseif e == "ENCOUNTER_END" then local name, _, _, _, success = ...; if success == 1 then A.OnKill(name) end
    elseif e == "PLAYER_ENTERING_WORLD" then A.OnWorld()
    elseif e == "SKILL_LINES_CHANGED" then A.ScanSkills() end
end

-- asks for consent once, after the "net" question is answered (one popup at a time)
function A.AskLater(tries)
    local C = ns.Consent
    if not C or C.Answered("activity") then return end
    if C.Answered("net") and C.Ask("activity") then return end
    if (tries or 0) < 10 and _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(60, function() A.AskLater((tries or 0) + 1) end) end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LEVEL_UP", "ENCOUNTER_END", "PLAYER_ENTERING_WORLD", "SKILL_LINES_CHANGED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, ...) pcall(A.OnEvent, e, ...) end)
        A.frame = f
        if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(90, function() A.AskLater(0) end) end
    end)
end
return A
