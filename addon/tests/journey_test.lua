-- Journey.lua: ForeverJournal import (mapping, dedupe, incremental), own events, fj/ts window, caps, sanitizing, no FJ_Char.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local now, zoneText, subText

local function setup(fj)
    Mock.reset()
    now, zoneText, subText = 5000, "Elwynn Forest", "Goldshire"
    _G.time = function() return now end
    _G.GetZoneText = function() return zoneText end
    _G.GetSubZoneText = function() return subText end
    _G.FJ_Char = fj
    local ns = Mock.load("Journey")
    return ns.Journey
end
local function evs() return _G.TorporSimDB.chars["Torpor-Realm"].journey.events end
local FJ = function()
    return { events = {
        { kind = "zone", t = 100, level = 1, zone = "Dun Morogh", subzone = "Coldridge Valley", text = "The journal begins in Dun Morogh" },
        { kind = "boss", t = 300, level = 20, zone = "Deadmines", instance = "The Deadmines", boss = "|cffff0000Edwin|r", first = true, killer = "x" },
        { kind = "spell", t = 150, level = 2, text = "Learned Heal" },
        { kind = "rep", t = 400, level = 30, faction = "Stormwind", standing = "Honored" },
    } }
end

function T.test_import_mapping_filter_and_order()
    local J = setup(FJ())
    eq(J.Import(), 3)
    local e = evs()
    eq(#e, 3); eq(e[1].k, "zone"); eq(e[1].z, "Dun Morogh"); eq(e[1].sz, "Coldridge Valley"); eq(e[1].lv, 1); eq(e[1].src, "fj")
    eq(e[2].k, "boss"); eq(e[2].b, "Edwin"); eq(e[2].i, "The Deadmines"); eq(e[2].f, 1)
    eq(e[3].fa, "Stormwind"); eq(e[3].st, "Honored")
    eq(_G.TorporSimDB.chars["Torpor-Realm"].journey.v, 1)
end

function T.test_dedupe_and_incremental()
    local fj = FJ()
    local J = setup(fj)
    J.Import(); eq(J.Import(), 0); eq(#evs(), 3)
    fj.events[#fj.events + 1] = { kind = "level", t = 500, level = 31, zone = "Duskwood" }
    eq(J.Import(), 1); eq(#evs(), 4); eq(evs()[4].k, "level")
    eq(#fj.events, 5, "FJ_Char untouched")
end

function T.test_no_fj_char()
    local J = setup(nil)
    eq(J.Import(), 0)
    J.OnEvent("PLAYER_LEVEL_UP", 5)
    eq(#evs(), 1)
    _G.FJ_Char = { events = "nope" }
    eq(J.Import(), 0)
end

function T.test_own_events()
    local J = setup(nil)
    J.OnEvent("PLAYER_LEVEL_UP", 12); eq(evs()[1].k, "level"); eq(evs()[1].lv, 12); eq(evs()[1].src, "ts"); eq(evs()[1].t, 5000)
    J.OnEvent("ZONE_CHANGED_NEW_AREA"); eq(evs()[2].z, "Elwynn Forest"); eq(evs()[2].sz, "Goldshire")
    J.OnEvent("ZONE_CHANGED_NEW_AREA"); eq(#evs(), 2, "same zone twice")
    J.OnEvent("ENCOUNTER_END", 1, "Hogger", 1, 5, 0); eq(#evs(), 2, "wipe ignored")
    _G.GetInstanceInfo = function() return "Stockade" end
    J.OnEvent("ENCOUNTER_END", 1, "Hogger", 1, 5, 1); eq(evs()[3].b, "Hogger"); eq(evs()[3].i, "Stockade")
    J.OnEvent("PLAYER_DEAD"); eq(evs()[4].k, "death"); eq(evs()[4].kl, nil)
end

function T.test_killer_from_combat_log()
    local J = setup(nil)
    _G.UnitGUID = function() return "P" end
    _G.CombatLogGetCurrentEventInfo = function() return 0, "SWING_DAMAGE", false, "M", "Defias Thug", 0xa48, 0, "P", "Torpor", 0, 0, 5 end
    J.OnEvent("COMBAT_LOG_EVENT_UNFILTERED")
    J.OnEvent("PLAYER_DEAD"); eq(evs()[1].kl, "Defias Thug")
    now = 5100; J.OnEvent("PLAYER_DEAD"); eq(evs()[2].kl, nil, "stale hit")
end

function T.test_dungeon_rep_profession()
    local J = setup(nil)
    local inst, st, skills = nil, 4, {}
    _G.IsInInstance = function() return inst ~= nil end
    _G.GetInstanceInfo = function() return inst end
    _G.GetNumFactions = function() return 1 end
    _G.GetFactionInfo = function() return "Stormwind", "", st end
    _G.GetNumSkillLines = function() return #skills end
    _G.GetSkillLineInfo = function(i) return skills[i], false end
    J.OnEvent("PLAYER_ENTERING_WORLD"); eq(_G.TorporSimDB, nil)
    inst = "Deadmines"; J.OnEvent("PLAYER_ENTERING_WORLD"); eq(evs()[1].k, "dungeon"); eq(evs()[1].i, "Deadmines")
    J.OnEvent("PLAYER_ENTERING_WORLD"); eq(#evs(), 1, "same instance")
    J.OnEvent("UPDATE_FACTION"); eq(#evs(), 1, "no change")
    st = 5; J.OnEvent("UPDATE_FACTION"); eq(evs()[2].k, "rep"); eq(evs()[2].fa, "Stormwind")
    skills = { "Mining" }; J.OnEvent("SKILL_LINES_CHANGED"); eq(#evs(), 3, "Mining learned after priming")
    skills = { "Mining", "Cooking" }; J.OnEvent("SKILL_LINES_CHANGED"); eq(evs()[4].k, "profession"); eq(evs()[4].tx, "Learned Cooking")
end

function T.test_fj_ts_window()
    local J = setup(FJ())
    J.Import()
    now = 305; J.OnEvent("ENCOUNTER_END", 1, "Edwin", 1, 5, 1); eq(#evs(), 3, "within 10 s of fj boss")
    now = 311; J.OnEvent("ENCOUNTER_END", 1, "Edwin", 1, 5, 1); eq(#evs(), 4, "outside window")
    now = 305; J.OnEvent("PLAYER_LEVEL_UP", 9); eq(#evs(), 5, "other kind not suppressed")
end

function T.test_cap_drops_noncore_first()
    local J = setup(nil)
    local ev = { v = 1 }
    _G.TorporSimDB = { chars = { ["Torpor-Realm"] = { journey = { v = 1, events = {} } } } }
    ev = evs()
    for i = 1, 19999 do ev[i] = { k = i % 2 == 0 and "level" or "zone", t = i, src = "ts" } end
    ev[20000] = { k = "death", t = 20000, src = "ts" }
    J.Add("zone", { t = 20001 }); eq(#ev, 20000)
    eq(ev[1].k, "level", "oldest zone dropped (t=1)"); eq(ev[1].t, 2)
    local ev2 = {}
    for i = 1, 20000 do ev2[i] = { k = "boss", t = i } end
    _G.TorporSimDB.chars["Torpor-Realm"].journey.events = ev2
    J.Add("level", { t = 20001 }); eq(#ev2, 20000); eq(ev2[1].t, 2, "only core: oldest goes")
end

function T.test_sanitize_and_lengths()
    local J = setup({ events = { { kind = "zone", t = 1, zone = "|cff00ff00Ele|rwynn|Hitem:1|h[Sword]|h|T123:0|t", text = string.rep("a", 300) } } })
    J.Import()
    eq(evs()[1].z, "Elewynn[Sword]"); eq(#evs()[1].tx, 120)
end

function T.test_command()
    local J = setup(FJ())
    J.Import()
    local out = {}
    local p = _G.print; _G.print = function(s) out[#out + 1] = s end
    J.Command(); _G.print = p
    assert(out[1]:find("3 events", 1, true) and out[1]:find("boss 1", 1, true) and out[1]:find("level 1", 1, true), out[1])
end

return T
