-- TorporSim: relay of my own export and my feedback to the guild site through a guildmate who runs TorporSync, plus the relayer side.
-- The site hands every member a personal 32-byte relay key inside the strings it gives them for the game ("rk" field of the JSON in
-- TSIM-* strings, picked up by Import.lua). My export (as a delta) is sealed with it (Crypto.seal: ChaCha20 + HMAC-SHA256), so a
-- relayer can neither read nor change it and the site rejects anything not sealed with that member's key. Relayers (addons whose
-- TorporSync wrote TorporSimSync.syncer) store foreign blobs in TorporSimDB.relay.inbox only; TorporSync uploads them.
-- Formats and server duties: docs/plans/2026-12-07-sync-protocol.md.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local R = {}
ns.Relay = R
local FB = {}
ns.Feedback = FB

R.MAX_INBOX, R.MAX_BLOB, R.MAX_PER_SENDER, R.TTL = 20, 65536, 3, 7 * 86400
R.MIN_GAP = 6 * 3600
R.MAX_PENDING = 6
FB.MAX, FB.MAX_LEN, FB.TTL = 20, 500, 30 * 86400

local function wall() return (_G.time or os.time)() end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.relay) ~= "table" then d.relay = {} end
    local r = d.relay
    if type(r.inbox) ~= "table" then r.inbox = {} end
    if type(r.sent) ~= "table" then r.sent = {} end
    if type(r.pending) ~= "table" then r.pending = {} end
    return r
end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end
local function consent(k) return ns.Consent and ns.Consent.Get(k) end

---------------------------------------------------------------- my key (from the site's strings)
-- rk = "<kid>:<base64url of 32 bytes>", kid = 4..16 chars [A-Za-z0-9]
function R.ParseKey(rk)
    if type(rk) ~= "string" then return nil end
    local kid, b = rk:match("^(%w+):([%w%-_]+)$")
    if not kid or #kid < 4 or #kid > 16 then return nil end
    local key = ns.Ed25519 and ns.Ed25519.FromB64(b)
    if not key or #key ~= 32 then return nil end
    return kid, key
end
function R.Key() local k = db().key; if type(k) == "table" and k.kid then local _, key = R.ParseKey(k.kid .. ":" .. tostring(k.k)); if key then return k.kid, key end end end

-- a key from a decoded string; asks "Let guildmates relay your progress?" once
function R.Offer(rk)
    local kid, key = R.ParseKey(rk)
    if not kid then return false end
    local r = db()
    local b64 = rk:match(":(.*)$")
    if not (r.key and r.key.kid == kid and r.key.k == b64) then
        r.key = { kid = kid, k = b64 }
        r.sent, r.pending = {}, {} -- a new key: the site has none of what I sent with the old one
    end
    if ns.Consent and not ns.Consent.Answered("relay") then ns.Consent.Ask("relay") end
    return true
end
-- called by Import.UnpackString with the JSON of every string; only the top-level rk counts. Anyone can craft a TSIM-* string, so rk
-- counts only with "rks" = "<fp>.<sig>": the site key's Ed25519 signature over RK_DOMAIN .. rk .. "\n" .. rkn, where "rkn" lists the
-- member's character names (ASCII lowercase, no realm, comma-separated) and includes mine. Otherwise a guildmate's string could plant
-- their key and read my next export off the guild channel.
R.RK_DOMAIN = "TSIM-RK1\n"
function R.PickupJson(json)
    if type(json) ~= "string" or #json > 4194304 or not json:find('"rk"', 1, true) or not ns.JsonDecode then return end
    local ok, t = pcall(ns.JsonDecode, json)
    if not (ok and type(t) == "table" and type(t.rk) == "string" and type(t.rks) == "string" and type(t.rkn) == "string") then return end
    local Ed, U, me = ns.Ed25519, ns.Updates, _G.UnitName and _G.UnitName("player")
    local fp, sb = t.rks:match("^(%x+)%.([%w%-_]+)$")
    local pk = fp and U and U.Keys()[fp:lower()]
    local sig = pk and Ed.FromB64(sb)
    if not (sig and #sig == 64 and type(me) == "string" and R.ParseKey(t.rk)) then return end
    local mine = false
    for n in t.rkn:gmatch("[^,]+") do if n == me:lower() then mine = true end end
    if not mine then return end
    local rk, msg = t.rk, R.RK_DOMAIN .. t.rk .. "\n" .. t.rkn
    Ed.Run(function() return Ed.Verify(pk, msg, sig) end, function(okv, res) if okv and res == true then R.Offer(rk) end end)
end

---------------------------------------------------------------- relayer side
function R.IsSyncer() return ns.Comm and ns.Comm.SyncerFlag() and consent("net") and true or false end

function R.Prune(t)
    t = t or wall()
    local r = db()
    for bid, e in pairs(r.inbox) do
        if type(e) ~= "table" or type(e.t) ~= "number" or t - e.t > R.TTL or e.t > t + 86400 then r.inbox[bid] = nil end
    end
    for bid, e in pairs(r.pending) do if t - (e.t or 0) > R.TTL then r.pending[bid] = nil end end
    local s = _G.TorporSimSync
    if type(s) == "table" and type(s.acked) == "table" then for _, id in ipairs(s.acked) do R.AckInbox(id) end end
end

-- Comm kind "B": <kid> "." <bid> "." <sealed base64url>
function R.OnBlob(sender, payload)
    if not R.IsSyncer() then return false, "not a syncer" end
    local kid, bid, b = payload:match("^(%w+)%.(%w+)%.([%w%-_]+)$")
    if not kid or #kid < 4 or #kid > 16 or #bid < 4 or #bid > 12 then return false, "format" end
    if #b > math.ceil(R.MAX_BLOB * 4 / 3) + 4 or #b < 60 then return false, "size" end
    local r = db()
    R.Prune()
    if r.inbox[bid] then return false, "dup" end
    if count(r.inbox) >= R.MAX_INBOX then return false, "full" end
    local mine = 0
    for _, e in pairs(r.inbox) do if e.from == sender then mine = mine + 1 end end
    if mine >= R.MAX_PER_SENDER then return false, "sender cap" end
    r.inbox[bid] = { t = wall(), from = sender, kid = kid, b = b }
    return true
end

-- an ack id is "<kid>.<bid>": bids are public on the channel, so another member can upload their own blob under my bid; the site
-- acks it with their kid, which clears neither my pending blob nor a relayer's copy sealed under my kid
local function ackId(id) if type(id) == "string" then return id:match("^(%w+)%.(%w+)$") end end
function R.AckInbox(id)
    local kid, bid = ackId(id)
    local r = db()
    local e = bid and r.inbox[bid]
    if type(e) == "table" and e.kid == kid then r.inbox[bid] = nil end
    return kid, bid
end
-- the site's ack (signed update kind "ack", d.ids = "<kid>.<bid>" of the blobs it stored)
function R.Ack(ids)
    if type(ids) ~= "table" then return end
    local r, mine = db(), R.Key()
    for _, id in pairs(ids) do
        local kid, bid = R.AckInbox(id)
        if bid and kid == mine then
            local p = r.pending[bid]
            if p then
                for k, c in pairs(p.f or {}) do r.sent[k] = c end
                for _, id in ipairs(p.fb or {}) do FB.Done(id) end
                r.pending[bid] = nil
            end
        end
    end
end

---------------------------------------------------------------- sending mine
local function seal(env)
    local kid, key = R.Key()
    if not kid then return nil, "no key" end
    local Cr, Ed = ns.Crypto, ns.Ed25519
    local bid = ns.Codec.NewId()
    local plain = ns.Json.encode(env)
    local sealed = Cr.seal(key, plain, kid .. "." .. bid)
    if #sealed > R.MAX_BLOB then return nil, "too big" end
    return kid .. "." .. bid .. "." .. Ed.ToB64(sealed), bid
end

local function canSend()
    if not (consent("relay") and R.Key()) then return false, "relay is off or there is no key yet" end
    if not (ns.Comm and #ns.Comm.Syncers() > 0) then return false, "no guildmate with TorporSync is online" end
    return true
end

-- delta of the export against what the site acked: top-level fields whose JSON checksum changed (identity fields always go)
local IDENT = { "name", "surname", "realm", "realmName", "region", "class", "level" }
function R.Delta(export, sent)
    local d, f, n = {}, {}, 0
    for k, v in pairs(export) do
        local c = ns.crc32(ns.Json.encode(v))
        if sent[k] ~= c then d[k] = v; f[k] = c; n = n + 1 end
    end
    for _, k in ipairs(IDENT) do if export[k] ~= nil then d[k] = export[k] end end
    return d, f, n
end

-- force: ignore the 6 hour gap. -> true | false, reason
function R.SendExport(force)
    local ok, why = canSend()
    if not ok then return false, why end
    if inCombat() or not ns.BuildExport then return false, "busy" end
    local r, t = db(), wall()
    if not force and r.lastSend and t - r.lastSend < R.MIN_GAP then return false, "recent" end
    if count(r.pending) >= R.MAX_PENDING then return false, "waiting for the site" end
    local okj, export = pcall(function() return ns.JsonDecode(ns.BuildExport({})) end)
    if not okj or type(export) ~= "table" then return false, "export" end
    export.personal = nil -- Personal.lua: only TorporSync's own upload carries it, never blobs through guildmates
    export.wants = nil -- Rolls.lua: the same for the items you want
    local d, f, n = R.Delta(export, r.sent)
    if n == 0 then return false, "nothing new" end
    local payload, bid = seal({ v = 1, kind = "export", ts = t, base = next(r.sent) == nil, d = d })
    if not payload then return false, bid end
    local mid, sw = ns.Comm.Send("B", payload, { prio = "BULK", mid = bid })
    if not mid then return false, sw end
    r.lastSend = t
    r.pending[bid] = { t = t, f = f }
    return true
end

function R.SendFeedback()
    local items = FB.Unrelayed()
    if #items == 0 then return false, "nothing queued" end
    local ok, why = canSend()
    if not ok then return false, why end
    local r = db()
    if count(r.pending) >= R.MAX_PENDING then return false, "waiting for the site" end
    local payload, bid = seal({ v = 1, kind = "feedback", ts = wall(), items = items })
    if not payload then return false, bid end
    local mid, sw = ns.Comm.Send("B", payload, { prio = "BULK", mid = bid })
    if not mid then return false, sw end
    local ids = {}
    for _, it in ipairs(items) do it.relayed = wall(); ids[#ids + 1] = it.id end
    r.pending[bid] = { t = wall(), fb = ids }
    return true
end

function R.Tick()
    R.Prune()
    if not inCombat() then pcall(R.SendFeedback); pcall(R.SendExport, false) end
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(900, R.Tick) end
end

function R.Command(arg)
    arg = tostring(arg or ""):lower()
    if arg == "now" then
        local ok, why = R.SendExport(true)
        return say(ok and "progress queued for relay" or ("not sent: " .. tostring(why)))
    end
    local kid = R.Key()
    say("relay: " .. (consent("relay") and "on" or "off") .. ", key " .. (kid and "present" or "missing (import any string from aggro.torpor.dk)")
        .. ", " .. count(db().inbox) .. " foreign blob(s) held. /tsim comms relay on|off, /tsim relay now")
end

---------------------------------------------------------------- feedback
local function fbList()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.feedback) ~= "table" then d.feedback = {} end
    return d.feedback
end
function FB.Add(text)
    text = tostring(text or ""):gsub("[%c%s]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return nil, "empty" end
    if #text > FB.MAX_LEN then text = text:sub(1, FB.MAX_LEN) end
    local l, t = fbList(), wall()
    for i = #l, 1, -1 do if t - (l[i].t or 0) > FB.TTL then table.remove(l, i) end end
    while #l >= FB.MAX do table.remove(l, 1) end
    local who = _G.UnitName and _G.UnitName("player") or "?"
    local it = { id = "fb" .. ns.Codec.NewId(), t = t, s = text, who = who }
    l[#l + 1] = it
    return it
end
function FB.Done(id) local l = fbList(); for i = #l, 1, -1 do if l[i].id == id then table.remove(l, i) end end end
function FB.Unrelayed() local out = {}; for _, it in ipairs(fbList()) do if not it.relayed then out[#out + 1] = it end end; return out end
-- for the normal export: everything not yet acked (the site dedups by id)
function FB.Export()
    local out = {}
    for _, it in ipairs(fbList()) do out[#out + 1] = { id = it.id, t = it.t, s = it.s, who = it.who } end
    return #out > 0 and out or nil
end
function FB.Command(text)
    local it, why = FB.Add(text)
    if not it then return say("usage: /tsim feedback <your feedback about John, the addon or the site>") end
    local sent = R.SendFeedback()
    say(sent and "thanks, your feedback is on its way to the guild site" or "thanks, saved. It goes to the guild site with your next export (/tsim export, paste it there)"
        .. (consent("relay") and R.Key() and "" or "; turn on relaying (/tsim comms relay on) to send it without pasting"))
    return it
end
function FB.Prompt() -- the window's Feedback button
    if type(_G.StaticPopupDialogs) ~= "table" or type(_G.StaticPopup_Show) ~= "function" then return say("type /tsim feedback <text>") end
    _G.StaticPopupDialogs["TORPORSIM_FEEDBACK"] = {
        text = "TorporSim feedback (John, the addon or the site):", button1 = _G.SEND or "Send", button2 = _G.CANCEL or "Cancel", hasEditBox = true,
        maxLetters = FB.MAX_LEN, timeout = 0, hideOnEscape = true, whileDead = false,
        OnAccept = function(self) local eb = self.editBox or (self.GetEditBox and self:GetEditBox()); if eb then FB.Command(eb:GetText()) end end,
        EditBoxOnEnterPressed = function(self) local p = self:GetParent(); FB.Command(self:GetText()); if p and p.Hide then p:Hide() end end,
    }
    pcall(_G.StaticPopup_Show, "TORPORSIM_FEEDBACK")
end

if ns.Comm then
    ns.Comm.Register("B", R.OnBlob, "relay", function() return R.IsSyncer() end)
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
        f:SetScript("OnEvent", function(self)
            self:UnregisterEvent("PLAYER_ENTERING_WORLD")
            if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(120, R.Tick) end
        end)
    end)
end
return R
