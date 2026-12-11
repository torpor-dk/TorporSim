-- Activity feed + Comm.Health: body encode/parse, strict receive, rate limit, expiry, lfg replace/clear, consent gating, health states.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(opts)
    local ns = F.setup(opts)
    assert(loadfile(F.Mock.addon_dir .. "/Activity.lua"))("TorporSim", ns)
    return ns, ns.Activity
end
local function body(typ, text, age) return string.format("1;%s;%d;%s", typ, F.NOW - (age or 0), text) end

function T.test_encode_parse_and_bad_input()
    local ns, A = setup()
    eq(A.Encode("lvl", "reached level 32", F.NOW), "1;lvl;" .. F.NOW .. ";reached level 32")
    eq(A.Encode("bogus", "x"), nil)
    eq(A.Encode("clear", ""), nil)
    eq(#A.Encode("lfg", string.rep("a", 200), F.NOW), #("1;lfg;" .. F.NOW .. ";") + 80, "text cut to 80")
    assert(not A.Encode("lfg", "x|cff00ff00red|r", F.NOW):find("|", 1, true), "escapes stripped on send")
    local e = assert(A.Parse(body("lvl", "reached level 32", 60), F.NOW))
    eq(e.type, "lvl"); eq(e.text, "reached level 32")
    for _, bad in ipairs({ "", "1;lvl", "1;lvl;abc;reached level 3", "2;lvl;" .. F.NOW .. ";reached level 3", body("zzz", "x"),
        body("lvl", "hello"), body("clear", ""), body("clear", string.rep("a", 81)), body("clear", "a|cffffffffb"),
        body("clear", "a\1b"), body("clear", "x", 4000), body("clear", "x", -301), string.rep("x", 200) }) do
        assert(not A.Parse(bad, F.NOW), "must drop: " .. bad)
    end
    assert(A.Parse(body("clear", "x", -299), F.NOW), "slightly in the future is fine")
    assert(A.Parse(body("clear", "a;b;c"), F.NOW), "semicolons in text are fine")
    eq(select(2, A.Parse(body("lfg", "x", 901), F.NOW)), "old", "lfg lives 15 min")
    assert(A.Parse(body("clear", "x", 1700), F.NOW))
end

function T.test_receive_through_comm_strips_escapes_and_needs_guild()
    local ns, A = setup()
    ns.Consent.Set("activity", true)
    ns.Comm.OnAddonMsg("TorporSim", assert(ns.Codec.Frames("A", "abcd1234", body("clear", "ok"))[1]), "GUILD", "Alice-Realm")
    eq(#A.List(), 1)
    eq(A.List()[1].who, "Alice")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("A", "abcd1235", body("clear", "x"))[1], "GUILD", "Stranger-Realm")
    eq(#A.List(), 1, "not in guild: dropped")
    -- direct handler: escapes are not accepted at all (strict), so nothing reaches the list
    eq((A.OnNote("Bob-Realm", body("clear", "|cffff0000red|r"))), false)
    eq(A.Clean("|cffff0000red|r |Hitem:1:0|h[Sword]|h |TInterface\\x:0|t!"), "red [Sword] !")
end

function T.test_rate_limit_expiry_and_cap()
    local ns, A = setup()
    for i = 1, 5 do A.OnNote("Alice-Realm", body("clear", "run " .. i)) end
    eq(#A.List(), 3, "3 per sender per 10 min")
    eq(select(2, A.OnNote("Alice-Realm", body("clear", "again"))), "rate")
    local real = _G.time
    _G.time = function() return F.NOW + 601 end
    assert(A.OnNote("Alice-Realm", string.format("1;clear;%d;late", F.NOW + 600)), "window passed")
    _G.time = function() return F.NOW + 1801 end
    local l = A.List(); eq(#l, 1, "30 min expiry"); eq(l[1].text, "late")
    _G.time = real
    local n2, B = setup({ members = (function() local m = {}; for i = 1, 30 do m[i] = "P" .. i .. "-Realm" end; return m end)() })
    for i = 1, 30 do B.OnNote("P" .. i .. "-Realm", string.format("1;clear;%d;n%d", F.NOW - 100 + i, i)) end
    eq(#B.feed, 20, "last 20 kept")
    eq(B.List(8)[1].text, "n30"); eq(#B.List(8), 8)
end

function T.test_lfg_replace_and_clear()
    local ns, A = setup()
    A.OnNote("Bob-Realm", body("lfg", "UBRS tank", 120))
    A.OnNote("Bob-Realm", body("lfg", "need healer", 60))
    local l = A.List(); eq(#l, 1); eq(l[1].text, "need healer")
    assert(l[1].line:find("Bob \194\183 looking: need healer \194\183 1m", 1, true), l[1].line)
    A.OnNote("Bob-Realm", body("lfg", "", 10))
    eq(#A.List(), 0, "empty lfg clears")
end

function T.test_consent_gating_and_posts()
    local ns, A = setup()
    assert(not A.Post("lvl", "reached level 5"))
    A.OnLevel(5); A.Lfg("dungeon")
    eq(#F.sent, 0, "nothing sent without activity consent")
    eq(ns.Comm.QueueSize(), 0)
    ns.Consent.Set("activity", true)
    A.OnLevel(32)
    ns.Comm.Pump()
    eq(#F.sent, 1)
    local f = assert(ns.Codec.Parse(F.sent[1]))
    eq(f.kind, "A"); assert(f.body:find("^1;lvl;%d+;reached level 32$"), f.body)
    -- net consent alone does not allow it
    ns.Consent.Set("activity", false); ns.Consent.Set("net", true)
    local _, why = ns.Comm.Send("A", body("lvl", "reached level 9")); eq(why, "consent")
end

function T.test_clear_after_leaving_instance_and_profession_milestone()
    local ns, A = setup()
    ns.Consent.Set("activity", true)
    _G.GetRealZoneText = function() return "Deadmines" end
    _G.IsInInstance = function() return true end
    A.OnEvent("ENCOUNTER_END", 1, "Edwin", 1, 5, 1)
    A.OnEvent("ENCOUNTER_END", 2, "Cookie", 1, 5, 0) -- a wipe
    A.OnEvent("ENCOUNTER_END", 3, "Cookie", 1, 5, 1)
    A.OnEvent("PLAYER_ENTERING_WORLD")
    eq(ns.Comm.QueueSize(), 0, "still inside: nothing yet")
    _G.IsInInstance = function() return false end
    A.OnEvent("PLAYER_ENTERING_WORLD")
    eq(ns.Comm.QueueSize(), 1)
    A.OnEvent("PLAYER_ENTERING_WORLD"); eq(ns.Comm.QueueSize(), 1, "once")
    ns.Comm.Pump()
    assert(ns.Codec.Parse(F.sent[1]).body:find(";cleared Deadmines %(2 bosses%)$"), F.sent[1])
    -- skills: baseline first, then 150 crossing
    local rank = 140
    _G.TorporSimCharDB = {}
    _G.GetNumSkillLines = function() return 1 end
    _G.GetSkillLineInfo = function() return "Mining", false, true, rank end
    A.ScanSkills(); local n = ns.Comm.QueueSize()
    rank = 150; A.ScanSkills(); eq(ns.Comm.QueueSize(), n + 1)
    A.ScanSkills(); eq(ns.Comm.QueueSize(), n + 1, "same milestone not repeated")
end

local function syncer(ns) _G.TorporSimSync = { syncer = true, ts = F.NOW } end
function T.test_activity_out_syncer_dedupe_expiry_cap()
    local ns, A = setup()
    A.OnNote("Aa-Realm", body("lvl", "reached level 20"))
    eq(TorporSimDB and TorporSimDB.activityOut, nil, "not a syncer: nothing kept")
    syncer(ns)
    A.OnNote("Aa-Realm", body("lvl", "reached level 21", 5))
    A.Out("Aa", "lvl", F.NOW - 5, "reached level 21")
    local o = TorporSimDB.activityOut
    eq(#o, 1, "deduped who+type+ts"); eq(o[1].who, "Aa"); eq(o[1].type, "lvl"); eq(o[1].text, "reached level 21")
    A.Out("Old", "prof", F.NOW - 90000, "x"); eq(#o, 1, "older than 24h refused")
    o[#o + 1] = { who = "Z", type = "lvl", ts = F.NOW - 90000, text = "x" }
    A.Out("Me", "clear", F.NOW, "cleared Y (1 boss)"); eq(#o, 2, "stale entry dropped on write")
    for i = 1, 50 do A.Out("P" .. i, "lvl", F.NOW - i, "t") end
    eq(#o, 40); eq(o[#o].who, "Me", "newest kept")
end

function T.test_site_lfg_merge()
    local ns, A = setup()
    A.OnNote("Bob-Realm", body("lfg", "need tank", 100))
    ns.Updates = ns.Updates or {}
    ns.Updates.SiteLfg = function(now) return {
        { who = "Bob", text = "site bob", untilTs = F.NOW + 800 },
        { who = "Cat", text = "dps lf dungeon", untilTs = F.NOW + 850 } } end
    local l = A.List(8)
    eq(#l, 2, "Bob in-game wins over site Bob")
    eq(l[1].who, "Cat"); eq(l[1].type, "lfg"); eq(l[1].site, true); eq(l[1].text, "(site) dps lf dungeon")
    eq(l[2].who, "Bob"); eq(l[2].text, "need tank")
end

function T.test_health_states()
    local ns = F.setup()
    local C = ns.Comm
    eq(C.Health().state, "off", "no net consent")
    ns.Consent.Set("net", true)
    local h = C.Health(); eq(h.state, "partial"); eq(h.peers, 0); eq(h.me, false)
    F.deliver() -- nothing queued
    C.OnAddonMsg("TorporSim", ns.Codec.Frames("H", "abcd1234", "4.17.0;;0")[1], "GUILD", "Alice-Realm")
    h = C.Health(); eq(h.state, "partial", "peer without syncer"); eq(h.peers, 1)
    C.OnAddonMsg("TorporSim", ns.Codec.Frames("H", "abcd1235", "4.17.0;s;0")[1], "GUILD", "Bob-Realm")
    h = C.Health(); eq(h.state, "ok"); eq(h.peers, 2); eq(h.syncers[1], "Bob-Realm")
    F.clock = F.clock + 1600
    h = C.Health(); eq(h.peers, 0, "peers older than 25 min do not count"); eq(h.state, "partial")
    _G.TorporSimSync = { syncer = true, ts = F.NOW }
    eq(C.Health().state, "ok", "I run TorporSync"); eq(C.Health().me, true)
    ns.Consent.Set("net", false); eq(C.Health().state, "off")
end

return F.wrap(T)
