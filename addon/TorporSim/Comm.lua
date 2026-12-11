-- TorporSim: the guild addon channel. One prefix, GUILD distribution only, nothing sent without consent, nothing accepted from anyone
-- who is not in my guild roster.
-- Adapted from Olympus (Olympus/Comm.lua: send queue with spacing, per-kind handlers, version hello, quiet while in combat/instances).
-- Copyright (c) 2026 Olympus addon contributors, MIT (see NOTICE). Cut down to the guild lane (no cross-guild channel, no census, no relay tree).
-- Throttle: ChatThrottleLib-style token bucket, BULK priority (NORMAL goes first), nothing leaves in combat or in an instance.
-- Protocol and kinds: docs/plans/2026-12-07-sync-protocol.md. Kinds: H hello, U signed site update, B relayed blob.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local Comm = {}
ns.Comm = Comm
local K = ns.Codec

Comm.PREFIX = "TorporSim"
Comm.RATE = 2          -- frames per second
Comm.BURST = 6
Comm.MAX_QUEUE = 300   -- frames waiting; more is refused
Comm.IN_WINDOW, Comm.IN_PER_SENDER, Comm.IN_TOTAL = 60, 130, 400 -- frames accepted per window (per sender >= RATE * 60 + BURST)
Comm.HELLO_EVERY = 600
Comm.SYNC_FRESH = 14 * 86400
Comm.MAX_PEERS = 500

local handlers = {}          -- kind -> { fn, need }
local queue = { NORMAL = {}, BULK = {} }
local qn, tokens, lastPump = 0, Comm.BURST, nil
local roster, rosterShort, rosterAt = {}, {}, nil
local win = {}               -- sender -> { start, n }
local winAll = { start = 0, n = 0 }
local asm = K.Assembler()
Comm.peers = {}
Comm.stats = { sent = 0, got = 0, dropped = {} }
Comm.syncer = false

local function drop(why) Comm.stats.dropped[why] = (Comm.stats.dropped[why] or 0) + 1 end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
function Comm.Now() return (_G.GetTime or os.clock)() end
local function wall() return (_G.time or os.time)() end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function inInstance() local f = _G.IsInInstance; if type(f) ~= "function" then return false end; local ok, i = pcall(f); return ok and i and true or false end
local function consent(key) return ns.Consent and ns.Consent.Get(key) end

-- raw send, replaceable in tests
Comm.raw = function(text)
    local f = _G.C_ChatInfo and _G.C_ChatInfo.SendAddonMessage or _G.SendAddonMessage
    if type(f) ~= "function" then return false end
    local ok = pcall(f, Comm.PREFIX, text, "GUILD")
    return ok
end

---------------------------------------------------------------- version
local function vnum(v)
    local a, b, c = tostring(v or ""):match("^(%d+)%.(%d+)%.?(%d*)$")
    if not a then return nil end
    return tonumber(a) * 1000000 + tonumber(b) * 1000 + (tonumber(c) or 0)
end
Comm.vnum = vnum
function Comm.Version()
    if Comm.version then return Comm.version end
    local get = (_G.C_AddOns and _G.C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
    if type(get) == "function" then local ok, v = pcall(get, "TorporSim", "Version"); if ok and vnum(v) then return v end end
    return "0.0.0"
end
local function notifyNewer(v) -- v: a peer's version, or true for a later protocol
    if Comm.newer then return end
    if v == true or (vnum(v) and vnum(v) > (vnum(Comm.Version()) or 0)) then
        Comm.newer = v
        say("a newer TorporSim exists" .. (v ~= true and (" (" .. v .. ")") or "") .. ". Get it from the guild site or CurseForge.")
    end
end

---------------------------------------------------------------- guild membership
local function norm(n) return tostring(n or ""):lower() end
local function short(n) return (norm(n):gsub("%-.*$", "")) end
function Comm.RefreshRoster()
    local num, info = _G.GetNumGuildMembers, _G.GetGuildRosterInfo
    if type(num) ~= "function" or type(info) ~= "function" then return false end
    local ok, n = pcall(num)
    if not ok or type(n) ~= "number" then return false end
    local r, rs = {}, {}
    for i = 1, math.min(n, 1000) do
        local ok2, name = pcall(info, i)
        if ok2 and type(name) == "string" then
            r[norm(name)] = true; if not name:find("-", 1, true) then rs[short(name)] = true end
            local k = ns.NameKey and ns.NameKey(name); if k then r[k] = true end -- "First Surname" (ns.FullName): senders may add "-PvP"
        end
    end
    roster, rosterShort, rosterAt = r, rs, Comm.Now()
    return true
end
local function inGuildSelf()
    local f = _G.IsInGuild
    return type(f) == "function" and f() and true or false
end
function Comm.InGuild(sender)
    if not inGuildSelf() or type(sender) ~= "string" or sender == "" then return false end
    return roster[norm(sender)] == true or rosterShort[short(sender)] == true or (ns.NameKey and roster[ns.NameKey(sender) or ""] == true) or false
end
local function isMe(sender)
    if ns.IsMe then return ns.IsMe(sender) end
    local n = _G.UnitName and _G.UnitName("player")
    return n and short(sender) == short(n)
end

---------------------------------------------------------------- sending
-- need: consent key to send this kind; want(): false = this client does not take that kind (frames dropped before reassembly)
function Comm.Register(kind, fn, need, want) handlers[kind] = { fn = fn, need = need, want = want } end

local function pumpSoon()
    if Comm.pumping or not (_G.C_Timer and _G.C_Timer.After) then return end
    Comm.pumping = true
    _G.C_Timer.After(1 / Comm.RATE, function() Comm.pumping = false; Comm.Pump() end)
end

-- -> message id | nil, reason
function Comm.Send(kind, payload, opts)
    opts = opts or {}
    local h = handlers[kind]
    if not h then return nil, "kind" end
    if h.need and not consent(h.need) then return nil, "consent" end
    if not inGuildSelf() then return nil, "no guild" end
    local mid = opts.mid or K.NewId()
    local frames, why = K.Frames(kind, mid, payload)
    if not frames then return nil, why end
    if qn + #frames > Comm.MAX_QUEUE then return nil, "queue full" end
    local q = queue[opts.prio == "NORMAL" and "NORMAL" or "BULK"]
    for _, f in ipairs(frames) do q[#q + 1] = f end
    qn = qn + #frames
    pumpSoon()
    return mid
end
function Comm.QueueSize() return qn end

-- sends what the bucket allows; `t` is a clock for tests. Waits (does not drop) in combat and in instances, except the small
-- kinds in INSTANCE_OK (position), which still go out of combat inside a dungeon so the guild map can show it.
Comm.INSTANCE_OK = { P = true }
local function frameKind(f) return type(f) == "string" and f:match("^[^|]*|(%a)|") end
function Comm.Pump(t)
    t = t or Comm.Now()
    local dt = lastPump and math.max(0, t - lastPump) or 0
    lastPump = t
    tokens = math.min(Comm.BURST, tokens + dt * Comm.RATE)
    if qn == 0 then return 0 end
    if inCombat() then pumpSoon(); return 0 end
    local inst = inInstance()
    local sent = 0
    while tokens >= 1 and qn > 0 do
        local q, i = #queue.NORMAL > 0 and queue.NORMAL or queue.BULK, 1
        if inst then -- only INSTANCE_OK frames, from either queue; the rest waits
            q, i = nil, nil
            for _, qq in ipairs({ queue.NORMAL, queue.BULK }) do
                for j, f in ipairs(qq) do if Comm.INSTANCE_OK[frameKind(f)] then q, i = qq, j; break end end
                if q then break end
            end
            if not q then break end
        end
        local f = table.remove(q, i)
        qn = qn - 1
        local h = handlers[frameKind(f) or ""]
        if not (h and h.need and not consent(h.need)) then -- a No given while it waited (combat, instance): dropped, never sent
            tokens = tokens - 1
            if Comm.raw(f) then sent = sent + 1; Comm.stats.sent = Comm.stats.sent + 1 end
        end
    end
    if qn > 0 then pumpSoon() end
    return sent
end
function Comm.ResetQueue() queue = { NORMAL = {}, BULK = {} }; qn, tokens, lastPump = 0, Comm.BURST, nil end

---------------------------------------------------------------- receiving
function Comm.OnAddonMsg(prefix, text, channel, sender)
    if prefix ~= Comm.PREFIX then return end
    if channel ~= "GUILD" then return drop("channel") end
    if isMe(sender) then return end
    if not Comm.InGuild(sender) then return drop("not in guild") end
    local t = Comm.Now()
    if t - winAll.start > Comm.IN_WINDOW then winAll.start, winAll.n = t, 0 end
    winAll.n = winAll.n + 1
    local w = win[sender]
    if not w or t - w.start > Comm.IN_WINDOW then
        if not w then local c = 0; for _ in pairs(win) do c = c + 1 end; if c > 600 then win = {} end end
        w = { start = t, n = 0 }; win[sender] = w
    end
    w.n = w.n + 1
    if winAll.n > Comm.IN_TOTAL or w.n > Comm.IN_PER_SENDER then return drop("rate") end
    local f, why = K.Parse(text)
    if not f then
        if why == "newer" then Comm.protoNewer = true; notifyNewer(true) end
        return drop(why)
    end
    local h = handlers[f.kind]
    if not h then return drop("kind") end
    if h.want and not h.want() then return drop("not wanted") end
    local payload = asm:Add(sender, f, t)
    if not payload then return end
    Comm.stats.got = Comm.stats.got + 1
    local ok, err = pcall(h.fn, sender, payload, f)
    if not ok then drop("handler"); Comm.lastError = err end
end

---------------------------------------------------------------- hello: version + syncer flag
-- TorporSync writes TorporSim_Guild/Sync.lua: TorporSimSync = { syncer = true, ts = <unix seconds of its last run>, acked = { "<blob id>", ... } }
function Comm.SyncerFlag()
    local s = _G.TorporSimSync
    if type(s) ~= "table" or s.syncer ~= true or type(s.ts) ~= "number" then return false end
    local t = wall()
    return s.ts <= t + 86400 and t - s.ts <= Comm.SYNC_FRESH
end
function Comm.HelloBody()
    local u = ns.Updates and ns.Updates.Newest and ns.Updates.Newest() or 0
    return string.format("%s;%s;%d", Comm.Version(), Comm.SyncerFlag() and "s" or "", u)
end
function Comm.Hello() return Comm.Send("H", Comm.HelloBody(), { prio = "NORMAL" }) end

local function onHello(sender, body)
    local ver, flags, u = body:match("^(%d+%.%d+%.?%d*);([a-z]*);(%d+)$")
    if not ver then return drop("hello") end
    local p = Comm.peers[sender]
    local isNew = not p
    if isNew then local c = 0; for _ in pairs(Comm.peers) do c = c + 1 end; if c >= Comm.MAX_PEERS then return drop("peers") end end
    Comm.peers[sender] = { ver = ver, syncer = flags:find("s", 1, true) ~= nil, u = tonumber(u), seen = Comm.Now() }
    notifyNewer(ver)
    if isNew and Comm.SyncerFlag() and ns.Consent and ns.Consent.Get("net") then Comm.Hello() end -- the newcomer learns who the syncers are
    if ns.Updates and ns.Updates.OnPeer then pcall(ns.Updates.OnPeer, sender, Comm.peers[sender]) end
end
Comm.Register("H", onHello, "net")

-- online syncer peers that are still in the roster
function Comm.Syncers()
    local out, t = {}, Comm.Now()
    for name, p in pairs(Comm.peers) do
        if p.syncer and t - p.seen < Comm.HELLO_EVERY * 2.5 and Comm.InGuild(name) then out[#out + 1] = name end
    end
    table.sort(out)
    return out
end

-- network dot: off = no "net" consent; ok = consent and (I run TorporSync or one is online); partial otherwise.
-- peers = guildmates with TorporSim heard (hello) in the last 25 min and still in the roster
function Comm.Health()
    local me, syn, t, peers = Comm.SyncerFlag(), Comm.Syncers(), Comm.Now(), 0
    for name, p in pairs(Comm.peers) do
        if t - p.seen < Comm.HELLO_EVERY * 2.5 and Comm.InGuild(name) then peers = peers + 1 end
    end
    local state = not consent("net") and "off" or ((me or #syn > 0) and "ok" or "partial")
    return { state = state, peers = peers, syncers = syn, me = me }
end

---------------------------------------------------------------- events
function Comm.OnEvent(e, ...)
    if e == "CHAT_MSG_ADDON" then return Comm.OnAddonMsg(...) end
    if e == "GUILD_ROSTER_UPDATE" then
        if not rosterAt or Comm.Now() - rosterAt > 20 then Comm.RefreshRoster() end
    elseif e == "PLAYER_REGEN_ENABLED" then Comm.Pump()
    elseif e == "PLAYER_ENTERING_WORLD" then
        local c = _G.C_ChatInfo
        if c and c.RegisterAddonMessagePrefix then pcall(c.RegisterAddonMessagePrefix, Comm.PREFIX)
        elseif _G.RegisterAddonMessagePrefix then pcall(_G.RegisterAddonMessagePrefix, Comm.PREFIX) end
        local g = _G.C_GuildInfo
        if g and g.GuildRoster then pcall(g.GuildRoster) elseif _G.GuildRoster then pcall(_G.GuildRoster) end
        Comm.RefreshRoster()
        if _G.C_Timer and _G.C_Timer.After and not Comm.loopStarted then -- entering world fires on every loading screen
            Comm.loopStarted = true
            _G.C_Timer.After(30 + math.random(0, 60), function() Comm.HelloLoop() end)
        end
    end
end
function Comm.HelloLoop()
    if ns.Consent and ns.Consent.Get("net") then Comm.Hello() end
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(Comm.HELLO_EVERY, Comm.HelloLoop) end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON", "GUILD_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, ...) pcall(Comm.OnEvent, e, ...) end)
        Comm.frame = f
    end)
end
return Comm
