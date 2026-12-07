-- TorporSim: signed site updates (news headlines, events, sign-ups, orders, challenge rotation, data notice, relay acks) that arrive
-- on the guild addon channel (Comm kind "U"). A message is accepted only if it carries the fingerprint of a key embedded in
-- SiteKey.lua and its Ed25519 signature (Ed25519.lua, RFC 8032) verifies; everything else is dropped. Verification runs out of combat,
-- sliced over frames (Ed.Run), and its outcome is cached per message id + signature. Accepted updates go to TorporSimDB.site (one
-- per kind, newest site timestamp wins) and show in the guild pages (GuildData.lua asks Updates for rows).
--
-- Payload (after Comm reassembly): <fp> "." <sig base64url> "." <json base64url>. Signed bytes: "TSIM-UPD1\n" .. json.
-- json = {"v":1,"id":"<id>","ts":<unix s>,"kind":"news|events|signups|orders|challenges|data|ack","d":{...}}.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local U = {}
ns.Updates = U

U.DOMAIN = "TSIM-UPD1\n"
U.MAX_PAYLOAD = 16000   -- chars on the wire (about 11.9 KB of JSON)
U.KINDS = { news = true, events = true, signups = true, orders = true, challenges = true, data = true, ack = true }
U.MAX_PENDING, U.CACHE_MAX, U.FWD_MIN, U.FWD_SPAN = 10, 200, 5, 40

local cache, cacheN = {}, 0
local pending = {}
local forwardTimers = {}

local function wall() return (_G.time or os.time)() end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.site) ~= "table" then d.site = {} end
    if type(d.site.items) ~= "table" then d.site.items = {} end
    return d.site
end

-- embedded keys by fingerprint; an entry whose fp is not the hash of its pk is ignored
function U.Keys()
    local out, Ed, Cr = {}, ns.Ed25519, ns.Crypto
    for _, k in ipairs(ns.SiteKeys or {}) do
        local pk = Ed and Ed.FromHex(k.pk or "")
        if pk and #pk == 32 and Cr and Ed.ToHex(Cr.sha256(pk)):sub(1, 16) == tostring(k.fp):lower() then out[tostring(k.fp):lower()] = pk end
    end
    return out
end

-- keeps tables (depth 4, 40 entries), strings (300 chars), numbers, booleans
local function clean(v, depth)
    local t = type(v)
    if t == "string" then return #v > 300 and v:sub(1, 300) or v end
    if t == "number" then return v == v and v or nil end
    if t == "boolean" then return v end
    if t ~= "table" or depth > 4 then return nil end
    local out, n = {}, 0
    for k, x in pairs(v) do
        if (type(k) == "string" and #k <= 40) or type(k) == "number" then
            local c = clean(x, depth + 1)
            if c ~= nil then n = n + 1; if n > 40 then break end; out[k] = c end
        end
    end
    return out
end
U.clean = clean

local function cacheSet(key, v)
    if cache[key] == nil then
        cacheN = cacheN + 1
        if cacheN > U.CACHE_MAX then cache, cacheN = {}, 1 end
    end
    cache[key] = v
end

local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end

-- applies a verified message table m (fields checked here)
local function apply(m, payload)
    if type(m.id) ~= "string" or #m.id < 1 or #m.id > 40 or not m.id:find("^[%w%-_%.]+$") then return false, "id" end
    if type(m.ts) ~= "number" or m.ts ~= m.ts or m.ts < 1e9 or m.ts > wall() + 2 * 86400 then return false, "ts" end
    if m.v ~= 1 or not U.KINDS[m.kind] then return false, "kind" end
    local d = clean(m.d, 1)
    if type(d) ~= "table" then return false, "d" end
    if m.kind == "ack" then
        if ns.Relay and ns.Relay.Ack then ns.Relay.Ack(d.ids) end
        return true
    end
    local s = db()
    local cur = s.items[m.kind]
    if cur and cur.ts >= m.ts then return false, "old" end
    s.items[m.kind] = { id = m.id, ts = m.ts, d = d, raw = payload }
    if ns.Fire then ns.Fire("SITE") end
    return true, "stored"
end

-- schedules one forward of the signed payload; cancelled when the same message is heard again first
local function scheduleForward(payload, key)
    local C = ns.Comm
    if not (C and ns.Consent and ns.Consent.Get("net")) then return end
    local delay = U.FWD_MIN + math.random() * U.FWD_SPAN
    local timer = { live = true }
    forwardTimers[key] = timer
    local function go()
        forwardTimers[key] = nil
        if timer.live then C.Send("U", payload, { prio = "BULK" }) end
    end
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(delay, go) end
end

local function verifyAndApply(fp, sig, json, payload, key, pk)
    local Ed = ns.Ed25519
    local function finish(ok, res)
        local good = ok and res == true
        cacheSet(key, good)
        if not good then return end
        local okj, m = pcall(ns.JsonDecode, json)
        if not okj or type(m) ~= "table" then return end
        local took = apply(m, payload)
        if took then scheduleForward(payload, key) end
    end
    local queued = Ed.Run(function() return Ed.Verify(pk, U.DOMAIN .. json, sig) end, finish)
    if not queued then cacheSet(key, nil) end
end

-- Comm handler for kind "U"
function U.OnMessage(sender, payload)
    local Ed = ns.Ed25519
    if type(payload) ~= "string" or #payload > U.MAX_PAYLOAD or not Ed or not ns.Crypto then return false, "size" end
    local fp, sigb, jb = payload:match("^(%x+)%.([%w%-_]+)%.([%w%-_]+)$")
    if not fp then return false, "format" end
    local pk = U.Keys()[fp:lower()]
    if not pk then return false, "unknown key" end
    local sig, json = Ed.FromB64(sigb), Ed.FromB64(jb)
    if not sig or #sig ~= 64 or not json or #json > 12000 then return false, "format" end
    local key = fp:lower() .. "." .. sigb
    if cache[key] ~= nil then -- heard before: a duplicate cancels our own forward of it
        local t = forwardTimers[key]; if t then t.live = false end
        return false, "seen"
    end
    if inCombat() then
        if #pending < U.MAX_PENDING then pending[#pending + 1] = { fp, sig, json, payload, key, pk } end
        return true, "later"
    end
    cacheSet(key, false) -- in flight: a copy that arrives meanwhile is a duplicate
    verifyAndApply(fp, sig, json, payload, key, pk)
    return true, "verifying"
end

function U.Flush() -- after combat
    local list = pending; pending = {}
    for _, p in ipairs(list) do
        if cache[p[5]] == nil then cacheSet(p[5], false); verifyAndApply(unpack(p)) end
    end
end

function U.Get(kind) local i = db().items[kind]; return i end
function U.Newest()
    local m = 0
    for _, i in pairs(db().items) do if type(i) == "table" and (i.ts or 0) > m then m = i.ts end end
    return m
end

-- a peer announced an older newest-update than ours: push our newest one (rarely, a guild answers once between them)
function U.OnPeer(sender, peer)
    local C = ns.Comm
    if not (C and ns.Consent and ns.Consent.Get("net")) or (peer.u or 0) >= U.Newest() then return end
    local now = C.Now()
    if U.lastPush and now - U.lastPush < 300 then return end
    local n = 0; for _ in pairs(C.peers) do n = n + 1 end
    if math.random() > math.min(1, 2 / math.max(1, n)) then return end
    local best
    for _, i in pairs(db().items) do if i.raw and (not best or i.ts > best.ts) then best = i end end
    if best then U.lastPush = now; C.Send("U", best.raw, { prio = "BULK" }) end
end

---------------------------------------------------------------- rows for the guild pages
local function date(ts) return (_G.date or os.date)("%d %b", ts) end
local function myName()
    local n = _G.UnitName and _G.UnitName("player")
    return n and tostring(n):lower() or nil
end
local function items(kind)
    local i = U.Get(kind)
    return i and type(i.d) == "table" and type(i.d.items) == "table" and i.d.items or nil, i
end

-- rows (GuildTabs row specs) for the Calendar page
function U.CalendarRows(t)
    local rows = {}
    local ev = items("events")
    if ev then
        local list = {}
        for _, e in ipairs(ev) do
            if type(e) == "table" and type(e.title) == "string" and tonumber(e.start) and e.start >= t - 86400 then list[#list + 1] = e end
        end
        table.sort(list, function(a, b) return a.start < b.start end)
        if #list > 0 then rows[#rows + 1] = { k = "sec", name = "Guild events (site)" } end
        for i = 1, math.min(#list, 8) do rows[#rows + 1] = { k = "cal", name = list[i].title, sub = tostring(list[i].kind or ""), val = date(list[i].start) } end
    end
    local su, me = items("signups"), myName()
    if su and me then
        local mine = {}
        for _, e in ipairs(su) do
            if type(e) == "table" and type(e.who) == "string" and e.who:lower():gsub("%-.*$", "") == me and type(e.event) == "string" then mine[#mine + 1] = e end
        end
        if #mine > 0 then rows[#rows + 1] = { k = "sec", name = "My sign-ups (site)" } end
        for i = 1, math.min(#mine, 6) do
            rows[#rows + 1] = { k = "cal", name = mine[i].event, sub = tostring(mine[i].status or ""), val = tonumber(mine[i].start) and date(mine[i].start) or "" }
        end
    end
    local od = items("orders")
    if od and #od > 0 then rows[#rows + 1] = { k = "cal", name = "Open guild orders (site)", sub = "see the Orders page", val = tostring(#od) } end
    local news, ni = items("news")
    if news then
        rows[#rows + 1] = { k = "sec", name = "News (site, " .. date(ni.ts) .. ")" }
        for i = 1, math.min(#news, 5) do
            local n = news[i]
            if type(n) == "table" and type(n.t) == "string" then rows[#rows + 1] = { k = "cal", name = n.t, sub = tostring(n.s or ""), val = tonumber(n.at) and date(n.at) or "" } end
        end
    end
    local dt = U.Get("data")
    if dt and type(dt.d.build) == "string" then rows[#rows + 1] = { k = "cal", name = "Newer TorporSim_Guild data exists", sub = "build " .. dt.d.build, val = "re-download" } end
    return rows
end

-- challenge rotation: d = { week = { [no] = {ids} }, month = { [no] = {ids} } } laid over the data addon's chal (only ids of its pool)
function U.Challenges(chal)
    local i = U.Get("challenges")
    if not i or type(chal) ~= "table" or type(chal.pool) ~= "table" then return chal end
    local out = { pool = chal.pool, week = {}, month = {} }
    for _, per in ipairs({ "week", "month" }) do
        for k, v in pairs(chal[per] or {}) do out[per][k] = v end
        local src = type(i.d[per]) == "table" and i.d[per] or {}
        for no, ids in pairs(src) do
            local n = tonumber(no)
            if n and type(ids) == "table" then
                local keep = {}
                for _, id in ipairs(ids) do if type(id) == "string" and chal.pool[id] then keep[#keep + 1] = id end end
                if #keep > 0 then out[per][n] = keep end
            end
        end
    end
    return out
end

if ns.Comm then ns.Comm.Register("U", U.OnMessage, "net") end
local f = _G.CreateFrame and _G.CreateFrame("Frame")
if f then pcall(function() f:RegisterEvent("PLAYER_REGEN_ENABLED"); f:SetScript("OnEvent", function() pcall(U.Flush) end) end) end
return U
