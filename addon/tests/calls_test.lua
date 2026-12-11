-- Calls.lua: officer calls to arms. Encode/parse, strict receive, rank gating (send and receive), rate limit, expiry, dismiss memory,
-- newest wins across the site and in-game sources. Producer of site calls: fake signer (comm_fixture); the roster ranks are faked here.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local RANKS
local function setup(myRank)
    local ns = F.setup()
    RANKS = { ["Me-Realm"] = myRank or 0, ["Alice-Realm"] = 1, ["Bob-Realm"] = 2, ["Cy-Realm"] = 1, ["Dee-Realm"] = 0 }
    _G.GetGuildRosterInfo = function(i) local n = F.members[i]; return n, "Rank", RANKS[n] end
    _G.GetGuildInfo = function() return "Guild", "Rank", myRank or 0 end
    _G.PlaySound = function(id) F.sounds[#F.sounds + 1] = id end
    F.sounds = {}
    ns.Consent.Set("net", true)
    assert(loadfile(F.Mock.addon_dir .. "/Calls.lua"))("TorporSim", ns)
    return ns, ns.Calls
end
local function body(id, age, text, pos) return string.format("1;%s;%d;%s;%s", id, F.NOW - (age or 0), pos or "1424;50.5;20.0", text or "Defend Tarren Mill") end
local function recv(ns, from, b, mid)
    for _, f in ipairs(assert(ns.Codec.Frames("C", mid or ns.Codec.NewId(), b))) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", from) end
end

function T.test_encode_parse_and_bad_input()
    local ns, C = setup()
    eq(C.Encode("abcd1234", "Defend |cffff0000Mill|r", F.NOW, 1424, 50.55, 20), "1;abcd1234;" .. F.NOW .. ";1424;50.5;20.0;Defend Mill")
    eq(C.Encode("abcd1234", "hi", F.NOW), "1;abcd1234;" .. F.NOW .. ";;;;hi", "position optional")
    eq(C.Encode("abcd1234", "  ", F.NOW), nil); eq(#C.Encode("abcd1234", string.rep("a", 99), F.NOW, 1, 1, 1), #("1;abcd1234;" .. F.NOW .. ";1;1.0;1.0;") + 60)
    local c = assert(C.Parse(body("abcd1234", 60), F.NOW))
    eq(c.title, "Defend Tarren Mill"); eq(c.map, 1424); eq(c.x, 50.5); eq(c.untilTs, F.NOW - 60 + 1800)
    assert(C.Parse(body("abcd1234", 0, "x", ";;"), F.NOW), "no position is fine")
    for _, bad in ipairs({ "", "1;abcd", "2;abcd1234;" .. F.NOW .. ";;;;x", body("abcd1234", 1801), body("abcd1234", -400),
        body("abc", 0), body("abcd1234", 0, ""), body("abcd1234", 0, string.rep("a", 61)), body("abcd1234", 0, "x", "1424;101;20"),
        body("abcd1234", 0, "x", "1424;5;"), body("abcd1234", 0, "x", "x;1;1"), body("abcd1234", 0, "|cff00ff00|r"), string.rep("x", 300) }) do
        assert(not C.Parse(bad, F.NOW), "must drop: " .. bad)
    end
end

function T.test_receive_needs_officer_rank_and_strips_escapes()
    local ns, C = setup()
    recv(ns, "Bob-Realm", body("bbbb1111")); eq(#C.Active(F.NOW), 0, "rank 2 is not an officer")
    recv(ns, "Stranger-Realm", body("bbbb1112")); eq(#C.Active(F.NOW), 0, "not in guild")
    recv(ns, "Alice-Realm", body("aaaa1111", 0, "Come |cffff0000now|r|Hitem:1|h[x]|h")); local l = C.Active(F.NOW)
    eq(#l, 1); eq(l[1].title, "Come now[x]"); eq(l[1].who, "alice")
    recv(ns, "Dee-Realm", body("dddd1111", 2000)); eq(#C.Active(F.NOW), 1, "too old")
    RANKS["Alice-Realm"] = 2; recv(ns, "Alice-Realm", body("aaaa2222")); eq(#C.Active(F.NOW), 1, "demoted officer")
    eq(C.OnMessage("Nobody-Realm", body("nnnn1111")), false, "unknown to the roster")
end

function T.test_sender_rank_gate_and_rate_limit()
    local ns, C = setup(2)
    eq(C.Send("hello"), false); eq(#F.sent, 0, "a rank 2 member cannot send")
    assert(F.printed[#F.printed]:find("officers", 1, true), F.printed[#F.printed])
    ns, C = setup(1)
    eq(C.Send("Defend Tarren Mill"), true); ns.Comm.Pump(); eq(#F.sent, 1, "one frame")
    assert(F.sent[1]:find("^1|C|"), F.sent[1])
    eq(#C.Active(F.NOW), 1, "own call shows for me too")
    ns, C = setup(0)
    ns.Consent.Set("net", false); eq(C.Send("x"), false, "no net consent")
    ns.Consent.Set("net", true)
    recv(ns, "Alice-Realm", body("aaaa0001")); recv(ns, "Alice-Realm", body("aaaa0002")); recv(ns, "Alice-Realm", body("aaaa0003"))
    eq(#C.Active(F.NOW), 2, "max 2 per sender per 10 min")
    recv(ns, "Cy-Realm", body("cccc0001")); eq(#C.Active(F.NOW), 3, "other senders have their own budget")
    recv(ns, "Cy-Realm", body("cccc0001")); eq(#C.Active(F.NOW), 3, "same id twice is one call")
end

function T.test_expiry_dismiss_newest_wins_sound_and_hiding()
    local ns, C = setup()
    recv(ns, "Alice-Realm", body("aaaa1111", 100, "older"))
    eq(C.Pick(F.NOW).title, "older"); eq(#F.sounds, 1, "raid warning once")
    recv(ns, "Cy-Realm", body("cccc1111", 50, "newer"))
    eq(C.Pick(F.NOW).title, "newer", "newest wins"); eq(#F.sounds, 2)
    C.Evaluate(F.NOW); eq(#F.sounds, 2, "once per id")
    C.Dismiss("cccc1111")
    eq(C.Pick(F.NOW).title, "older", "dismissed id is skipped"); eq(#C.Active(F.NOW), 2, "/tsim calls still lists it")
    assert(_G.TorporSimDB.calls.dismissed.cccc1111, "remembered in the saved variables")
    -- a site call newer than both wins; its update ts is the order
    local ok = ns.Updates.OnMessage("x", F.signed({ v = 1, id = "s1", ts = F.NOW - 5, kind = "call", d = { items = {
        { id = "site1", title = "Contest the zone", zone = "Hillsbrad Foothills", x = 40, y = 60, untilTs = F.NOW + 600 } } } }))
    eq(C.Pick(F.NOW).title, "Contest the zone"); eq(C.Pick(F.NOW).src, "site")
    eq(C.Line(C.Pick(F.NOW), F.NOW), "Call to arms: Contest the zone \194\183 Hillsbrad Foothills \194\183 10m left")
    eq(C.Pick(F.NOW + 700).title, "older", "site call expired")
    eq(C.Pick(F.NOW + 1800), nil, "everything expired")
    -- combat and instances show nothing and play nothing
    local s = #F.sounds
    F.combat = true; eq(C.Evaluate(F.NOW), nil); F.combat = false
    F.instance = true; eq(C.Evaluate(F.NOW), nil); F.instance = false
    eq(#F.sounds, s)
    C.Dismiss("site1"); C.Dismiss("aaaa1111"); eq(C.Evaluate(F.NOW), nil, "all dismissed")
end

function T.test_banner_waits_for_combat_end_sound_in_combat()
    local ns, C = setup()
    F.combat = true
    recv(ns, "Alice-Realm", body("aaaa1111"))
    eq(#F.sounds, 0, "no sound in combat")
    F.combat = false
    eq(C.Evaluate(F.NOW).id, "aaaa1111"); eq(#F.sounds, 1, "sound when combat ends")
end
return F.wrap(T)
