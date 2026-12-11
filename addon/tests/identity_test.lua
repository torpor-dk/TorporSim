-- Forever identity: first name + surname split, realm type slug from the realm name, region; in TSIM-CHAR1, TSIM-RAID1, TSIM-AH1.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function setup(over) Mock.reset(over); return Mock.load("Json", "Export", "Import", "Raid", "AH") end

function T.test_split_name()
    local ns = setup()
    local a, b = ns.SplitName("Maltahl Furyvein")
    assert(a == "Maltahl" and b == "Furyvein")
    a, b = ns.SplitName("  Maltahl   von Furyvein ")
    assert(a == "Maltahl" and b == "von Furyvein", tostring(b))
    a, b = ns.SplitName("Maltahl")
    assert(a == "Maltahl" and b == nil)
    assert(ns.SplitName("") == nil and ns.SplitName(nil) == nil and ns.SplitName(Mock.SECRET) == nil)
end

function T.test_realm_type_slug()
    local ns = setup()
    local cases = { ["PvP"] = "pvp", ["EU PvP"] = "pvp", ["PvE"] = "pve", ["RP-PvE"] = "rp-pve", ["RP PvP"] = "rp-pvp",
        ["EU RP-PvP"] = "rp-pvp", ["Roleplay"] = "rp-pve", ["Hardcore"] = "hardcore", ["EU Hardcore PvP"] = "hardcore" }
    for name, want in pairs(cases) do assert(ns.RealmType(name) == want, name .. " -> " .. tostring(ns.RealmType(name))) end
    assert(ns.RealmType("Realm") == nil and ns.RealmType(nil) == nil)
end

function T.test_region()
    local ns = setup({ globals = { GetCurrentRegion = function() return 3 end } })
    assert(ns.Region() == "eu")
    _G.GetCurrentRegionName = function() return "EU" end
    assert(ns.Region() == "eu")
    _G.GetCurrentRegionName, _G.GetCurrentRegion = nil, function() error("boom") end
    assert(ns.Region() == nil)
end

local FOREVER = { name = "Maltahl Furyvein", globals = { GetRealmName = function() return "EU PvP" end, GetCurrentRegion = function() return 3 end } }

function T.test_char_and_raid_export_identity()
    local ns = setup(FOREVER)
    local out = ns.BuildExport({})
    assert(out:find('"name":"Maltahl"', 1, true) and out:find('"surname":"Furyvein"', 1, true), out)
    assert(out:find('"realm":"pvp","realmName":"EU PvP","region":"eu"', 1, true), out)
    local m = ns.Raid.Member("player", false)
    assert(m.name == "Maltahl" and m.surname == "Furyvein" and m.realm == "pvp" and m.realmName == "EU PvP" and m.region == "eu")
    -- an old-style realm name keeps working: realm stays the name, no surname
    ns = setup()
    out = ns.BuildExport({})
    assert(out:find('"name":"Torpor","personal":false,"race"', 1, true) and out:find('"realm":"Realm","realmName":"Realm"', 1, true), out)
end

function T.test_ah_export_identity()
    local ns = setup(FOREVER)
    _G.UnitFactionGroup = function() return "Alliance" end
    local st = ns.AH.Save({ [5] = { min = 1, median = 2, qty = 3 } }, 1765000000)
    local json = ns.UnpackString(ns.AH.Strings(st)[1], { "TSIM-AH1" })
    assert(json:find('"realm":"pvp","realmName":"EU PvP","region":"eu","v":1}', 1, true), json)
end

return T
