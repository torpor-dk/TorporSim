-- John's loot roll advice (Rolls.lua): sim upgrade Need, sim sidegrade Greed, EP fallback, off-spec Need, BiS, unusable, BoP,
-- green non-upgrade; auto rules never Need and never touch BoP; a random-suffix item waits for its data; the History record + summary.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local DATA = {
    "100;hands;10;leather;;agi=5,int=2;Quest: Old Gloves",
    "110;chest;10;leather;;agi=500,int=20;Quest: Big Chest",
    "101;hands;10;leather;;agi=9;Drop: A",   -- +4 agi: 0.8% of 505, a sidegrade
    "102;hands;10;leather;;agi=20;Drop: B",  -- +15 agi: 3.0%, an upgrade
    "103;hands;10;leather;;int=30;Drop: C",  -- nothing for Enhancement, a big upgrade for a Restoration set
    "104;hands;10;plate;;str=30;Drop: D",    -- plate: a shaman never wears it
    "105;hands;10;leather;;agi=6;Drop: E",   -- +1 agi: 0.2%
}
local SIM = '( Pawn: v1: "x": Class=shaman, Agility=1 )'

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.CreateFrame, _G.GameTooltip, _G.C_Timer, _G.GetItemStats, _G.hooksecurefunc = nil, nil, nil, nil, nil
    _G.UnitLevel = function() return 20 end
    _G.GetInventoryItemLink = function(_, slot)
        local id = ({ [10] = 100, [5] = 110 })[slot]
        return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h")
    end
    _G.TorporSimDB = { plan = o.plan ~= false and { pawn = SIM, meta = { spec = "Enhancement" }, set = o.set or {}, top = {}, drops = {} } or nil, settings = o.settings }
    _G.TorporSimCharDB = { gearSets = o.sets }
    for k, v in pairs(o.globals or {}) do _G[k] = v end
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Export", "Settings", "Wanted" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.ItemData = DATA
    for _, f in ipairs({ "Level", "BiS", "History", "Planner", "GearSets", "Rolls" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.PriceRule = { VendorPrice = function() return o.vendor or 300 end, Suggest = function() return o.ah end, AHNet = function(p) return math.floor(p * 0.95) end }
    ns.Disenchant = { ItemValue = function() return o.de end }
    ns.Tracker = { Run = function() return { t0 = 10, start = 10 } end }
    ns.GD = { Data = function() return nil end }
    _G.TorporSimWants = o.wants and { at = 1, items = o.wants } or nil
    _G.TorporSim = ns
    return ns
end
local function link(id) return "|cff1eff00|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[i" .. id .. "]|h|r" end
local function advise(ns, id, info, thr)
    local f = ns.Rolls.FactsOf(link(id), info or { quality = 2, canNeed = true, canGreed = true })
    return ns.Rolls.Decide(f, thr), f
end

function T.test_sim_upgrade_is_need_with_the_sim_number()
    local ns = setup()
    _G.TorporSimDB.plan.up, _G.TorporSimDB.plan.upWorn = { [102] = 3.4, [101] = 0.4 }, { 100, 110 }
    local a = advise(ns, 102)
    assert(a.verdict == "need", a.verdict .. " " .. a.reason)
    assert(a.reason:find("+3.4% DPS (sim)", 1, true), a.reason)
    assert(ns.Rolls.Tip(a):find("^John says need: %+3%.4%% DPS %(sim%)"), ns.Rolls.Tip(a))
    -- a random suffix (the sim had the base item) or other worn gear now: back to the gear value
    _G.GetItemStats = function() return { ITEM_MOD_AGILITY_SHORT = 20 } end
    a = ns.Rolls.Decide(ns.Rolls.FactsOf("|Hitem:102:0:0:0:0:0:-12:0:60|h[x]|h", { quality = 2, canNeed = true }))
    _G.GetItemStats = nil
    assert(a.reason:find("gear value", 1, true), a.reason)
    _G.TorporSimDB.plan.upWorn = { 110 }
    a = advise(ns, 102)
    assert(a.reason:find("+3.0% gear value", 1, true), a.reason)
end

function T.test_sim_number_only_for_the_plans_class_and_spec()
    local ns = setup()
    _G.TorporSimDB.plan.up, _G.TorporSimDB.plan.upWorn = { [102] = 3.4 }, { 100, 110 }
    ns.CollectTalents = function() return "05-0503-55" end -- Restoration by talents
    local a = advise(ns, 102)
    assert(not a.reason:find("(sim)", 1, true), a.reason)
    ns.CollectTalents = function() return "0-55-0" end -- Enhancement: the plan's spec again
    assert(advise(ns, 102).reason:find("(sim)", 1, true))
    _G.TorporSimDB.plan.pawn = SIM:gsub("shaman", "mage") -- an alt of another class (the plan is account-wide)
    assert(not ns.Rolls.FactsOf(link(102), { quality = 2, canNeed = true, canGreed = true }).sim)
end

function T.test_sim_sidegrade_is_greed_by_value()
    local ns = setup({ ah = 2000 })
    _G.TorporSimDB.plan.up, _G.TorporSimDB.plan.upWorn = { [101] = 0.4 }, { 100, 110 }
    local a = advise(ns, 101)
    assert(a.verdict == "greed", a.verdict)
    assert(a.reason:find("+0.4% DPS (sim), sidegrade", 1, true) and a.reason:find("AH", 1, true), a.reason)
    assert(a.value == 1900, a.value) -- AH after the 5% cut beats the 3s vendor price
    assert(advise(ns, 101, nil, 0.3).verdict == "need", "the threshold is a setting: 0.3% makes it a Need")
end

function T.test_ep_fallback_without_a_plan()
    local ns = setup({ plan = false })
    local a = advise(ns, 102)
    assert(a.verdict == "need" and a.reason:find("+3.0% gear value", 1, true), a.reason)
end

function T.test_offspec_need_for_a_restoration_set()
    local ns = setup({ sets = { { name = "Resto set 1", spec = "Restoration", items = { [10] = 100, [5] = 110 } } } })
    local a = advise(ns, 103)
    assert(a.verdict == "offspec", a.verdict .. " " .. a.reason)
    assert(a.reason:find("Restoration", 1, true), a.reason)
    assert(ns.Rolls.WORD[a.verdict] == "Need (off-spec)")
end

function T.test_bis_is_need_even_without_gain()
    local ns = setup({ set = { ["10"] = 105 } })
    local a = advise(ns, 105)
    assert(a.verdict == "need" and a.reason:find("BiS Sim BiS", 1, true), a.reason)
end

function T.test_unusable_boe_greeds_unusable_bop_passes()
    local ns = setup({ de = 5000 })
    local a = advise(ns, 104, { quality = 2, canNeed = true, canGreed = true, canDE = true })
    assert(a.verdict == "de" and a.reason:find("^not usable"), a.verdict .. " " .. a.reason)
    a = advise(ns, 104, { quality = 3, bop = true, canNeed = false, canGreed = true })
    assert(a.verdict == "pass" and a.reason == "not usable", a.verdict .. " " .. a.reason)
end

function T.test_groupmate_wants_it()
    local ns = setup({ wants = { [101] = { { n = "Bo Smith", g = 5.1 }, { n = "Not Here", g = 9 } } }, globals = { IsInRaid = function() return false end,
        UnitName = function(u) return u == "party1" and "Bo Smith" or (u == "player" and "Me" or nil) end } })
    local a, f = advise(ns, 101)
    assert(a.reason:find("Bo Smith gains +5.1%, you +0.8%", 1, true), a.reason)
    assert(ns.Rolls.AutoKind(f, a, { greed = true, pass = true }) == nil, "never auto when a groupmate wants it")
end

function T.test_auto_rules_never_need_never_bop()
    local ns = setup()
    local R = ns.Rolls
    local on = { greed = true, pass = true }
    -- green, no upgrade (worse than worn): auto greed
    local a, f = advise(ns, 103)
    assert(a.verdict == "greed" and R.AutoKind(f, a, on) == 2, a.verdict)
    assert(R.AutoKind(f, a, { greed = false, pass = false }) == nil, "off by default")
    -- a small upgrade is never auto-greeded
    a, f = advise(ns, 105)
    assert(R.AutoKind(f, a, on) == nil, "sidegrade left to you")
    -- BoP: never touched, whatever the verdict
    for _, id in ipairs({ 101, 102, 103, 104, 105 }) do
        for _, bop in ipairs({ true, false }) do
            for _, q in ipairs({ 2, 3, 4 }) do
                local aa, ff = advise(ns, id, { quality = q, bop = bop, canNeed = id ~= 104, canGreed = true, canDE = true })
                local k = R.AutoKind(ff, aa, on)
                assert(k ~= 1, "never auto need")
                if bop then assert(k == nil, "BoP " .. id) end
            end
        end
    end
    -- unusable blue BoE worth greeding: John says greed, auto pass leaves it alone; worth nothing: auto pass
    a, f = advise(ns, 104, { quality = 3, canNeed = false, canGreed = true })
    assert(a.verdict == "greed" and R.AutoKind(f, a, on) == nil, a.verdict)
    a, f = advise(ns, 104, { quality = 3, canNeed = false, canGreed = false })
    assert(a.verdict == "pass" and R.AutoKind(f, a, on) == 0, a.verdict)
end

function T.test_bis_for_another_spec_is_offspec_need()
    local ns = setup()
    _G.TorporSimDB.plans = { ["shaman:Restoration"] = { meta = { spec = "Restoration" }, set = { ["10"] = 105 } } }
    ns.BiS.Invalidate()
    local a, f = advise(ns, 105)
    assert(a.verdict == "offspec" and a.reason:find("Restoration", 1, true), a.verdict .. " " .. a.reason)
    assert(ns.Rolls.AutoKind(f, a, { greed = true, pass = true }) == nil)
    -- a plan without a spec (BiS lists "?") is your own: a main-spec Need
    ns = setup({ set = { ["10"] = 105 } })
    _G.TorporSimDB.plan.meta.spec = nil
    ns.BiS.Invalidate()
    a = advise(ns, 105)
    assert(a.verdict == "need", a.verdict .. " " .. a.reason)
end

function T.test_uncached_item_waits()
    local ns = setup({ globals = { C_Item = false } })
    _G.C_Item, _G.GetItemInfo = nil, function() return nil end
    local a = advise(ns, 998)
    assert(a.verdict == "wait", a.verdict)
    _G.GetItemInfo = nil
end

function T.test_gear_john_does_not_know_is_said_and_never_auto()
    local old = _G.C_Item
    local ns = setup({ globals = { C_Item = { GetItemInfo = function() return "Odd Gloves", nil, 2, 20, 10, "Armor", "Leather", 1, "INVTYPE_HAND" end } } })
    local a, f = advise(ns, 999)
    _G.C_Item = old
    assert(f.unlisted and a.reason:find("not in John's item list", 1, true), a.reason)
    assert(ns.Rolls.AutoKind(f, a, { greed = true, pass = true }) == nil, "no auto on an item John cannot judge")
end

function T.test_need_threshold_snaps_to_steps()
    local ns = setup()
    local S = ns.Settings
    assert(S.Get("rollNeedPct") == 1 and S.Get("rollAdvice") == true and S.Get("rollAutoGreed") == false and S.Get("rollAutoPass") == false)
    assert(S.Set("rollNeedPct", 2.4) == 2 and S.Set("rollNeedPct", 99) == 5 and S.Set("rollNeedPct", "x") == 1)
end

local function stub()
    local o = { shown = false }
    return setmetatable(o, { __index = function(t, k)
        if k == "Show" then return function() t.shown = true end end
        if k == "Hide" then return function() t.shown = false end end
        if k == "SetText" then return function(_, v) t.text = v end end
        if k == "CreateTexture" or k == "CreateFontString" then return function() return stub() end end
        return function() end
    end })
end
function T.test_badge_shown_beside_the_roll_frame_and_hidden_when_off()
    local ns = setup({ globals = { GetLootRollItemLink = function() return link(102) end,
        GetLootRollItemInfo = function() return "tex", "x", 1, 2, false, true, true, false end } })
    local made
    _G.CreateFrame = function() made = stub(); return made end
    local frame = { rollID = 4 }
    assert(ns.Rolls.Paint(frame) == true and made.shown, "badge shown")
    assert(made.say.text == "John says: Need", tostring(made.say.text))
    assert(made.why.text:find("gear value", 1, true), made.why.text)
    ns.Settings.Set("rollAdvice", false)
    assert(ns.Rolls.Paint(frame) == false and not made.shown, "hidden when the setting is off")
end

function T.test_rolls_hook_the_client_rollonloot_with_hooksecurefunc()
    local hooked = {}
    Mock.reset()
    local ns = setup({ globals = {
        hooksecurefunc = function(name, fn) local orig = _G[name]; hooked[name] = true; _G[name] = function(...) orig(...); fn(...) end end,
        RollOnLoot = function() end,
        GetLootRollItemLink = function() return link(103) end,
        GetLootRollItemInfo = function() return "tex", "x", 1, 2, false, true, true, false end } })
    assert(hooked.RollOnLoot, "post-hook, not a replaced function body")
    _G.RollOnLoot(5, 1)
    _G.RollOnLoot(5, 0) -- a declined BoP confirm, then Pass: the last pick counts
    local h = ns.History.Entries()[10]
    assert(#h.mine == 1 and h.mine[1].pick == "pass", h.mine[1] and h.mine[1].pick)
end

function T.test_start_loot_roll_auto_greeds_records_and_summarises()
    local calls = {}
    local ns = setup({ settings = { rollAutoGreed = true }, globals = {
        GetLootRollItemLink = function(id) return ({ [7] = link(103), [8] = link(102) })[id] end,
        GetLootRollItemInfo = function(id) return "tex", "x", 1, 2, id == 8, true, true, false end,
        ConfirmLootRoll = function() error("blocked: an addon answered the BoP confirm") end,
    } })
    local R = ns.Rolls
    _G.RollOnLoot = function(id, k) calls[#calls + 1] = { id, k }; R.OnRoll(id, k) end -- the client's hooksecurefunc post-hook
    R.OnEvent("START_LOOT_ROLL", 7)
    R.OnEvent("START_LOOT_ROLL", 8)
    assert(#calls == 1 and calls[1][1] == 7 and calls[1][2] == 2, "only the green non-upgrade greeded")
    _G.RollOnLoot(8, 1) -- you click Need on the BoP upgrade
    local h = ns.History.Entries()[10]
    assert(h and #h.mine == 2, "both choices recorded")
    assert(h.mine[1].pick == "greed" and h.mine[1].john == "greed" and h.mine[1].auto, "auto greed")
    assert(h.mine[2].pick == "need" and h.mine[2].john == "need" and not h.mine[2].auto)
    ns.History.OnEvent("CHAT_MSG_LOOT", "You won: " .. link(103))
    local s = R.Summary(h)
    assert(s.won == 1 and s.passed == 0 and s.greedValue == 300, s.text)
    assert(s.text == "You won 1, passed 0, greed value ~300c", s.text)
    assert(R.RunLoot(10).won == 1)
    local ex = R.Export()
    assert(#ex == 1 and #ex[1].rolls == 2 and ex[1].rolls[1].a == 1)
end

function T.test_suffix_item_waits_for_its_data()
    local stats = {}
    local ns = setup({ globals = { GetItemStats = function() return stats end,
        GetLootRollItemLink = function() return "|cff1eff00|Hitem:102:0:0:0:0:0:-12:0:60|h[i]|h|r" end,
        GetLootRollItemInfo = function() return "tex", "x", 1, 2, false, true, true, false end } })
    local R = ns.Rolls
    R.OnEvent("START_LOOT_ROLL", 3)
    assert(R.open[3].a.verdict == "wait", R.open[3].a.verdict)
    stats = { ITEM_MOD_AGILITY_SHORT = 25 }
    ns.Level.OnItemLoaded(102)
    R.OnEvent("GET_ITEM_INFO_RECEIVED", 102)
    assert(R.open[3].a.verdict == "need", R.open[3].a.verdict .. " " .. R.open[3].a.reason)
end

function T.test_plan_import_keeps_the_sims_vs_worn_gains_bounded()
    local ns = setup()
    assert(loadfile(Mock.addon_dir .. "/Import.lua"))("TorporSim", ns)
    local json = '{"v":1,"meta":{"char":"x","spec":"Enhancement","metric":"hps"},"set":{},"top":{},"drops":[],"runs":[],"pawn":"",'
        .. '"up":{"102":3.4,"7":"bad","8":5000,"x":1},"upWorn":[100,110,"y"]}'
    local p = assert(ns.DecodePlan(ns.PackString("TSIM-PLAN1", json)))
    assert(p.up[102] == 3.4 and p.up[7] == nil and p.up[8] == nil, "numbers only, -100..1000")
    assert(#p.upWorn == 2 and p.meta.metric == "hps")
    p = assert(ns.DecodePlan(ns.PackString("TSIM-PLAN1", '{"v":1,"meta":{"char":"x"},"set":{},"top":{},"drops":[],"runs":[],"pawn":""}')))
    assert(p.up == nil and p.meta.metric == nil, "older strings: no sim numbers")
end

function T.test_wants_block_only_with_consent_off_after_and_items_you_lack()
    local ns = setup()
    assert(loadfile(Mock.addon_dir .. "/Consent.lua"))("TorporSim", ns)
    local R = ns.Rolls
    assert(R.WantsBlock() == nil, "never asked: no block at all")
    ns.Consent.Set("wants", true)
    ns.Planner.Plan()[10] = 102
    _G.TorporSimCharDB.gearSets = { { name = "S", spec = ns.Level.SpecName(), items = { [10] = 105, [5] = 110 } } }
    ns.OwnedItems = function() return { [110] = true } end
    local b = R.WantsBlock()
    local got = {}
    for _, x in ipairs(b.items) do got[x[1]] = x[2] or false end
    assert(got[102] == 3 and got[105] ~= nil and got[110] == nil, "planned + set items you lack, with your gain")
    assert(next(b, nil) and b.bags == nil and b.money == nil)
    ns.Consent.Set("wants", false)
    local off = R.WantsBlock()
    assert(off.off and not off.items, "withdrawn: {off = T}")
    assert(R.WantsBlock().off == off.off, "the same T until consent is given again")
end

function T.test_run_card_shows_the_loot_line_through_awards()
    local ns = setup()
    assert(loadfile(Mock.addon_dir .. "/Awards.lua"))("TorporSim", ns)
    assert(loadfile(Mock.addon_dir .. "/Rolls.lua"))("TorporSim", ns) -- Rolls loads after Awards (toc): registers its card line
    ns.Market = { CoinShort = function(c) return math.floor(c / 10000) .. "g" end }
    local x = ns.Awards.CardExtra({ loot = { won = 3, passed = 5, greedValue = 40000, text = "You won 3, passed 5" } })
    assert(#x == 1 and x[1][1] == "Loot: won 3, passed 5, greed ~4g", x[1] and x[1][1])
    assert(#ns.Awards.CardExtra({ loot = { won = 0, passed = 2, greedValue = 0 } }) == 1 and #ns.Awards.CardExtra({}) == 0)
    assert(ns.Awards.CardExtra({ loot = { won = 0, passed = 2 } })[1][1] == "Loot: won 0, passed 2", "no greed part without greed value")
end

return T
