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

-- the server stamps every kind that changed in one request with the same ts: market and its chunks each keep their own slot
function T.test_market_and_chunks_with_the_same_ts_are_all_applied()
    local ns = F.setup()
    local e, ts = os.date("!%Y-%m-%d", F.NOW), F.NOW - 10
    send(ns, F.signed({ v = 1, id = "market-1", ts = ts, kind = "market", d = { e = e, idx = { s = { 100, 101 } }, cats = {}, up7 = {}, dn7 = {} } }))
    send(ns, F.signed({ v = 1, id = "mkt1-1", ts = ts, kind = "mkt1", d = { e = e, items = { { i = 7, p = { 1, 2, 3 } } } } }))
    send(ns, F.signed({ v = 1, id = "mkt2-1", ts = ts, kind = "mkt2", d = { e = e, items = { { i = 9, p = { 4, 5, 6 } } } } }))
    local function shows(id) return #ns.Market.Series(id, true) > 0 end
    assert(ns.Market.Site().index and shows(7) and shows(9), "market, mkt1 and mkt2 all reach Market.Ingest")
    assert(stored(ns, "market") and stored(ns, "mkt1") and stored(ns, "mkt2"))
    send(ns, F.signed({ v = 1, id = "mkt1-0", ts = ts, kind = "mkt1", d = { e = e, items = {} } })); assert(shows(7), "the same ts again is old")
end

-- the site's market in three states, each a summary (n = the chunks sent) and its chunks: s1 8 chunks, s2 3 (4..8 no longer sent), s3 8 again with
-- 4..8 unchanged since s1, so the server sends them with s1's ts. Summary first, chunks first, old chunks forwarded late, a newer chunk before an
-- older summary: every client ends with the same chunks.
function T.test_market_chunks_end_the_same_in_any_order()
    F.setup()
    local e = os.date("!%Y-%m-%d", F.NOW)
    local function chunk(st, k, ts) return F.signed({ v = 1, id = "mkt" .. k .. "-" .. ts, ts = ts, kind = "mkt" .. k, d = { e = e, items = { { i = st * 100 + k, p = { st * 100 + k } } } } }) end
    local function summary(n, ts) return F.signed({ v = 1, id = "market-" .. ts, ts = ts, kind = "market", d = { e = e, n = n, idx = { s = { 100 } } } }) end
    local t1, t2, t3 = F.NOW - 300, F.NOW - 200, F.NOW - 100
    local s1, s2, s3 = { summary(8, t1) }, { summary(3, t2) }, { summary(8, t3) }
    for k = 1, 8 do s1[k + 1] = chunk(1, k, t1) end
    for k = 1, 3 do s2[k + 1] = chunk(2, k, t2); s3[k + 1] = chunk(3, k, t3) end
    for k = 4, 8 do s3[k + 1] = s1[k + 1] end
    local function rev(l) local o = {}; for i = #l, 1, -1 do o[#o + 1] = l[i] end; return o end
    local function shown(ns)
        local o = {}
        for st = 1, 3 do for k = 1, 8 do local s = ns.Market.Series(st * 100 + k, true); if #s > 0 then o[#o + 1] = (st * 100 + k) .. "=" .. s[#s][3] end end end
        return table.concat(o, " ")
    end
    local function client(...) -- lists of payloads, in order -> what shows after each list
        local ns, out = F.setup(), {}
        for i = 1, select("#", ...) do for _, p in ipairs((select(i, ...))) do send(ns, p) end; out[i] = shown(ns) end
        return out
    end
    local A = client(s1, s2, s3) -- summary first
    eq(A[2], "201=201 202=202 203=203", "s2: chunks 4..8 of s1 no longer show")
    eq(A[3], "104=104 105=105 106=106 107=107 108=108 301=301 302=302 303=303", "s3: 4..8 show again from what was kept")
    local B = client(rev(s1), rev(s2), rev(s3)) -- chunks first
    local C = client(rev(s2), { s1[6], s1[7] }, s3) -- joins in s2; s1's chunks 5 and 6 forwarded late
    local D = client(s1, { s3[2] }, s2, s3) -- s3's chunk 1 before s2's summary
    eq(B[2], A[2], "B s2"); eq(B[3], A[3], "B s3"); eq(C[2], A[2], "C s2"); eq(C[3], A[3], "C s3"); eq(D[4], A[3], "D s3")
end

-- SavedVariables keep the signed payload (raw) of the market summary only, not of its chunks (8 x ~8 KB); OnPeer pushes the newest kept payload,
-- and Newest (the hello's u) counts only those, so a peer that has it is not sent it again
function T.test_market_chunks_keep_no_payload_and_peers_get_the_newest_kept_one()
    local ns = F.setup(); ns.Consent.Set("net", true)
    local e = os.date("!%Y-%m-%d", F.NOW)
    local sum = F.signed({ v = 1, id = "market-1", ts = F.NOW - 20, kind = "market", d = { e = e, n = 1, idx = { s = { 1 } } } })
    send(ns, sum)
    send(ns, F.signed({ v = 1, id = "mkt1-1", ts = F.NOW - 10, kind = "mkt1", d = { e = e, items = { { i = 7, p = { 1 } } } } }))
    assert(stored(ns, "market").raw == sum and stored(ns, "mkt1") and stored(ns, "mkt1").raw == nil, "raw for market only")
    eq(ns.Updates.Newest(), F.NOW - 20, "newest payload it can pass on")
    ns.Comm.peers["Alice-Realm"] = { u = F.NOW - 20 }
    ns.Updates.OnPeer("Alice-Realm", ns.Comm.peers["Alice-Realm"]); eq(ns.Comm.QueueSize() + #F.sent, 0, "the peer has it")
    ns.Comm.peers["Alice-Realm"].u = F.NOW - 30
    ns.Updates.OnPeer("Alice-Realm", ns.Comm.peers["Alice-Realm"]); assert(ns.Comm.QueueSize() + #F.sent > 0, "an older peer gets the market summary")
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

local function ladder(ts, d) return { v = 1, id = "l" .. ts, ts = ts, kind = "ladder", d = d } end
local function lines(ns) local o = {}; for _, r in ipairs(ns.Updates.LadderRows()) do o[#o + 1] = r.name .. (r.val and ("=" .. r.val) or "") .. (r.me and "*" or "") end; return table.concat(o, "|") end

function T.test_ladder_parses_bad_rows_and_you_line()
    local ns = F.setup()
    send(ns, F.signed(ladder(F.NOW - 5, {
        kills = { count = "world", items = { { n = "Bob", k = 50 }, { n = "me-Realm", k = 40 }, { n = "Zed", k = "x" }, { k = 3 }, 7, { n = "Amy", k = 90 } } },
        level = { items = { { n = "Bob", lv = 60 }, { n = "Amy", lv = 60 }, { n = "Me", lv = 60 } } } })))
    local out = lines(ns)
    assert(out:find("Guild ladder: kills (world)", 1, true), out)
    assert(out:find("#1 Amy=90|#2 Bob=50|#3 me-Realm=40*|You: #3 · 11 to pass #2 Bob*", 1, true), out)
    assert(not out:find("Zed"), "bad rows ignored")
    assert(out:find("Guild ladder: level|#1 Bob=60|#2 Amy=60|#3 Me=60*|You: #3 · same level as #2 Amy*", 1, true), out)
end

function T.test_ladder_you_line_first_and_absent_and_missing_board()
    local ns = F.setup()
    send(ns, F.signed(ladder(F.NOW - 5, { kills = { items = { { n = "Me", k = 9 }, { n = "Bob", k = 5 } } } })))
    local out = lines(ns)
    assert(out:find("kills (all)", 1, true) and out:find("You're #1", 1, true) and not out:find("level", 1, true), out)
    local ns2 = F.setup()
    send(ns2, F.signed(ladder(F.NOW - 5, { level = { items = { { n = "Bob", lv = 5 } } } })))
    assert(lines(ns2):find("Not on this board yet", 1, true), lines(ns2))
    -- shown on the Calendar page rows
    assert(#ns2.Updates.CalendarRows(F.NOW) > 0)
    eq(#F.setup().Updates.LadderRows(), 0)
end

function T.test_sync_lua_updates_ingested_once_out_of_combat()
    local ns = F.setup()
    local good = F.signed(news("s1", F.NOW - 100, { "From Sync" }))
    local lad = F.signed(ladder(F.NOW - 90, { level = { items = { { n = "Me", lv = 7 } } } }))
    _G.TorporSimSync = { updates = { good, 5, "junk", lad } }
    F.combat = true; ns.Updates.IngestSync()
    assert(not stored(ns, "news"), "not in combat")
    F.combat = false; ns.Updates.IngestSync()
    eq(stored(ns, "news").d.items[1].t, "From Sync"); assert(stored(ns, "ladder"), "ladder stored")
    _G.TorporSimSync.updates = { F.signed(news("s2", F.NOW - 10, { "Again" })) }
    ns.Updates.IngestSync(); eq(stored(ns, "news").id, "s1", "only once")
    _G.TorporSimSync = nil
end

function T.test_sync_lua_forwards_once_and_caps_at_24()
    local ns = F.setup(); ns.Consent.Set("net", true)
    local timers = {}
    _G.C_Timer = { After = function(d, fn) if d == 0 then fn() else timers[#timers + 1] = fn end end }
    local list = {}
    for i = 1, 30 do list[i] = F.signed(news("c" .. i, F.NOW - 100 + i)) end
    _G.TorporSimSync = { updates = list }
    ns.Updates.IngestSync()
    eq(stored(ns, "news").id, "c24", "only the first 24 are read (every kind with 8 market chunks is 20)")
    eq(#timers, 24, "one forward per accepted message")
    local before = #timers
    send(ns, list[1], "Alice-Realm"); eq(#timers, before, "a duplicate is not forwarded again")
    _G.TorporSimSync = nil; _G.C_Timer = nil
end

function T.test_real_producer_fixture()
    local ns = F.setup()
    local p = F.producer()
    if not p then return end
    ns.SiteKeys[1] = { fp = p.fp, pk = p.pk }
    for _, payload in ipairs(p.messages) do send(ns, payload) end
    assert(ns.Updates.Newest() > 0, "the real server's signed messages verify")
end
local function call(id, ts, items) return { v = 1, id = id, ts = ts, kind = "call", d = { items = items } } end

function T.test_call_and_lfg_kinds_validate_and_expire()
    local ns = F.setup()
    local U = ns.Updates
    assert(U.KINDS.call and U.KINDS.lfg)
    local long = string.rep("z", 61)
    send(ns, F.signed(call("c1", F.NOW - 10, {
        { id = "a1", title = "Defend |cffff0000Tarren|r Mill", zone = "Hillsbrad", x = 50.5, y = 20, untilTs = F.NOW + 600 },
        { id = "a2", title = long, untilTs = F.NOW + 600 },                          -- title too long
        { id = "a3", title = "x", x = 101, untilTs = F.NOW + 600 },                  -- x out of range
        { id = "a b", title = "x", untilTs = F.NOW + 600 },                          -- bad id
        { id = "a4", title = "x" },                                                  -- no untilTs
        { id = "a5", title = "old one", untilTs = F.NOW - 5 },                       -- expired
        { id = "a6", title = "no position", untilTs = F.NOW + 60 },
    })))
    local list = U.Calls(F.NOW)
    eq(#list, 2, "a1 and a6 only (a5 is stored but expired)" .. #list)
    eq(list[1].title, "Defend Tarren Mill", "escapes stripped"); eq(list[1].ts, F.NOW - 10)
    eq(list[2].zone, "", "zone optional")
    eq(#U.Calls(F.NOW + 61), 1, "a6 expires"); eq(#U.Calls(F.NOW + 601), 0)
    send(ns, F.signed({ v = 1, id = "l1", ts = F.NOW - 5, kind = "lfg", d = { items = {
        { who = "Alice", text = "healer for Strat", untilTs = F.NOW + 900 }, { who = "Bob", text = long .. long, untilTs = F.NOW + 900 },
        { who = "Cy", text = "x" } } } }))
    local l = U.SiteLfg(F.NOW)
    eq(#l, 1); eq(l[1].who, "Alice"); eq(#U.SiteLfg(F.NOW + 1000), 0)
    send(ns, F.signed({ v = 1, id = "c9", ts = F.NOW - 1, kind = "call", d = { items = "nope" } })); eq(stored(ns, "call").id, "c1", "bad d keeps the old one")
end
function T.test_par_kind_reaches_the_tracker_and_forged_does_not()
    local ns = F.setup()
    local got
    ns.Tracker = { SetPar = function(d) got = d end }
    local d = { ["36"] = { par = 1500, runs = 7, best = { total = 1100, splits = { VanCleef = 600 } } } }
    send(ns, F.signed({ v = 1, id = "p1", ts = F.NOW - 5, kind = "par", d = d }, ns.Ed25519.FromHex(string.rep("11", 32)))); assert(not got, "forged")
    send(ns, F.signed({ v = 1, id = "p1", ts = F.NOW - 5, kind = "par", d = d }))
    assert(got, "SetPar called"); eq(got["36"].par, 1500); eq(got["36"].best.splits.VanCleef, 600); eq(stored(ns, "par").id, "p1")
end
-- 4.18 review (x1r): an item in two kept chunks shows the series of the newer day, not of the higher chunk number
function T.test_item_in_two_chunks_shows_the_newer_series()
    local ns = F.setup()
    local D = math.floor(F.NOW / 86400)
    local function day(n) return os.date("!%Y-%m-%d", n * 86400) end
    local function sum(n, ts, e) return F.signed({ v = 1, id = "market-" .. ts, ts = ts, kind = "market", d = { e = e, n = n, idx = { s = { 100 } } } }) end
    local function chunk(k, ts, e, id, v) return F.signed({ v = 1, id = "mkt" .. k .. "-" .. ts, ts = ts, kind = "mkt" .. k, d = { e = e, items = { { i = id, p = { v } } } } }) end
    local t1, t2 = F.NOW - 86400, F.NOW - 60
    for _, p in ipairs({ sum(2, t1, day(D - 1)), chunk(1, t1, day(D - 1), 111, 10), chunk(2, t1, day(D - 1), 999, 20) }) do send(ns, p) end
    for _, p in ipairs({ sum(2, t2, day(D)), chunk(1, t2, day(D), 999, 30) }) do send(ns, p) end
    local s = ns.Market.Series(999, true)
    eq(s[#s][3], 30, "today's value, not yesterday's from chunk 2")
end

-- a dev build's layout: leftover mkt slots must go with m.items, or a chunk resent with the same ts is "old" and the raw counts in Newest
function T.test_dev_layout_slots_are_cleared_so_a_resent_chunk_applies()
    local ns = F.setup()
    local D, T0 = math.floor(F.NOW / 86400), F.NOW - 500
    local e = os.date("!%Y-%m-%d", D * 86400)
    local c1 = F.signed({ v = 1, id = "mkt1-" .. T0, ts = T0, kind = "mkt1", d = { e = e, items = { { i = 555, p = { 40 } } } } })
    _G.TorporSimDB = { market = { items = { [555] = { p = { 40 }, e = D, k = 1 } }, cats = {}, up = {}, down = {} },
                       site = { items = { mkt1 = { id = "mkt1-" .. T0, ts = T0, d = {}, raw = c1 } } } }
    send(ns, F.signed({ v = 1, id = "market-" .. T0, ts = T0, kind = "market", d = { e = e, n = 1, idx = { s = { 100 } } } }))
    send(ns, c1)
    assert(#ns.Market.Series(555, true) > 0, "the resent chunk was applied")
    assert(stored(ns, "mkt1").raw == nil, "no leftover raw")
    eq(ns.Updates.Newest(), T0, "Newest counts the summary only")
end

-- 4.18 review (x1r): market messages (26-38 frames) are forwarded only by the TorporSync user, never by channel receivers
function T.test_market_is_not_reforwarded_by_channel_receivers()
    local ns = F.setup(); ns.Consent.Set("net", true)
    local timers = {}
    _G.C_Timer = { After = function(d, fn) if d >= 5 then timers[#timers + 1] = fn else fn() end end } -- Ed25519 verifies on short timers; a forward waits 5 s or more
    local e = os.date("!%Y-%m-%d", F.NOW)
    send(ns, F.signed({ v = 1, id = "market-1", ts = F.NOW - 20, kind = "market", d = { e = e, n = 1, idx = { s = { 1 } } } }))
    send(ns, F.signed({ v = 1, id = "mkt1-1", ts = F.NOW - 20, kind = "mkt1", d = { e = e, items = { { i = 7, p = { 1 } } } } }))
    eq(#timers, 0, "channel receivers do not forward market kinds ")
    send(ns, F.signed(news("n1", F.NOW - 10)))
    eq(#timers, 1, "other kinds are still forwarded")
    _G.TorporSimSync = { updates = { F.signed({ v = 1, id = "market-2", ts = F.NOW - 5, kind = "market", d = { e = e, n = 1, idx = { s = { 2 } } } }) } }
    ns.Updates.IngestSync()
    eq(#timers, 2, "the TorporSync user forwards the market")
end

-- a 4.17 peer has no market/ladder/par/call/lfg in U.KINDS: it is not pushed what it cannot store
function T.test_old_peer_is_not_pushed_kinds_it_cannot_store()
    local ns = F.setup(); ns.Consent.Set("net", true)
    local e = os.date("!%Y-%m-%d", F.NOW)
    send(ns, F.signed({ v = 1, id = "market-1", ts = F.NOW - 20, kind = "market", d = { e = e, n = 1, idx = { s = { 1 } } } }))
    ns.Comm.peers["Alice-Realm"] = { u = 0, ver = "4.17.0" }
    ns.Updates.OnPeer("Alice-Realm", ns.Comm.peers["Alice-Realm"]); eq(ns.Comm.QueueSize() + #F.sent, 0, "4.17 peer gets no market")
    send(ns, F.signed(news("n1", F.NOW - 30)))
    ns.Updates.lastPush = nil
    ns.Updates.OnPeer("Alice-Realm", ns.Comm.peers["Alice-Realm"]); assert(ns.Comm.QueueSize() + #F.sent > 0, "but still gets news")
end
return F.wrap(T)
