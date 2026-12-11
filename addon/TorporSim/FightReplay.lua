-- TorporSim: boss fight replays. While a boss fight runs in a dungeon or raid, a C_Timer ticker samples every group member's place
-- (UnitPosition in the instance's yards; yours through Trail.lua's Where), health and dead/alive, and boss1's health. No ticker and no
-- OnUpdate outside a fight. WoW Forever is a Midnight-era client: whatever the game keeps secret (combat, instances) reads as "no data",
-- and the first sample of each fight notes what the game gave (av: "p=ok g=secret b=nil": you, the group, boss1).
-- When the game hid the group's places, your own track goes to guildmates' TorporSim after the fight, out of combat (Comm kind "F",
-- consent "podium", Comm's token bucket), so every TorporSim user still shows. TorporSync uploads the fights of a guild run with the run.
-- TorporSimDB.chars["Name-Realm"].replays = { v = 1, list = { fight, ... } } newest last; 40 fights, 12 per run, 1 MB in all.
--   fight = { t = unix start, d = secs, hz, inst = instance id, n = instance name, boss, e = encounter id, ok = 1 kill | 0 wipe,
--     av, u = { { n = "First Surname", c = "CLASS", g = 1 guildmate, me = 1, s = "c" (from comms), d = track } }, bh = boss track,
--     ev = "t,i;..." deaths (t = sample index from 0, i = index into u) }
-- Track: a sample a tick, ";" between: "" = as the sample before, "-" = no data, "dx,dy[,h]" = moved by dx,dy whole yards from the last
-- known place (the first from 0,0; x = UnitPosition's first return, north, y its second, west), h = health in 5% steps 0..20 (0 = dead)
-- when it changed, "!h" = health only. Boss track: "" | "-" | h (0..20).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local FR = {}
ns.FightReplay = FR

FR.HZ, FR.RAID_HZ, FR.MAXDUR = 2, 1, 900          -- samples a second (party / raid); a fight is cut at 15 min
FR.KEEP, FR.PER_RUN, FR.BYTES = 40, 12, 1000000    -- fights kept, per run, characters of tracks in all
FR.MAXLEN, FR.MAXU, FR.EVLEN = 6000, 40, 1900       -- a track's characters (more: the rest reads "no data"), units a fight, deaths text
FR.SHARE, FR.SHARE_RAID = 4000, 1050               -- bytes of a shared track: 20 frames in a party, 5 in a raid (40 senders fit Comm.IN_TOTAL)

local floor, min, max, abs = math.floor, math.min, math.max, math.abs
local function NS(v) if ns.NoSecret then return ns.NoSecret(v) end return v end
local function num(v) v = NS(v); if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function pc(f, ...) if type(f) ~= "function" then return nil end local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, table.maxn(r)) end end
local function now() return (_G.time or os.time)() end
local function enabled() return not (ns.Settings and ns.Settings.Get and ns.Settings.Get("fightReplay") == false) end
local function key() return (pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?") end

local function store()
    _G.TorporSimDB = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.chars) ~= "table" then d.chars = {} end
    local k = key()
    if type(d.chars[k]) ~= "table" then d.chars[k] = {} end
    local e = d.chars[k]
    if type(e.replays) ~= "table" or type(e.replays.list) ~= "table" then e.replays = { v = 1, list = {} } end
    return e.replays
end
FR.Store = store

---------------------------------------------------------------- track codec (pure)
-- one decode step: state { x, y, h, lx, ly, lh } (x/y/h = this sample, lx/ly/lh = last known) and a token -> the same state, updated
local function step(s, tok)
    if tok == "" then return s end
    if tok == "-" then s.x, s.y, s.h = nil, nil, nil; return s end
    local hh = tok:match("^!(%d+)$")
    if hh then s.x, s.y, s.h = nil, nil, tonumber(hh); s.lh = s.h; return s end
    local dx, dy, h = tok:match("^(%-?%d+),(%-?%d+),?(%d*)$")
    if not dx then s.x, s.y, s.h = nil, nil, nil; return s end -- a damaged token reads as no data
    s.x, s.y = (s.lx or 0) + tonumber(dx), (s.ly or 0) + tonumber(dy)
    s.lx, s.ly = s.x, s.y
    if h ~= "" then s.lh = tonumber(h) end
    s.h = s.lh
    return s
end

-- an encoder: enc(x|nil, y, h|nil) -> the token for this sample
function FR.Encoder()
    local s, first = {}, true
    return function(x, y, h)
        local tok
        if x then
            local nh = h or s.lh
            if not first and s.x == x and s.y == y and s.h == nh then tok = ""
            else tok = (x - (s.lx or 0)) .. "," .. (y - (s.ly or 0)) .. ((h and h ~= s.lh) and ("," .. h) or "") end
        elseif h then tok = (not first and s.x == nil and s.h == h) and "" or ("!" .. h)
        else tok = (not first and s.x == nil and s.h == nil) and "" or "-" end
        first = false
        step(s, tok)
        return tok
    end
end

-- track -> xs, ys, hs (arrays of n; nil holes = no data)
function FR.Decode(d, n)
    local xs, ys, hs, s, i = {}, {}, {}, {}, 0
    for tok in ((d or "") .. ";"):gmatch("([^;]*);") do
        i = i + 1
        if n and i > n then break end
        step(s, tok)
        xs[i], ys[i], hs[i] = s.x, s.y, s.h
    end
    return xs, ys, hs, i
end

-- boss track -> hs
function FR.DecodeBoss(d)
    local hs, i, h = {}, 0, nil
    for tok in ((d or "") .. ";"):gmatch("([^;]*);") do
        i = i + 1
        if tok == "-" then h = nil elseif tok ~= "" then h = tonumber(tok) end
        hs[i] = h
    end
    return hs
end

-- a track sampled at hzFrom, started `shift` seconds after the fight -> the same at hzTo from the fight's start, at most maxLen characters
function FR.Resample(d, hzFrom, hzTo, shift, n, maxLen)
    local xs, ys, hs, m = FR.Decode(d)
    local enc, out, len = FR.Encoder(), {}, 0
    for i = 1, n do
        local j = floor(((i - 1) / hzTo - (shift or 0)) * hzFrom + 0.5) + 1
        local tok
        if j >= 1 and j <= m then tok = enc(xs[j], ys[j], hs[j]) else tok = enc(nil, nil, nil) end
        len = len + #tok + 1
        if maxLen and len > maxLen then break end
        out[i] = tok
    end
    return table.concat(out, ";")
end

---------------------------------------------------------------- reading the game
local function hp5(unit)
    local dead = NS(pc(_G.UnitIsDeadOrGhost, unit))
    if dead == true then return 0 end
    local h, m = num(pc(_G.UnitHealth, unit)), num(pc(_G.UnitHealthMax, unit))
    if not h or not m or m <= 0 then return nil end
    return max(h > 0 and 1 or 0, min(20, floor(h / m * 20 + 0.5)))
end
FR.Health = hp5

-- the instance id and name, or nil outside a party/raid instance
local function instance()
    local name, ty, _, _, _, _, _, id = pc(_G.GetInstanceInfo)
    id, ty = num(id), NS(ty)
    if (ty == "party" or ty == "raid") and id then return id, type(NS(name)) == "string" and name or nil end
end

-- whole yards in the instance, or nil (and why: "secret", "nil", "map" = another map)
local function place(unit, iid)
    local ok, a, b, _, id
    if unit == "player" and ns.Trail and ns.Trail.Where then
        local ok2, m, x, y, w = pcall(ns.Trail.Where) -- Trail.lua's instance-aware read: instance id, yards x2, w = instance mode
        if ok2 and m == iid and w and x then return floor(x / 2 + 0.5), floor(y / 2 + 0.5) end
    end
    ok, a, b, _, id = pcall(_G.UnitPosition or error, unit)
    if not ok then return nil, "nil" end
    if (ns.IsSecret and (ns.IsSecret(a) or ns.IsSecret(b))) then return nil, "secret" end
    a, b, id = num(a), num(b), num(id)
    if not a or not b or (a == 0 and b == 0) then return nil, "nil" end
    if id ~= iid then return nil, "map" end
    return floor(a + 0.5), floor(b + 0.5)
end
FR.Place = place

local function unitInfo(unit)
    local n = ns.UnitFullName and ns.UnitFullName(unit) or NS(pc(_G.UnitName, unit))
    local _, c = pc(_G.UnitClass, unit)
    c = NS(c)
    local g = NS(pc(_G.UnitIsInMyGuild, unit))
    return type(n) == "string" and n:sub(1, 60) or "?", type(c) == "string" and c:sub(1, 20) or "?", g == true and 1 or nil
end

local function roster()
    local out = { "player" }
    local n = num(pc(_G.GetNumGroupMembers)) or 0
    if NS(pc(_G.IsInRaid)) == true then
        for i = 1, min(n, FR.MAXU) do
            local u = "raid" .. i
            if NS(pc(_G.UnitIsUnit, u, "player")) ~= true and NS(pc(_G.UnitExists, u)) ~= false then out[#out + 1] = u end
        end
    else
        for i = 1, min(n - 1, 4) do out[#out + 1] = "party" .. i end
    end
    return out
end

---------------------------------------------------------------- recording
local cur -- { f, units = { { unit, enc, buf, len, h } }, boss = { enc state }, n, hz, ticker, ev = {}, gOk }
FR.Current = function() return cur end

local function bossTok(c)
    local h = NS(pc(_G.UnitExists, "boss1")) ~= false and hp5("boss1") or nil
    local tok = (c.n > 1 and h == c.bh) and "" or (h and tostring(h) or "-")
    c.bh = h
    return tok
end

-- one sample of everyone (the ticker; tests call it)
function FR.Tick()
    local c = cur
    if not c then return end
    if c.n >= FR.MAXDUR * c.hz then return FR.Stop() end
    c.n = c.n + 1
    local iid = c.f.inst
    if c.n == 1 then -- what the game gives, once a fight
        local function w(u) local x, why = place(u, iid); return x and "ok" or why or "nil" end
        local bw, ok, a = "nil", pcall(_G.UnitPosition or error, "boss1")
        if ok and ns.IsSecret and ns.IsSecret(a) then bw = "secret" elseif ok and num(a) then bw = "ok" end
        c.f.av = string.format("p=%s g=%s b=%s", w("player"), #c.units > 1 and w(c.units[2].unit) or "none", bw)
    end
    for i, u in ipairs(c.units) do
        local x, y = place(u.unit, iid)
        if x and i > 1 then c.gOk = true end
        local h = hp5(u.unit)
        local tok = u.enc(x, y, h)
        -- a full track takes nothing more (the encoder's state moved on: a later token would decode wrong); the rest reads no data
        if not u.full and u.len + #tok + 1 <= FR.MAXLEN then u.buf[#u.buf + 1] = tok; u.len = u.len + #tok + 1 else u.full = true end
        if h == 0 and u.h ~= 0 and u.h ~= nil and c.evLen < FR.EVLEN then
            local e = (c.n - 1) .. "," .. i
            c.ev[#c.ev + 1] = e; c.evLen = c.evLen + #e + 1
        end
        if h then u.h = h end
    end
    c.bbuf[#c.bbuf + 1] = bossTok(c)
end

function FR.Start(boss, eid, t)
    if cur or not enabled() then return false end
    local iid, iname = instance()
    if not iid then return false end
    local units = roster()
    local hz = #units > 5 and FR.RAID_HZ or FR.HZ
    local f = { t = t or now(), hz = hz, inst = iid, n = iname and iname:sub(1, 60) or nil, boss = type(boss) == "string" and boss:sub(1, 60) or nil,
        e = num(eid), u = {} }
    cur = { f = f, units = {}, n = 0, hz = hz, ev = {}, evLen = 0, bbuf = {}, at = num(pc(_G.GetTime)) }
    for i, unit in ipairs(units) do
        local n, c, g = unitInfo(unit)
        cur.units[i] = { unit = unit, enc = FR.Encoder(), buf = {}, len = 0 }
        f.u[i] = { n = n, c = c, g = g, me = i == 1 and 1 or nil }
    end
    local CT = _G.C_Timer
    if CT and type(CT.NewTicker) == "function" then cur.ticker = CT.NewTicker(1 / hz, function() pcall(FR.Tick) end) end
    pcall(FR.Tick)
    return true
end

local function size(f)
    local n = #(f.bh or "") + #(f.ev or "")
    for _, u in ipairs(f.u or {}) do n = n + #(u.d or "") + 40 end
    return n
end

-- the fight's run (the tracker's live run start), for the cap per run
local function runOf() local TR = ns.Tracker; local r = TR and TR.Run and TR.Run(); return type(r) == "table" and r.t0 or nil end

local function trimAll()
    local l = store().list
    local total = 0
    for _, x in ipairs(l) do total = total + size(x) end
    while #l > 1 and (#l > FR.KEEP or total > FR.BYTES) do total = total - size(table.remove(l, 1)) end
end

local function keep(f)
    local st = store()
    local l = st.list
    l[#l + 1] = f
    local per = 0
    for i = #l, 1, -1 do
        if f.r0 and l[i].r0 == f.r0 then per = per + 1; if per > FR.PER_RUN then table.remove(l, i) end end
    end
    trimAll()
end

local pending = {} -- tracks that came over comms while their fight still ran

-- ends the fight: ok = 1 kill, 0 wipe, nil unknown. -> the stored fight or nil (a fight without any place is not kept)
function FR.Stop(ok)
    local c = cur
    if not c then return nil end
    cur = nil
    if c.ticker then pcall(c.ticker.Cancel, c.ticker) end
    local f = c.f
    f.d = math.ceil(c.n / c.hz)
    f.ok = ok
    f.r0 = runOf()
    f.bh = table.concat(c.bbuf, ";")
    f.ev = #c.ev > 0 and table.concat(c.ev, ";") or nil
    local any = false
    for i, u in ipairs(c.units) do
        f.u[i].d = table.concat(u.buf, ";")
        if f.u[i].d:find("%d,") then any = true end
    end
    f.gOk = c.gOk and 1 or nil
    if not any and #pending == 0 then return nil end
    keep(f)
    for _, p in ipairs(pending) do pcall(FR.Merge, p[1], p[2]) end
    pending = {}
    FR.last = f
    if not c.gOk then FR.ShareSoon(f) end
    return f
end

---------------------------------------------------------------- comms: my own track to guildmates (only when the game hid the group)
-- "1;<t>;<inst>;<encounter or 0>;<hz>;<class>;<track>"
function FR.Payload(f, cap)
    local me = f.u and f.u[1]
    if not (me and me.d) then return nil end
    local d = me.d
    local hz = f.hz
    if #d > cap then -- 1 Hz, then fewer, until it fits
        for _, h in ipairs({ 1, 0.5, 0.25, 0.1 }) do
            if h < hz then d = FR.Resample(me.d, f.hz, h, 0, math.ceil((f.d or 0) * h), cap); hz = h; if #d <= cap then break end end
        end
    end
    if #d > cap then return nil end
    return string.format("1;%d;%d;%d;%s;%s;%s", f.t, f.inst, f.e or 0, tostring(hz), ((me.c or "?"):gsub("[^%u]", "")), d)
end

function FR.Share(f)
    local C, CM = ns.Consent, ns.Comm
    if not (C and C.Current and C.Current("podium") and CM and CM.Send) then return nil, "consent" end
    local p = FR.Payload(f, #f.u > 5 and FR.SHARE_RAID or FR.SHARE)
    if not p then return nil, "size" end
    return CM.Send("F", p)
end
function FR.ShareSoon(f)
    local CT = _G.C_Timer
    if CT and CT.After then CT.After(1 + math.random() * 4, function() pcall(FR.Share, f) end) else pcall(FR.Share, f) end
end

function FR.Parse(body)
    if type(body) ~= "string" or #body > FR.SHARE + 80 then return nil end
    local t, inst, e, hz, c, d = body:match("^1;(%d+);(%d+);(%d+);([%d%.]+);(%u*);([%-%d,;!]*)$")
    hz = tonumber(hz)
    if not t or not hz or hz <= 0 or hz > 4 then return nil end
    return { t = tonumber(t), inst = tonumber(inst), e = tonumber(e), hz = hz, c = c ~= "" and c:sub(1, 20) or "?", d = d }
end

-- a guildmate's track into my fight of the same instance and start (+-60 s): theirs replaces a unit of theirs without any place
function FR.Merge(sender, p)
    local key = ns.NameKey and ns.NameKey(sender) or tostring(sender or ""):lower()
    if not key or key == "" then return false end
    for i = #store().list, 1, -1 do
        local f = store().list[i]
        if f.inst == p.inst and abs(f.t - p.t) <= 60 and (p.e == 0 or not f.e or f.e == p.e) then
            -- only a guildmate who was in my group (the roster at the pull, UnitIsInMyGuild): the same name, or the same first name when
            -- one side has no surname. Never a new unit, never a pug (their name would go up with the run)
            local hit, n = nil, 0
            for _, u in ipairs(f.u) do
                local uk = ns.NameKey and ns.NameKey(u.n) or tostring(u.n):lower()
                local same = uk == key or ((not uk:find(" ", 1, true) or not key:find(" ", 1, true)) and uk:match("^[^ ]+") == key:match("^[^ ]+"))
                if u.g == 1 and not u.me and same then hit, n = u, n + 1 end
            end
            -- two guildmates of that first name in the group: whose track it is cannot be told, so neither gets it
            if n ~= 1 or (hit.d or ""):find("%d,") then return false end -- (or the game gave their places already)
            hit.d, hit.s = FR.Resample(p.d, p.hz, f.hz, p.t - f.t, math.ceil((f.d or 0) * f.hz), FR.MAXLEN), "c"
            trimAll()
            return true
        end
    end
    return false
end

function FR.OnShare(sender, body)
    local p = FR.Parse(body)
    if not p then return false, "parse" end
    if cur then if #pending < FR.MAXU then pending[#pending + 1] = { sender, p } end return true end
    return FR.Merge(sender, p)
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.F = 20 end
if ns.Comm then
    ns.Comm.Register("F", FR.OnShare, "podium")
    if ns.Comm.INSTANCE_OK then ns.Comm.INSTANCE_OK.F = true end -- leaves after the fight while still inside (never in combat)
end

---------------------------------------------------------------- the run's fights (History.lua runs; TorporSync uses the same window)
function FR.ForRun(r)
    local out = {}
    if type(r) ~= "table" then return out end
    local s = tonumber(r.start) or ((tonumber(r.when) or 0) - (tonumber(r.dur) or 0))
    local e = tonumber(r.when) or s
    for _, f in ipairs(store().list) do if f.t >= s - 120 and f.t <= e + 120 then out[#out + 1] = f end end
    return out
end

---------------------------------------------------------------- the replay view (Dungeons & Raids > History, the run's detail pane)
-- One frame, reused: fight buttons, the fight drawn on a dark field fitted to where everyone went (no dungeon map art: neither the
-- client nor OpenMap gives a dungeon floor's world bounds), class-coloured dots (yours ringed), skulls where someone died, boss health,
-- a timeline with death ticks, play/pause and speed. Playback is a C_Timer ticker while playing and shown, nothing else.
local V, sel, decoded, playing, speed, tnow = nil, nil, nil, nil, 1, 0
local SPEEDS = { 1, 2, 4, 8 }
local DOT, SKULL = "Interface\\AddOns\\TorporSim\\Media\\map_guildmate.blp", "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"

-- the fight decoded: { n, hz, units = { { xs, ys, hs, c, n, me } }, boss, deaths = { { i, k } }, x0, x1, y0, y1 }
function FR.Prepare(f)
    local n = math.max(1, math.ceil((f.d or 0) * (f.hz or 1)))
    local P = { n = n, hz = f.hz or 1, units = {}, boss = FR.DecodeBoss(f.bh), deaths = {} }
    local x0, x1, y0, y1
    for _, u in ipairs(f.u or {}) do
        local xs, ys, hs = FR.Decode(u.d, n)
        for i = 1, n do
            local x, y = xs[i], ys[i]
            if x then x0, x1, y0, y1 = math.min(x0 or x, x), math.max(x1 or x, x), math.min(y0 or y, y), math.max(y1 or y, y) end
        end
        P.units[#P.units + 1] = { xs = xs, ys = ys, hs = hs, c = u.c, n = u.n, me = u.me }
    end
    for t, i in tostring(f.ev or ""):gmatch("(%d+),(%d+)") do P.deaths[#P.deaths + 1] = { tonumber(t) + 1, tonumber(i) } end
    if x0 then
        local pad = math.max(5, (math.max(x1 - x0, y1 - y0)) * 0.08)
        P.x0, P.x1, P.y0, P.y1 = x0 - pad, x1 + pad, y0 - pad, y1 + pad
    end
    return P
end

-- yards -> 0..1 across (east) and down (south) of the field, keeping the aspect; x north, y west
function FR.Project(P, x, y, w, h)
    local sx, sy = P.y1 - P.y0, P.x1 - P.x0 -- across = west..east (y), down = north..south (x)
    local k = math.min(w / math.max(sx, 1), h / math.max(sy, 1))
    local ox, oy = (w - sx * k) / 2, (h - sy * k) / 2
    return ox + (P.y1 - y) * k, oy + (P.x1 - x) * k
end

local function fmt(s) s = math.floor(s); return string.format("%d:%02d", math.floor(s / 60), s % 60) end

local function render()
    if not (V and decoded) then return end
    local P = decoded
    local i = math.min(P.n, math.floor(tnow * P.hz) + 1)
    local w, h = V.field:GetWidth(), V.field:GetHeight()
    local T = ns.Theme
    for k, u in ipairs(P.units) do
        local d = V.dots[k]
        if not d then d = V.field:CreateTexture(nil, "OVERLAY"); d:SetTexture(DOT); V.dots[k] = d end
        local x, y = u.xs[i], u.ys[i]
        if x and P.x0 then
            local px, py = FR.Project(P, x, y, w, h)
            local sz = u.me and 14 or 10
            d:SetSize(sz, sz); d:ClearAllPoints(); d:SetPoint("CENTER", V.field, "TOPLEFT", px, -py)
            local c = T and T.ClassColor(u.c) or { 1, 1, 1 }
            if u.hs[i] == 0 then d:SetVertexColor(0.4, 0.4, 0.4) else d:SetVertexColor(c[1], c[2], c[3]) end
            d:Show()
        else d:Hide() end
    end
    for k = #P.units + 1, #V.dots do V.dots[k]:Hide() end
    local sk = 0
    for _, dd in ipairs(P.deaths) do
        local u = P.units[dd[2]]
        local j = dd[1]
        while u and j >= 1 and not u.xs[j] do j = j - 1 end
        if u and dd[1] <= i and j >= 1 and P.x0 then
            sk = sk + 1
            local s = V.skulls[sk]
            if not s then s = V.field:CreateTexture(nil, "ARTWORK"); s:SetTexture(SKULL); s:SetSize(14, 14); V.skulls[sk] = s end
            local px, py = FR.Project(P, u.xs[j], u.ys[j], w, h)
            s:ClearAllPoints(); s:SetPoint("CENTER", V.field, "TOPLEFT", px, -py); s:Show()
        end
    end
    for k = sk + 1, #V.skulls do V.skulls[k]:Hide() end
    local bh = P.boss[i]
    V.boss:SetWidth(math.max(1, (V.field:GetWidth() - 8) * (bh or 0) / 20)); V.boss:SetShown(bh ~= nil)
    V.bossText:SetText(bh and string.format("%s %d%%", sel.boss or "Boss", bh * 5) or (sel.boss or ""))
    V.time:SetText(fmt(tnow) .. " / " .. fmt((P.n - 1) / P.hz))
end

function FR.Pause()
    if playing then pcall(playing.Cancel, playing); playing = nil end
    if V then V.play:SetText("Play") end
end
local function play()
    if playing or not decoded then return FR.Pause() end
    local CT = _G.C_Timer
    if not (CT and CT.NewTicker) then return end
    if tnow >= (decoded.n - 1) / decoded.hz then tnow = 0 end
    V.play:SetText("Pause")
    playing = CT.NewTicker(0.1, function()
        if not (V and V.f:IsVisible()) then return FR.Pause() end
        tnow = math.min((decoded.n - 1) / decoded.hz, tnow + 0.1 * speed)
        V.slider:SetValue(tnow)
        if tnow >= (decoded.n - 1) / decoded.hz then FR.Pause() end
    end)
end

local function build()
    local T = ns.Theme
    V = { dots = {}, skulls = {}, btns = {}, ticks = {} }
    local f = T.Panel(nil, T.C.panel)
    V.f = f
    V.head = T.Section(f, "Fight replay", 8, -6)
    V.field = T.Panel(f, { 0.05, 0.05, 0.06, 1 }, T.C.border)
    V.bossBg = T.Fill(V.field, { 0.2, 0.05, 0.05, 0.9 }); V.bossBg:SetHeight(10)
    V.bossBg:SetPoint("TOPLEFT", 4, -4); V.bossBg:SetPoint("TOPRIGHT", -4, -4)
    V.boss = T.Fill(V.field, { 0.8, 0.15, 0.1, 1 }, "OVERLAY"); V.boss:SetHeight(10); V.boss:SetPoint("TOPLEFT", 4, -4)
    V.bossText = T.Text(V.field, ""); V.bossText:SetPoint("TOPLEFT", 6, -16)
    V.note = T.Text(f, "", T.C.muted)
    V.play = T.Button(f, "Play", 64, function() play() end)
    V.speed = T.Button(f, "1x", 40, function()
        local k = 1
        for i, s in ipairs(SPEEDS) do if s == speed then k = i end end
        speed = SPEEDS[k % #SPEEDS + 1]; V.speed:SetText(speed .. "x")
    end)
    local sl = _G.CreateFrame("Slider", nil, f, "BackdropTemplate")
    sl:SetOrientation("HORIZONTAL"); sl:SetHeight(14); sl:SetMinMaxValues(0, 1); sl:SetValueStep(0.1)
    T.Backdrop(sl, T.C.panel2, T.C.border)
    sl:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    sl:SetScript("OnValueChanged", function(_, v) tnow = v; render() end)
    V.slider = sl
    V.time = T.Text(f, "0:00")
    f:SetScript("OnHide", function() FR.Pause() end)
end

local function pick(f)
    FR.Pause()
    sel, decoded, tnow = f, FR.Prepare(f), 0
end

-- draws the fights of run `r` at x, y of `parent` (the History detail pane), w wide -> the y under it (unchanged when it has none);
-- refresh() redraws the page after a fight button changed the height
function FR.Draw(parent, x, y, w, r, refresh)
    local list = FR.ForRun(r)
    if #list == 0 or not _G.CreateFrame or not ns.Theme then if V then V.f:Hide() end return y end
    if not V then build() end
    local f, T = V.f, ns.Theme
    f:SetParent(parent); f:ClearAllPoints(); f:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y); f:SetWidth(w)
    local found = false
    for _, x2 in ipairs(list) do if x2 == sel then found = true end end
    if not found then pick(list[#list]) end
    -- fight buttons (wrapping)
    local bx, by = 8, 26
    for i, fi in ipairs(list) do
        local b = V.btns[i]
        if not b then b = T.Button(f, "", 120, nil, false, 20); V.btns[i] = b end
        b:SetText(string.format("%s %s", (fi.boss or "Fight"):sub(1, 16), fi.ok == 1 and "(kill)" or fi.ok == 0 and "(wipe)" or ""))
        b:SetScript("OnClick", function() pick(fi); if refresh then refresh() else FR.Draw(parent, x, y, w, r) end end)
        if bx + 124 > w then bx, by = 8, by + 24 end
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", bx, -by); b:Show()
        b:SetAlpha(fi == sel and 1 or 0.6)
        bx = bx + 124
    end
    for i = #list + 1, #V.btns do V.btns[i]:Hide() end
    by = by + 26
    local fh = math.floor(math.min(320, math.max(160, (w - 16) * 0.6)))
    V.field:ClearAllPoints(); V.field:SetPoint("TOPLEFT", 8, -by); V.field:SetSize(w - 16, fh)
    by = by + fh + 6
    V.play:ClearAllPoints(); V.play:SetPoint("TOPLEFT", 8, -by)
    V.speed:ClearAllPoints(); V.speed:SetPoint("LEFT", V.play, "RIGHT", 4, 0)
    V.slider:ClearAllPoints(); V.slider:SetPoint("LEFT", V.speed, "RIGHT", 8, 0); V.slider:SetWidth(math.max(60, w - 16 - 64 - 40 - 12 - 80))
    V.time:ClearAllPoints(); V.time:SetPoint("LEFT", V.slider, "RIGHT", 6, 0)
    local P = decoded
    local last = math.max(0.1, (P.n - 1) / P.hz)
    V.slider:SetMinMaxValues(0, last)
    for k, dd in ipairs(P.deaths) do -- red ticks on the timeline where someone died
        local tk = V.ticks[k]
        if not tk then tk = T.Fill(V.slider, { 0.9, 0.2, 0.2, 1 }, "OVERLAY"); tk:SetSize(2, 14); V.ticks[k] = tk end
        tk:ClearAllPoints(); tk:SetPoint("LEFT", V.slider, "LEFT", (V.slider:GetWidth() - 2) * ((dd[1] - 1) / P.hz) / last, 0); tk:Show()
    end
    for k = #P.deaths + 1, #V.ticks do V.ticks[k]:Hide() end
    by = by + 26
    local who = 0
    for _, u in ipairs(P.units) do if next(u.xs) then who = who + 1 end end
    V.note:ClearAllPoints(); V.note:SetPoint("TOPLEFT", 8, -by); V.note:SetWidth(w - 16)
    V.note:SetText(string.format("%d of %d shown%s. Positions are what the game gave (%s); guildmates with TorporSim fill in the rest.", who, #P.units,
        P.x0 and "" or " (no positions in this fight)", sel.av or "?"))
    by = by + 30
    f:SetHeight(by)
    f:Show()
    V.slider:SetValue(math.min(tnow, last))
    render()
    return y + by + 6
end
function FR.Hide() if V then V.f:Hide() end end

---------------------------------------------------------------- events
local function bossInSight()
    if NS(pc(_G.UnitExists, "boss1")) == true then return true end
    local lv, cl = num(pc(_G.UnitLevel, "target")), NS(pc(_G.UnitClassification, "target"))
    return lv == -1 or cl == "worldboss"
end
local H = {
    ENCOUNTER_START = function(eid, name)
        if cur and not cur.f.e then cur.f.e, cur.f.boss = num(eid), type(NS(name)) == "string" and name:sub(1, 60) or cur.f.boss; return end -- started at the pull
        FR.Start(NS(name), NS(eid))
    end,
    ENCOUNTER_END = function(_, _, _, _, ok) if cur then FR.Stop(NS(ok) == 1 and 1 or 0) end end,
    PLAYER_REGEN_DISABLED = function() if not cur and instance() and bossInSight() then FR.Start(NS(pc(_G.UnitName, "boss1")) or NS(pc(_G.UnitName, "target"))) end end,
    INSTANCE_ENCOUNTER_ENGAGE_UNIT = function() if not cur and NS(pc(_G.InCombatLockdown)) == true and instance() and bossInSight() then FR.Start(NS(pc(_G.UnitName, "boss1"))) end end,
    -- out of combat: the end of a fight without an encounter (you dead in an encounter: ENCOUNTER_END ends it)
    PLAYER_REGEN_ENABLED = function() if cur and not cur.f.e then FR.Stop() end end,
    PLAYER_LEAVING_WORLD = function() if cur then FR.Stop() end end,
}
function FR.OnEvent(e, ...) local h = H[e]; if h then pcall(h, ...) end end

function FR.Command(arg)
    arg = (arg or ""):lower():match("^%s*(%a*)")
    if ns.Settings and ns.Settings.Set and (arg == "on" or arg == "off") then ns.Settings.Set("fightReplay", arg == "on") end
    if arg == "probe" then
        local iid = instance() or -1
        local function one(u)
            local x, why = place(u, iid)
            return u .. "=" .. (x and "ok" or (why or "nil"))
        end
        local h = {}
        for _, u in ipairs({ "player", "party1", "raid2", "target", "boss1" }) do h[#h + 1] = one(u) .. "(hp " .. tostring(hp5(u)) .. ")" end
        print("TorporSim fight probe" .. (iid == -1 and " (not in an instance)" or "") .. ": " .. table.concat(h, " "))
        return
    end
    print(string.format("TorporSim fight replays: %d kept; recording is %s (/tsim fight on|off|probe)", #store().list, enabled() and "on" or "off"))
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for e in pairs(H) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, ...) FR.OnEvent(e, ...) end)
        FR.frame = f
    end)
end
return FR
