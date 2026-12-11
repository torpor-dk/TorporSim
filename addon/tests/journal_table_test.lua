-- Dungeons & Raids as a table (owner 2026-12-09, OneForAll's layout as a pattern only): level-bracket / raid-size groups, sorting,
-- key and quest columns, History aggregates (best / average), attunement step states and guild members at each step.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup(done, log, items)
    Mock.reset({})
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    done, log, items = done or {}, log or {}, items or {}
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] or false end,
        GetLogIndexForQuestID = function(q) return log[q] and 1 or nil end }
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.UnitName = function() return "Me" end
    _G.GetRealmName = function() return "Realm" end
    _G.GetItemCount = function(id) return items[id] or 0 end
    local ns = Mock.load("Compat", "Json", "Settings", "GuildData", "Attune", "Way", "Zones", "Journal", "History")
    return ns
end

local INSTS = {
    { n = "The Deadmines", lv = "17-26", loc = "Moonbrook, Westfall", q = { { id = 1 }, { id = 2 } }, b = { { n = "Van Cleef" } } },
    { n = "Hall of Thanes", lv = "13-20", loc = "Beneath Ironforge, Dun Morogh", q = {}, b = {} },
    { n = "Scholomance", lv = "58-60", loc = "Western Plaguelands", q = { { id = 3 } }, b = { { n = "Darkmaster Gandling" } } },
    { n = "Stratholme: Living", lv = "58-60", loc = "Eastern Plaguelands", q = {}, b = { { n = "Balnazzar" } } },
    { n = "Wailing Caverns", lv = "15-24", loc = "Northern Barrens", q = {}, b = { { n = "Mutanus the Devourer" } } },
    { n = "Onyxia's Lair", lv = "60", r = 1, q = {}, b = { { n = "Onyxia" } } },
}

function T.test_dungeon_table_groups_sorting_keys_and_quests()
    local ns = setup({ [1] = true }, {}, { [13704] = 1 }) -- quest 1 done; Skeleton Key carried
    local J = ns.Journal
    local cards = J.Cards(INSTS, "dungeon", {})
    local groups = J.ListRows(cards, "dungeon", { sort = "level" })
    local lab = {}
    for _, g in ipairs(groups) do lab[#lab + 1] = g.label .. ":" .. g.n end
    assert(table.concat(lab, ",") == "Levels 10-19:3,Levels 50-60:2", table.concat(lab, ","))
    local g1 = groups[1].rows
    assert(g1[1].name == "Hall of Thanes" and g1[2].name == "Wailing Caverns" and g1[3].name == "The Deadmines", "level order inside a bracket")
    assert(g1[1].new and not g1[2].new, "Hall of Thanes is one of Forever's new dungeons")
    assert(g1[1].terr == "Alliance" and g1[1].zone == "Dun Morogh", tostring(g1[1].terr) .. " " .. tostring(g1[1].zone))
    assert(g1[2].terr == "contested" or g1[2].terr == "Horde", tostring(g1[2].terr))
    assert(g1[1].qtext == "-", "no quests: a dash")
    assert(g1[3].qtext == "1 / 2", tostring(g1[3].qtext))
    local hi = groups[2].rows
    local scholo, strat = hi[1].name == "Scholomance" and hi[1] or hi[2], hi[1].name == "Scholomance" and hi[2] or hi[1]
    assert(scholo.key == true, "Skeleton Key carried")
    assert(strat.key == false, "Stratholme has a key chain, not done")
    assert(groups[1].rows[1].key == nil, "no key needed: blank")
    -- sort by name descending inside each group
    local byName = J.ListRows(cards, "dungeon", { sort = "name", desc = true })
    assert(byName[1].rows[1].name == "Wailing Caverns" and byName[1].rows[3].name == "Hall of Thanes", byName[1].rows[1].name)
    -- search: name, zone or boss
    assert(#J.ListRows(cards, "dungeon", { q = "gandling" }) == 1 and J.ListRows(cards, "dungeon", { q = "gandling" })[1].rows[1].name == "Scholomance")
    assert(J.ListRows(cards, "dungeon", { q = "westfall" })[1].rows[1].name == "The Deadmines")
end

function T.test_raid_table_by_size_with_attunement()
    local ns = setup()
    local J = ns.Journal
    local groups = J.ListRows(J.Cards(INSTS, "raid", {}), "raid", {})
    local lab = {}
    for _, g in ipairs(groups) do lab[#lab + 1] = g.label .. ":" .. g.n end
    assert(table.concat(lab, ",") == "10 Players:1,20 Players:1,40 Players:1", table.concat(lab, ","))
    local ony = groups[3].rows[1]
    assert(ony.name == "Onyxia's Lair" and ony.size == 40 and ony.att == false, tostring(ony.att))
    assert(groups[1].rows[1].att == nil, "no attunement for the Barrow Deeps")
end

function T.test_history_aggregates_best_and_average()
    local ns = setup()
    local H = ns.History
    local runs = { { inst = 36, title = "The Deadmines", dur = 1500, when = 100 }, { inst = 36, title = "The Deadmines", dur = 1200, when = 200 },
        { inst = 36, title = "The Deadmines", dur = 1800, when = 300 }, { inst = 48, title = "Blackfathom Deeps", dur = 999, when = 400 } }
    local a = H.Aggregate(runs, 36)
    assert(a.n == 3 and a.best == 1200 and a.avg == 1500, a.n .. " " .. a.best .. " " .. a.avg)
    assert(H.Aggregate(runs, 99).n == 0)
    -- runs joined to the recorder's extras (mobs, xp, gold, loot, rolls) by the run start
    _G.TorporSimDB.chars = { ["Me-Realm"] = { runs = { { id = "36-300", inst = 36, title = "The Deadmines", start = 250, when = 300, dur = 50 } } } }
    _G.TorporSimCharDB.hist = { [240] = { t0 = 240, start = 250, mobs = 12, xp = 900, gold = 4500, loot = { { id = 5, who = "Me" } }, rolls = {} } }
    local list = H.Runs()
    assert(#list == 1 and list[1].h.mobs == 12 and list[1].h.xp == 900)
    H.Delete("36-300")
    assert(#H.Runs() == 0 and not _G.TorporSimCharDB.hist[240], "delete removes the run and its extras")
end

function T.test_history_recorder_xp_gold_loot_and_rolls()
    local ns = setup()
    local H = ns.History
    local money = 1000
    _G.GetMoney = function() return money end
    local run = { t0 = 10, start = 12, zone = 36, kills = {} }
    ns.Tracker = { Run = function() return run end }
    H.OnEvent("PLAYER_MONEY")
    H.OnEvent("CHAT_MSG_COMBAT_XP_GAIN", "Defias Thug dies, you gain 120 experience.")
    H.OnEvent("CHAT_MSG_COMBAT_XP_GAIN", "Defias Pirate dies, you gain 130 experience. (+65 exp Rested bonus)")
    money = 1550; H.OnEvent("PLAYER_MONEY")
    H.OnEvent("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:5191:0:0:0|h[Cruel Barb]|h|r.")
    H.OnEvent("CHAT_MSG_LOOT", "Need Roll - 87 for |cff0070dd|Hitem:5193:0:0:0|h[Cape of the Brotherhood]|h|r by Ann")
    H.OnEvent("CHAT_MSG_LOOT", "Greed Roll - 12 for |cff0070dd|Hitem:5193:0:0:0|h[Cape of the Brotherhood]|h|r by You")
    H.OnEvent("CHAT_MSG_LOOT", "Ann won: |cff0070dd|Hitem:5193:0:0:0|h[Cape of the Brotherhood]|h|r")
    local h = _G.TorporSimCharDB.hist[10]
    assert(h and h.mobs == 2 and h.xp == 250 and h.gold == 550, tostring(h and h.xp))
    assert(#h.loot == 1 and h.loot[1].id == 5191 and h.loot[1].who == "Me")
    assert(#h.rolls == 1 and h.rolls[1].id == 5193 and h.rolls[1].who == "Ann" and h.rolls[1].roll == 87 and h.rolls[1].kind == "need", tostring(#h.rolls))
end

-- release review 2026-12-11: a raid's roll lines do not pile up in SavedVariables: pending rolls of an item go when it is won, rolls are capped
function T.test_history_rolls_bounded_in_a_raid()
    local ns = setup()
    local H = ns.History
    _G.GetMoney = function() return 0 end
    local run = { t0 = 20, start = 21, zone = 36, kills = {} }
    ns.Tracker = { Run = function() return run end }
    for item = 1, 120 do
        local link = "|cff0070dd|Hitem:" .. (9000 + item) .. ":0:0:0|h[X]|h|r"
        for p = 1, 40 do H.OnEvent("CHAT_MSG_LOOT", "Greed Roll - " .. p .. " for " .. link .. " by P" .. p) end
        H.OnEvent("CHAT_MSG_LOOT", "P1 won: " .. link)
    end
    local h = _G.TorporSimCharDB.hist[20]
    local np = 0; for _ in pairs(h.pend or {}) do np = np + 1 end
    assert(np == 0, "pending rolls of won items are gone: " .. np)
    assert(#h.rolls <= 40, "rolls capped: " .. #h.rolls)
    for item = 1, 300 do H.OnEvent("CHAT_MSG_LOOT", "Pass Roll - 0 for |cff0070dd|Hitem:" .. (20000 + item) .. ":0:0:0|h[Y]|h|r by Q") end
    np = 0; for _ in pairs(h.pend) do np = np + 1 end
    assert(np <= 200, "unresolved rolls capped: " .. np)
    local wl = "|cff0070dd|Hitem:20001:0:0:0|h[Y]|h|r"
    H.OnEvent("CHAT_MSG_LOOT", "Q won: " .. wl) -- one decided item frees one place
    H.OnEvent("CHAT_MSG_LOOT", "Need Roll - 50 for |cff0070dd|Hitem:30001:0:0:0|h[Z]|h|r by R")
    assert(h.pend["30001:R"], "a freed place takes the next roll (dropped lines are not counted)")
end

function T.test_attunement_step_states_and_guild_counts()
    local ns = setup({ [4182] = true }, { [4183] = true })
    local J = ns.Journal
    local a = J.AttuneChain("onyxia")
    assert(a and a.name == "Onyxia's Lair" and #a.steps == 16 and a.item == 16309)
    assert(a.steps[1].state == "done" and a.steps[2].state == "log" and a.steps[3].state == "next" and a.steps[4].state == "todo",
        a.steps[1].state .. a.steps[2].state .. a.steps[3].state .. a.steps[4].state)
    assert(a.done == 1 and a.of == 16)
    local members = {
        { name = "Ann", class = "MAGE", at = { onyxia = { step = 2 } } },
        { name = "Bo", class = "PRIEST", at = { onyxia = { step = 2 } } },
        { name = "Cy", class = "ROGUE", at = { onyxia = { done = true, has = true } } },
        { name = "Di", class = "DRUID", at = {} } }
    local g = J.GuildAtStep(members, "onyxia")
    assert(g.at[3] and #g.at[3] == 2 and g.at[3][1].name == "Ann", "two members are at step 3 (two steps done)")
    assert(g.has == 1 and g.haveNames[1] == "Cy")
    assert(J.GuildAtStep({}, "onyxia").has == 0)
end

-- OneForAll's dungeon keys through the guild data (owner OK 2026-12-09): the chains the owner named, states, the Key column
function T.test_guild_data_key_chains()
    local ns = setup({ [7044] = true })
    local KEYS = {
        { item = 6893, n = "Workshop Key", d = { "Gnomeregan" }, s = { { n = "Kill Techbot" } } },
        { item = 7146, n = "The Scarlet Key", req = 1, d = { "Scarlet Monastery: Armory", "Scarlet Monastery: Cathedral" }, s = { { n = "Clear the Library" }, { n = "Open Doan's Strongbox" } } },
        { item = 17191, n = "Scepter of Celebras", d = { "Maraudon" }, s = { { q = 7044, n = "Legends of Maraudon", pt = { 1443, 32.1, 64 } }, { q = 7046, n = "The Scepter of Celebras" } } },
        { item = 11000, n = "Shadowforge Key", d = { "Blackrock Depths" }, s = { { q = 3801, n = "Dark Iron Legacy" }, { q = 3802, n = "Dark Iron Legacy" } } },
        { item = 11140, n = "Prison Cell Key", d = { "Blackrock Depths" }, s = { { n = "Loot it from Gerstahn" } } },
        { item = 18249, n = "Crescent Key", req = 1, d = { "Dire Maul: West", "Dire Maul: North" }, s = { { n = "Pusillin" }, { n = "Open the door" } } } }
    ns.GD.Data = function() return { keys = KEYS } end
    local J = ns.Journal
    local names = {}
    for _, c in ipairs(J.AttuneList()) do names[c.name] = c end
    for _, n in ipairs({ "Gnomeregan", "Scarlet Monastery", "Maraudon", "Shadowforge Key", "Prison Cell Key", "Dire Maul", "Onyxia's Lair" }) do assert(names[n], n .. " missing") end
    local m = J.AttuneChain(names.Maraudon.id)
    assert(m.done == 1 and m.of == 2 and m.steps[1].state == "done" and m.steps[2].state == "next" and m.steps[1].pt.map == 1443)
    assert(#J.AttuneChain("dm").steps == 2, "Attune.lua's step-less Dire Maul takes the guild data's steps")
    assert(J.KeyState({ n = "Scarlet Monastery: Armory" }) == false, "required, not carried")
    assert(J.KeyState({ n = "Gnomeregan" }) == nil, "optional key, not carried: blank")
    assert(J.KeyState({ n = "Dire Maul: West" }) == false and J.KeyState({ n = "Dire Maul: East" }) == nil)
    _G.GetItemCount = function(id) return id == 6893 and 1 or 0 end
    assert(J.KeyState({ n = "Gnomeregan" }) == true)
end

return T
