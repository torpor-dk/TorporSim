-- Two-handers (owner 2026-12-07: enhancement/warrior plans only showed 1H main hands): a 2H in slot 16's list replaces main
-- hand + off hand, so its gain is against both; an off-hand never claims an upgrade over a worn 2H. Plans flag 2H entries with a
-- 4th field; old 3-field plans fall back to the client's equip location.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local TWO, ONE, OFF = 30001, 30002, 30003

local function setup(gear, flagged)
    Mock.reset()
    _G.CreateFrame, _G.C_Item = nil, nil
    local g = gear or {}
    _G.GetInventoryItemLink = function(_, slot) return g[slot] and ("|cff|Hitem:" .. g[slot] .. ":0|h[x]|h|r") or nil end
    _G.GetItemInfoInstant = function(id) return id, "Weapon", "x", id == TWO and "INVTYPE_2HWEAPON" or "INVTYPE_WEAPON" end
    local ns = Mock.load("Json", "Export", "Import", "Wanted")
    local json = '{"v":1,"meta":{"char":"A","spec":"enh"},"set":{},"drops":[],"runs":[],"top":{"16":[[' .. TWO .. ',50,0'
        .. (flagged and ',1' or '') .. '],[' .. ONE .. ',30]],"17":[[' .. OFF .. ',15]]}}'
    assert(ns.ImportPlan(ns.PackString("TSIM-PLAN1", json)))
    if flagged then _G.GetItemInfoInstant = nil end -- the flag alone must be enough
    return ns
end

local function gainOf(ns, slot)
    for _, r in ipairs(ns.SlotRows()) do if r.slot == slot then return r end end
end

function T.test_flagged_two_hander_compares_against_both_hands()
    local ns = setup({ [16] = ONE, [17] = OFF }, true)
    assert(TorporSimDB.plan.top["16"][1][4] == true and TorporSimDB.plan.top["16"][1][3] == nil, "flag kept, soon 0 -> none")
    local g = ns.Delta(TWO)
    assert(math.abs(g - 5) < 0.01, tostring(g)) -- 50 - (30 + 15)
    local r = gainOf(ns, 16)
    assert(r.bestUnownedId == TWO and r.twoHand and math.abs(r.gain - 5) < 0.01, tostring(r.gain))
    assert(ns.Wanted(TWO).twoHand == true and not ns.Wanted(ONE).twoHand)
end

function T.test_old_plan_without_flag_uses_equip_location()
    local ns = setup({ [16] = ONE, [17] = OFF }, false)
    assert(TorporSimDB.plan.top["16"][1][4] == nil)
    assert(math.abs(ns.Delta(TWO) - 5) < 0.01, tostring(ns.Delta(TWO)))
    assert(math.abs(ns.Delta(ONE) - 0) < 0.01, "worn 1H: no gain")
end

function T.test_off_hand_claims_nothing_over_a_worn_two_hander()
    local ns = setup({ [16] = TWO }, true)
    local g, slot, flag = ns.Delta(OFF)
    assert(g == nil and slot == 17 and flag == "2h", tostring(g) .. " " .. tostring(flag))
    local r = gainOf(ns, 17)
    assert(r.gain == nil and r.behind2H, "no off-hand upgrade over a 2H")
    assert(ns.Delta(TWO) == 0, "worn")
end

return T
