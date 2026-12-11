-- TorporSim: signed site updates (news headlines, events, sign-ups, orders, challenge rotation, data notice, relay acks) that arrive
-- on the guild addon channel (Comm kind "U"). A message is accepted only if it carries the fingerprint of a key embedded in
-- SiteKey.lua and its Ed25519 signature (Ed25519.lua, RFC 8032) verifies; everything else is dropped. Verification runs out of combat,
-- sliced over frames (Ed.Run), and its outcome is cached per message id + signature. Accepted updates go to TorporSimDB.site (one
-- per kind, newest site timestamp wins) and show in the guild pages (GuildData.lua asks Updates for rows).
--
-- Payload (after Comm reassembly): <fp> "." <sig base64url> "." <json base64url>. Signed bytes: "TSIM-UPD1\n" .. json.
-- json = {"v":1,"id":"<id>","ts":<unix s>,"kind":"news|events|signups|orders|challenges|data|ladder|par|ack|call|lfg|market","d":{...}}.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local U = {}
ns.Updates = U

U.DOMAIN = "TSIM-UPD1\n"
U.MAX_PAYLOAD = 16000   -- chars on the wire (about 11.9 KB of JSON)
U.KINDS = { news = true, events = true, signups = true, orders = true, challenges = true, data = true, ladder = true, par = true, ack = true, call = true, lfg = true, market = true }
U.NEW418 = { market = true, ladder = true, par = true, call = true, lfg = true } -- not in 4.17's U.KINDS
for i = 1, 8 do U.KINDS["mkt" .. i] = true end -- 25 items each, 30 daily medians (server/market.js)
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

-- call / lfg items: bad items are dropped, strings lose escapes and control bytes, lists are capped at 5
local function txt(v, max, min)
    if type(v) ~= "string" then return nil end
    v = v:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|", ""):gsub("[%z\1-\31\127]", "")
    if #v < (min or 0) or #v > max then return nil end
    return v
end
local function pct(v) if v == nil then return true end return type(v) == "number" and v >= 0 and v <= 100 end
function U.CleanItems(kind, d)
    if type(d) ~= "table" or type(d.items) ~= "table" then return nil end
    local out = {}
    for _, e in ipairs(d.items) do
        if #out >= 5 then break end
        if type(e) == "table" and type(e.untilTs) == "number" and e.untilTs == e.untilTs then
            if kind == "call" then
                local id, title, zone = txt(e.id, 20, 1), txt(e.title, 60, 1), e.zone == nil and "" or txt(e.zone, 40)
                if id and id:find("^[%w%-_%.]+$") and title and zone and pct(e.x) and pct(e.y) then
                    out[#out + 1] = { id = id, title = title, zone = zone, x = e.x, y = e.y, untilTs = e.untilTs }
                end
            else
                local who, text = txt(e.who, 24, 1), txt(e.text, 80, 1)
                if who and text then out[#out + 1] = { who = who, text = text, untilTs = e.untilTs } end
            end
        end
    end
    return { items = out }
end

local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end

-- applies a verified message table m (fields checked here)
local function apply(m, payload)
    if type(m.id) ~= "string" or #m.id < 1 or #m.id > 40 or not m.id:find("^[%w%-_%.]+$") then return false, "id" end
    if type(m.ts) ~= "number" or m.ts ~= m.ts or m.ts < 1e9 or m.ts > wall() + 2 * 86400 then return false, "ts" end
    if m.v ~= 1 or not U.KINDS[m.kind] then return false, "kind" end
    if m.kind == "market" or m.kind:find("^mkt%d$") then -- nested price series: Market.Ingest does its own caps (clean() stops at depth 4)
        if ns.Market and ns.Market.Migrate then ns.Market.Migrate() end -- before the ts check: a dev build's mkt slots must not make a resent chunk old
        local cur = db().items[m.kind] -- a slot per kind: the server gives every kind that changed in one request the same ts
        if cur and cur.ts >= m.ts then return false, "old" end
        if not (ns.Market and ns.Market.Ingest(m.kind, m.d, m.ts)) then return false, "d" end
        -- the payload only for the summary (OnPeer can push it): 8 chunks of ~8 KB each would sit in SavedVariables for nothing
        db().items[m.kind] = { id = m.id, ts = m.ts, d = {}, raw = m.kind == "market" and payload or nil }
        return true, "stored"
    end
    local d = clean(m.d, 1)
    if type(d) ~= "table" then return false, "d" end
    if m.kind == "ack" then
        if ns.Relay and ns.Relay.Ack then ns.Relay.Ack(d.ids) end
        return true
    end
    if m.kind == "call" or m.kind == "lfg" then
        d = U.CleanItems(m.kind, d)
        if not d then return false, "d" end
    end
    local s = db()
    local cur = s.items[m.kind]
    if cur and cur.ts >= m.ts then return false, "old" end
    s.items[m.kind] = { id = m.id, ts = m.ts, d = d, raw = payload }
    if m.kind == "par" and ns.Tracker and ns.Tracker.SetPar then ns.Tracker.SetPar(d) end -- dungeon par + guild best for the timer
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

local function verifyAndApply(fp, sig, json, payload, key, pk, viaSync)
    local Ed = ns.Ed25519
    local function finish(ok, res)
        local good = ok and res == true
        cacheSet(key, good)
        if not good then return end
        local okj, m = pcall(ns.JsonDecode, json)
        if not okj or type(m) ~= "table" then return end
        local took = apply(m, payload)
        -- market messages are 26-38 frames each: only the TorporSync user puts them on the channel, receivers never re-forward them
        local mkt = m.kind == "market" or tostring(m.kind):find("^mkt%d$")
        if took and (viaSync or not mkt) then scheduleForward(payload, key) end
    end
    local queued = Ed.Run(function() return Ed.Verify(pk, U.DOMAIN .. json, sig) end, finish)
    if not queued then cacheSet(key, nil) end
end

-- Comm handler for kind "U"
function U.OnMessage(sender, payload, via) -- via: the frame from Comm, "sync" from IngestSync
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
        if #pending < U.MAX_PENDING then pending[#pending + 1] = { fp, sig, json, payload, key, pk, via == "sync" } end
        return true, "later"
    end
    cacheSet(key, false) -- in flight: a copy that arrives meanwhile is a duplicate
    verifyAndApply(fp, sig, json, payload, key, pk, via == "sync")
    return true, "verifying"
end

function U.Flush() -- after combat
    local list = pending; pending = {}
    for _, p in ipairs(list) do
        if cache[p[5]] == nil then cacheSet(p[5], false); verifyAndApply(unpack(p)) end
    end
end

function U.Get(kind) local i = db().items[kind]; return i end
-- the newest update this client can pass on (one with its payload kept): the hello's u, compared by OnPeer
function U.Newest()
    local m = 0
    for _, i in pairs(db().items) do if type(i) == "table" and i.raw and (i.ts or 0) > m then m = i.ts end end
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
    local pv = C.vnum(peer.ver) -- a peer before 4.18 cannot store the kinds added then; an unknown version gets everything
    for k, i in pairs(db().items) do
        if i.raw and (not best or i.ts > best.ts) and not (pv and pv < 4018000 and U.NEW418[k]) then best = i end
    end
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

-- active (not expired) site calls / lfg notes, each with the update's ts
local function live(kind, now)
    local list = {}
    local its, i = items(kind)
    for _, e in ipairs(its or {}) do
        if type(e) == "table" and type(e.untilTs) == "number" and e.untilTs > now then
            local c = {}; for k, v in pairs(e) do c[k] = v end
            c.ts = i.ts; list[#list + 1] = c
        end
    end
    return list
end
function U.Calls(now) return live("call", now or wall()) end
function U.SiteLfg(now) return live("lfg", now or wall()) end

-- the site's guild events (title + numeric start; kind, end, desc as sent) for the calendar grid
function U.SiteEvents()
    local out = {}
    for _, e in ipairs(items("events") or {}) do
        if type(e) == "table" and type(e.title) == "string" and tonumber(e.start) then out[#out + 1] = e end
    end
    return out
end

-- rows (GuildTabs row specs) for the Calendar page; noEvents leaves out the events section (the month grid draws those)
function U.CalendarRows(t, noEvents)
    local rows = {}
    local ev = not noEvents and items("events")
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
            if type(e) == "table" and type(e.who) == "string" and ns.IsMe(e.who) and type(e.event) == "string" then mine[#mine + 1] = e end
        end
        if #mine > 0 then rows[#rows + 1] = { k = "sec", name = "My sign-ups (site)" } end
        for i = 1, math.min(#mine, 6) do
            rows[#rows + 1] = { k = "cal", name = mine[i].event, sub = tostring(mine[i].status or ""), val = tonumber(mine[i].start) and date(mine[i].start) or "" }
        end
    end
    local od, nod, ids = items("orders"), 0, {} -- one row per order line since 4.19 (Orders.lua), { id } per order before: count the ids
    for _, e in ipairs(od or {}) do if type(e) == "table" and e.id ~= nil and not ids[e.id] then ids[e.id] = true; nod = nod + 1 end end
    if nod > 0 then rows[#rows + 1] = { k = "cal", name = "Open guild orders (site)", sub = "see the Orders tab", val = tostring(nod) } end
    local news, ni = items("news")
    if news then
        rows[#rows + 1] = { k = "sec", name = "News (site, " .. date(ni.ts) .. ")" }
        for i = 1, math.min(#news, 5) do
            local n = news[i]
            if type(n) == "table" and type(n.t) == "string" then rows[#rows + 1] = { k = "cal", name = n.t, sub = tostring(n.s or ""), val = tonumber(n.at) and date(n.at) or "" } end
        end
    end
    for _, r in ipairs(U.LadderRows()) do rows[#rows + 1] = r end
    local dt = U.Get("data")
    if dt and type(dt.d.build) == "string" then rows[#rows + 1] = { k = "cal", name = "Newer TorporSim_Guild data exists", sub = "build " .. dt.d.build, val = "re-download" } end
    return rows
end

-- ladder: d = { kills = { count = "world"|"all", items = {{n=, k=}} }, level = { items = {{n=, lv=}} } } -> sorted, bad rows ignored
local function board(b, vk)
    local list = {}
    for i, e in ipairs(type(b) == "table" and type(b.items) == "table" and b.items or {}) do
        if type(e) == "table" and type(e.n) == "string" and e.n ~= "" and type(e[vk]) == "number" and e[vk] >= 0 then
            list[#list + 1] = { n = e.n, v = e[vk], i = i }
        end
    end
    table.sort(list, function(a, b2) if a.v ~= b2.v then return a.v > b2.v end return a.i < b2.i end)
    return list
end
local function ladderSection(rows, title, list, unit)
    if #list == 0 then return end
    local me, pos = myName()
    for i, e in ipairs(list) do if me and ns.IsMe(e.n) then pos = i; break end end
    rows[#rows + 1] = { k = "sec", name = title }
    for i = 1, math.min(#list, 10) do rows[#rows + 1] = { k = "cal", name = "#" .. i .. " " .. list[i].n, val = tostring(list[i].v), me = i == pos or nil } end
    local line
    if not pos then line = "Not on this board yet"
    elseif pos == 1 then line = "You're #1"
    else
        local up, mine = list[pos - 1], list[pos].v
        if up.v == mine and unit == "levels" then line = "You: #" .. pos .. " · same level as #" .. (pos - 1) .. " " .. up.n
        else line = "You: #" .. pos .. " · " .. (up.v - mine + 1) .. " to pass #" .. (pos - 1) .. " " .. up.n end
    end
    rows[#rows + 1] = { k = "cal", name = line, me = pos and true or nil }
end
function U.LadderRows()
    local rows, i = {}, U.Get("ladder")
    if not i or type(i.d) ~= "table" then return rows end
    local k = i.d.kills
    ladderSection(rows, "Guild ladder: kills (" .. ((type(k) == "table" and k.count == "world") and "world" or "all") .. ")", board(k, "k"), "kills")
    ladderSection(rows, "Guild ladder: level", board(i.d.level, "lv"), "levels")
    return rows
end

-- TorporSync writes signed updates into TorporSim_Guild/Sync.lua (TorporSimSync.updates): feed them through the channel's path, once.
-- At most 24, as TorporSync keeps (api.rs MAX_UPDATES): every kind at once with 8 market chunks is 20.
function U.IngestSync()
    if U.ingested or inCombat() then return end
    local s = _G.TorporSimSync
    if type(s) ~= "table" then return end
    U.ingested = true
    if type(s.updates) ~= "table" then return end
    local n = 0
    for _, p in ipairs(s.updates) do
        if type(p) == "string" then
            n = n + 1; if n > 24 then break end
            pcall(U.OnMessage, "TorporSync", p, "sync")
        end
    end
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
