-- Updates.lua: signed site updates. Valid signature stored; forged/unsigned/unknown key/tampered dropped; verification out of combat and cached
-- per message id; newest site timestamp wins; display rows for the Calendar and Challenges pages. Producer: fake signer (see comm_fixture).
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function news(id, ts, titles)
    local items = {}
    for i, t in ipairs(titles or { "Raid on Sunday" }) do items[i] = { t = t, s = "details", at = ts } end
    return { v = 1, id = id, ts = ts, kind = "news", d = { items = items } }
end
local function send(ns, payload, from)
    -- through the whole stack: frames -> Comm.OnAddonMsg -> Updates.OnMessage
    local frames = assert(ns.Codec.Frames("U", ns.Codec.NewId(), payload))
    for _, f in ipairs(frames) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", from or "Alice-Realm") end
end
local function stored(ns, kind) return ns.Updates.Get(kind) end

function T.test_valid_signature_is_stored_and_shown()
    local ns = F.setup()
    send(ns, F.signed(news("n1", F.NOW - 100, { "Raid on Sunday", "New rules" })))
    local i = assert(stored(ns, "news"))
    eq(i.id, "n1"); eq(i.d.items[2].t, "New rules")
    local rows = ns.Updates.CalendarRows(F.NOW)
    local txt = {}
    for _, r in ipairs(rows) do txt[#txt + 1] = r.name end
    assert(table.concat(txt, "|"):find("Raid on Sunday"), table.concat(txt, "|"))
    eq(ns.Updates.Newest(), F.NOW - 100)
end

function T.test_unsigned_forged_tampered_unknown_key_dropped()
    local ns = F.setup()
    local m = news("n2", F.NOW - 50)
    local good = F.signed(m)
    local fp, sig, jb = good:match("^(%x+)%.([%w%-_]+)%.([%w%-_]+)$")
    local Ed = ns.Ed25519
    -- forged: another key signs, claims the site's fingerprint
    send(ns, F.signed(m, Ed.FromHex(string.rep("11", 32)))); assert(not stored(ns, "news"), "forged signature")
    -- tampered json under a valid signature
    local json = Ed.FromB64(jb):gsub("Raid", "Raod")
    send(ns, fp .. "." .. sig .. "." .. Ed.ToB64(json)); assert(not stored(ns, "news"), "tampered")
    -- unknown fingerprint, no signature, garbage
    send(ns, ("0"):rep(16) .. "." .. sig .. "." .. jb); assert(not stored(ns, "news"), "unknown key")
    send(ns, "." .. jb); send(ns, jb); send(ns, fp .. ".AAAA." .. jb); assert(not stored(ns, "news"), "unsigned")
    send(ns, fp .. "." .. Ed.ToB64(string.rep("\0", 64)) .. "." .. jb); assert(not stored(ns, "news"), "zero signature")
    -- no key embedded at all: everything dropped
    ns.SiteKeys[1] = nil; send(ns, good); assert(not stored(ns, "news"), "empty SiteKey.lua drops all")
    -- a key whose fp is not the hash of its pk is ignored
    ns.SiteKeys[1] = { fp = ("0"):rep(16), pk = Ed.ToHex(F.pk) }; send(ns, F.signed(m)); assert(not stored(ns, "news"))
end

function T.test_bad_content_dropped_even_when_signed()
    local ns = F.setup()
    send(ns, F.signed({ v = 1, id = "x1", ts = F.NOW, kind = "root", d = {} })); assert(not stored(ns, "root"), "unknown kind")
    send(ns, F.signed({ v = 2, id = "x2", ts = F.NOW, kind = "news", d = { items = {} } })); assert(not stored(ns, "news"), "unknown version")
    send(ns, F.signed({ v = 1, id = "x3", ts = F.NOW + 10 * 86400, kind = "news", d = { items = {} } })); assert(not stored(ns, "news"), "from the future")
    send(ns, F.signed({ v = 1, id = "x4", ts = 5, kind = "news", d = { items = {} } })); assert(not stored(ns, "news"), "too old to be a time")
    send(ns, F.signed({ v = 1, id = "x 5", ts = F.NOW, kind = "news", d = { items = {} } })); assert(not stored(ns, "news"), "bad id")
    local long = string.rep("a", 5000)
    send(ns, F.signed(news("x6", F.NOW, { long })))
    local i = stored(ns, "news")
    eq(#i.d.items[1].t, 300, "strings are capped")
end

function T.test_newest_site_timestamp_wins()
    local ns = F.setup()
    send(ns, F.signed(news("n10", F.NOW - 1000, { "old" })))
    send(ns, F.signed(news("n12", F.NOW - 10, { "newest" })))
    send(ns, F.signed(news("n11", F.NOW - 500, { "middle" })))
    eq(stored(ns, "news").d.items[1].t, "newest"); eq(stored(ns, "news").id, "n12")
end

function T.test_verification_cached_per_message_id_and_signature()
    local ns = F.setup()
    local calls, real = 0, ns.Ed25519.Verify
    ns.Ed25519.Verify = function(...) calls = calls + 1; return real(...) end
    local p = F.signed(news("n20", F.NOW - 5))
    send(ns, p, "Alice-Realm"); send(ns, p, "Bob-Realm"); send(ns, p, "Cy-Realm")
    eq(calls, 1, "three copies, one verification")
    -- a forged copy with the same id does not poison the cache for the real one
    local ns2 = F.setup()
    calls, real = 0, ns2.Ed25519.Verify
    ns2.Ed25519.Verify = function(...) calls = calls + 1; return real(...) end
    send(ns2, F.signed(news("n21", F.NOW - 5), ns2.Ed25519.FromHex(string.rep("22", 32))))
    assert(not stored(ns2, "news"))
    send(ns2, F.signed(news("n21", F.NOW - 5))); assert(stored(ns2, "news"), "the real one with the same id still verifies")
    eq(calls, 2)
    -- a forged one repeated is not verified again
    local bad = F.signed(news("n22", F.NOW - 5), ns2.Ed25519.FromHex(string.rep("22", 32)))
    send(ns2, bad); send(ns2, bad); eq(calls, 3)
end

function T.test_verification_waits_for_out_of_combat()
    local ns = F.setup()
    local calls, real = 0, ns.Ed25519.Verify
    ns.Ed25519.Verify = function(...) calls = calls + 1; return real(...) end
    F.combat = true
    send(ns, F.signed(news("n30", F.NOW - 5)))
    eq(calls, 0, "no verification in combat"); assert(not stored(ns, "news"))
    F.combat = false
    ns.Updates.Flush()
    eq(calls, 1); assert(stored(ns, "news"), "applied once combat ended")
end

function T.test_runs_in_slices_when_the_client_has_a_clock()
    local ns = F.setup()
    local queue = {}
    ns.Ed25519.after = function(fn) queue[#queue + 1] = fn end
    _G.debugprofilestop = (function() local t = 0; return function() t = t + 1.5; return t end end)()
    send(ns, F.signed(news("n40", F.NOW - 5)))
    assert(not stored(ns, "news"), "not finished in the frame it arrived")
    local frames = 0
    while #queue > 0 and frames < 5000 do local fn = table.remove(queue, 1); fn(); frames = frames + 1 end
    assert(frames > 1, "spread over several frames"); assert(stored(ns, "news"))
end

function T.test_forward_is_scheduled_once_and_cancelled_by_a_duplicate()
    local ns = F.setup(); ns.Consent.Set("net", true)
    local timers = {}
    _G.C_Timer = { After = function(d, fn) if d == 0 then fn() else timers[#timers + 1] = { d = d, fn = fn } end end }
    local p = F.signed(news("n50", F.NOW - 5))
    send(ns, p, "Alice-Realm")
    local fwd
    for _, t in ipairs(timers) do if t.d >= 5 and t.d <= 45 then fwd = t end end
    assert(fwd, "a forward is scheduled with a random delay")
    send(ns, p, "Bob-Realm")            -- someone else forwarded it first
    fwd.fn(); eq(ns.Comm.QueueSize() + #F.sent, 0, "forward cancelled")
    local ns2 = F.setup(); timers = {}; _G.C_Timer = { After = function(d, fn) if d == 0 then fn() else timers[#timers + 1] = { d = d, fn = fn } end end }
    send(ns2, F.signed(news("n51", F.NOW - 5)))
    for _, t in ipairs(timers) do t.fn() end
    eq(ns2.Comm.QueueSize() + #F.sent, 0, "no consent, no forwarding")
    local ns3 = F.setup(); ns3.Consent.Set("net", true); timers = {}; _G.C_Timer = { After = function(d, fn) if d == 0 then fn() else timers[#timers + 1] = { d = d, fn = fn } end end }
    local p3 = F.signed(news("n52", F.NOW - 5)); send(ns3, p3)
    for _, t in ipairs(timers) do t.fn() end
    assert(ns3.Comm.QueueSize() + #F.sent >= 1, "consent given: forwarded")
    assert(F.sent[1] and F.sent[1]:find("^1|U|"), "as a U frame")
end

function T.test_events_signups_orders_data_rows()
    local ns = F.setup()
    send(ns, F.signed({ v = 1, id = "e1", ts = F.NOW - 9, kind = "events", d = { items = { { title = "Karazhan", start = F.NOW + 3600, kind = "raid" }, { title = "Past", start = F.NOW - 9 * 86400 } } } }))
    send(ns, F.signed({ v = 1, id = "s1", ts = F.NOW - 8, kind = "signups", d = { items = { { event = "Karazhan", start = F.NOW + 3600, who = "Me-Realm", status = "yes" }, { event = "Karazhan", who = "Alice", status = "no" } } } }))
    send(ns, F.signed({ v = 1, id = "o1", ts = F.NOW - 7, kind = "orders", d = { items = { { id = 1 }, { id = 2 } } } }))
    send(ns, F.signed({ v = 1, id = "d1", ts = F.NOW - 6, kind = "data", d = { build = "2026-12-20" } }))
    local rows, by = ns.Updates.CalendarRows(F.NOW), {}
    for _, r in ipairs(rows) do by[r.name] = r end
    assert(by["Karazhan"], "event row"); assert(not by["Past"], "old event hidden")
    local mine = 0; for _, r in ipairs(rows) do if r.name == "Karazhan" and r.sub == "yes" then mine = mine + 1 end end
    eq(mine, 1, "only my own sign-up status")
    eq(by["Open guild orders (site)"].val, "2")
    assert(by["Newer TorporSim_Guild data exists"].sub:find("2026-12-20", 1, true))
end

function T.test_challenge_rotation_overlays_only_known_pool_ids()
    local ns = F.setup()
    local chal = { pool = { a = { n = "A" }, b = { n = "B" } }, week = { [362] = { "a" } }, month = {} }
    eq(ns.Updates.Challenges(chal), chal, "nothing received: untouched")
    send(ns, F.signed({ v = 1, id = "c1", ts = F.NOW - 5, kind = "challenges", d = { week = { ["363"] = { "b", "zzz" }, ["364"] = { "nope" } } } }))
    local out = ns.Updates.Challenges(chal)
    eq(out.week[362][1], "a", "keeps what the data addon has"); eq(out.week[363][1], "b"); eq(#out.week[363], 1, "unknown ids dropped")
    assert(out.week[364] == nil)
    -- the real GuildData page uses it
    local GDns = F.Mock.load("Json", "Import", "Ed25519", "Crypto", "Codec", "Consent", "Comm", "SiteKey", "Updates", "GuildData")
    assert(GDns.GD.ChallengeModel and GDns.Updates)
end

function T.test_ack_message_clears_relay_state()
    local ns = F.setup()
    _G.TorporSimDB = _G.TorporSimDB or {}
    _G.TorporSimDB.relay = { inbox = { bid1 = { t = F.NOW, from = "Alice-Realm", kid = "kalice01" } }, sent = {}, pending = { bid2 = { t = F.NOW, f = { level = 123 } } },
        key = { kid = "kmine001", k = ns.Ed25519.ToB64(string.rep("k", 32)) } }
    send(ns, F.signed({ v = 1, id = "a0", ts = F.NOW - 4, kind = "ack", d = { ids = { "bid1", "bid2", "kevil999.bid1", "kevil999.bid2" } } }))
    assert(_G.TorporSimDB.relay.inbox.bid1, "a bare bid or another member's kid acks nothing"); assert(_G.TorporSimDB.relay.sent.level == nil)
    send(ns, F.signed({ v = 1, id = "a1", ts = F.NOW - 3, kind = "ack", d = { ids = { "kalice01.bid1", "kmine001.bid2" } } }))
    assert(_G.TorporSimDB.relay.inbox.bid1 == nil, "foreign blob deleted after the site's ack")
    eq(_G.TorporSimDB.relay.sent.level, 123, "my fields count as delivered only now")
    assert(ns.Updates.Get("ack") == nil, "acks are not stored as a page")
end

function T.test_real_producer_fixture()
    local ns = F.setup()
    local p = F.producer()
    if not p then return end
    ns.SiteKeys[1] = { fp = p.fp, pk = p.pk }
    for _, payload in ipairs(p.messages) do send(ns, payload) end
    assert(ns.Updates.Newest() > 0, "the real server's signed messages verify")
end
return F.wrap(T)
