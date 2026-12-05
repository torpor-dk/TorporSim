local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function has(s, sub) assert(s:find(sub, 1, true), "missing " .. sub .. " in " .. s) end
local function setup(over) Mock.reset(over); return Mock.load("Json", "Export") end

function T.test_example_talents_and_sheet()
    local ns = setup()
    local out = ns.BuildExport({})
    has(out, '"talents":"0530031-053030310051212251-05"')
    has(out, '"sheet":{')
    has(out, '"str":299')
    has(out, '"int":285')
    has(out, '"ap":1285')
    has(out, '"sp":443')
    has(out, '"mana":5515')
    has(out, '"mh":{"max":420,"min":300,"speed":3.6}')
    has(out, '{"enchant":2564,"id":23456,"random_suffix":-12}')
    has(out, '"level":60')
    has(out, '"bags":[]') -- always present, empty bags here
end

function T.test_json_escapes_quotes_and_unicode()
    local ns = setup({ name = 'Ål"ø\\\n\1☃😀' })
    local out = ns.BuildExport({})
    has(out, '"name":"\\u00c5l\\"\\u00f8\\\\\\n\\u0001\\u2603\\ud83d\\ude00"')
    assert(not out:find("\n", 1, true), "raw newline leaked")
    assert(not out:find("\xe2", 1, true), "raw UTF-8 leaked")
    has(ns.Json.encode({ a = "\255" }), '"\\ufffd"')
end

function T.test_missing_api_does_not_error()
    local ns = setup({ globals = {} })
    for _, k in ipairs({ "UnitStat", "UnitAttackPower", "GetSpellBonusDamage", "GetHitModifier", "GetCritChance",
        "UnitDamage", "UnitAttackSpeed", "C_Traits", "C_ClassTalents", "UnitRace", "GetBuildInfo", "UnitFullName" }) do
        _G[k] = nil
    end
    _G.GetInventoryItemLink = function() error("boom") end
    _G.UnitPowerMax = function() error("boom") end
    local ok, out = pcall(ns.BuildExport, {})
    assert(ok, out)
    has(out, '"talents":""')
    has(out, '"sheet":{')
    -- bare minimum: no globals at all
    for k in pairs({ UnitName = 1, UnitClass = 1, UnitLevel = 1, GetLocale = 1, GetRealmName = 1, GetSpellCritChance = 1 }) do _G[k] = nil end
    ok, out = pcall(ns.BuildExport, { bags = true })
    assert(ok, out)
end

-- bags are always exported (no flag): equippable items, deduped with a count, plus the bank cache with loc "bank"
function T.test_bags_always_included()
    local ns = setup()
    Mock.with_bags({ "|Hitem:777:0:0:0:0:0:0:0:60|h[Bag]|h", "junk", "|Hitem:777:0:0:0:0:0:0:0:60|h[Bag]|h", "|Hitem:779:0:0:0:0:0:-9:0:60|h[S]|h" })
    has(ns.BuildExport({}), '"bags":[{"count":2,"id":777,"loc":"bag"},{"count":1,"id":779,"loc":"bag","random_suffix":-9}]')
    has(ns.BuildExport({ bags = false }), '"id":777') -- no opt-out
    _G.TorporSimDB = { bank = { ["Torpor-Realm"] = { at = 5, items = { { id = 901, count = 1, loc = "bank" } } } } }
    has(ns.BuildExport({}), '{"count":1,"id":901,"loc":"bank"}')
    -- item links add those items
    local one = ns.BuildExport({ items = { "|Hitem:888:5:0:0:0:0:0:0:60|h[X]|h", "nolink" } })
    has(one, '{"count":1,"enchant":5,"id":888,"loc":"link"}')
end

function T.test_manalog_capped_and_furyvein()
    local ns = setup()
    local log = {}
    for i = 1, 25 do log[i] = { duration = i, manaStart = 5000, manaMin = 0, spentPerSec = 20, regenPerSec = 9 } end
    _G.TorporSimDB = { manaLog = log }
    _G.FuryveinJackpotDB = {
        icd = { weapon = { p25 = 3.1, p50 = 3.5, list = { 1, 2 } }, totem = { p25 = 2.9, p50 = 6.6 } },
        stats = { wfWeapon = { count = 7, damage = 5 }, wfTotem = { count = 3, damage = 1 } },
    }
    local out = ns.BuildExport({})
    local _, n = out:gsub('"manaStart"', "")
    assert(n == 20, n)
    has(out, '"duration":25') -- newest kept
    assert(not out:find('"duration":5,', 1, true))
    assert(#log == 25, "saved log must not be trimmed")
    has(out, '"icd":{"totem":{"p25":2.9,"p50":6.6},"weapon":{"p25":3.1,"p50":3.5}}')
    has(out, '"procs":{"wfTotem":3,"wfWeapon":7}')
end

function T.test_furyvein_absent_ok()
    local ns = setup()
    local out = ns.BuildExport({})
    assert(not out:find("furyvein", 1, true))
    has(out, '"manaLog":[]')
end

function T.test_active_auras_exported()
    local ns = setup({ auras = { 9885, 17628 } })
    has(ns.BuildExport({}), '"activeAuras":[9885,17628]')
    ns = setup()
    has(ns.BuildExport({}), '"activeAuras":[]')
end

function T.test_active_auras_bounded_and_safe()
    local many = {}
    for i = 1, 60 do many[i] = 1000 + i end
    local ns = setup({ auras = many })
    local out = ns.BuildExport({})
    local _, n = out:match('"activeAuras":%[([^%]]*)%]'):gsub(",", "")
    assert(n == 39, n) -- 40 ids
    _G.UnitBuff = function() error("boom") end
    local ok, o2 = pcall(ns.BuildExport, {})
    assert(ok, o2)
    has(o2, '"activeAuras":[]')
end

function T.test_weapon_enchant_exported()
    local ns = setup({ weaponEnchant = { true, 1643 } })
    has(ns.BuildExport({}), '"weaponEnchant":{"hasMainHandEnchant":true,"mainHandEnchantID":1643}')
    ns = setup({ weaponEnchant = { false, 0 } })
    has(ns.BuildExport({}), '"weaponEnchant":{"hasMainHandEnchant":false}')
    ns = setup()
    assert(not ns.BuildExport({}):find("weaponEnchant", 1, true)) -- API missing: key absent
    _G.GetWeaponEnchantInfo = function() error("boom") end
    local ok, o = pcall(ns.BuildExport, {})
    assert(ok and not o:find("weaponEnchant", 1, true), o)
end

return T
