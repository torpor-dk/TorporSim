-- Comm/Codec/Consent: framing + chunking round trip, throttle (BULK, out of combat), guild-only sender check, consent gating,
-- size and rate caps, malformed frames dropped, version check, syncer flag. The chat API is a fake (F.sent / Comm.raw).
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_chunk_round_trip_any_order_and_dups()
    local ns = F.setup(); local K = ns.Codec
    local payload = {}
    for i = 1, 1000 do payload[i] = string.char(33 + (i * 7) % 90) end
    payload = table.concat(payload)
    local frames = assert(K.Frames("U", "abcd1234", payload))
    eq(#frames, math.ceil(1000 / K.BODY_MAX))
    for _, f in ipairs(frames) do assert(#f <= 255, "frame fits") end
    local A, got = K.Assembler(), nil
    local order = { 3, 1, 5, 1, 2, 4 } -- shuffled, one duplicate
    for _, i in ipairs(order) do
        local f = assert(K.Parse(frames[i]))
        got = A:Add("Alice", f, 1) or got
    end
    eq(got, payload)
    eq(A:Count(), 0, "assembled message is released")
    local one = assert(K.Frames("H", "abcd1234", "x"))
    eq(#one, 1)
    eq(K.Parse(one[1]).body, "x")
end

function T.test_frames_refuse_bad_input()
    local ns = F.setup(); local K = ns.Codec
    eq(select(2, K.Frames("H", "abcd1234", string.rep("a", 300))), "too big", "hello is one frame")
    eq(select(2, K.Frames("U", "abcd1234", string.rep("a", 80 * 220 + 1))), "too big")
    eq(select(2, K.Frames("U", "ab", "x")), "id")
    eq(select(2, K.Frames("U", "abcd1234", "tab\there")), "payload")
    eq(select(2, K.Frames("U", "abcd1234", "nul\0")), "payload")
    eq(select(2, K.Frames("1", "abcd1234", "x")), "kind")
end

function T.test_parse_drops_malformed_and_flags_newer_protocol()
    local ns = F.setup(); local K = ns.Codec
    for _, bad in ipairs({ "", "garbage", "1|H|abcd1234|1|1", "1|H|abcd1234|0|1|x", "1|H|abcd1234|2|1|x", "1|H|abcd1234|1|1000|x",
        "1|H|ab|1|1|x", "1|Z|abcd1234|1|1|x", "1|H|abcd1234|1|2|x", "1|H|ab cd|1|1|x", "1|H|abcd1234|1|1|bad\1byte",
        "1|U|abcd1234|1|81|x", string.rep("a", 256) }) do
        assert(not K.Parse(bad), "must drop: " .. bad)
    end
    eq(select(2, K.Parse("2|H|abcd1234|1|1|x")), "newer")
    assert(K.Parse("1|H|abcd1234|1|1|x"))
end

function T.test_assembler_caps()
    local ns = F.setup(); local K = ns.Codec
    local A = K.Assembler({ perSender = 2, maxPartial = 3, maxBytes = 500, ttl = 10 })
    local function part(mid, i, n, body) return assert(K.Parse(table.concat({ 1, "U", mid, i, n, body }, "|"))) end
    A:Add("a", part("m000001", 1, 2, "x"), 1); A:Add("a", part("m000002", 1, 2, "x"), 2); A:Add("a", part("m000003", 1, 2, "x"), 3)
    eq(A:Count(), 2, "per-sender cap drops the sender's oldest")
    A:Add("b", part("m000004", 1, 2, "x"), 4); A:Add("c", part("m000005", 1, 2, "x"), 5)
    assert(A:Count() <= 3, "overall cap")
    A:Add("d", part("m000006", 1, 2, "x"), 100)
    eq(A:Count(), 1, "old partials expire")
    local B = K.Assembler({ maxBytes = 300 })
    local r
    for i = 1, 3 do r = B:Add("z", part("m000007", i, 4, string.rep("y", 150)), 1) end
    eq(r, nil); eq(B:Count(), 0, "a message over its byte cap is dropped")
end

function T.test_throttle_bulk_priority_and_out_of_combat()
    local ns = F.setup(); local C = ns.Comm
    ns.Consent.Set("net", true)
    for i = 1, 8 do assert(C.Send("U", "p" .. i, { prio = "BULK" })) end
    assert(C.Send("H", "4.15.0;;0", { prio = "NORMAL" }))
    eq(C.QueueSize(), 9)
    F.combat = true
    eq(C.Pump(1000), 0, "nothing in combat"); eq(#F.sent, 0)
    F.combat = false; F.instance = true
    eq(C.Pump(1001), 0, "nothing in an instance")
    F.instance = false
    eq(C.Pump(1002), 6, "burst of 6"); eq(#F.sent, 6)
    assert(F.sent[1]:find("^1|H|"), "NORMAL (hello) goes first")
    eq(C.Pump(1002.5), 1, "about two frames a second after that")
    eq(C.Pump(1010), 2, "the rest, bucket never above the burst")
    eq(C.QueueSize(), 0)
    -- queue cap
    local n = 0
    for i = 1, 400 do if C.Send("U", "p", {}) then n = n + 1 end end
    eq(n, C.MAX_QUEUE, "queue capped")
    eq(select(2, C.Send("U", "p")), "queue full")
end

function T.test_send_requires_consent_and_a_guild()
    local ns = F.setup(); local C = ns.Comm
    eq(select(2, C.Send("H", "4.15.0;;0")), "consent", "off by default")
    ns.Consent.Set("net", false)
    eq(select(2, C.Send("H", "4.15.0;;0")), "consent", "No stays no")
    ns.Consent.Set("net", true)
    assert(C.Send("H", "4.15.0;;0"))
    eq(select(2, C.Send("B", "kid1.bid1.xxxx")), "consent", "relay blobs need the relay answer")
    eq(select(2, C.Send("Q", "x")), "kind")
    local ns2 = F.setup({ noGuild = true }); ns2.Consent.Set("net", true)
    eq(select(2, ns2.Comm.Send("H", "4.15.0;;0")), "no guild")
end

-- release review 2026-12-11: frames queued (combat, instance) before a No never leave after it: consent is checked again when a frame is sent
function T.test_queued_frames_drop_after_consent_is_withdrawn()
    local ns = F.setup(); local C = ns.Comm
    ns.Consent.Set("net", true)
    for i = 1, 3 do assert(C.Send("U", "p" .. i, { prio = "BULK" })) end
    F.combat = true; eq(C.Pump(1000), 0, "held in combat")
    ns.Consent.Set("net", false); F.combat = false
    eq(C.Pump(1010), 0, "nothing goes out after the No"); eq(#F.sent, 0)
    eq(C.QueueSize(), 0, "the held frames are dropped")
end

function T.test_guild_only_sender_check()
    local ns = F.setup(); local C = ns.Comm
    local hello = "1|H|abcd1234|1|1|9.9.9;;0"
    C.OnAddonMsg("TorporSim", hello, "WHISPER", "Alice-Realm"); assert(not C.peers["Alice-Realm"], "whisper dropped")
    C.OnAddonMsg("TorporSim", hello, "PARTY", "Alice-Realm"); assert(not C.peers["Alice-Realm"], "party dropped")
    C.OnAddonMsg("TorporSim", hello, "GUILD", "Stranger-Realm"); assert(not C.peers["Stranger-Realm"], "not in my guild")
    C.OnAddonMsg("Other", hello, "GUILD", "Alice-Realm"); assert(not C.peers["Alice-Realm"], "other prefix")
    C.OnAddonMsg("TorporSim", hello, "GUILD", "Me-Realm"); assert(not C.peers["Me-Realm"], "own echo")
    C.OnAddonMsg("TorporSim", hello, "GUILD", "Alice-Realm"); assert(C.peers["Alice-Realm"], "guildmate accepted")
    eq(C.stats.dropped["not in guild"], 1); eq(C.stats.dropped.channel, 2)
    -- roster without a realm suffix still matches
    F.members = { "Me", "Bob" }; C.RefreshRoster()
    C.OnAddonMsg("TorporSim", hello, "GUILD", "Bob-Realm"); assert(C.peers["Bob-Realm"])
    -- not in a guild at all: nobody is a guildmate
    _G.IsInGuild = function() return false end
    C.OnAddonMsg("TorporSim", hello, "GUILD", "Cy-Realm"); assert(not C.peers["Cy-Realm"])
    -- an empty roster (not loaded yet) fails closed
    _G.IsInGuild = function() return true end; F.members = {}; C.RefreshRoster()
    C.OnAddonMsg("TorporSim", hello, "GUILD", "Dee-Realm"); assert(not C.peers["Dee-Realm"])
end

function T.test_rate_cap_per_sender_and_malformed_dropped()
    local ns = F.setup(); local C = ns.Comm
    for i = 1, C.IN_PER_SENDER + 10 do C.OnAddonMsg("TorporSim", "1|H|abcd1234|1|1|1.0.0;;0", "GUILD", "Alice-Realm") end
    eq(C.stats.dropped.rate, 10)
    C.OnAddonMsg("TorporSim", "1|H|abcd1234|1|1|1.0.0;;0", "GUILD", "Bob-Realm")
    assert(C.peers["Bob-Realm"], "another sender is not affected")
    C.OnAddonMsg("TorporSim", "1|H|abcd1234|1|1|not a hello", "GUILD", "Cy-Realm")
    assert(not C.peers["Cy-Realm"]); eq(C.stats.dropped.hello, 1)
    C.OnAddonMsg("TorporSim", "\0\0\0", "GUILD", "Dee-Realm"); eq(C.stats.dropped.bad, 1)
end

function T.test_version_check_says_newer_once()
    local ns = F.setup(); local C = ns.Comm
    C.version = "4.15.0"
    C.OnAddonMsg("TorporSim", "1|H|abcd1234|1|1|4.14.9;;0", "GUILD", "Alice-Realm")
    eq(#F.printed, 0, "older peer: silence")
    C.OnAddonMsg("TorporSim", "1|H|abcd1235|1|1|4.16.0;;0", "GUILD", "Bob-Realm")
    C.OnAddonMsg("TorporSim", "1|H|abcd1236|1|1|4.17.0;;0", "GUILD", "Cy-Realm")
    eq(#F.printed, 1, "said once"); assert(F.printed[1]:find("newer TorporSim exists %(4.16.0%)"), F.printed[1])
    eq(C.newer, "4.16.0")
    local ns2 = F.setup()
    ns2.Comm.OnAddonMsg("TorporSim", "2|H|abcd1234|1|1|x", "GUILD", "Alice-Realm")
    assert(ns2.Comm.protoNewer and ns2.Comm.newer == true, "a later protocol also says so")
end

function T.test_syncer_flag_from_torporsync_file_and_peers()
    local ns = F.setup(); local C = ns.Comm
    C.version = "4.15.0"
    assert(not C.SyncerFlag())
    _G.TorporSimSync = { syncer = true, ts = F.NOW - 100 }
    assert(C.SyncerFlag()); eq(C.HelloBody(), "4.15.0;s;0")
    _G.TorporSimSync = { syncer = true, ts = F.NOW - 15 * 86400 }; assert(not C.SyncerFlag(), "stale file")
    _G.TorporSimSync = { syncer = true, ts = F.NOW + 5 * 86400 }; assert(not C.SyncerFlag(), "from the future")
    _G.TorporSimSync = { syncer = "yes", ts = F.NOW }; assert(not C.SyncerFlag(), "must be exactly true")
    C.OnAddonMsg("TorporSim", "1|H|abcd1234|1|1|4.15.0;s;0", "GUILD", "Alice-Realm")
    C.OnAddonMsg("TorporSim", "1|H|abcd1235|1|1|4.15.0;;0", "GUILD", "Bob-Realm")
    eq(table.concat(C.Syncers(), ","), "Alice-Realm")
    F.clock = F.clock + 100000; eq(#C.Syncers(), 0, "peers not heard from for long are not online")
end

function T.test_hello_reply_only_by_a_syncer_to_a_newcomer()
    local ns = F.setup(); local C = ns.Comm
    ns.Consent.Set("net", true)
    C.OnAddonMsg("TorporSim", "1|H|abcd1234|1|1|4.15.0;;0", "GUILD", "Alice-Realm")
    eq(C.QueueSize(), 0, "not a syncer: no reply")
    _G.TorporSimSync = { syncer = true, ts = F.NOW }
    C.OnAddonMsg("TorporSim", "1|H|abcd1235|1|1|4.15.0;;0", "GUILD", "Bob-Realm")
    eq(C.QueueSize(), 1, "a syncer answers a newcomer")
    C.OnAddonMsg("TorporSim", "1|H|abcd1236|1|1|4.15.0;;0", "GUILD", "Bob-Realm")
    eq(C.QueueSize(), 1, "not twice for the same peer")
end

function T.test_first_run_consent_prompt_once_out_of_combat()
    local ns = F.setup(); local Co = ns.Consent
    assert(not Co.Get("net"), "off by default")
    F.combat = true
    assert(not Co.Ask("net"), "not in combat"); eq(#F.popups, 0)
    F.combat = false; F.instance = true
    assert(not Co.Ask("net"), "not in an instance"); eq(#F.popups, 0)
    F.instance = false
    assert(Co.Ask("net")); eq(#F.popups, 1); assert(F.popups[1].text:find("guild addon channel", 1, true))
    assert(not Co.Ask("net"), "asked once"); eq(#F.popups, 1)
    assert(not Co.Get("net"), "no answer yet is not a yes")
    F.popups[1].dlg.OnAccept()
    assert(Co.Get("net")); assert(Co.Answered("net"))
    local ns2 = F.setup(); ns2.Consent.Ask("net"); F.popups[1].dlg.OnCancel(nil, nil, "clicked")
    assert(not ns2.Consent.Get("net")); assert(ns2.Consent.Answered("net")); assert(not ns2.Consent.Ask("net"), "a No is not asked again")
    assert(not ns2.Consent.Set("bogus", true), "unknown question")
    ns2.Consent.Command("net on"); assert(ns2.Consent.Get("net"), "/tsim comms net on")
    ns2.Consent.Command("relay off"); assert(not ns2.Consent.Get("relay"))
end
return F.wrap(T)
