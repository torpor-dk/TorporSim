-- Plan items that are not instance boss drops (zone 0: quest, vendor, crafted, world drop, unknown) get the Gear Planner's
-- source text and a kind, never "zone 0 - npc 0" (owner screenshots 2026-12-07); zone 0 is never a dungeon.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup()
    Mock.reset()
    local ns = Mock.load("Json", "Export", "Import", "Wanted", "Level", "Panels")
    ns.ItemData = { "701;waist;54;leather;;agi=9;Quest: Thicker Than Water (lvl 54);", "702;feet;40;leather;;agi=5;Vendor: Illiyana Moonblaze (Ashenvale);",
        "703;hands;40;leather;;agi=5;Crafted: Leatherworking;", "704;head;40;leather;;agi=5;World drop;",
        "706;legs;40;leather;;agi=5;Blackrock Depths - Lord Incendius (12.0%);" }
    TorporSimDB = { plan = { meta = { char = "Maltahl" }, set = {}, runs = { { 0, 3.1 }, { 1584, 2.0 } },
        top = { ["6"] = { { 701, 10 } }, ["8"] = { { 702, 9 } }, ["10"] = { { 703, 8 } }, ["1"] = { { 704, 7 } }, ["7"] = { { 705, 6 }, { 706, 5 } }, ["9"] = { { 707, 4 } } },
        drops = { { 701, 0, 0, -1 }, { 702, 0, 0, -1 }, { 703, 0, 0, -1 }, { 704, 0, 0, -1 }, { 705, 0, 0, -1 }, { 706, 0, 0, -1 },
            { 707, 1584, 9019, 120 }, { 707, 0, 0, -1 } },
        names = { zone = { [1584] = "Blackrock Depths" }, npc = { [9019] = "Emperor Dagran Thaurissan" } } } }
    return ns
end

function T.test_source_text_for_off_instance_items()
    local ns = setup()
    assert(ns.Source(701) == "Quest: Thicker Than Water (lvl 54)", tostring(ns.Source(701)))
    assert(ns.Source(702) == "Vendor: Illiyana Moonblaze (Ashenvale)")
    assert(ns.Source(703) == "Crafted: Leatherworking")
    assert(ns.Source(705) == "Source unknown", tostring(ns.Source(705)))
    assert(ns.Source(707) == "Blackrock Depths - Emperor Dagran Thaurissan (12.0%)", tostring(ns.Source(707)))
    for id = 701, 707 do
        local s = ns.Source(id) or ""
        assert(not s:find("zone 0", 1, true) and not s:find("npc 0", 1, true) and not s:find("Unknown -", 1, true), s)
    end
end

function T.test_kinds_and_index_groups()
    local ns = setup()
    local want = { [701] = "quest", [702] = "vendor", [703] = "crafted", [704] = "world", [705] = "unknown", [706] = "drop" }
    for id, k in pairs(want) do assert(ns.SourceKind(id) == k, id .. " " .. tostring(ns.SourceKind(id))) end
    local ix = ns.Index()
    local other = {}
    for _, o in ipairs(ix.other) do other[o.id] = o.kind end
    assert(other[701] == "quest" and other[705] == "unknown" and not other[707], "707 has a boss source: not listed apart")
    assert(#ix.zones == 1 and ix.zones[1].zone == 1584 and ix.zones[1].name == "Blackrock Depths")
    for _, k in ipairs(ns.SourceKinds) do assert(ns.SourceKindLabel[k], k) end
end

function T.test_zone_zero_is_never_a_dungeon()
    local ns = setup()
    local order = ns.Panels.ZoneOrder(TorporSimDB.plan)
    assert(#order == 1 and order[1] == 1584, table.concat(order, ","))
    local w = ns.Wanted(701)
    assert(w and w.zone == nil and w.npc == nil, "no boss for a quest item")
end

-- the real generated item table (tools/addon-data.mjs): zone-less BoE drops read "World drop (BoE)", battleground
-- quartermasters "PvP: <bg> (<rep>)", Horde-only vendors are skipped (Alliance guild); all land in "BoEs and world drops"
function T.test_generated_source_texts_boe_pvp_alliance()
    Mock.reset()
    local ns = Mock.load("Json", "Export", "Import", "Wanted", "Data", "Level")
    local text = {}
    for _, line in ipairs(ns.ItemData) do
        local id, src = line:match("^(%d+);[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;([^;]*)")
        if id then text[tonumber(id)] = src end
    end
    assert(text[870] == "World drop (BoE)", tostring(text[870]))
    assert(text[19514] == "PvP: Warsong Gulch (Silverwing Sentinels)", tostring(text[19514]))
    assert(text[11306] == "Vendor: Landria (Darnassus) (+2 more)", tostring(text[11306])) -- Horde vendor first in the source data
    assert(text[11307] == "Vendor: Skolmin Goldfury (Ironforge)", tostring(text[11307]))
    _G.UnitClass = function() return "Warrior", "WARRIOR" end
    ns.Level.Invalidate()
    assert(ns.SourceKind(870) == "world", tostring(ns.SourceKind(870)))
    assert(ns.SourceKind(19514) == "pvp", tostring(ns.SourceKind(19514)))
end

return T
