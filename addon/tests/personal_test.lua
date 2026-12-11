-- Personal.lua: the opt-in `personal` block of the export (consent "personal", off by default). Off -> personal = {off = time it went off}; on -> bags,
-- bank, gold, plan, sets, rep, special quests, books, writs, crafts, ledger and John's to-do with their caps. Bags and gold only
-- inside `personal`, and the relay (blobs through guildmates) never carries it.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400
local NOW = os.time({ year = 2026, month = 12, day = 9, hour = 15 })
local RANKS = { { name = "Apprentice", cap = 75, fee = 10, min = 0, level = 5 }, { name = "Journeyman", cap = 150, fee = 500, min = 50, level = 10 } }

local function list(n, base) local t = {}; for i = 1, n do t[i] = { base + i, i } end return t end

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.GetMoney = function() return 987654 end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return q == 100 or q == 500 end }
    _G.C_Item = { GetItemCount = function(id, bank) if id == 901 then return bank and 1 or 0 end return 0 end,
        GetItemInfo = function(id) if id == 2001 or id == 2589 or id == 3040 then return "Item " .. id, nil, id == 2589 and 1 or 2 end end }
    local sets = {}
    for i = 1, 25 do sets[i] = { name = "Set " .. i, spec = "Enhancement", items = { [1] = 12345, [16] = 23456 } } end
    _G.TorporSimDB = { chars = { ["Torpor-Realm"] = { money = 123456, bags = list(250, 2000), bank = list(320, 5000), bankAt = NOW - 3600 },
        ["Alt-Realm"] = { name = "Alt", money = 5 } },
        transfers = { jobs = { { from = "Torpor-Realm", to = "Alt-Realm", toName = "Alt", item = 2589, qty = 5, place = "bags", state = "open" },
            { from = "Torpor-Realm", to = "Alt-Realm", toName = "Alt", gold = 100, state = "open" } } } }
    _G.TorporSimCharDB = { planner = { [1] = 12345, [16] = 23456 }, gearSets = sets, books = { [902] = true },
        favor = { rgoal = "Honored" },
        professions = { Tailoring = { skill = 30, max = 75, recipes = { { spellId = 1001, itemId = 2996, name = "Bolt" } } } } }
    local ns = Mock.load("Json", "Import", "Export", "Consent", "Chars", "AH", "PriceHistory", "Ledger", "Transfer", "Crafts", "Favor", "Books",
        "Armory", "Planner", "GearSets", "Relay", "Wanted", "Personal")
    ns.AH.Latest = function() return { items = { [2589] = { mv = 10 }, [700] = { mv = 100 }, [701] = { mv = 50 }, [710] = { mv = 300 }, [711] = { mv = 20 } } } end
    ns.GD = { Data = function() return {
        armory = { quests = { { s = { { q = 100 }, { q = 101 } } }, { s = { { q = 102 } } } } },
        favor = { books = { { id = 900, q = 500, set = 1 }, { id = 901, q = 501, set = 1 }, { id = 902, set = 1 }, { id = 903, q = 503, set = 1 } },
            writs = { { id = 700, q = 600, ask = 701, rep = 25 }, { id = 710, q = 610, ask = 711, rep = 25 } } },
        craft = { profs = { Tailoring = { ranks = RANKS, recipes = {
            { n = "Bolt", s = 1001, i = 2996, r = { 2589, 2 }, req = 1, y = 25, g = 37, gr = 50, src = "trainer", fee = 10 },
            { n = "Shirt", s = 1002, i = 2576, r = { 2996, 1 }, req = 40, y = 60, g = 75, gr = 90, src = "trainer", fee = 20 } } } } },
    } end }
    ns.Rep = { All = function() return { { name = "Stormwind", st = 6, cur = 1200, max = 12000 }, { name = "Darnassus", st = 5, cur = 10, max = 6000 } } end }
    local secs = { sell = { items = {} }, auction = { items = {} }, wait = { items = { { id = 33, n = 2, each = 900 } } } }
    for i = 1, 40 do secs.auction.items[i] = { id = 3000 + i, n = 1, each = 100 + i } end
    secs.sell.items[1] = { id = 44, n = 3, each = 7 }
    ns.Butler = { ToDoData = function() return { secs = secs } end }
    -- the ledger: 40 days of income, a balance a day, one AH visit
    local G = ns.Ledger
    for d = 0, 39 do G.Record("vendor", 100 + d, NOW - d * DAY, "Torpor-Realm"); G.Record("repair", 5, NOW - d * DAY, "Torpor-Realm"); G.Balance(1000 + d, NOW - d * DAY, "Torpor-Realm") end
    G.DB().visits[1] = { t = NOW - DAY, c = "Torpor-Realm", total = 4321 }
    return ns
end

local function export(ns) return ns.JsonDecode(ns.BuildExport({})) end

function T.test_consent_off_exports_false()
    local ns = setup()
    assert(ns.Consent.TEXT.personal:find("^Personal data, only you see it:"), "consent text")
    assert(not ns.Consent.Get("personal"), "off by default")
    local out = ns.BuildExport({})
    local off = ns.JsonDecode(out).personal
    assert(type(off) == "table" and off.off == NOW and next(off, next(off)) == nil, "never on: {off = now}")
    assert(_G.TorporSimDB.comms.personalOffAt == NOW, "stored")
    _G.time = function() return NOW + 50 end
    assert(ns.JsonDecode(ns.BuildExport({})).personal.off == NOW, "the stored time, not now")
    assert(not out:find("987654", 1, true) and not out:find("123456,", 1, true), "no gold anywhere")
    ns.Consent.Command("personal on")
    assert(ns.Consent.Get("personal"), "/tsim comms personal on")
end

function T.test_consent_on_contract_shapes_and_caps()
    local ns = setup()
    ns.Consent.Set("personal", true)
    local json = ns.BuildExport({})
    local e = ns.JsonDecode(json)
    local p = e.personal
    assert(type(p) == "table", "personal is an object")
    assert(p.v == 1 and p.at == NOW, "v, at")
    assert(p.money == 123456, "money from the Chars entry: " .. tostring(p.money))
    assert(#p.bags == 200 and p.bags[1][1] == 2001 and p.bags[1][2] == 1, "bags capped at 200 [id, count]")
    assert(#p.bank == 300 and p.bankAt == NOW - 3600, "bank capped at 300, bankAt")
    assert(p.plan["1"] == 12345 and p.plan["16"] == 23456, "plan keyed by slot string")
    assert(#p.sets == 20 and p.sets[1].n == "Set 1" and p.sets[1].spec == "Enhancement" and p.sets[1].i["16"] == 23456, "sets")
    assert(#p.rep == 2 and p.rep[1][1] == "Stormwind" and p.rep[1][2] == 6 and p.rep[1][3] == 1200 and p.rep[1][4] == 12000, "rep rows")
    assert(#p.quests == 1 and p.quests[1] == 100, "special-chain quests done")
    assert(p.books["900"] == "done" and p.books["901"] == "bank" and p.books["902"] == "ticked" and p.books["903"] == nil, "books")
    assert(p.writs.goal == "Honored" and #p.writs.today == 2 and type(p.writs.done) == "table", "writs")
    local c = p.crafts[1]
    assert(c and c.prof == "Tailoring" and c.skill == 30 and c.max == 75, "crafts header")
    assert(#c.next >= 1 and #c.next <= 5 and c.next[1][1] == 2996 and c.next[1][2] == "Bolt" and type(c.next[1][3]) == "string", "next point")
    assert(#c.route >= 1 and #c.route <= 40, "route")
    local kinds = {}
    for _, r in ipairs(c.route) do kinds[r.k] = true; assert(r.n and r.from and r.to, "route step fields") end
    assert(kinds.craft and kinds.train, "craft and train steps")
    local got
    for _, m in ipairs(c.missing) do if m[1] == 2589 then got = m end end
    assert(got and got[2] > 0 and got[3] == 0, "missing linen")
    assert(type(c.cost) == "number", "cost")
    assert(#p.ledger.days == 30 and #p.ledger.days[1] == 3 and p.ledger.days[1][1]:match("^%d%d%d%d%-%d%d%-%d%d$"), "ledger days")
    assert(p.ledger.days[#p.ledger.days][2] == 100 and p.ledger.days[#p.ledger.days][3] == 5, "today's in/out")
    assert(#p.ledger.bal == 30 and p.ledger.bal[#p.ledger.bal][2] == 1000, "balance line")
    assert(p.ledger.mail.visits == 1 and p.ledger.mail.total == 4321, "mail")
    assert(type(p.ledger.method.vendored) == "number", "method")
    assert(#p.todo.sell == 30 and p.todo.sell[1][1] == 3040 and #p.todo.sell[1] == 3, "sell + auction, biggest first, capped")
    assert(#p.todo.wait == 1 and p.todo.wait[1][3] == 900, "wait")
    assert(#p.todo.alt == 1 and p.todo.alt[1][1] == 2589 and p.todo.alt[1][2] == 5 and p.todo.alt[1][3] == "Alt", "alt = planned mails")
    assert(p.names["2001"][1] == "Item 2001" and p.names["2001"][2] == 2 and p.names["2589"][2] == 1 and p.names["3040"], "names")
    assert(p.names["2002"] == nil, "unknown ids skipped")
    assert(#ns.Json.encode(p) < 24 * 1024, "compact: " .. #ns.Json.encode(p))
    -- bags and gold nowhere else
    e.personal = nil
    local rest = ns.Json.encode(e)
    assert(not rest:find("123456", 1, true) and not rest:find("987654", 1, true), "gold outside personal")
    assert(not rest:find("2001", 1, true) and not rest:find("5001", 1, true), "bag/bank items outside personal")
end

-- over 56 KB: names go first, then the bank is trimmed, then the bags
function T.test_size_cap_drops_names_then_bank()
    local ns = setup()
    ns.Consent.Set("personal", true)
    _G.C_Item.GetItemInfo = function(id) return string.rep("n", 200) .. id, nil, 1 end
    local p = export(ns).personal
    assert(p.names == nil, "names dropped first")
    assert(#p.bags == 200, "bags kept")
    assert(#ns.Json.encode(p) <= 56 * 1024)
    p = ns.Personal.Fit({ bags = list(200, 1), bank = list(300, 1), names = { ["1"] = { string.rep("x", 60000), 1 } } }, 3000)
    assert(p.names == nil and #p.bank < 300 and #ns.Json.encode(p) <= 3000, "bank trimmed after names")
    p = ns.Personal.Fit({ bags = list(200, 1), bank = list(300, 1) }, 1000)
    assert(#p.bank == 0 and #p.bags < 200 and #ns.Json.encode(p) <= 1000, "bags trimmed last")
end

function T.test_missing_module_loses_only_its_field()
    local ns = setup()
    ns.Consent.Set("personal", true)
    ns.Butler, ns.Crafts, ns.Ledger = nil, nil, nil
    local p = export(ns).personal
    assert(type(p) == "table" and #p.bags == 200 and p.money == 123456, "rest still there")
end

function T.test_relay_never_carries_personal()
    local ns = setup()
    ns.Consent.Set("personal", true)
    ns.Consent.Set("relay", true)
    local sent
    ns.Relay.Key = function() return "k1", string.rep("k", 32) end
    ns.Comm = { Syncers = function() return { "Bo" } end, Send = function(_, payload) sent = payload; return "m1" end }
    ns.Crypto = { seal = function(_, plain) sent = plain; return plain end }
    ns.Ed25519 = ns.Ed25519 or {}
    ns.Ed25519.ToB64 = function(s) return s end
    ns.Codec = ns.Codec or {}
    ns.Codec.NewId = function() return "b1" end
    ns.crc32 = ns.crc32 or function(s) return #s end
    assert(ns.BuildExport({}):find('"personal":{', 1, true), "the export itself has it")
    local ok, why = ns.Relay.SendExport(true)
    assert(ok, tostring(why))
    assert(type(sent) == "string" and sent:find('"name"', 1, true), "relay sent the export")
    assert(not sent:find('"personal"', 1, true), "personal must not ride the relay")
end

-- consent withdrawn: every cached charJson (alts' too) gets personal = {off = T}; one that does not decode is dropped
function T.test_consent_off_scrubs_cached_char_json()
    local ns = setup()
    ns.Consent.Set("personal", true)
    local chars = _G.TorporSimDB.chars
    chars["Alt-Realm"].charJson = ns.BuildExport({})
    chars["Bad-Realm"] = { name = "Bad", charJson = '{"name":"Bad","personal":{"money":1' }
    chars["Old-Realm"] = { name = "Old", charJson = '{"name":"Old","level":12}' }
    assert(chars["Alt-Realm"].charJson:find('"personal":{', 1, true))
    _G.time = function() return NOW + 100 end
    ns.Consent.Set("personal", false)
    assert(_G.TorporSimDB.comms.personalOffAt == NOW + 100, "the time it went off")
    local alt = ns.JsonDecode(chars["Alt-Realm"].charJson)
    assert(alt.personal.off == NOW + 100 and alt.personal.money == nil and alt.name == "Torpor" and alt.level == 60, "{off = T}, the rest kept")
    assert(ns.JsonDecode(ns.BuildExport({})).personal.off == NOW + 100, "own export: the same T")
    _G.time = function() return NOW + 200 end
    ns.Consent.Set("relay", true) -- another key: T stays
    assert(_G.TorporSimDB.comms.personalOffAt == NOW + 100)
    assert(chars["Bad-Realm"].charJson == nil, "undecodable personal dropped")
    assert(chars["Old-Realm"].charJson == '{"name":"Old","level":12}', "no personal: untouched")
    -- at login with consent off: the same sweep
    chars["Alt-Realm"].charJson = '{"name":"Alt","personal":{"money":5}}'
    ns.Personal.Scrub()
    assert(ns.JsonDecode(chars["Alt-Realm"].charJson).personal.off == NOW + 100)
    chars["Alt-Realm"].charJson = '{"name":"Alt","personal":false}' -- the old marker
    ns.Personal.Scrub()
    assert(ns.JsonDecode(chars["Alt-Realm"].charJson).personal.off == NOW + 100, "old false becomes {off = T}")
    ns.Consent.Set("personal", true)
    assert(_G.TorporSimDB.comms.personalOffAt == nil, "on again: cleared")
    chars["Alt-Realm"].charJson = '{"name":"Alt","personal":{"money":5}}'
    ns.Personal.Scrub()
    assert(chars["Alt-Realm"].charJson:find('"money":5', 1, true), "consent on: kept")
end

-- caps on every list, and Fit's last resort: crafts routes, then crafts missing
function T.test_caps_and_fit_last_resort()
    local ns = setup()
    local P = ns.Personal
    local rows, quests, books = {}, {}, {}
    for i = 1, 100 do rows[i] = { name = "F" .. i, st = 5, cur = 1, max = 2 } end
    for i = 1, 400 do quests[i] = { q = 10000 + i } end
    for i = 1, 100 do books[i] = { id = 20000 + i, q = 500, set = 1 } end
    ns.Rep.All = function() return rows end
    ns.GD.Data = function() return { armory = { quests = { { s = quests } } }, favor = { books = books } } end
    _G.C_QuestLog.IsQuestFlaggedCompleted = function() return true end
    assert(#P.Rep() == 60, "rep 60")
    assert(#P.Quests() == 300, "quests 300")
    local n = 0
    for _ in pairs(P.Books()) do n = n + 1 end
    assert(n == 60, "books 60: " .. n)
    local skills, profs = {}, {}
    for i = 1, 8 do skills["P" .. i] = { skill = 10, max = 75 }; profs["P" .. i] = { recipes = {} } end
    ns.Crafts = { Data = function() return { profs = profs } end, Known = function() return {}, skills end, MyRanks = function() return {} end, Env = function() return {} end }
    local craft = P.Craft
    P.Craft = function(_, _, p) return { prof = p } end
    assert(#P.Crafts() == 6, "crafts 6")
    P.Craft = craft
    local big = {}
    for i = 1, 40 do big[i] = { k = "craft", n = string.rep("r", 100), from = i, to = i + 1 } end
    local miss = {}
    for i = 1, 60 do miss[i] = { i, 1, 0 } end
    local p = P.Fit({ v = 1, bags = {}, bank = {}, crafts = { { prof = "T", route = big, missing = miss } } }, 1000)
    assert(p.crafts[1].route == nil and #p.crafts[1].missing == 60, "routes go first")
    p = P.Fit({ v = 1, crafts = { { prof = "T", route = big, missing = miss } } }, 100)
    assert(p.crafts[1].route == nil and p.crafts[1].missing == nil and #ns.Json.encode(p) <= 100, "then missing")
end

-- the suite runs every file in one process: put back the globals these tests replace
local KEYS = { "time", "GetItemInfo", "GetMoney", "UnitFactionGroup", "C_QuestLog", "C_Item", "TorporSimDB", "TorporSimCharDB", "TorporSim" }
for name, f in pairs(T) do
    T[name] = function()
        local old = {}
        for _, k in ipairs(KEYS) do old[k] = rawget(_G, k) end
        local ok, err = pcall(f)
        for _, k in ipairs(KEYS) do _G[k] = old[k] end
        assert(ok, err)
    end
end
return T
