-- Attune.lua: chain progress from completed quests and key items, the TSIM-CHAR1 `attune` field, missing/erroring APIs.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

-- quests: completed quest ids; items: item id -> count (only with includeBank = true, like a bank/keyring item); side: faction
local function setup(o)
    o = o or {}
    Mock.reset()
    local done, items = {}, o.items or {}
    for _, q in ipairs(o.quests or {}) do done[q] = true end
    _G.C_QuestLog = nil
    if not o.noApi then _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] or false end } end
    _G.IsQuestFlaggedCompleted = nil
    _G.GetItemCount = function(id, bank) return bank and items[id] or 0 end
    _G.C_Item = nil
    _G.UnitFactionGroup = function() return o.side, o.side end
    return Mock.load("Json", "Export", "Attune")
end

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_alliance_onyxia_partway_next_step()
    local all = setup({ side = "Alliance", quests = { 4182, 4183, 4903 } }).Attune.All()
    local o = all.onyxia
    eq(o.done, false, "done"); eq(o.step, 2, "step"); eq(o.of, 16, "of (Alliance chain)"); eq(o.next, 4184, "next")
    eq(o.nextText, "The True Masters", "text")
    eq(all.scholo.of, 9, "scholo of"); eq(all.scholo.next, 5066, "scholo next"); eq(all.scholo.step, 0)
end

function T.test_key_item_in_bank_or_last_quest_means_done()
    local all = setup({ side = "Alliance", items = { [16309] = 1, [18249] = 1 }, quests = { 4743 } }).Attune.All()
    eq(all.onyxia.done, true, "Drakefire Amulet in the bank"); eq(all.onyxia.step, 16); eq(all.onyxia.next, nil)
    eq(all.ubrs.done, true, "last Seal quest done"); eq(all.ubrs.step, 2)
    eq(all.dm.done, true, "Crescent Key"); eq(all.dm.step, 1); eq(all.dm.of, 1)
    eq(all.strat.done, false); eq(all.strat.step, 0); eq(all.strat.of, 1); eq(all.strat.next, nil, "key-only: no quest")
    assert(all.strat.nextText:find("Barthilas", 1, true))
end

function T.test_horde_chain_single_quests_and_naxx_any_of()
    local all = setup({ side = "Horde", quests = { 7848, 9123, 4903, 4941 } }).Attune.All()
    eq(all.onyxia.of, 14, "Horde chain"); eq(all.onyxia.step, 2); eq(all.onyxia.next, 4974)
    eq(all.mc.done, true, "MC"); eq(all.bwl.done, false); eq(all.bwl.next, 7761); eq(all.bwl.of, 1)
    eq(all.naxx.done, true, "Naxx: exalted version counts")
    eq(all.scholo.next, 5093, "Horde scholo")
end

function T.test_unknown_side_skips_side_chains()
    local all = setup({ quests = { 7848 } }).Attune.All()
    eq(all.onyxia, nil, "onyxia"); eq(all.scholo, nil, "scholo"); eq(all.mc.done, true)
end

function T.test_export_field_and_missing_apis()
    local ns = setup({ side = "Alliance", quests = { 4182 } })
    local out = ns.BuildExport({})
    assert(out:find('"onyxia":{"done":false,"next":4183,"of":16,"step":1}', 1, true), out)
    assert(out:find('"dm":{"done":false,"of":1,"step":0}', 1, true), out)
    assert(not out:find("nextText", 1, true), "in-game text stays out of the export")
    -- no quest API at all: no attune field (unknown, not "nothing done")
    ns = setup({ side = "Alliance", noApi = true })
    assert(not ns.BuildExport({}):find('"attune"', 1, true))
    -- the old global works too; erroring and secret values read as not done, never raise
    ns = setup({ side = "Alliance" })
    _G.C_QuestLog = nil
    _G.IsQuestFlaggedCompleted = function(q) if q == 4182 then return true end if q == 4183 then return Mock.SECRET end error("boom") end
    _G.GetItemCount = function() error("boom") end
    _G.C_Item = { GetItemCount = function() return Mock.SECRET end }
    local all = ns.Attune.All()
    eq(all.onyxia.step, 1); eq(all.onyxia.next, 4183); eq(all.dm.done, false)
    _G.UnitFactionGroup = nil
    assert(pcall(ns.BuildExport, {}))
end

function T.test_untitled_lists_quest_ids_without_a_client_title()
    local ns = setup({ side = "Alliance" })
    _G.C_QuestLog.GetTitleForQuestID = function(q) if q ~= 7761 then return "x" end end
    local u = ns.Attune.Untitled()
    eq(#u, 1); eq(u[1], 7761)
    _G.C_QuestLog.GetTitleForQuestID = nil
    eq(ns.Attune.Untitled(), nil, "no title API")
end

function T.test_attunements_tab_lists_chains_with_next_step()
    local texts = {}
    local function newFrame()
        return setmetatable({ text = "" }, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "GetText" then return function(s) return s.text end end
            if k == "CreateFontString" or k == "CreateTexture" then return function() local f = newFrame(); texts[#texts + 1] = f; return f end end
            if k == "GetChecked" or k == "IsShown" then return function() return false end end
            return function(s) return s end
        end })
    end
    setup({ side = "Alliance", quests = { 4182 } })
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.TorporSimCharDB = newFrame(), nil, {}, {}, nil
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Attune")
    ns.UI.Open("attune")
    local all = {}
    for _, f in ipairs(texts) do all[#all + 1] = tostring(f.text) end
    local s = table.concat(all, "\n")
    _G.CreateFrame, _G.UIParent = nil, nil
    assert(TorporSimDB.ui.tab == "attune", "tab opened")
    assert(s:find("Onyxia's Lair", 1, true) and s:find("1/16", 1, true) and s:find("The True Masters", 1, true) and s:find("(4183)", 1, true), s)
    assert(s:find("Molten Core", 1, true) and s:find("Dire Maul", 1, true), s)
end

return T
