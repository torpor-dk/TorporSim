-- Log.lua 4.14: lifetime boss kill totals (never trimmed), seeded once from the logged kills, exported by Progress.lua as killTotals.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function load(charDB)
    _G.TorporSimCharDB = charDB
    _G.GetRealZoneText = function() return "Stratholme" end
    local ns = {}
    assert(loadfile(Mock.addon_dir .. "/Log.lua"))("TorporSim", ns)
    return ns.Log
end

function T.test_totals_seeded_from_existing_kills_then_counted()
    local L = load({ log = { kills = { { name = "Baron Rivendare", zone = "Stratholme", at = 1 }, { name = "Baron Rivendare", zone = "Stratholme", at = 2 }, { name = "Ramstein", zone = "Stratholme", at = 3 } } } })
    L.OnEvent("ENCOUNTER_END", 1, "Baron Rivendare", 1, 5, 1)
    L.OnEvent("ENCOUNTER_END", 1, "Baron Rivendare", 1, 5, 0) -- wipe: not counted
    local t = L.KillTotals()
    assert(#t == 2, "two bosses")
    assert(t[1].name == "Baron Rivendare" and t[1].zone == "Stratholme" and t[1].n == 3, "seeded 2 + 1 new kill")
    assert(t[2].name == "Ramstein" and t[2].n == 1)
end

function T.test_totals_survive_kill_list_trim()
    local L = load({ log = { kills = {} } })
    for _ = 1, 250 do L.OnEvent("ENCOUNTER_END", 1, "Baron Rivendare", 1, 5, 1) end
    assert(#_G.TorporSimCharDB.log.kills <= 250)
    L.Get() -- prune: the kills list is capped at 200
    assert(#_G.TorporSimCharDB.log.kills <= 200)
    assert(L.KillTotals()[1].n == 250, "totals are not trimmed")
end
function T.test_totals_keys_are_bounded()
    local L = load({ log = { kills = {} } })
    for i = 1, 1600 do L.OnEvent("ENCOUNTER_END", 1, "Boss" .. i, 1, 5, 1) end
    assert(L.KeyCount() == 1500, "new keys stop at 1500")
    L.OnEvent("ENCOUNTER_END", 1, "Boss1", 1, 5, 1)
    assert(_G.TorporSimCharDB.log.killTotals["Stratholme\tBoss1"] == 2, "known keys keep counting")
end
return T
