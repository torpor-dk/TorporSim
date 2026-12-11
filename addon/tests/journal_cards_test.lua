-- Journal.lua card models (Dungeons & Raids grid): quest counts, sort + level bands, raids from the rule data, PvP cards, wanted badges,
-- chain expansion, art lookup order with fake client APIs.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup(done)
    Mock.reset({})
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    done = done or {}
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] end, GetLogIndexForQuestID = function() return nil end }
    local ns = Mock.load("Json", "Settings", "GuildData", "Journal")
    return ns.Journal
end
local INSTS = {
    { n = "Zul'Farrak", lv = "44-54", b = { { n = "Ukorz", l = { { id = 9, n = "Axe" } } } }, q = { { id = 1, n = "A" }, { id = 2, n = "B", pre = { 1 } } } },
    { n = "The Deadmines", lv = "17-26", b = { { n = "VanCleef", l = { { id = 5, n = "Cape" } } } }, q = { { id = 3, n = "C", npc = "Foreman, inside the mine" } } },
    { n = "Hall of Thanes", lv = "13-20", b = {}, q = {} },
    { n = "Onyxia's Lair", lv = "60", r = 1, b = { { n = "Onyxia", l = {} } }, q = {} },
}

function T.test_cards_count_quests_sort_and_band()
    local J = setup({ [3] = true, [1] = true })
    local g = J.Cards(INSTS, "dungeon", {})
    local s = {}
    for _, c in ipairs(g) do s[#s + 1] = c.head or (c.name .. ":" .. c.done .. "/" .. c.total .. (c.complete and "!" or "")) end
    assert(table.concat(s, ",") == "Levels 10-19,Hall of Thanes:0/0,The Deadmines:1/1!,Levels 40-49,Zul'Farrak:1/2", table.concat(s, ","))
    -- search filters by name
    g = J.Cards(INSTS, "dungeon", { q = "dead" })
    assert(#g == 2 and g[2].name == "The Deadmines")
end

function T.test_call_to_arms_badge_text()
    local J = setup()
    local cal = { { title = "Call to Arms: Darkspear Islands", start = 100, ["end"] = 200, desc = "Earn 50% more honor" },
        { title = "Call to Arms: Arathi Basin", start = 300, ["end"] = 400 }, { title = "Call to Arms: Darkspear Islands", start = 500, ["end"] = 600 } }
    assert(J.CtaText(J.CallToArms(cal, "Darkspear Islands", 150)) == "Call to Arms +50% honor")
    assert(J.CtaText(cal[2]) == "Call to Arms: bonus honor", "no number when the event states none")
    assert(J.CallToArmsNext(cal, "Darkspear Islands", 150).start == 500 and J.CallToArmsNext(cal, "Warsong Gulch", 150) == nil)
end

-- PvP rewards (owner 2026-12-09): reputation rewards by standing with can-buy, rank gear by rank, the merchant cache, recipe professions
local PVP = { rep = { ["Arathi Basin"] = { A = { f = "The League of Arathor", i = { { id = 1, n = "Talisman", st = 4 }, { id = 2, n = "Epaulets", st = 7 }, { id = 3, n = "Ration", st = 4 } } },
    H = { f = "The Defilers", i = { { id = 9, n = "Defiler's Epaulets", st = 7 } } } } },
    rank = { { id = 10, n = "Sergeant's Cape", r = 3, gold = 44154 }, { id = 11, n = "Grand Marshal's Longsword", r = 14, side = "A" }, { id = 12, n = "High Warlord's Blade", r = 14, side = "H" } },
    season = { { id = 20, n = "Premier Beasthide Gloves", q = 3 }, { id = 21, n = "Premier Field Marshal's Helmet", q = 4, nr = 13, side = "A" } } }

function T.test_pvp_rep_rewards_by_standing_and_can_buy()
    local J = setup()
    local api = { GetNumFactions = function() return 2 end, GetFactionInfo = function(i)
        if i == 2 then return "The League of Arathor", "", 6, 9000, 21000, 12000 end return "Other", "", 4, 0, 3000, 10 end }
    local rep = J.Rep("The League of Arathor", api)
    assert(rep.st == 6 and rep.cur == 3000 and rep.max == 12000, "Honored, 3000/12000")
    local rr = J.RepRewards({ pvp = PVP }, "Arathi Basin", "A", rep)
    assert(rr.faction == "The League of Arathor" and #rr.groups == 2)
    assert(rr.groups[1].label == "Friendly" and #rr.groups[1].items == 2 and rr.groups[1].met, "Friendly met at Honored")
    assert(rr.groups[2].label == "Exalted" and not rr.groups[2].met)
    assert(J.RepRewards({ pvp = PVP }, "Arathi Basin", "H", nil).groups[1].items[1].n == "Defiler's Epaulets")
    assert(J.RepRewards({}, "Arathi Basin", "A") == nil)
end

function T.test_pvp_rank_gear_by_rank_and_season()
    local J = setup()
    local g = J.RankGear({ pvp = PVP }, "A", 13)
    local keys = {}
    for _, x in ipairs(g) do keys[#keys + 1] = x.key .. ":" .. #x.items .. (x.reached and "+" or "") end
    assert(table.concat(keys, ",") == "season:1+,r3:1+,r14:1,seasonEpic:1", table.concat(keys, ","))
    assert(g[2].label == "Rank 3: Sergeant" and g[3].label == "Rank 14: Grand Marshal" and g[3].items[1].n == "Grand Marshal's Longsword")
    assert(g[4].items[1].reached, "rank 13 reaches the Field Marshal seal")
    assert(J.RankGear({ pvp = PVP }, "H", 0)[3].items[1].n == "High Warlord's Blade")
    local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    assert(plain(J.Money(44154)) == "4g 41s 54c" and plain(J.Money(55)) == "55c")
end

function T.test_pvp_by_class_and_variant_dedupe()
    local J = setup()
    local groups = { { key = "r3", label = "Rank 3", r = 3, reached = true, items = { { id = 1, n = "Cape" }, { id = 2, n = "Plate Bracers", cls = { "WARRIOR" }, arm = "Plate" },
        { id = 3, n = "Chain Bracers", cls = { "SHAMAN", "HUNTER" }, arm = "Mail" } } },
        { key = "season", label = "Season", items = { { id = 4, n = "Silk Sash", arm = "Cloth" }, { id = 5, n = "Mail Girdle", arm = "Mail" }, { id = 6, n = "Ring" } } } }
    local secs = J.ByClass(groups, "SHAMAN")
    local names = {}
    for _, s in ipairs(secs) do names[#names + 1] = s.label .. (s.open and "+" or "") end
    assert(table.concat(names, ",") == "Shaman+,Everyone+,Other classes (2)", table.concat(names, ","))
    assert(secs[1].subs[1].items[1].id == 3)
    local ev = secs[2].subs[2].items
    assert(ev[1].n == "Mail Girdle" and ev[2].n == "Ring" and ev[3].n == "Silk Sash", "your armour type first, then non-armour, then the rest")
    assert(secs[3].others[1].label == "Warrior" and secs[3].others[2].label == "Hunter")
    -- the plan's two level versions of one reward (19590 lv60, 19589 lv50) and a doubled id -> one row each, the version you can wear
    local req = { [19590] = 60, [19589] = 50, [7] = 40 }
    local f = function(id) return req[id], id == 7 and "Protector's Band" or "Forest Stalker's Bracers" end
    local out = J.DedupeVariants({ { id = 19590 }, { id = 19589 }, { id = 7 }, { id = 7 } }, 55, f)
    assert(#out == 2 and out[1].id == 19589 and out[2].id == 7, tostring(#out))
    assert(J.DedupeVariants({ { id = 19590 }, { id = 19589 } }, 60, f)[1].id == 19590)
end

-- Forever's client (dump 2026-12-08): only the C_* versions exist; Journal reads them through Compat.lua
function T.test_forever_client_with_only_c_apis()
    Mock.reset({})
    local realItem, realName = _G.C_Item, _G.UnitName
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    for _, g in ipairs({ "GetBattlegroundInfo", "GetFactionInfo", "GetNumFactions", "GetMerchantItemInfo", "GetItemInfo", "UnitPVPRank", "GetPVPRankInfo", "GetPVPRankProgress" }) do _G[g] = nil end
    _G.GetNumBattlegroundTypes = function() return 1 end
    _G.C_PvP = { GetBattlegroundInfo = function(i) return { name = "Warsong Gulch", maxPlayers = 10, bgID = 489 } end, GetUIDisplaySeason = function() return 1 end }
    _G.C_Reputation = { GetNumFactions = function() return 1 end,
        GetFactionDataByIndex = function() return { name = "Silverwing Sentinels", reaction = 6, currentReactionThreshold = 9000, nextReactionThreshold = 21000, currentStanding = 12000 } end }
    _G.C_MerchantFrame = { GetItemInfo = function() return { name = "Sentinel's Medallion", price = 0, hasExtendedCost = true } end }
    _G.C_Item = { GetItemInfo = function(id) return "Item" .. id, "|Hitem:" .. id .. "|h[Item]|h" end }
    _G.UnitHonor, _G.UnitHonorMax, _G.UnitHonorLevel = function() return 25 end, function() return 750 end, function() return 1 end
    _G.GetPVPLifetimeStats = function() return 3 end
    local ns = Mock.load("Compat", "Json", "Settings", "GuildData", "Journal")
    local J = ns.Journal
    local bgs = J.Battlegrounds()
    assert(bgs[1].n == "Warsong Gulch" and bgs[1].size == "10v10")
    local rep = J.Rep("Silverwing Sentinels")
    assert(rep.st == 6 and rep.cur == 3000 and rep.max == 12000, "C_Reputation read")
    assert(J.Standing({ "Silverwing Sentinels" }):find("Silverwing Sentinels", 1, true))
    local h = J.Honor()
    assert(h and h.r == 0 and h.rank == "none yet (Civilian)" and h.points == 25 and h.max == 750 and h.hk == 3 and h.season == 1, "UnitHonor as rank points")
    local api = setmetatable({ GetMerchantNumItems = function() return 1 end, GetMerchantItemID = function() return 2 end, UnitName = function() return "Bob" end,
        GetMerchantItemCostInfo = function() return 1 end, GetMerchantItemCostItem = function() return nil, 3, nil, "Warsong Gulch Mark of Honor" end }, { __index = _G })
    _G.GetMerchantNumItems, _G.GetMerchantItemID, _G.GetMerchantItemCostInfo, _G.GetMerchantItemCostItem = api.GetMerchantNumItems, api.GetMerchantItemID, api.GetMerchantItemCostInfo, api.GetMerchantItemCostItem
    _G.UnitName = api.UnitName
    assert(J.ReadMerchant(nil, {}) == 1 and J.ShopCost(2) == "3 Warsong Gulch Mark of Honor" and _G.TorporSimDB.pvpShop[2].n == "Sentinel's Medallion")
    assert(select(2, J.Link(5)) == "Item5")
    _G.C_PvP, _G.C_Reputation, _G.C_MerchantFrame, _G.UnitHonor, _G.UnitHonorMax, _G.UnitHonorLevel = nil, nil, nil, nil, nil, nil
    _G.C_Item, _G.UnitName, _G.GetPVPLifetimeStats = realItem, realName, nil
    _G.GetMerchantNumItems, _G.GetMerchantItemID, _G.GetMerchantItemCostInfo, _G.GetMerchantItemCostItem, _G.GetNumBattlegroundTypes = nil, nil, nil, nil, nil
end

function T.test_pvp_merchant_cache()
    local J = setup()
    local items = { { 2, 0, true }, { 777, 500, false } } -- id, price, extended cost
    local api = { GetMerchantNumItems = function() return #items end, GetMerchantItemID = function(i) return items[i][1] end, UnitName = function() return "Quartermaster Bob" end,
        GetMerchantItemInfo = function(i) return "x", nil, items[i][2], 1, 1, true, true, items[i][3] end,
        GetMerchantItemCostInfo = function(i) return items[i][3] and 2 or 0 end,
        GetMerchantItemCostItem = function(_, k) if k == 1 then return nil, 1200, nil, "Honor Points" end return nil, 2, "|Hitem:20559|h[Arathi Basin Mark of Honor]|h" end }
    assert(J.ReadMerchant(api, { pvp = PVP }) == 2)
    local c, npc = J.ShopCost(2)
    assert(c == "1200 Honor Points, 2 Arathi Basin Mark of Honor" and npc == "Quartermaster Bob", tostring(c))
    assert(J.ShopCost(777):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") == "5s")
    -- Warsong Gulch: the client data has no faction on its items, the vendor tooltip does -> the list fills from the cache
    _G.TorporSimDB.pvpShop = nil
    items = { { 888, 0, false } }
    api.C_TooltipInfo = { GetMerchantItem = function() return { lines = { { leftText = "Dryad's Wrist Bindings" }, { leftText = "Requires Silverwing Sentinels - Revered" } } } end }
    assert(J.ReadMerchant(api, { pvp = PVP }) == 1)
    local wsg = J.RepRewards({ pvp = { rep = { ["Warsong Gulch"] = { A = { f = "Silverwing Sentinels", i = {} } } } } }, "Warsong Gulch", "A", { st = 7 })
    assert(#wsg.groups == 1 and wsg.groups[1].label == "Revered" and wsg.groups[1].items[1].id == 888 and wsg.groups[1].met)
    api.C_TooltipInfo = nil
    -- an ordinary vendor (no honor, nothing from our lists) is not stored
    _G.TorporSimDB.pvpShop = nil
    items = { { 555, 100, false } }
    assert(J.ReadMerchant(api, { pvp = PVP }) == 0 and J.ShopCost(555) == nil)
end

function T.test_recipe_profession_from_the_journal_then_the_client()
    local J = setup()
    assert(J.Recipe(252918, "Pattern: Stalker's Mail Gauntlets", nil, "Recipe, Leatherworking").prof == "Leatherworking")
    _G.GetItemInfoInstant = function(id) return id, "Recipe", "Leatherworking", "", 1, 9, id == 5 and 1 or 2 end
    assert(J.Recipe(5, "Pattern: Stalker's Mail Gauntlets").prof == "Leatherworking", "subclass 1 = Leatherworking")
    assert(J.Recipe(6, "Pattern: Fiery Gloves").prof == "Tailoring")
    _G.GetItemInfoInstant = nil
    assert(J.Recipe(7, "Plans: Warder's Gloves").prof == "Blacksmithing", "name prefix last")
end

function T.test_raids_merge_the_rule_data()
    local J = setup()
    local g = J.Cards(INSTS, "raid", { raidsExtra = { ["Molten Core"] = { raid = 1, b = { "Lucifron", "Ragnaros" } }, ["Onyxia's Lair"] = { raid = 1, b = { "Onyxia" } }, Gnomeregan = { b = {} } } })
    -- Forever's raids only, in their order; the announced boss list fills raids our data lacks
    assert(#g == 3 and g[1].name == "The Barrow Deeps" and g[1].bosses == 8 and g[1].players == 10 and g[2].name == "Hyjal Summit"
        and g[2].bosses == 13 and g[3].name == "Onyxia's Lair" and g[3].players == 40, g[1].name)
    assert(g[1].inst.b[1].n == "Chillhowl")
end

function T.test_pvp_cards_battlegrounds_and_honor()
    local J = setup()
    local api = { GetNumBattlegroundTypes = function() return 1 end, GetBattlegroundInfo = function() return "Warsong Gulch", true, false, false, 1, "", 489, 10 end,
        UnitPVPRank = function() return 7 end, GetPVPRankInfo = function(n) return n == 7 and "Knight" end, GetPVPLifetimeStats = function() return 57 end }
    local bgs = J.Battlegrounds(api)
    assert(#bgs == 4 and bgs[1].n == "Warsong Gulch" and bgs[1].size == "10v10" and bgs[1].lv == "10-60" and bgs[3].n == "Alterac Valley", "client first, then Forever's others")
    local fb = J.Battlegrounds({})
    assert(#fb == 4 and fb[3].n == "Alterac Valley" and fb[3].size == "40v40" and fb[4].lv == "30-60", "fallback list")
    local h = J.Honor(api)
    assert(h.rank == "Knight" and h.hk == 57)
    assert(J.Honor({}) == nil)
    local g = J.Cards({}, "pvp", { bgs = bgs, honor = h })
    assert(#g == 5 and g[5].key == "honor")
    local cal = { { title = "Call to Arms: Arathi Basin", kind = "pvp", start = 100, ["end"] = 200 } }
    assert(J.CallToArms(cal, "Arathi Basin", 150) and not J.CallToArms(cal, "Arathi Basin", 250) and not J.CallToArms(cal, "Warsong Gulch", 150))
    local st = J.Standing({ "Silverwing Sentinels" }, { GetNumFactions = function() return 1 end, GetFactionInfo = function() return "Silverwing Sentinels", "", 5 end,
        GetText = function(k) return k == "FACTION_STANDING_LABEL5" and "Friendly" end })
    assert(st == "Silverwing Sentinels: Friendly", st)
end

function T.test_wanted_badge_and_wanted_only_sort()
    local J = setup()
    local m = { instances = {
        { name = "Zul'Farrak", bosses = { { name = "Ukorz", items = { { id = 9, owned = false }, { id = 10, owned = true } } } } },
        { name = "Deadmines", bosses = { { name = "VanCleef", items = { { id = 5, owned = false } } } } } } }
    local delta = function(id) return ({ [9] = 2, [5] = 8 })[id] end
    local g = J.Cards(INSTS, "dungeon", { model = m, delta = delta })
    local zf
    for _, c in ipairs(g) do if c.name == "Zul'Farrak" then zf = c end end
    assert(zf.wanted.have == 1 and zf.wanted.total == 2 and zf.wanted.gain == 2 and zf.wanted.bosses.ukorz.total == 2)
    g = J.Cards(INSTS, "dungeon", { model = m, delta = delta, wantedOnly = true })
    assert(#g == 2 and g[1].name == "The Deadmines" and g[2].name == "Zul'Farrak", "most EP first, no level headings")
    -- a wing takes only its own bosses' items from the plan's whole-instance zone
    local wing = { n = "Scarlet Monastery: Armory", b = { { n = "Herod", l = {} } } }
    local sm = { instances = { { name = "Scarlet Monastery", bosses = { { name = "Herod", items = { { id = 1 } } }, { name = "Whitemane", items = { { id = 2 } } } } } } }
    local w = J.WantedFor(wing, sm)
    assert(w.total == 1 and w.items[1])
end

function T.test_chain_from_guild_chains_or_prerequisites()
    local J = setup({ [1] = true })
    local d = { qchain = { [42] = { "ony", 2 } }, chains = { ony = { n = "Onyxia's Lair", s = { { q = 41, n = "One" }, { q = 42, n = "Two" }, { q = 43, n = "Three" } } } } }
    local c = J.Chain(d, {}, { id = 42, n = "Two" })
    assert(c.name == "Onyxia's Lair" and #c.steps == 3 and c.steps[2].cur and not c.steps[1].cur)
    c = J.Chain({}, INSTS[1], INSTS[1].q[2])
    assert(#c.steps == 2 and c.steps[1].n == "A" and c.steps[1].status == "done" and c.steps[2].cur)
    assert(J.Chain({}, INSTS[1], INSTS[1].q[1]) == nil, "no chain for a lone quest")
    assert(J.QuestInside(INSTS[2].q[1]) and not J.QuestInside(INSTS[1].q[1]))
end

function T.test_art_lookup_order()
    local J = setup()
    local ej = { EJ_GetNumTiers = function() return 1 end, EJ_SelectTier = function() end,
        EJ_GetInstanceByIndex = function(i, raid) if i == 1 and not raid then return 63, "Deadmines", "", 11, 22, 33, 44, 291 end end }
    -- the game's loading screen file id first (fake mapping), a wide one marked 16:9
    local art = { LOADSCREEN = { deadmines = 131833, ["hall of thanes"] = { 7963781, 1 }, ["scarlet monastery"] = 131852 } }
    local f, src, asp = J.Art("The Deadmines", ej, art)
    assert(f == 131833 and src == "screen" and math.abs(asp - 4 / 3) < 1e-9)
    f, src, asp = J.Art("Hall of Thanes", {}, art)
    assert(f == 7963781 and math.abs(asp - 16 / 9) < 1e-9)
    assert(J.Art("Scarlet Monastery: Armory", {}, art) == 131852, "wings use the instance's screen")
    assert(J.Art("The Deadmines", ej, {}) == 33, "then the EJ lore image")
    local lfg0 = nil
    local lfg = { GetLFGDungeonInfo = function(id) if id == 6 then return "Deadmines", 1, 0, 15, 25, 0, 0, 0, 0, 0, "DEADMINES", 1, 5 end end }
    local a
    a, src = J.Art("The Deadmines", lfg, {})
    assert(a == "Interface\\LFGFrame\\UI-LFG-BACKGROUND-DEADMINES" and src == "lfg")
    a, src = J.Art("Molten Core", {}, {})
    assert(src == "loading" and a:find("LoadScreenMoltenCore", 1, true))
    assert(J.Art("Hall of Thanes", {}, {}) == nil, "gradient fallback")
    local boom = { EJ_GetInstanceByIndex = function() error("x") end, GetLFGDungeonInfo = function() error("y") end }
    assert(J.Art("Hall of Thanes", boom, {}) == nil, "errors fall through")
    -- dungeon map: EJ map id -> art tiles
    ej.C_Map = { GetMapArtLayers = function() return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } } end,
        GetMapArtLayerTextures = function(id) return id == 291 and { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 } or {} end }
    local m = J.MapArt("The Deadmines", ej)
    assert(m and m.cols == 4 and m.rows == 3)
    assert(J.MapArt("Hall of Thanes", { C_Map = ej.C_Map }) == nil)
end
function T.test_crop_sizes_portraits_shipped_table()
    local J = setup()
    local a, b, c, d = J.Crop(4 / 3, 3.2) -- wide card, 4:3 screen: full width, the middle 42%
    assert(a == 0 and b == 1 and math.abs((d - c) - (4 / 3) / 3.2) < 1e-9 and math.abs(c + d - 1) < 1e-9)
    a, b, c, d = J.Crop(16 / 9, 1) -- square box: the middle of the width
    assert(c == 0 and d == 1 and math.abs((b - a) - 9 / 16) < 1e-9)
    local art = { RAID_SIZE = { ["molten core"] = 40 }, BOSS_DISPLAY = { ["edwin vancleef"] = 2029 } }
    assert(J.RaidSize("Molten Core", art) == 40 and J.RaidSize("Hyjal Summit", art) == 20)
    assert(J.BossDisplay("Edwin VanCleef", art) == 2029 and J.BossDisplay("Magmatus", art) == nil)
    -- the shipped table (JournalArt.lua): Forever's own instances and the BGs have a screen
    local ns = Mock.load("JournalArt", "Journal")
    for _, n in ipairs({ "Hall of Thanes", "The Stockade", "Krol'dok Stronghold", "Shaper's Terrace", "Dire Maul: East", "Warsong Gulch", "Darkspear Islands", "Onyxia's Lair" }) do
        assert(ns.Journal.Art(n, {}), n)
    end
end

function T.test_entrance_quest_points_and_track_target()
    local J = setup()
    local api = { CreateVector2D = function(x, y) return { x = x, y = y } end, C_Map = {
        GetMapPosFromWorldPos = function(c, v) if c == 0 and v.x == -231 then return 1421, { x = 0.45, y = 0.678 } end end,
        GetMapInfo = function(m) return m == 1421 and { name = "Silverpine Forest" } or nil end } }
    local e = J.Entrance({ n = "Shadowfang Keep", ent = { c = 0, x = -231, y = 1571.6 } }, api)
    assert(e.map == 1421 and math.abs(e.x - 45) < 1e-9 and math.abs(e.y - 67.8) < 1e-9 and e.zone == "Silverpine Forest" and e.text == "Shadowfang Keep entrance")
    assert(J.Entrance({ n = "X", ent = { 1429, 40, 50 } }).map == 1429, "the old { map, x, y } form")
    assert(J.Entrance({ n = "X" }, api) == nil and J.Entrance({ n = "X", ent = { c = 1, x = 0, y = 0 } }, api) == nil)
    -- quest start points need a map for the zone name (Way.MapByName)
    package.loaded = package.loaded
    local ns = _G.TorporSim
    ns.Way = { MapByName = function(z) return z == "Ironforge" and 1455 or nil end }
    local p = J.QuestPoint({ "Thom Filch", "Ironforge", 43.5, 52 }, "Heirlooms")
    assert(p.map == 1455 and p.x == 43.5 and p.zone == "Ironforge" and p.text == "Heirlooms")
    assert(J.QuestPoint({ "Ghost", "The Hall of Thanes" }) == nil and J.QuestPoint(nil) == nil)
    local inst = { n = "Hall of Thanes", q = { { id = 7, n = "A", s = { "Ghost", "Nowhere", 1, 2 } }, { id = 8, n = "B", s = { "Thom", "Ironforge", 43.5, 52 } } } }
    local t, q = J.TrackTarget(inst)
    assert(t.map == 1455 and q.id == 8, "first quest to pick up that has coordinates")
    assert(J.TrackTarget({ n = "X", q = { { id = 7, n = "A" } } }) == nil, "nothing: no location data")
end

function T.test_three_step_chain_from_the_journal()
    local J = setup({ [11] = true })
    local q = { id = 12, n = "Two", ch = { { id = 11, n = "One", lv = 20 }, { id = 12, n = "Two", lv = 21 }, { id = 13, n = "Three", lv = 22 } } }
    local c = J.Chain({}, { q = { q } }, q)
    assert(#c.steps == 3 and c.steps[1].status == "done" and c.steps[2].cur and not c.steps[3].cur and c.steps[3].lv == 22)
end
function T.test_raid_art_from_another_addon_only_when_loaded()
    local J = setup()
    local art = { OTHER_ADDON = { ["barrow deeps"] = { addon = "ForeverDungeonJournal", file = "Media\\BarrowDeepsHome" } } }
    local on = { C_AddOns = { IsAddOnLoaded = function(a) return a == "ForeverDungeonJournal" end } }
    local f, src = J.Art("The Barrow Deeps", on, art)
    assert(f == "Interface\\AddOns\\ForeverDungeonJournal\\Media\\BarrowDeepsHome" and src == "addon", tostring(f))
    local off = { C_AddOns = { IsAddOnLoaded = function() return false end } }
    assert(J.Art("The Barrow Deeps", off, art) == nil, "not installed: no path (gradient)")
end
function T.test_entrance_lands_on_the_zone_not_the_continent()
    local J = setup()
    -- Forever answers the world position on the continent (1415 Eastern Kingdoms); the zone under it is Westfall (1436)
    local api = { CreateVector2D = function(x, y) return { x = x, y = y } end, C_Map = {
        GetMapPosFromWorldPos = function(c, v, over)
            if over == 1436 then return 1436, { x = 0.425, y = 0.717 } end
            return 1415, { x = 0.407, y = 0.796 }
        end,
        GetMapInfoAtPosition = function(m, x, y) if m == 1415 then return { mapID = 1436, name = "Westfall" } end end,
        GetMapInfo = function(m) return ({ [1415] = { name = "Eastern Kingdoms" }, [1436] = { name = "Westfall" } })[m] end } }
    local e = J.Entrance({ n = "The Deadmines", ent = { c = 0, x = -11208, y = 1672 } }, api)
    assert(e.map == 1436 and e.zone == "Westfall" and math.abs(e.x - 42.5) < 1e-9 and math.abs(e.y - 71.7) < 1e-9, tostring(e.zone))
end
return T
