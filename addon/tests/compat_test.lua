-- Compat.lua: Forever's C_* APIs are used when the classic globals are missing (/tsim dump 2026-12-08), classic shape returned.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup()
    Mock.reset()
    for _, k in ipairs({ "GetItemInfo", "GetItemCount", "GetFactionInfo", "GetNumFactions", "GetNumQuestLogEntries", "GetQuestLogTitle",
        "GetNumSkillLines", "GetSkillLineInfo", "GetNumTradeSkills", "DoTradeSkill", "GetContainerNumSlots", "GetContainerItemInfo" }) do _G[k] = nil end
    return Mock.load("Compat").Compat
end

function T.test_items_bags_and_reputation_from_c_namespaces()
    local CP = setup()
    _G.C_Item = { GetItemInfo = function(id) return "Thing" .. id, "link", 2, 30, 25, "Armor", "Mail", 1, "INVTYPE_HEAD", 1, 1234 end,
        GetItemCount = function(id) return id == 5 and 7 or 0 end }
    _G.C_Container = { GetContainerNumSlots = function() return 16 end, GetContainerItemInfo = function() return { stackCount = 4 } end }
    _G.C_Reputation = { GetNumFactions = function() return 1 end,
        GetFactionDataByIndex = function() return { name = "Frostwolf Clan", reaction = 5, currentReactionThreshold = 3000, nextReactionThreshold = 9000,
            currentStanding = 4500, isHeader = false, isHeaderWithRep = false, factionID = 729 } end }
    assert(select(11, CP.ItemInfo(9)) == 1234 and CP.ItemInfo(9) == "Thing9")
    assert(CP.ItemCount(5) == 7 and CP.BagSlots(0) == 16 and CP.BagCount(0, 1) == 4)
    local name, _, st, lo, hi, val, _, _, header, _, hasRep, _, _, id = CP.FactionInfo(1)
    assert(CP.NumFactions() == 1 and name == "Frostwolf Clan" and st == 5 and lo == 3000 and hi == 9000 and val == 4500 and header == false and id == 729)
end

function T.test_quest_log_and_professions_from_retail_apis()
    local CP = setup()
    _G.C_QuestLog = { GetNumQuestLogEntries = function() return 2 end,
        GetInfo = function(i) return i == 1 and { title = "Zone", isHeader = true } or { title = "Boars", level = 12, questID = 77 } end,
        GetQuestObjectives = function() return { { text = "3/10 Boar Meat", numFulfilled = 3, numRequired = 10, finished = false } } end }
    _G.GetProfessions = function() return 1, nil, 3 end
    _G.GetProfessionInfo = function(i) return i == 1 and "Mining" or "Fishing", "", i == 1 and 120 or 40, 150 end
    local _, _, h1 = CP.QuestLogEntry(1)
    local t2, l2, h2, id2 = CP.QuestLogEntry(2)
    assert(h1 == true and t2 == "Boars" and l2 == 12 and h2 == false and id2 == 77)
    local o = CP.QuestObjectives(2, 77)[1]
    assert(o.have == 3 and o.need == 10 and o.done == false)
    local p = CP.Professions()
    assert(#p == 2 and p[1].name == "Mining" and p[1].rank == 120 and p[2].name == "Fishing")
end

function T.test_trade_skill_rows_and_craft_on_c_tradeskillui()
    local CP = setup()
    local crafted
    _G.C_Item = { GetItemInfo = function(id) return "Item" .. id end, GetItemCount = function(id) return id == 2840 and 5 or 0 end }
    _G.C_TradeSkillUI = {
        IsTradeSkillReady = function() return true end,
        GetBaseProfessionInfo = function() return { professionName = "Blacksmithing", skillLevel = 90, maxSkillLevel = 150 } end,
        GetAllRecipeIDs = function() return { 2660, 2661, 9999 } end,
        GetRecipeInfo = function(id) return { name = "R" .. id, learned = id ~= 9999, relativeDifficulty = 1 } end,
        GetRecipeSchematic = function(id) return { outputItemID = id + 1000, quantityMin = 1,
            reagentSlotSchematics = { { quantityRequired = 2, reagents = { { itemID = 2840 } } } } } end,
        CraftRecipe = function(id, n) crafted = { id, n } end,
    }
    local ts = CP.TradeSkill()
    assert(ts.prof == "Blacksmithing" and ts.skill == 90 and #ts.rows == 2, "learned recipes only")
    local r = ts.rows[1]
    assert(r.index == 2660 and r.itemId == 3660 and r.kind == "medium" and r.reagents[1].id == 2840 and r.reagents[1].need == 2 and r.reagents[1].have == 5)
    assert(CP.Craft(2660, 3) and crafted[1] == 2660 and crafted[2] == 3)
end

-- the C_* tables these tests install must not leak into later test files
local KEYS = { "C_Item", "C_Container", "C_Reputation", "C_QuestLog", "C_TradeSkillUI", "GetProfessions", "GetProfessionInfo" }
for name, f in pairs(T) do
    T[name] = function()
        local saved = {}
        for _, k in ipairs(KEYS) do saved[k] = _G[k] end
        local ok, err = pcall(f)
        for _, k in ipairs(KEYS) do _G[k] = saved[k] end
        assert(ok, err)
    end
end
return T
