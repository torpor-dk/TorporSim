-- Relay.lua: relay key pickup from the site's strings (rk), the once-only "Let guildmates relay your progress?" question, export delta sealed with the key
-- (the fake server below opens it with Crypto.open: what the site does), relayer storage caps/expiry/acks, and the feedback queue.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local KEY = {}
for i = 1, 32 do KEY[i] = string.char((i * 37) % 256) end
KEY = table.concat(KEY)
local function rk(ns, kid) return (kid or "k1a2b3c4") .. ":" .. ns.Ed25519.ToB64(KEY) end
-- rk + the site's signature over it and the member's character names (what the site puts in every TSIM-* string)
local function signedRk(ns, kid, names)
    local r, n = rk(ns, kid), names or "me"
    local sig = ns.Ed25519.Sign(F.seed, ns.Relay.RK_DOMAIN .. r .. "\n" .. n, F.pk)
    return { rk = r, rkn = n, rks = F.fp .. "." .. ns.Ed25519.ToB64(sig) }
end
-- a string as the site writes it, with the optional rk
local function site_string(ns, extra)
    local body = { v = 1, id = "o1", order = { item = "Linen Cloth", qty = 20 } }
    for k, v in pairs(extra or {}) do body[k] = v end
    return ns.PackString("TSIM-ORDER1", ns.Json.encode(body))
end
local function withKey(ns)
    ns.UnpackString(site_string(ns, signedRk(ns)), { "TSIM-ORDER1" }, 65536)
    F.popups[1].dlg.OnAccept()
end

function T.test_key_arrives_in_site_string_and_asks_once()
    local ns = F.setup()
    assert(not ns.Relay.Key())
    local json = ns.UnpackString(site_string(ns), { "TSIM-ORDER1" }, 65536)
    assert(json); assert(not ns.Relay.Key(), "no rk, no key"); eq(#F.popups, 0)
    assert(ns.UnpackString(site_string(ns, signedRk(ns)), { "TSIM-ORDER1" }, 65536))
    local kid, key = ns.Relay.Key()
    eq(kid, "k1a2b3c4"); eq(key, KEY)
    eq(#F.popups, 1); assert(F.popups[1].text:find("relay your progress", 1, true))
    assert(not ns.Consent.Get("relay"), "nothing relayed before the Yes")
    F.popups[1].dlg.OnAccept(); assert(ns.Consent.Get("relay"))
    -- a rotated key replaces the old and does not ask again
    ns.UnpackString(site_string(ns, signedRk(ns, "k9z9z9z9")), { "TSIM-ORDER1" }, 65536)
    eq(ns.Relay.Key(), "k9z9z9z9"); eq(#F.popups, 1, "asked once")
    -- a No stays a No across new keys
    local ns2 = F.setup()
    ns2.UnpackString(site_string(ns2, signedRk(ns2)), { "TSIM-ORDER1" }, 65536); F.popups[1].dlg.OnCancel(nil, nil, "clicked")
    ns2.UnpackString(site_string(ns2, signedRk(ns2, "k8y8y8y8")), { "TSIM-ORDER1" }, 65536)
    eq(#F.popups, 1); assert(not ns2.Consent.Get("relay"))
end

function T.test_bad_keys_and_nested_rk_ignored()
    local ns = F.setup()
    for _, bad in ipairs({ "short:AAAA", "k1a2b3c4:" .. ns.Ed25519.ToB64(string.rep("x", 31)), "k1:" .. ns.Ed25519.ToB64(KEY), "k1a2b3c4 " .. ns.Ed25519.ToB64(KEY), 42 }) do
        ns.UnpackString(site_string(ns, { rk = bad }), { "TSIM-ORDER1" }, 65536)
    end
    assert(not ns.Relay.Key()); eq(#F.popups, 0)
    ns.UnpackString(site_string(ns, { order = { rk = rk(ns) } }), { "TSIM-ORDER1" }, 65536)
    assert(not ns.Relay.Key(), "only a top-level rk counts")
end

local function peerSyncer(ns)
    ns.Comm.version = "4.15.0"
    ns.Comm.OnAddonMsg("TorporSim", "1|H|abcd1234|1|1|4.15.0;s;0", "GUILD", "Alice-Realm")
end
local function receiveSent(ns, to) -- deliver what the fake wire carried to another client's Comm
    local out = {}
    for _, t in ipairs(F.sent) do out[#out + 1] = t end
    F.sent = {}
    return out
end
local function drain(ns) for i = 1, 400 do ns.Comm.Pump(F.clock + i * 5) end end

-- the server's side: assemble the frames of one blob, open it with the member's key
local function serverOpen(ns, frames, key)
    local A, payload = ns.Codec.Assembler(), nil
    for _, t in ipairs(frames) do payload = A:Add("x", assert(ns.Codec.Parse(t)), 1) or payload end
    local kid, bid, b = payload:match("^(%w+)%.(%w+)%.([%w%-_]+)$")
    local plain = assert(ns.Crypto.open(key, ns.Ed25519.FromB64(b), kid .. "." .. bid))
    return ns.JsonDecode(plain), kid, bid, payload
end

function T.test_export_delta_is_sealed_sent_in_bulk_and_committed_only_on_ack()
    local ns = F.setup(); withKey(ns); ns.Consent.Set("net", true)
    ns.BuildExport = function() return ns.Json.encode({ name = "Maltahl", surname = "Furyvein", realm = "r", level = 41, class = "shaman", talents = { 1, 2, 3 }, gear = { items = { 1 } } }) end
    local ok, why = ns.Relay.SendExport(true); assert(not ok); eq(why, "no guildmate with TorporSync is online")
    peerSyncer(ns)
    ok, why = ns.Relay.SendExport(true); assert(ok, why)
    drain(ns)
    local frames = F.sent; F.sent = {}
    assert(#frames >= 1); for _, f in ipairs(frames) do assert(f:find("^1|B|"), "kind B") end
    local env, kid, bid, payload = serverOpen(ns, frames, KEY)
    eq(kid, "k1a2b3c4"); eq(env.kind, "export"); eq(env.base, true); eq(env.d.level, 41); eq(env.d.talents[3], 3)
    assert(not payload:find("Furyvein", 1, true), "the relayer sees no plaintext")
    assert(not ns.Crypto.open(string.rep("z", 32), ns.Ed25519.FromB64(payload:match("%.([^.]+)$")), kid .. "." .. bid), "other key cannot open it")
    -- nothing changed yet counts as sent only after the site's ack
    ok, why = ns.Relay.SendExport(true); assert(ok, "unacked fields are still pending: " .. tostring(why))
    ns.Relay.Ack({ "kevil999." .. bid }); eq(ns.Relay.SendExport(true), true, "another member's ack of my bid (their kid) delivers nothing")
    ns.Relay.Ack({ bid }); eq(ns.Relay.SendExport(true), true, "a bare bid (no kid) delivers nothing")
    ns.Relay.Ack({ kid .. "." .. bid })
    drain(ns); F.sent = {}
    ok, why = ns.Relay.SendExport(true); assert(not ok); eq(why, "nothing new")
    ns.BuildExport = function() return ns.Json.encode({ name = "Maltahl", surname = "Furyvein", realm = "r", level = 42, class = "shaman", talents = { 1, 2, 3 }, gear = { items = { 1 } } }) end
    ok = ns.Relay.SendExport(true); assert(ok); drain(ns)
    local env2 = serverOpen(ns, F.sent, KEY)
    eq(env2.d.level, 42); eq(env2.base, false); assert(env2.d.talents == nil, "a delta: unchanged fields stay home"); eq(env2.d.name, "Maltahl", "identity always goes")
end

function T.test_relay_needs_consent_key_syncer_and_a_gap()
    local ns = F.setup(); ns.Consent.Set("net", true)
    ns.BuildExport = function() return ns.Json.encode({ name = "A", level = 1 }) end
    peerSyncer(ns)
    local ok, why = ns.Relay.SendExport(true); assert(not ok); assert(why:find("off or there is no key"))
    ns.UnpackString(site_string(ns, signedRk(ns)), { "TSIM-ORDER1" }, 65536) -- key, but no Yes yet
    ok = ns.Relay.SendExport(true); assert(not ok, "no consent")
    F.popups[1].dlg.OnAccept()
    F.combat = true; ok, why = ns.Relay.SendExport(true); assert(not ok); eq(why, "busy"); F.combat = false
    ok = ns.Relay.SendExport(false); assert(ok)
    ok, why = ns.Relay.SendExport(false); assert(not ok); eq(why, "recent", "six hours between exports")
    F.NOW = F.NOW + 7 * 86400 -- the pending blob expires, a new delta may go
    ns.Relay.Prune(); ok = ns.Relay.SendExport(false); assert(ok)
end

function T.test_relayer_storage_caps_dup_expiry_and_acks()
    local ns = F.setup(); ns.Consent.Set("net", true)
    local R = ns.Relay
    local blob = ("A"):rep(100)
    eq(select(2, R.OnBlob("Alice-Realm", "k1a2b3c4.bid00001." .. blob)), "not a syncer")
    _G.TorporSimSync = { syncer = true, ts = F.NOW }
    assert(R.OnBlob("Alice-Realm", "k1a2b3c4.bid00001." .. blob))
    eq(select(2, R.OnBlob("Alice-Realm", "k1a2b3c4.bid00001." .. blob)), "dup")
    assert(R.OnBlob("Alice-Realm", "k1a2b3c4.bid00002." .. blob)); assert(R.OnBlob("Alice-Realm", "k1a2b3c4.bid00003." .. blob))
    eq(select(2, R.OnBlob("Alice-Realm", "k1a2b3c4.bid00004." .. blob)), "sender cap", "3 per sender")
    for i = 1, 17 do assert(R.OnBlob("Bob" .. i .. "-Realm", "k1a2b3c4.b" .. string.format("%07d", i) .. "." .. blob)) end
    eq(select(2, R.OnBlob("Zed-Realm", "k1a2b3c4.bidzzzzz." .. blob)), "full", "20 blobs at most")
    eq(select(2, R.OnBlob("Zed-Realm", "k1a2b3c4.bid.." .. blob)), "format")
    eq(select(2, R.OnBlob("Zed-Realm", "k1a2b3c4.bidyyyyy." .. ("A"):rep(87500))), "size", "over 64 KB")
    eq(select(2, R.OnBlob("Zed-Realm", "k1a2b3c4.bidyyyyy.AB")), "size", "too small to be a blob")
    -- the syncer's own acks (Sync.lua) and the site's ack delete
    _G.TorporSimSync.acked = { "bid00001", "kevil999.bid00001" }; R.Prune()
    assert(_G.TorporSimDB.relay.inbox.bid00001, "acks name kid.bid: a bare bid or another kid clears nothing")
    _G.TorporSimSync.acked = { "k1a2b3c4.bid00001" }; R.Prune()
    assert(_G.TorporSimDB.relay.inbox.bid00001 == nil); assert(_G.TorporSimDB.relay.inbox.bid00002)
    R.Ack({ "bid00002", "kevil999.bid00002" }); assert(_G.TorporSimDB.relay.inbox.bid00002, "another member's upload with this bid cannot ack it")
    R.Ack({ "k1a2b3c4.bid00002" }); assert(_G.TorporSimDB.relay.inbox.bid00002 == nil)
    -- 7 days
    eq(select(2, R.OnBlob("Zed-Realm", "k1a2b3c4.bidzzzzz." .. blob)) or "ok", "ok", "room again")
    F.NOW = F.NOW + 7 * 86400 + 1; R.Prune()
    local n = 0; for _ in pairs(_G.TorporSimDB.relay.inbox) do n = n + 1 end
    eq(n, 0, "everything older than 7 days is gone")
end

function T.test_blobs_are_dropped_before_reassembly_unless_syncer_and_stored_through_comm()
    local ns = F.setup(); ns.Consent.Set("net", true)
    local frames = assert(ns.Codec.Frames("B", "mid00001", "k1a2b3c4.bid00009." .. ("A"):rep(900)))
    for _, f in ipairs(frames) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", "Alice-Realm") end
    eq(ns.Comm.stats.dropped["not wanted"], #frames); eq(ns.Comm.stats.got, 0)
    _G.TorporSimSync = { syncer = true, ts = F.NOW }
    for _, f in ipairs(frames) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", "Alice-Realm") end
    assert(_G.TorporSimDB.relay.inbox.bid00009, "a syncer stores it"); eq(_G.TorporSimDB.relay.inbox.bid00009.from, "Alice-Realm")
    for _, f in ipairs(frames) do ns.Comm.OnAddonMsg("TorporSim", f, "WHISPER", "Alice-Realm") end
    eq(ns.Comm.stats.got, 1, "only guild frames count")
end

function T.test_feedback_queue_export_and_relay()
    local ns = F.setup(); local FB = ns.Feedback
    assert(not FB.Add("   ")); assert(not FB.Add(nil))
    local it = assert(FB.Add("John answered\nwrong\t about the Deadmines"))
    eq(it.s, "John answered wrong about the Deadmines", "control characters become spaces")
    eq(#FB.Add(string.rep("x", 900)).s, 500, "500 characters at most")
    for i = 1, 30 do FB.Add("note " .. i) end
    eq(#_G.TorporSimDB.feedback, 20, "queue capped at 20"); eq(_G.TorporSimDB.feedback[20].s, "note 30", "newest kept")
    eq(#FB.Export(), 20, "also part of the normal export")
    local exp = ns.JsonDecode(ns.BuildExport({}))
    eq(#exp.feedback, 20, "BuildExport carries it"); eq(exp.feedback[20].s, "note 30")
    -- relayed like progress
    withKey(ns); ns.Consent.Set("net", true); peerSyncer(ns)
    local ok = ns.Relay.SendFeedback(); assert(ok); drain(ns)
    local env = serverOpen(ns, F.sent, KEY)
    eq(env.kind, "feedback"); eq(#env.items, 20)
    local ok2, why = ns.Relay.SendFeedback(); assert(not ok2); eq(why, "nothing queued", "not relayed twice")
    local bid = next(_G.TorporSimDB.relay.pending)
    ns.Relay.Ack({ "k1a2b3c4." .. bid })
    assert(FB.Export() == nil, "acked feedback leaves the export")
    -- the slash command / button path
    F.sent = {}
    FB.Command("one more"); eq(#_G.TorporSimDB.feedback, 1)
    assert(F.printed[#F.printed]:find("thanks"), F.printed[#F.printed])
    -- no relay: saved for the export and says how it travels
    local ns2 = F.setup(); ns2.Feedback.Command("hello")
    assert(F.printed[#F.printed]:find("next export", 1, true)); eq(#ns2.Feedback.Export(), 1)
    ns2.Feedback.Prompt(); eq(F.popups[#F.popups].which, "TORPORSIM_FEEDBACK")
end

-- review 2026-12-07: anyone can craft a TSIM-* string (base64 + CRC). A guildmate's string carrying *their* rk must not replace my key,
-- or my next (full) export goes out sealed with a key they hold and they read it off the guild channel.
function T.test_rk_only_from_a_site_signature_for_my_character()
    local ns = F.setup()
    local function try(extra) ns.UnpackString(site_string(ns, extra), { "TSIM-ORDER1" }, 65536); return ns.Relay.Key() end
    assert(not try({ rk = rk(ns) }), "unsigned rk ignored")
    assert(not try(signedRk(ns, "k1a2b3c4", "alice,bob")), "signed for another member's characters")
    local swapped = signedRk(ns); swapped.rk = "k1a2b3c4:" .. ns.Ed25519.ToB64(string.rep("e", 32))
    assert(not try(swapped), "signature over another key")
    local other = signedRk(ns); other.rks = ("0"):rep(16) .. other.rks:match("%..*$")
    assert(not try(other), "unknown site key")
    eq(#F.popups, 0, "nothing asked")
    eq(try(signedRk(ns, "k1a2b3c4", "alt,me")), "k1a2b3c4", "the site's key for me")
end

-- review 2026-12-07: a blob the sender pumps at its own rate (2 frames/s) must get through the receiver's rate cap and reassembly TTL
function T.test_big_blob_at_the_send_rate_is_stored()
    local ns = F.setup(); ns.Consent.Set("net", true)
    _G.TorporSimSync = { syncer = true, ts = F.NOW }
    local frames = assert(ns.Codec.Frames("B", "bid00042", "k1a2b3c4.bid00042." .. ("A"):rep(300 * 220 - 40)))
    eq(#frames, 300)
    for i, f in ipairs(frames) do
        F.clock = 1000 + math.max(0, i - 6) / ns.Comm.RATE -- burst of 6, then RATE a second
        ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", "Alice-Realm")
    end
    assert(_G.TorporSimDB.relay.inbox.bid00042, "dropped: " .. tostring(next(ns.Comm.stats.dropped)))
end
return F.wrap(T)
