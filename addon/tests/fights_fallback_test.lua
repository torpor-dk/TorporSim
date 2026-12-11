-- Fights/Journey without a combat log (WoW Forever: no CombatLogGetCurrentEventInfo): damage meter first, else UNIT_COMBAT on the
-- target, always marked as an estimate; deaths name the hostile NPC targeted when your health last changed in combat.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local said, clock

local function setup(...)
    Mock.reset({ name = "Maltahl" })
    said, clock = {}, 1000
    _G.CreateFrame, _G.TorporSimCharDB, _G.CombatLogGetCurrentEventInfo, _G.C_CombatLog, _G.C_DamageMeter = nil, nil, nil, nil, nil
    _G.print = function(m) said[#said + 1] = tostring(m) end
    _G.time = function() return clock end
    _G.GetTime = function() return clock end
    _G.UnitGUID = function(u) return u == "player" and "Player-1-ME" or "Creature-0-0-0-0-1985-0" end
    _G.UnitName = function(u) return u == "target" and "Mangy Wolf" or "Maltahl" end
    local ns = Mock.load("Progress", "Fights", "Journey", ...)
    return ns
end
local function saidHas(s) for _, l in ipairs(said) do if l:find(s, 1, true) then return true end end return false end

function T.test_unit_combat_on_target_is_an_estimate()
    local F = setup().Fights
    F.OnEvent("PLAYER_REGEN_DISABLED")
    F.UnitCombat("target", "WOUND", "", 100)
    clock = clock + 10
    F.UnitCombat("target", "WOUND", "", 200)
    F.UnitCombat("player", "WOUND", "", 999) -- damage you take never counts
    F.UnitCombat("target", "HEAL", "", 50)
    F.OnEvent("PLAYER_REGEN_ENABLED")
    local f = F.Last()
    assert(f and f.dmg == 300 and f.dur == 10 and f.dps == 30 and f.est == "target", f and (f.dmg .. "/" .. tostring(f.est)) or "no fight")
    assert(f.tgt and f.tgt.n == "Mangy Wolf")
    F.Command()
    assert(saidHas("~30 dps") and saidHas("estimate"), table.concat(said, "\n"))
end

function T.test_damage_meter_preferred_when_it_answers()
    local F = setup().Fights
    _G.C_DamageMeter = {
        GetCombatSessionFromType = function() return { combatSources = { { isLocalPlayer = false, totalAmount = 5000 }, { isLocalPlayer = true, sourceGUID = "Player-1-ME", totalAmount = 1200, amountPerSecond = 100 } } } end,
        GetSessionDurationSeconds = function() return 12 end,
        GetCombatSessionSourceFromType = function() return { combatSpells = { { spellID = 17364, totalAmount = 700 } } } end,
    }
    _G.C_Spell = { GetSpellName = function() return "Stormstrike" end }
    F.OnEvent("PLAYER_REGEN_DISABLED")
    F.UnitCombat("target", "WOUND", "", 50)
    F.OnEvent("PLAYER_REGEN_ENABLED")
    _G.C_DamageMeter, _G.C_Spell = nil, nil
    local f = F.Last()
    assert(f.dmg == 1200 and f.dur == 12 and f.dps == 100 and f.est == "meter" and f.spells[1].n == "Stormstrike", tostring(f.dmg))
end

function T.test_secret_amounts_are_skipped()
    local F = setup().Fights
    F.OnEvent("PLAYER_REGEN_DISABLED")
    F.UnitCombat("target", "WOUND", "", Mock.SECRET)
    F.OnEvent("PLAYER_REGEN_ENABLED")
    assert(F.Last() == nil)
end

function T.test_death_names_targeted_npc_without_combat_log()
    local ns = setup()
    local J = ns.Journey
    _G.UnitAffectingCombat = function() return true end
    _G.UnitExists = function() return true end
    _G.UnitIsPlayer = function() return false end
    _G.UnitCanAttack = function() return true end
    J.OnEvent("UNIT_HEALTH", "player")
    clock = clock + 3
    J.OnEvent("PLAYER_DEAD")
    local found
    for _, c in pairs(_G.TorporSimDB.chars or {}) do
        for _, e in ipairs(type(c.journey) == "table" and c.journey.events or c.events or {}) do if e.k == "death" then found = e end end
    end
    assert(found and found.kl == "Mangy Wolf", "death without killer")
end

return T
