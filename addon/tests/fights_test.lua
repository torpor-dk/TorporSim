-- Fights.lua 4.18: own damage/DPS per fight from the combat log (REGEN events bound a fight), bounded storage, /tsim dps, export field progress.fights.
-- Producer faked: ns.CollectTalents (Export.lua); SUPERLITE_REAL=1 runs the same tests against the real Export.lua.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realprint = print
local said, queue, clock
local ME, PET, FLAGS_MINE, FLAGS_OTHER = "Player-1-ME", "Creature-0-PET", 0x1111, 0x548

local function setup()
    Mock.reset({ name = "Maltahl" })
    said, queue, clock = {}, nil, 1000000
    _G.CreateFrame, _G.TorporSimCharDB = nil, nil
    _G.print = function(m) said[#said + 1] = m end
    _G.time = function() return clock end
    _G.UnitGUID = function(u) if u == "player" then return ME end end
    _G.GetRealZoneText = function() return "Stratholme" end
    _G.CombatLogGetCurrentEventInfo = function() return unpack(queue) end
    local ns
    if os.getenv("SUPERLITE_REAL") == "1" then ns = Mock.load("Json", "Export", "Progress", "Fights")
    else
        ns = Mock.load("Progress", "Fights")
        ns.CollectTalents = function() return "0530031-053030310051212251-05" end
    end
    return ns, ns.Fights
end
-- one combat log row: swing -> a1 = amount, a7 = crit, a8 = glancing; spell -> a1 id, a2 name, a4 amount, a10 crit
local function ev(F, ts, sub, sg, sf, dg, ...)
    queue = { ts, sub, false, sg, "Src", sf, 0, dg, "Dummy", 0x10a48, 0, ... }
    F.CLEU()
end
local function swing(F, ts, amt, crit, glance, sg, sf)
    ev(F, ts, "SWING_DAMAGE", sg or ME, sf or FLAGS_MINE, "Creature-0-T", amt, 0, 1, 0, 0, 0, crit and true or false, glance and true or false)
end
local function spell(F, ts, sub, id, name, amt, crit, sg, sf)
    ev(F, ts, sub or "SPELL_DAMAGE", sg or ME, sf or FLAGS_MINE, "Creature-0-T", id, name, 1, amt, 0, 1, 0, 0, 0, crit and true or false, false)
end
local function fight(F, f) F.OnEvent("PLAYER_REGEN_DISABLED"); f(); F.OnEvent("PLAYER_REGEN_ENABLED") end
local function bytes(t, seen)
    local n = 0
    for k, v in pairs(t) do
        n = n + #tostring(k) + 2
        if type(v) == "table" then n = n + bytes(v) else n = n + #tostring(v) + 2 end
    end
    return n
end

function T.test_totals_dps_crits_and_spell_rows()
    local ns, F = setup()
    fight(F, function()
        swing(F, 100, 100, false, false)
        swing(F, 103, 50, false, true) -- glancing
        spell(F, 104, "SPELL_DAMAGE", 17364, "Stormstrike", 200, false)
        spell(F, 108, "SPELL_DAMAGE", 17364, "Stormstrike", 300, true)
        spell(F, 110, "SPELL_PERIODIC_DAMAGE", 8050, "Flame Shock", 40, false)
        ev(F, 110, "SPELL_MISSED", ME, FLAGS_MINE, "Creature-0-T", 17364, "Stormstrike", 1, "RESIST")
    end)
    local f = F.Last()
    assert(f.dmg == 690, tostring(f.dmg))
    assert(f.dur == 10 and f.dps == 69, f.dur .. "/" .. f.dps)
    assert(f.white == 150 and f.special == 540)
    local by = {}
    for _, r in ipairs(f.spells) do by[r.n] = r end
    assert(by.Melee.d == 150 and by.Melee.h == 2 and by.Melee.g == 1)
    assert(by.Stormstrike.d == 500 and by.Stormstrike.h == 2 and by.Stormstrike.c == 1 and by.Stormstrike.m == 1)
    assert(by["Flame Shock"].d == 40)
    assert(f.spells[1].n == "Stormstrike", "rows sorted by damage")
end

function T.test_pet_and_totem_damage_counts_other_players_do_not()
    local _, F = setup()
    fight(F, function()
        swing(F, 1, 100)
        spell(F, 2, "SPELL_DAMAGE", 3606, "Attack", 80, false, "Creature-0-TOTEM", FLAGS_MINE) -- Searing Totem
        spell(F, 3, "SPELL_DAMAGE", 1, "Fireball", 9999, false, "Player-9-OTHER", FLAGS_OTHER)
        swing(F, 4, 7777, false, false, "Player-9-OTHER", FLAGS_OTHER)
        spell(F, 5, "DAMAGE_SHIELD", 5, "Thorns", 10, false)
        spell(F, 6, "RANGE_DAMAGE", 75, "Auto Shot", 20, false)
        spell(F, 7, "SPELL_HEAL", 1, "Heal", 5000, false)
    end)
    assert(F.Last().dmg == 210, tostring(F.Last().dmg))
    assert(not tostring(_G.TorporSimCharDB.fights):find("OTHER"))
end

function T.test_fight_boundaries_come_from_regen_events()
    local _, F = setup()
    swing(F, 1, 500) -- no fight yet
    fight(F, function() swing(F, 10, 100); swing(F, 12, 100) end)
    swing(F, 20, 500) -- fight over
    fight(F, function() end) -- nothing dealt: no record
    fight(F, function() swing(F, 30, 10); swing(F, 31, 10) end)
    assert(#_G.TorporSimCharDB.fights.recent == 2)
    assert(_G.TorporSimCharDB.fights.recent[1].dmg == 200 and F.Last().dmg == 20)
end

function T.test_windfury_procs_and_snapshot_and_target()
    local _, F = setup()
    _G.GetInventoryItemLink = function(_, s) if s == 16 then return "|Hitem:23456:0:0:0|h[Axe]|h" end end
    _G.UnitGUID = function(u) if u == "player" then return ME elseif u == "target" then return "Creature-0-T" end end
    _G.UnitLevel = function(u) return u == "target" and 47 or 46 end
    _G.UnitCreatureType = function() return "Humanoid" end
    _G.UnitClassification = function() return "elite" end
    fight(F, function()
        swing(F, 1, 100)
        ev(F, 1, "SPELL_EXTRA_ATTACKS", ME, FLAGS_MINE, ME, 25584, "Windfury Attack", 1, 1)
        ev(F, 2, "SPELL_EXTRA_ATTACKS", ME, FLAGS_MINE, ME, 25584, "Windfury Attack", 1, 1)
    end)
    local f = F.Last()
    assert(f.wf == 2)
    assert(f.lv == 46 and f.ap == 1285 and f.crit == 22.5 and f.hit == 3 and f.mh == 23456, "snapshot")
    assert(f.spec == "12/34/5", tostring(f.spec))
    assert(f.zone == "Stratholme" and f.at == clock)
    assert(f.tgt.n == "Dummy" and f.tgt.lv == 47 and f.tgt.ty == "Humanoid", tostring(f.tgt.n))
end

function T.test_player_target_name_is_not_stored()
    local _, F = setup()
    fight(F, function() ev(F, 1, "SWING_DAMAGE", ME, FLAGS_MINE, "Player-2-FOE", 100, 0, 1, 0, 0, 0, false, false) end)
    assert(F.Last().tgt.n == nil)
end

function T.test_storage_stays_bounded_after_1000_fights()
    local _, F = setup()
    for i = 1, 1000 do
        _G.UnitLevel = function() return 1 + i % 60 end
        fight(F, function()
            swing(F, 100, 100 + i)
            for s = 1, 12 do spell(F, 101, nil, s, "Spell" .. s, 50) end
            swing(F, 100 + 20 + i % 30, 100)
        end)
    end
    local d = _G.TorporSimCharDB.fights
    assert(#d.recent == 50, #d.recent)
    local size = bytes(d)
    assert(size < 250000, "SavedVariables fights too big: " .. size)
    for _, b in pairs(d.bands) do assert(#b.list <= 25 and b.best and not b.best.spells) end
    assert(#F.Export().recent <= 10)
end

function T.test_best_and_median_of_long_fights_per_level_band()
    local _, F = setup()
    for _, d in ipairs({ 100, 300, 200, 500, 400 }) do
        fight(F, function() swing(F, 100, d * 20); swing(F, 120, 0) end) -- 20 s: dps = d
    end
    fight(F, function() swing(F, 100, 99999); swing(F, 105, 0) end) -- short: not a long fight
    local s = F.Stats()
    assert(s.best.dps == 500 and s.median.dps == 300, s.best.dps .. "/" .. s.median.dps)
    assert(s.last.dmg == 99999)
end

function T.test_text_command_and_export_field()
    local ns, F = setup()
    assert(F.Text() == "", "no fights: no lines")
    fight(F, function() swing(F, 100, 2000); swing(F, 110, 0) end)
    _G.TorporSimDB = { plan = { meta = { simDps = 233.6 } } }
    local t = F.Text()
    assert(t:find("Last fight: 200 dps", 1, true), t)
    assert(t:find("Sim 233.6", 1, true), t)
    _G.TorporSimDB = nil
    assert(not F.Text():find("Sim", 1, true), "no sim line without a sim number")
    F.Command("")
    assert(said[#said]:find("200", 1, true))
    local p = ns.Progress.Export()
    assert(p.fights and #p.fights.recent == 1 and p.fights.recent[1].dps == 200)
end

function T.test_ten_thousand_events_are_cheap()
    local _, F = setup()
    queue = { 1, "SPELL_DAMAGE", false, "Player-9-OTHER", "X", FLAGS_OTHER, 0, "Creature-0-T", "D", 0, 0, 1, "S", 1, 10, 0, 1, 0, 0, 0, false, false }
    local own = { 1, "SPELL_DAMAGE", false, ME, "Me", FLAGS_MINE, 0, "Creature-0-T", "D", 0, 0, 17364, "Stormstrike", 1, 10, 0, 1, 0, 0, 0, false, false }
    F.OnEvent("PLAYER_REGEN_DISABLED")
    F.CLEU(); own[1] = 2; queue = own; F.CLEU() -- warm up: rows exist
    collectgarbage(); collectgarbage()
    local before, t0 = collectgarbage("count"), os.clock()
    local foe = { 1, "SPELL_DAMAGE", false, "Player-9-OTHER", "X", FLAGS_OTHER, 0, "Creature-0-T", "D", 0, 0, 1, "S", 1, 10 }
    for i = 1, 10000 do
        own[1] = 2 + i * 0.001
        queue = (i % 2 == 0) and own or foe
        F.CLEU()
    end
    local grew = collectgarbage("count") - before
    assert(os.clock() - t0 < 0.5, "10k events too slow")
    assert(grew < 200, "table churn per event: " .. grew .. " KB")
    F.OnEvent("PLAYER_REGEN_ENABLED")
    assert(F.Last().dmg >= 50000)
end

return T
