-- Tips.lua: first-timer hints.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realprint = print
local clock, said, level

local function setup(lv)
    Mock.reset()
    clock, said, level = 1000000, {}, lv or 10
    _G.time = function() return clock end
    _G.UnitLevel = function() return level end
    _G.InCombatLockdown = function() return false end
    _G.UnitAffectingCombat = function() return false end
    _G.GetInventoryItemDurability = function() return 100, 100 end
    _G.GetXPExhaustion, _G.GetZoneText, _G.GetBindLocation = nil, function() return "Elwynn Forest" end, nil
    _G.CreateFrame, _G.TorporSimCharDB = nil, nil
    _G.print = function(m) said[#said + 1] = m end
    local ns = Mock.load("Settings", "Tips")
    ns.Tips.Reset()
    return ns.Tips
end

function T.test_tips_rate_limited_and_not_in_combat()
    local Tp = setup(10) -- even level: train tip
    _G.InCombatLockdown = function() return true end
    Tp.Check(); assert(#said == 0)
    _G.InCombatLockdown = function() return false end
    Tp.Check(); assert(#said == 1 and said[1]:find("train new spells"), said[1])
    _G.GetInventoryItemDurability = function() return 10, 100 end
    clock = clock + 60; Tp.Check(); assert(#said == 1, "rate limited")
    clock = clock + 61; Tp.Check(); assert(#said == 2 and said[2]:find("worn"))
end

function T.test_tips_off_above_20_by_default()
    local Tp = setup(25)
    Tp.Check(); assert(#said == 0 and not Tp.Enabled())
    Tp.Command("on"); assert(Tp.Enabled()); Tp.Check(); assert(#said >= 1)
    local Tp2 = setup(5)
    assert(Tp2.Enabled()); Tp2.Command("off"); assert(not Tp2.Enabled())
end

function T.test_repair_and_bag_tips_once()
    local Tp = setup(11)
    _G.GetInventoryItemDurability = function() return 5, 100 end
    _G.C_Container = { GetContainerNumFreeSlots = function() return 0 end, GetContainerNumSlots = function() return 16 end }
    for _ = 1, 5 do Tp.Check(); clock = clock + 130 end
    assert(#said == 2, #said)
    assert(said[1]:find("worn") and said[2]:find("bags"))
    level = 12; Tp.Check() -- new level, tips show again (train first)
    assert(#said == 3)
end

for k, f in pairs(T) do T[k] = function() local ok, e = pcall(f); _G.print = realprint; if not ok then error(e, 0) end end end -- tests stub print
return T
