-- TorporSim: calls to arms. A guild officer (roster rank index <= 1) types /tsim call <text>; guildmates' TorporSim shows a small banner
-- with a waypoint button. Signed site calls (Updates.Calls) show in the same banner. Comm kind "C" (consent "net"), one frame:
--   "1;<id>;<unix ts>;<mapID>;<x 0-100>;<y>;<text <= 60>"   (map, x, y may be empty)
-- Receivers (guild roster already checked by Comm) also check the sender's rank in the roster, the age (<= 30 min), parse strictly,
-- strip escapes, and accept at most 2 calls per sender per 10 min. A call lasts 30 min. Own code; idea from Olympus decrees.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = {}
ns.Calls = C

C.TTL, C.FUTURE, C.MAX_TEXT, C.MAX_RANK, C.PER_SENDER, C.WINDOW, C.KEEP = 1800, 300, 60, 1, 2, 600, 10
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.C = 1 end

local live, seen = {}, {}   -- live: in-game calls; seen: sender key -> { receive times }
C.live = live

local function wall() return (_G.time or os.time)() end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function pc(f, ...) if type(f) ~= "function" then return end; local r = { pcall(f, ...) }; if r[1] then return r[2], r[3], r[4] end end
local function norm(n) return tostring(n or ""):lower() end
local function short(n) return (norm(n):gsub("%-.*$", "")) end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.calls) ~= "table" then d.calls = {} end
    local c = d.calls
    if type(c.dismissed) ~= "table" then c.dismissed = {} end
    if type(c.played) ~= "table" then c.played = {} end
    return c
end
-- remembers an id with its time; old entries (> 2 days) and anything past 100 go
local function remember(set, id, now)
    set[id] = now
    local n = 0
    for k, t in pairs(set) do n = n + 1; if now - t > 172800 then set[k] = nil; n = n - 1 end end
    if n > 100 then for k in pairs(set) do if k ~= id then set[k] = nil end end end
end

function C.Clean(s)
    s = tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "")
    s = s:gsub("|", ""):gsub("[%z\1-\31\127]", ""):gsub(";", ",")
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

---------------------------------------------------------------- rank
-- rank index (0 = guild master) of a roster member by name; nil when unknown
function C.RankOf(name)
    local num, info = _G.GetNumGuildMembers, _G.GetGuildRosterInfo
    if type(num) ~= "function" or type(info) ~= "function" or type(name) ~= "string" or name == "" then return nil end
    local n = pc(num)
    if type(n) ~= "number" then return nil end
    local want, wshort = norm(name), short(name)
    for i = 1, math.min(n, 1000) do
        local rname, _, rank = pc(info, i)
        if type(rname) == "string" then
            local r = norm(rname)
            if r == want or (not r:find("-", 1, true) and r == wshort) or (not want:find("-", 1, true) and short(r) == want) then
                return tonumber(rank)
            end
        end
    end
end
function C.MyRank()
    local _, _, rank = pc(_G.GetGuildInfo, "player")
    return tonumber(rank)
end
local function isOfficer(rank) return type(rank) == "number" and rank <= C.MAX_RANK end

---------------------------------------------------------------- wire
function C.Encode(id, text, now, map, x, y)
    text = C.Clean(text):sub(1, C.MAX_TEXT)
    if text == "" or type(id) ~= "string" or not id:find("^%w+$") then return nil end
    local pos = (tonumber(map) and tonumber(x) and tonumber(y)) and string.format("%d;%.1f;%.1f", map, x, y) or ";;"
    return string.format("1;%s;%d;%s;%s", id, now, pos, text)
end

-- -> { id, title, ts, untilTs, map, x, y } | nil, reason
function C.Parse(body, now)
    if type(body) ~= "string" or #body > 200 then return nil, "format" end
    local id, ts, map, x, y, text = body:match("^1;(%w+);(%d+);(%d*);([%d%.]*);([%d%.]*);(.*)$")
    if not id or #id < 4 or #id > 12 then return nil, "format" end
    ts = tonumber(ts)
    if not ts or ts < 1e9 then return nil, "format" end
    if ts > now + C.FUTURE then return nil, "future" end
    if now - ts > C.TTL then return nil, "old" end
    map, x, y = tonumber(map), tonumber(x), tonumber(y)
    if (map or x or y) and not (map and x and y and map <= 99999 and x <= 100 and y <= 100) then return nil, "pos" end
    local title = C.Clean(text)
    if title == "" or #title > C.MAX_TEXT then return nil, "text" end
    return { id = id, title = title, zone = "", ts = ts, untilTs = ts + C.TTL, map = map, x = x, y = y, src = "game" }
end

-- Comm handler for kind "C"
function C.OnMessage(sender, body)
    local now = wall()
    local c, why = C.Parse(body, now)
    if not c then return false, why end
    if not isOfficer(C.RankOf(sender)) then return false, "rank" end
    for _, e in ipairs(live) do if e.id == c.id then return false, "dup" end end
    local k = short(sender)
    local list = seen[k] or {}
    for i = #list, 1, -1 do if now - list[i] > C.WINDOW then table.remove(list, i) end end
    if #list >= C.PER_SENDER then seen[k] = list; return false, "rate" end
    list[#list + 1] = now; seen[k] = list
    c.who = short(sender)
    live[#live + 1] = c
    while #live > C.KEEP do table.remove(live, 1) end
    C.Evaluate()
    return true
end

---------------------------------------------------------------- sending
function C.Pos()
    local W = ns.Way
    if not (W and W.PlayerPos) then return nil end
    local map, x, y = pc(W.PlayerPos)
    if map and x and y then return map, x, y end
end

-- /tsim call <text>: officers only. -> true | false, reason
function C.Send(text)
    if not isOfficer(C.MyRank()) then say("only the guild master and officers can send a call to arms"); return false, "rank" end
    if not (ns.Consent and ns.Consent.Get("net")) then say("calls need guild network talk: /tsim comms net on"); return false, "consent" end
    local id = ns.Codec.NewId()
    local now = wall()
    local map, x, y = C.Pos()
    local body = C.Encode(id, text, now, map, x, y)
    if not body then say("usage: /tsim call <text>"); return false, "body" end
    local mid, why = ns.Comm.Send("C", body, { prio = "NORMAL" })
    if not mid then say("could not send the call (" .. tostring(why) .. ")"); return false, why end
    local c = C.Parse(body, now)
    c.who = "me"
    live[#live + 1] = c
    say("call to arms sent for 30 minutes: " .. c.title)
    C.Evaluate()
    return true
end

---------------------------------------------------------------- reading
-- active calls from both sources, newest first
function C.Active(now)
    now = now or wall()
    local out = {}
    for i = #live, 1, -1 do if live[i].untilTs <= now then table.remove(live, i) end end
    for _, c in ipairs(live) do out[#out + 1] = c end
    if ns.Updates and ns.Updates.Calls then
        for _, c in ipairs(ns.Updates.Calls(now)) do
            c.src = "site"
            if c.zone ~= "" and ns.Way and ns.Way.MapByName then c.map = c.map or pc(ns.Way.MapByName, c.zone) end
            out[#out + 1] = c
        end
    end
    table.sort(out, function(a, b) if a.ts ~= b.ts then return a.ts > b.ts end return a.untilTs > b.untilTs end)
    return out
end
function C.IsDismissed(id) return db().dismissed[id] ~= nil end
function C.Dismiss(id)
    remember(db().dismissed, id, wall())
    C.Evaluate()
end
-- the newest active call that was not dismissed
function C.Pick(now)
    for _, c in ipairs(C.Active(now)) do if not C.IsDismissed(c.id) then return c end end
end

local function zoneOf(c)
    if c.zone and c.zone ~= "" then return c.zone end
    local C_Map = _G.C_Map
    if c.map and C_Map and C_Map.GetMapInfo then
        local i = pc(C_Map.GetMapInfo, c.map)
        if type(i) == "table" and type(i.name) == "string" then return i.name end
    end
    return ""
end
function C.Line(c, now)
    local z = zoneOf(c)
    local left = math.max(1, math.ceil((c.untilTs - (now or wall())) / 60))
    return "Call to arms: " .. c.title .. (z ~= "" and (" \194\183 " .. z) or "") .. " \194\183 " .. left .. "m left"
end

function C.Waypoint(c)
    local W = ns.Way
    local z = zoneOf(c)
    if W and W.Set and c.map and c.x and c.y then return W.Set({ { map = c.map, x = c.x, y = c.y, text = c.title } }) end
    say(z ~= "" and ("no exact spot in this call; go to " .. z) or "no position in this call")
end

function C.List()
    local list = C.Active()
    if #list == 0 then return say("no active calls to arms") end
    local now = wall()
    for _, c in ipairs(list) do say(C.Line(c, now) .. (c.who and (" (" .. c.who .. ")") or "")) end
end

function C.Command(arg)
    arg = (arg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if arg == "" then return C.List() end
    return C.Send(arg)
end

---------------------------------------------------------------- banner
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function inInstance() return pc(_G.IsInInstance) and true or false end
local frame

local function build()
    local T = ns.Theme
    if frame or not (T and _G.CreateFrame and _G.UIParent) then return frame end
    local ok = pcall(function()
        local f = _G.CreateFrame("Frame", nil, _G.UIParent) -- owner art: calltoarms_banner.tga (1024x256, horn left, centre empty)
        f.art = f:CreateTexture(nil, "BACKGROUND"); f.art:SetAllPoints(); f.art:SetTexture(T.MEDIA .. "calltoarms_banner.tga")
        f:SetSize(480, 120); f:SetFrameStrata("DIALOG"); f:SetClampedToScreen(true)
        local p = db().pos
        if type(p) == "table" and tonumber(p[2]) and tonumber(p[3]) then f:SetPoint("TOP", _G.UIParent, "BOTTOMLEFT", p[2], p[3])
        else f:SetPoint("TOP", _G.UIParent, "TOP", 0, -60) end
        f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            local x, y = self:GetCenter(); local top = self:GetTop()
            if x and top then db().pos = { "TOP", x, top } end
        end)
        local x = T.Button(f, "X", 22, function() if f.call then C.Dismiss(f.call.id) end end, false, 20)
        x:SetPoint("TOPRIGHT", -14, -14)
        local w = T.Button(f, "Waypoint", 70, function() if f.call then C.Waypoint(f.call) end end, true, 20)
        w:SetPoint("BOTTOMRIGHT", -14, 16)
        f.text = T.Text(f, "", T.C.white, true) -- the call text, centred in the empty middle of the banner
        f.text:SetPoint("CENTER", 0, 0); f.text:SetWidth(250); f.text:SetJustifyH("CENTER"); f.text:SetWordWrap(true)
        f.wp = w
        frame = f
    end)
    return ok and frame or nil
end

-- decides what the banner shows right now; plays the warning once per id. -> the call shown | nil
function C.Evaluate(now)
    now = now or wall()
    local c = C.Pick(now)
    if c and (inCombat() or inInstance()) then c = nil end -- combat end / leaving the instance runs this again
    local f = build()
    if f then
        if c then
            f.call = c
            f.text:SetText(C.Line(c, now))
            f.wp:SetEnabled(c.x ~= nil and c.map ~= nil)
            f:Show()
        else f.call = nil; f:Hide() end
    end
    if c then
        local d = db()
        if not d.played[c.id] then
            remember(d.played, c.id, now)
            local kit = _G.SOUNDKIT
            pc(_G.PlaySound, kit and kit.RAID_WARNING or 8959)
        end
    end
    return c
end

---------------------------------------------------------------- wiring
if ns.Comm then ns.Comm.Register("C", C.OnMessage, "net") end
if ns.On then ns.On("SITE", function() pc(C.Evaluate) end) end

-- /tsim call and /tsim calls (UI.lua owns the command table; same wrap as Queue.lua)
local UI = ns.UI
if UI and UI.Slash then
    local old = UI.Slash
    UI.Slash = function(msg)
        local w, r = tostring(msg or ""):match("^%s*(%S+)%s*(.-)%s*$")
        w = w and w:lower()
        if w == "call" then return C.Send(r) end
        if w == "calls" then return C.List() end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = UI.Slash end
    if type(UI.Commands) == "table" then
        UI.Commands[#UI.Commands + 1] = { "Settings", { "call" }, "/tsim call <text>", "officers: a call to arms for 30 minutes (banner + waypoint for guildmates); /tsim calls lists them", function(r) return C.Command(r) end }
    end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_ENTERING_WORLD" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function() pcall(C.Evaluate) end)
        C.frame = f
        if _G.C_Timer and _G.C_Timer.After then
            local function tick() pcall(C.Evaluate); _G.C_Timer.After(30, tick) end
            _G.C_Timer.After(30, tick)
        end
    end)
end
return C
