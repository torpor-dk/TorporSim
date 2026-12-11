-- TorporSim: guild AH prices, live (owner 2026-12-09). Opt-in (consent key "prices", /tsim comms prices on, or the Settings box).
-- After my scan, the items whose lowest price or market value moved more than 2% go to guildmates over Comm kind "M"; theirs merge
-- into my PriceHistory as source "guild:<name>" (PriceHistory.MergeGuild: my own points win, never older over newer).
-- Throttle and quiet: Comm's token bucket (2 frames/s, nothing in combat or in an instance); our own queue feeds it FEED frames at a time.
-- ponytail: Comm sends straight through SendAddonMessage, not ChatThrottleLib; route Comm.raw through CTL if another addon's traffic bites.
--
-- Wire (one frame each, body <= Codec.BODY_MAX; numbers base 36; AH = A Alliance, H Horde, N Neutral):
--   p<AH><scanAt>:<id>,<min>,<mv>,<qty>;...    prices of one scan (~11 items a frame)
--   h<AH><newest>;<AH><newest>                 hello: my newest scan per AH (login, and when a guildmate's hello shows newer)
--   o<AH><scanAt>;<name>                       offer: I have a newer scan of that AH for <name>
--   r<AH><scanAt>;<name>                       pull: <name>, send me that scan (the newest offer wins)
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local GP = {}
ns.GuildPrices = GP

local floor, max, abs = math.floor, math.max, math.abs
GP.KIND = "M"
GP.DELTA = 0.02          -- min or mv moved more than this since the last broadcast / what the guild already sent
GP.TOP_N = 2000          -- ponytail: a full scan shares only the 2000 most-changed items (~180 frames, ~90 s at 2/s); raise with care, it shares Comm's 2/s with everything else
GP.FEED = 10             -- frames of ours waiting in Comm's queue at once
GP.MAX_AGE, GP.SKEW = 86400, 300
GP.MAX_ID, GP.MAX_COPPER, GP.MAX_QTY = 1000000, 2 ^ 31, 1000000
GP.QUOTA, GP.QUOTA_WIN = 5000, 600 -- items accepted per sender per window
GP.NEWER = 600           -- a scan this much newer is worth a catch-up
GP.OFFER_WAIT = 6        -- seconds the requester collects offers before it pulls
GP.ONLINE = 1500         -- a sharer heard from in the last 25 min counts as online
local AHC, CAH = { Alliance = "A", Horde = "H", Neutral = "N" }, { A = "Alliance", H = "Horde", N = "Neutral" }
GP.AHC = AHC

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.time)) or os.time() end
local function e36(n) return ns.PriceHistory.E36(n) end
local function d36(s) return type(s) == "string" and s:find("^[0-9a-z]+$") and tonumber(s, 36) or nil end
local function consent() return ns.Consent and ns.Consent.Get("prices") or false end
local function busy() return pc(_G.IsInInstance) and true or pc(_G.IsInRaid) and true or false end -- no catch-up in raids/instances
function GP.after(sec, fn) local T = _G.C_Timer; if T and T.After then pcall(T.After, sec, fn) end end -- tests replace it
local function same(a, b)
    if ns.SameName then return ns.SameName(a, b) end
    return tostring(a):lower():gsub("%-.*$", "") == tostring(b):lower():gsub("%-.*$", "")
end
local function isMe(n) if ns.IsMe then return ns.IsMe(n) end return same(n, pc(_G.UnitName, "player")) end
local function who(sender) return (ns.FullName and ns.FullName(sender) or tostring(sender):gsub("%-.*$", "")) end
local function realmKey(s) return tostring(s or ""):lower():gsub("[%s%-']", "") end
local function sameRealm(sender)
    local r = tostring(sender):match("%-([^%-]+)$")
    if not r then return true end
    for _, f in ipairs({ "GetNormalizedRealmName", "GetRealmName" }) do local mine = pc(_G[f]); if mine and realmKey(mine) == realmKey(r) then return true end end
    return false
end
-- the AHs a guildmate's prices may be for: my faction's and the neutral one (a guild is one realm, one faction)
local function okAH(ah) local A = ns.AH; return ah == "Neutral" or ah == (A and A.Mine and pc(A.Mine)) end

GP.known = {}    -- ah -> id -> {min, mv}: last broadcast or heard
GP.out = {}      -- our queue: {ah, body, list}
GP.peers = {}    -- sender -> {seen}
GP.got = {}      -- ah -> newest scan time heard from the guild
GP.quota = {}    -- sender -> {start, n}
GP.offers = {}   -- ah -> {{from, at}} offers to me
GP.seenOffer = {}-- target .. ah -> newest at offered by anyone
GP.served = {}   -- ah -> time I last served a pull
GP.lastUpdate = nil

---------------------------------------------------------------- pure: delta, encode, decode
local function rel(a, b) return abs((b or 0) - (a or 0)) / max(1, a or 0) end
-- items = {[id] = {min, mv, qty}} -> {{id, min, mv, qty}} that moved more than DELTA against known (all when known is nil), most changed first
function GP.Delta(known, items, cap)
    known = known or {}
    local out = {}
    for id, it in pairs(type(items) == "table" and items or {}) do
        id = num(id)
        local mn = type(it) == "table" and num(it.min)
        if id and mn and mn > 0 then
            local mv, k = num(it.mv) or mn, known[id]
            local ch = k and max(rel(k[1], mn), rel(k[2], mv)) or math.huge
            if ch > GP.DELTA then out[#out + 1] = { id, floor(mn), floor(mv), floor(num(it.qty) or 1), ch } end
        end
    end
    table.sort(out, function(a, b) if a[5] ~= b[5] then return a[5] > b[5] end return a[1] < b[1] end)
    for i = #out, (cap or GP.TOP_N) + 1, -1 do out[i] = nil end
    for _, x in ipairs(out) do x[5] = nil end
    return out
end

-- -> { {body, list} } each body one frame
function GP.Encode(ah, at, list)
    local head = "p" .. AHC[ah] .. e36(at) .. ":"
    local frames, cur, parts = {}, {}, {}
    local len = #head
    local function flush()
        if #parts > 0 then frames[#frames + 1] = { body = head .. table.concat(parts, ";"), list = cur } end
        cur, parts, len = {}, {}, #head
    end
    for _, x in ipairs(list) do
        local e = e36(x[1]) .. "," .. e36(x[2]) .. "," .. e36(x[3]) .. "," .. e36(x[4])
        if #parts > 0 and len + 1 + #e > ns.Codec.BODY_MAX then flush() end
        parts[#parts + 1] = e; cur[#cur + 1] = x; len = len + (#parts > 1 and 1 or 0) + #e
    end
    flush()
    return frames
end

-- -> {t = "p"|"h"|"o"|"r", ...} | nil, reason. Strict: any bad entry drops the frame. t: now (for the age window)
function GP.Decode(body, t)
    if type(body) ~= "string" or #body > ns.Codec.BODY_MAX then return nil, "bad" end
    t = t or now()
    local function okAt(at) if not at then return nil, "bad" end if at > t + GP.SKEW then return nil, "future" end if at < t - GP.MAX_AGE then return nil, "old" end return at end
    local k = body:sub(1, 1)
    if k == "p" then
        local c, a, rest = body:match("^p([AHN])([0-9a-z]+):(.+)$")
        if not c then return nil, "bad" end
        local at, why = okAt(d36(a)); if not at then return nil, why end
        local list = {}
        for seg in rest:gmatch("[^;]+") do
            local i, m, v, q = seg:match("^([0-9a-z]+),([0-9a-z]+),([0-9a-z]+),([0-9a-z]+)$")
            i, m, v, q = d36(i), d36(m), d36(v), d36(q)
            if not (i and i >= 1 and i <= GP.MAX_ID and m and m >= 1 and m <= GP.MAX_COPPER and v and v <= GP.MAX_COPPER and q and q >= 1 and q <= GP.MAX_QTY) then return nil, "bad" end
            list[#list + 1] = { i, m, v, q }
        end
        if #list == 0 then return nil, "bad" end
        return { t = "p", ah = CAH[c], at = at, list = list }
    elseif k == "h" then
        local new = {}
        for c, a in body:sub(2):gmatch("([AHN])([0-9a-z]+)") do new[CAH[c]] = d36(a) end
        if not body:find("^h[AHN0-9a-z;]*$") then return nil, "bad" end
        return { t = "h", newest = new }
    elseif k == "o" or k == "r" then
        local c, a, name = body:match("^[or]([AHN])([0-9a-z]+);([^;|,]+)$")
        if not c or #name > 48 then return nil, "bad" end
        local at, why = okAt(d36(a)); if not at then return nil, why end
        return { t = k, ah = CAH[c], at = at, name = name }
    end
    return nil, "bad"
end

-- the newest offer; ties: the first heard
function GP.Pick(offers)
    local best
    for _, o in ipairs(offers or {}) do if not best or o.at > best.at then best = o end end
    return best
end

---------------------------------------------------------------- send
local function feedSoon()
    if GP.feeding or #GP.out == 0 then return end
    GP.feeding = true
    GP.after(2, function() GP.feeding = false; GP.Feed() end)
end
-- hands our queue to Comm, FEED frames at a time; known is updated only for what Comm took
function GP.Feed()
    local C = ns.Comm
    if not C then return 0 end
    local n = 0
    while #GP.out > 0 and C.QueueSize() < GP.FEED do
        local m = GP.out[1]
        local ok, why = C.Send(GP.KIND, m.body)
        if not ok and why == "queue full" then break end
        table.remove(GP.out, 1)
        if not ok then GP.out = {}; break end -- consent off / no guild: drop the rest
        n = n + 1
        local k = GP.known[m.ah] or {}; GP.known[m.ah] = k
        for _, x in ipairs(m.list) do k[x[1]] = { x[2], x[3] } end
    end
    feedSoon()
    return n
end

-- queues one scan's prices; replaces what still waits for that AH. full: no delta (a catch-up pull). -> items queued
function GP.Share(ah, items, at, full)
    if not consent() or not AHC[ah] or not num(at) then return 0 end
    local keep = {}
    for _, m in ipairs(GP.out) do if m.ah ~= ah then keep[#keep + 1] = m end end
    GP.out = keep
    local list = GP.Delta(not full and GP.known[ah] or nil, items, GP.TOP_N)
    for _, f in ipairs(GP.Encode(ah, at, list)) do f.ah = ah; GP.out[#GP.out + 1] = f end
    GP.Feed()
    return #list
end

-- AH.Finish, after the scan is saved -> items shared
function GP.OnScan(st, items, at)
    if type(st) ~= "table" then return 0 end
    return GP.Share(st.ah or st.faction, items, at)
end

---------------------------------------------------------------- catch-up
local function myScan(ah) local A = ns.AH; local st = A and A.Latest and pc(A.Latest, ah); return type(st) == "table" and type(st.items) == "table" and num(st.at) and st or nil end
function GP.Newest(ah) local st = myScan(ah); return max(st and st.at or 0, GP.got[ah] or 0) end
function GP.HelloBody()
    local A = ns.AH
    local parts = {}
    for _, ah in ipairs({ A and A.Mine and pc(A.Mine) or "?", "Neutral" }) do
        if AHC[ah] then parts[#parts + 1] = AHC[ah] .. e36(GP.Newest(ah)) end
    end
    return "h" .. table.concat(parts, ";")
end
function GP.Hello(t)
    t = t or now()
    if not consent() or busy() or (GP.helloAt and t - GP.helloAt < 60) then return nil end
    GP.helloAt = t
    return ns.Comm and ns.Comm.Send(GP.KIND, GP.HelloBody(), { prio = "NORMAL" })
end

local function onHello(sender, m)
    if busy() then return end
    local A = ns.AH
    for _, ah in ipairs({ A and A.Mine and pc(A.Mine) or "?", "Neutral" }) do
        local st, theirs = myScan(ah), m.newest[ah] or 0
        if st and st.at > theirs + GP.NEWER and now() - st.at < GP.MAX_AGE then -- mine is newer: offer it, unless a newer offer comes first
            local key = sender .. "\0" .. ah
            GP.after(1 + math.random() * 4, function()
                if (GP.seenOffer[key] or 0) >= st.at or busy() then return end
                GP.seenOffer[key] = st.at
                ns.Comm.Send(GP.KIND, "o" .. AHC[ah] .. e36(st.at) .. ";" .. sender, { prio = "NORMAL" })
            end)
        end
        if theirs > GP.Newest(ah) + GP.NEWER then GP.Hello() end -- theirs is newer: my hello makes them offer
    end
end

local function onOffer(sender, m)
    local key = m.name .. "\0" .. m.ah
    GP.seenOffer[key] = max(GP.seenOffer[key] or 0, m.at)
    if not isMe(m.name) or m.at <= GP.Newest(m.ah) then return end
    local list = GP.offers[m.ah]
    if not list then
        list = {}; GP.offers[m.ah] = list
        GP.after(GP.OFFER_WAIT, function() GP.Pull(m.ah) end)
    end
    list[#list + 1] = { from = sender, at = m.at }
end
-- pulls the newest offer of ah (after OFFER_WAIT)
function GP.Pull(ah)
    local best = GP.Pick(GP.offers[ah])
    GP.offers[ah] = nil
    if not best or busy() or best.at <= GP.Newest(ah) then return nil end
    return ns.Comm.Send(GP.KIND, "r" .. AHC[ah] .. e36(best.at) .. ";" .. best.from, { prio = "NORMAL" }), best
end

local function onPull(_, m)
    if not isMe(m.name) or busy() then return end
    local st, t = myScan(m.ah), now()
    if not st or st.at ~= m.at or (GP.served[m.ah] or 0) > t - 300 then return end -- one serve per AH per 5 min: everyone hears it anyway
    GP.served[m.ah] = t
    GP.Share(m.ah, st.items, st.at, true)
end

---------------------------------------------------------------- receive
local function quota(sender, n, t)
    local q = GP.quota[sender]
    if not q or t - q.start > GP.QUOTA_WIN then q = { start = t, n = 0 }; GP.quota[sender] = q end
    if q.n + n > GP.QUOTA then return false end
    q.n = q.n + n
    return true
end
GP.dropped = {}
local function drop(why) GP.dropped[why] = (GP.dropped[why] or 0) + 1; return nil, why end

-- Comm handler (Comm already checked: guild channel, guild roster, frame rate per sender, not me)
function GP.OnMessage(sender, body)
    if not consent() then return drop("consent") end
    if not sameRealm(sender) then return drop("realm") end
    local t = now()
    local m, why = GP.Decode(body, t)
    if not m then return drop(why) end
    if m.ah and not okAH(m.ah) then return drop("ah") end
    GP.peers[sender] = { seen = t }
    if m.t == "h" then for ah in pairs(m.newest) do if not okAH(ah) then m.newest[ah] = nil end end; return onHello(sender, m) end
    if m.t == "o" then return onOffer(sender, m) end
    if m.t == "r" then return onPull(sender, m) end
    if not quota(sender, #m.list, t) then return drop("quota") end
    local n = ns.PriceHistory.MergeGuild(m.ah, m.list, m.at, who(sender), t)
    local k = GP.known[m.ah] or {}; GP.known[m.ah] = k
    for _, x in ipairs(m.list) do local o = k[x[1]]; if not o or not o.at or o.at <= m.at then k[x[1]] = { x[2], x[3], at = m.at } end end
    GP.got[m.ah] = max(GP.got[m.ah] or 0, m.at)
    GP.lastUpdate = t
    if n > 0 and ns.Fire then pcall(ns.Fire, "MARKET") end
    return n
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS[GP.KIND] = 1 end
if ns.Comm then ns.Comm.Register(GP.KIND, function(s, b) return GP.OnMessage(s, b) end, "prices", consent) end

---------------------------------------------------------------- text
local function ago(s)
    s = max(0, s or 0)
    if s < 60 then return L["just now"] end
    if s < 3600 then return string.format(L["%d min ago"], floor(s / 60)) end
    return string.format(L["%d h ago"], floor(s / 3600))
end
GP.Ago = ago
-- Market header: "Guild prices: 2 online sharing - last update 4 min ago"; nil with consent off
function GP.HeaderText(t)
    if not consent() then return nil end
    t = t or now()
    local n = 0
    for name, p in pairs(GP.peers) do if t - p.seen < GP.ONLINE and (not ns.Comm or ns.Comm.InGuild(name)) then n = n + 1 end end
    local s = string.format(L["Guild prices: %d online sharing"], n)
    if GP.lastUpdate then s = s .. " - " .. string.format(L["last update %s"], ago(t - GP.lastUpdate)) end
    return s
end
-- the newest guild point of the last 24 h -> label "Guild (Bo Stone, 12 min ago)", min | nil
function GP.Source(id, ah, t)
    t = t or now()
    local P = ns.PriceHistory
    local best
    for _, p in ipairs(P and pc(P.Range, id, ah, t - GP.MAX_AGE) or {}) do if p.guild and (not best or p.at > best.at) then best = p end end
    if not best then return nil end
    return string.format(L["Guild (%s, %s)"], best.guild, ago(t - best.at)), best.min
end
-- item detail: "Price from Bo Stone, 12 min ago" when the newest point is a guildmate's
function GP.DetailText(id, ah, t)
    local P = ns.PriceHistory
    local p = P and pc(P.Last, id, ah)
    if not (p and p.guild) then return nil end
    return string.format(L["Price from %s, %s"], p.guild, ago((t or now()) - p.at))
end

---------------------------------------------------------------- settings box, login hello
-- Settings.lua build(): one checkbox under the others -> height used
function GP.SettingsRow(parent, y)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptGuildPrices", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local t = cb.Text or _G.TorporSimOptGuildPricesText
    if t then t:SetText(L["Share AH prices with the guild (kept on the guild server up to 400 days)"]) end
    cb:SetScript("OnClick", function(self) if ns.Consent then ns.Consent.Set("prices", self:GetChecked() and true or false) end end)
    cb:SetScript("OnShow", function(self) self:SetChecked(consent()) end)
    cb:SetChecked(consent())
    return 28
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
        f:SetScript("OnEvent", function(self)
            self:UnregisterEvent("PLAYER_ENTERING_WORLD")
            GP.after(60 + math.random(0, 30), function() pcall(GP.Hello) end) -- after Comm's roster and hello
        end)
    end)
end
return GP
