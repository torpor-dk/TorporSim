-- Armory.lua: the Gear tab's armory pages on a fake guild armory pack: item sets (tiers, class filter, owned counts, set-bonus lighting,
-- sources and Show), reputation (grouping, standing met), special quests (owned rewards, done steps), gear sets, paper-doll slot mapping.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local SETS = {
    { id = 2143, n = "The Earthfury", k = "raid", t = "Forever T1", arm = "Mail", lv = 0, i = { { id = 288863, it = 8 }, { id = 288868, it = 1 } },
        b = { { 2, "Totem radius +30 yd." }, { 3, "Healing Wave jumps." } } },
    { id = 207, n = "The Earthfury", k = "raid", t = "Tier 1", cls = { "SHAMAN" }, arm = "Mail", lv = 60,
        i = { { id = 16838, it = 8, src = "Molten Core - Lucifron" } } },
    { id = 201, n = "Arcanist Regalia", k = "raid", t = "Tier 1", cls = { "MAGE" }, arm = "Cloth", lv = 60, i = { { id = 16802, it = 6 } } },
    { id = 474, n = "Vindicator's Battlegear", k = "raid", t = "Other", cls = { "WARRIOR" }, lv = 60, i = { { id = 19951, it = 6 } } },
    { id = 187, n = "The Elements", k = "dungeon", t = "Dungeon 1", cls = { "SHAMAN" }, arm = "Mail", lv = 58, i = {
        { id = 12345, it = 1, src = "Scholomance - Darkmaster Gandling", inst = "Scholomance" },
        { id = 16673, it = 6, src = "Crafted: Leatherworking", prof = "Leatherworking" },
        { id = 16670, it = 8, src = "Quest: Boots (lvl 50)", pt = { zone = "Westfall", x = 1, y = 2 } },
        { id = 16671, it = 9 } },
        b = { { 2, "+200 Armor." }, { 4, "Chance on cast." }, { 6, "+8 All Resistances." } } },
}

local function setup(armory, over)
    Mock.reset(over)
    local ns = Mock.load("Armory")
    ns.GD = { Data = function() return armory and { armory = armory } or nil end, INSTALL = "Install TorporSim_Guild" }
    ns.OwnedItems = function() return { [12345] = true, [16673] = true, [288863] = true } end
    return ns
end

function T.test_sets_tiers_class_filter_owned_and_bonuses()
    local ns = setup({ sets = SETS })
    local A = ns.Armory
    eq(table.concat(A.Tiers(SETS, "raid"), ","), "Forever T1,Tier 1,Other", "tier order, Other last")
    eq(#A.FilterSets(SETS, "raid", "Tier 1", "SHAMAN"), 1, "class filter: the mage set is hidden")
    eq(#A.FilterSets(SETS, "raid", "Tier 1", nil), 2, "all classes")
    eq(#A.FilterSets(SETS, "raid", "Forever T1", "MAGE"), 1, "a set without classes shows for every class")
    eq(select(1, A.Owned(SETS[5], ns.OwnedItems())), 2); eq(select(2, A.Owned(SETS[5], ns.OwnedItems())), 4)
    -- set bonuses light up for the worn pieces (Mock gear: item 12345 worn in the head slot)
    local bon, w = A.Bonuses(SETS[5], A.Worn())
    eq(w, 1); eq(bon[1].on, false)
    bon, w = A.Bonuses(SETS[5], { [12345] = true, [16673] = true })
    eq(w, 2); eq(bon[1].on, true, "2 worn: (2) lit"); eq(bon[2].on, false, "(4) not yet")
    eq(A.Obtainable(SETS[1]), false); eq(A.Obtainable(SETS[5]), true)
end

function T.test_sets_model_preselects_own_class_and_draws_detail()
    local ns = setup({ sets = SETS })
    local A = ns.Armory
    local st = {}
    local m = A.SetsModel(st)
    eq(st.cls, "SHAMAN", "own class preselected"); eq(st.kind, "raid"); eq(st.tier, false, "every tier by default")
    eq(#m.chips, 5 + 1 + 9, "kinds, All, nine classes"); eq(#m.chips2, 4, "All tiers + three")
    eq(m.left[1].k, "sec"); eq(m.left[1].name, "Forever T1", "a heading per tier")
    eq(m.left[2].name, "The Earthfury"); eq(m.left[2].val, "1/2")
    st.tier = "Forever T1"; m = A.SetsModel(st)
    eq(m.left[1].name, "The Earthfury")
    assert(m.lines[2]:find("Source not known yet", 1, true), m.lines[2])
    eq(m.right[1].k, "sec"); eq(m.right[2].sub, "Feet · Source not known yet")
    -- dungeon tier: pieces with their slots, sources, Show buttons, wishlist stars; bonuses lit by the worn piece count
    st.kind, st.tier, st.sel = "dungeon", nil, nil
    m = A.SetsModel(st)
    eq(m.title, "The Elements")
    assert(m.lines[1]:find("requires level 58", 1, true) and m.lines[1]:find("Shaman", 1, true), m.lines[1])
    assert(m.lines[2]:find("Obtainable in WoW Forever", 1, true), m.lines[2])
    assert(m.lines[3]:find("2 / 4 owned · 1 worn", 1, true), m.lines[3])
    eq(m.right[2].sub, "Head · Scholomance · Darkmaster Gandling"); assert(m.right[2].val:find("worn", 1, true))
    assert(m.right[2].show and m.right[3].show and m.right[4].show, "journal, crafting, quest giver")
    eq(m.right[5].show, nil, "no source: no Show"); eq(m.right[5].sub, "Wrist · Source not known yet")
    eq(m.right[2].star, false)
    local opened
    ns.JournalView = { Open = function(n) opened = n end, ShowOnMap = function(pt) opened = pt.zone .. pt.x end }
    m.right[2].show(); eq(opened, "Scholomance")
    m.right[4].show(); eq(opened, "Westfall1")
    eq(m.right[6].name, "Set bonuses"); eq(m.right[7].color, ns.Theme.C.muted, "(2) needs two worn")
    -- class filter: All shows the other classes' sets too
    st.kind, st.tier = "raid", "Tier 1"
    eq(#A.SetsModel(st).left, 1)
    st.cls = false
    eq(#A.SetsModel(st).left, 2)
end

function T.test_install_message_without_guild_data()
    local ns = setup(nil)
    eq(ns.Armory.SetsModel({}).msg, "Install TorporSim_Guild")
end

function T.test_paperdoll_slot_mapping()
    local ns = setup({ sets = SETS })
    local A = ns.Armory
    eq(A.SlotName(1), "Head"); eq(A.SlotName(20), "Chest", "robe"); eq(A.SlotName(11), "Finger"); eq(A.SlotName(17), "Main Hand", "two-hander")
    eq(A.SlotName(14), "Off Hand", "shield"); eq(A.SlotName(16), "Back"); eq(A.SlotName(28), "Ranged", "relic"); eq(A.SlotName(99), "")
    eq(#A.INV[11], 2, "rings fit both finger slots"); eq(#A.INV[13], 2, "one-hand: main or off hand")
end

local REP = {
    { id = 0, n = "Tarnished Undermine Real", token = 226404, i = { { id = 5, n = "Real Cloak", st = 0, kind = "gear" } } },
    { id = 529, n = "Argent Dawn", i = { { id = 1, n = "Pattern: Argent Boots", st = 5, kind = "recipe" }, { id = 2, n = "Chromatic Mantle", st = 7, kind = "gear" },
        { id = 3, n = "Biscuit", st = 4, kind = "other" } }, v = { { n = "Quartermaster", zone = "Western Plaguelands", x = 42.8, y = 83.7 } } },
    { id = 609, n = "Cenarion Circle", i = { { id = 4, n = "Cenarion Belt", st = 4, kind = "gear" } } },
}
local function reps()
    local facs = { { "Alliance", true }, { "Stormwind", false, 6, 9000, 21000, 12000, 72 }, { "Other", true }, { "Argent Dawn", false, 6, 9000, 21000, 9500, 529 } }
    _G.GetNumFactions = function() return #facs end
    _G.GetFactionInfo = function(i) local f = facs[i]; return f[1], nil, f[3] or 4, f[4], f[5], f[6], false, false, f[2], false, false, false, false, f[7] end
    _G.GetItemCount = function(id) return id == 226404 and 37 or 0 end
end

function T.test_reputation_list_groups_tokens_headers_and_unmet()
    local ns = setup({ sets = SETS, rep = REP })
    reps()
    local A = ns.Armory
    local list = A.RepList(ns.Rep.All(), REP)
    local names = {}
    for _, e in ipairs(list) do names[#names + 1] = (e.k == "sec" and "#" or "") .. e.name end
    eq(table.concat(names, ","), "#Tokens,Tarnished Undermine Real,#Alliance,Stormwind,#Other,Argent Dawn,#Not met yet,Cenarion Circle")
    eq(list[6].f, REP[2], "matched by faction id"); eq(list[4].f, nil, "no rewards known")
    eq(#A.RepItems(REP[2], "gear"), 1); eq(#A.RepItems(REP[2], nil), 3)
    _G.GetNumFactions, _G.GetFactionInfo, _G.GetItemCount = nil, nil, nil
end

function T.test_reputation_detail_vendors_standing_groups_and_filter()
    local ns = setup({ sets = SETS, rep = REP })
    reps()
    local A = ns.Armory
    local st = {}
    local m = A.RepModel(st)
    eq(st.sel, "Tarnished Undermine Real", "first row preselected")
    eq(m.left[2].sub, "you have 37"); eq(m.left[2].val, "1 rewards")
    eq(m.lines[1], "You have 37 · 1 rewards")
    assert(m.right[1].val:find("reached", 1, true), "a token reward needs no standing")
    st.sel = "Argent Dawn"
    m = A.RepModel(st)
    assert(m.lines[1]:find("Honored", 1, true) and m.lines[1]:find("500 / 12000", 1, true), m.lines[1])
    eq(m.bar[1], 500)
    eq(m.right[1].name, "Vendors"); eq(m.right[2].sub, "Western Plaguelands 42.8, 83.7"); assert(m.right[2].show, "map button")
    local secs = {}
    for _, r in ipairs(m.right) do if r.k == "sec" then secs[#secs + 1] = r.name .. "=" .. tostring(r.val) end end
    eq(#secs, 4)
    assert(secs[2]:find("^Friendly=.*reached") and not secs[2]:find("Not"), secs[2])
    assert(secs[3]:find("^Honored=.*reached") and not secs[3]:find("Not"), "Honored now: reached")
    assert(secs[4]:find("^Exalted=.*Not reached yet"), secs[4])
    -- Recipes filter: only the pattern
    st.kind = "recipe"
    m = A.RepModel(st)
    local items = 0
    for _, r in ipairs(m.right) do if r.itemId then items = items + 1; eq(r.itemId, 1) end end
    eq(items, 1); eq(m.chips[3][2], true, "Recipes chip on")
    st.sel, st.kind = "Cenarion Circle", nil
    m = A.RepModel(st)
    assert(m.lines[1]:find("Not met yet", 1, true)); assert(m.right[1].val:find("Not reached yet", 1, true))
    _G.GetNumFactions, _G.GetFactionInfo, _G.GetItemCount = nil, nil, nil
end

local QUESTS = { { r = { 211527, 216619 }, lv = 14, s = { { q = 79008, n = "... and that note you found", who = "Burned-Out Remains", zone = "Westfall", x = 37.4, y = 50.7 },
    { q = 79192, n = "Stepping Stones", zone = "The Barrens" } } } }

function T.test_special_quests_steps_done_rewards_owned_and_more_to_come()
    local ns = setup({ sets = SETS, quests = QUESTS })
    ns.OwnedItems = function() return { [216619] = true } end
    _G.IsQuestFlaggedCompleted = function(q) return q == 79008 end
    _G.GetItemInfo = function(id) return id == 211527 and "Cozy Sleeping Bag" or nil end
    local m = ns.Armory.QuestsModel({})
    eq(m.left[1].name, "Cozy Sleeping Bag"); assert(m.left[1].val:find("Done", 1, true), "a reward owned: the chain is done"); eq(m.left[1].check, true)
    eq(m.left[#m.left].name, "More to come"); eq(m.left[#m.left].k, "sec")
    eq(m.lines[2], "2 / 2 steps done"); eq(m.bar[1], 2)
    ns.OwnedItems = function() return {} end
    m = ns.Armory.QuestsModel({})
    eq(m.lines[2], "1 / 2 steps done"); eq(m.bar[1], 1)
    eq(m.right[1].name, "Rewards"); eq(m.right[2].itemId, 211527); assert(m.right[3].val:find("owned", 1, true))
    eq(m.right[4].name, "Steps")
    eq(m.right[5].name, "1. ... and that note you found"); eq(m.right[5].sub, "Burned-Out Remains · Westfall 37.4, 50.7")
    assert(m.right[5].val:find("Done", 1, true) and m.right[5].show, "done, with a map button")
    eq(m.right[6].val, ""); eq(m.right[6].show, nil, "no coordinates: no map button")
    -- no chains: only "More to come"
    ns = setup({ sets = SETS, quests = {} })
    m = ns.Armory.QuestsModel({})
    eq(#m.left, 1); assert(m.empty:find("more to come", 1, true))
    _G.IsQuestFlaggedCompleted, _G.GetItemInfo = nil, nil
end

function T.test_class_quest_milestones_by_class_and_race()
    local Q = { QUESTS[1],
        { r = {}, n = "Racial spell (level 10)", icon = "Spell_Holy_HolyProtection", lv = 10, cls = { "PRIEST" },
            s = { { q = 5, n = "Human step", rm = 1, zone = "Stormwind City", x = 1, y = 2 }, { q = 6, n = "Elf step", rm = 8, zone = "Darnassus", x = 3, y = 4 },
                { q = 7, n = "Everyone", zone = "Ironforge", x = 5, y = 6 } } },
        { r = {}, n = "Summon Felsteed", lv = 40, cls = { "WARLOCK" }, s = { { q = 8, n = "W" } } } }
    local ns = setup({ sets = SETS, quests = Q })
    local A = ns.Armory
    local c = A.Chains(Q, "PRIEST", 4) -- night elf priest
    eq(#c, 2, "the special chain + the priest milestone, not the warlock one")
    eq(#c[2].s, 2); eq(c[2].s[1].n, "Elf step"); eq(c[2].s[2].n, "Everyone")
    eq(#A.Chains(Q, "PRIEST", 1)[2].s, 2, "human: the human step + everyone's")
    _G.UnitClass = function() return "Priest", "PRIEST" end
    _G.UnitRace = function() return "Human", "Human", 1 end
    local m = A.QuestsModel({ sel = 2 })
    eq(m.title, "Racial spell (level 10)"); eq(m.left[2].icon, "Interface\\Icons\\Spell_Holy_HolyProtection")
    eq(m.right[1].name, "Steps", "no rewards section for a milestone"); eq(m.right[2].name, "1. Human step")
    _G.UnitClass, _G.UnitRace = nil, nil
end

-- the class filter: square 22 px icons from the class sheet, the cell's edge cut off, the class colour on the chosen one, the name as tooltip
function T.test_class_icon_chips_size_crop_and_colour()
    local ns = setup({ sets = SETS })
    for _, f in ipairs({ "Panels", "ArmoryView" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    local m = ns.Armory.SetsModel({})
    local sham
    for _, c in ipairs(m.chips) do if c[4] == "Shaman" then sham = c end end
    assert(sham and sham.icon:find("Icons%-Classes"), "class sheet")
    eq(sham[2], true, "own class on"); eq(sham.color.hex, ns.Theme.ClassColor("SHAMAN").hex)
    local w = 0.25 * 0.07
    assert(math.abs(sham.tc[1] - (0.25 + w)) < 1e-9 and math.abs(sham.tc[2] - (0.5 - w)) < 1e-9, "7 % cut off each side")
    -- drawn: a 26 px button with a 22 px icon
    local made = {}
    local function fr() local f = { pts = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetSize" then return function(x, a, b) x.w, x.h = a, b end end
            if k == "CreateTexture" or k == "CreateFontString" then return function() local t = fr(); made[#made + 1] = t; return t end end
            return function(x) return x end end }) end
    _G.CreateFrame = function() return fr() end
    local pane = fr()
    local v = ns.ArmoryView.Split(pane, ns.Armory.SetsModel, { chips = 2 })
    v:Refresh()
    local b
    for _, x in ipairs(v.c1.btns) do if x.tip == "Shaman" then b = x end end
    eq(b.w, 26); eq(b.h, 26)
    local ic22 = false
    for _, t in ipairs(made) do if t.w == 22 and t.h == 22 then ic22 = true end end
    assert(ic22, "22 px icon")
    _G.CreateFrame = nil
end

-- an uncached item: the icon from GetItemIconByID (or the pack's file id), the row redraws once when the item loads
function T.test_uncached_item_icon_and_redraw_on_load()
    local ns = setup({ sets = SETS })
    assert(loadfile(Mock.addon_dir .. "/ArmoryView.lua"))("TorporSim", ns)
    local AV = ns.ArmoryView
    _G.GetItemInfo = function() return nil end
    _G.C_Item = { GetItemIconByID = function(id) return id == 16837 and 132587 or nil end, RequestLoadItemDataByID = function() end }
    local name, q, tex = AV.ItemInfo(16837)
    eq(name, nil); eq(tex, 132587, "icon without the cache")
    eq(select(3, AV.ItemInfo(16838, 132503)), 132503, "the pack's icon when the client has none")
    local n = 0
    AV.cur = { Refresh = function() n = n + 1 end }
    _G.C_Timer = nil
    eq(AV.OnItemLoaded(16837), true); eq(n, 1, "redrawn")
    eq(AV.OnItemLoaded(16837), false, "once"); eq(AV.OnItemLoaded(999), false, "not ours")
    AV.cur, _G.GetItemInfo, _G.C_Item = nil, nil, nil
end

-- release review 2026-12-11: an item the client cannot load (ITEM_DATA_LOAD_RESULT id, false) never redraws, is asked at most 3 times,
-- and a hidden page is not redrawn (no request -> fail -> redraw -> request loop)
function T.test_unloadable_item_is_not_asked_forever()
    local ns = setup({ sets = SETS })
    assert(loadfile(Mock.addon_dir .. "/ArmoryView.lua"))("TorporSim", ns)
    local AV = ns.ArmoryView
    _G.GetItemInfo = function() return nil end
    local asks = 0
    _G.C_Item = { RequestLoadItemDataByID = function() asks = asks + 1 end }
    _G.C_Timer = nil
    local n = 0
    AV.cur = { Refresh = function() n = n + 1 end, IsVisible = function() return true end }
    for _ = 1, 10 do AV.ItemInfo(55555); AV.OnItemLoaded(55555, false) end
    eq(n, 0, "a failed load redraws nothing")
    assert(asks <= 3, "asked " .. asks .. " times")
    AV.ItemInfo(55556)
    AV.cur.IsVisible = function() return false end
    eq(AV.OnItemLoaded(55556, true), true); eq(n, 0, "a hidden page is not redrawn")
    AV.cur, _G.GetItemInfo, _G.C_Item = nil, nil, nil
end

-- sources: a Molten Core drop shows instance, boss and drop %, the set header names the instance
function T.test_molten_core_source_text_and_set_source()
    local ns = setup({ sets = SETS })
    local A = ns.Armory
    local p = { id = 16837, src = "Molten Core - Lucifron", drop = 10.58, inst = "Molten Core" }
    eq(A.SourceText(p), "Molten Core · Lucifron · 10.6%")
    eq(A.SourceText({ id = 1 }), "Source not known yet")
    eq(A.SetSource({ i = { p, { id = 2, src = "Molten Core - Garr", inst = "Molten Core" }, { id = 3 } } }), "Molten Core")
    eq(A.SetSource({ i = { p, { id = 2, src = "Onyxia's Lair - Onyxia", inst = "Onyxia's Lair" } } }), nil)
    local tried = {}
    _G.DressUpItemLink = function(l) tried[#tried + 1] = l end
    eq(A.TryOn({ i = { p, { id = 16838 } } }), 2); eq(tried[2], "item:16838")
    _G.DressUpItemLink = nil
end

local MOUNT_REP = { { id = 69, n = "Darnassus", race = "NightElf", i = {
        { id = 8629, n = "Reins of the Striped Nightsaber", st = 0, kind = "mount", price = 200000, lv = 40 },
        { id = 18902, n = "Reins of the Swift Stormsaber", st = 0, kind = "mount", price = 2000000, lv = 60 },
        { id = 5, n = "Darnassian Bleu", st = 4, kind = "other" } },
    v = { { n = "Lelanai", zone = "Darnassus", x = 38.3, y = 15.4 } } } }
local function mountClient(race, st)
    local facs = { { "Alliance", true }, { "Darnassus", false, st, 0, 1000, 500, 69 } }
    _G.GetNumFactions = function() return #facs end
    _G.GetFactionInfo = function(i) local f = facs[i]; return f[1], nil, f[3] or 4, f[4], f[5], f[6], false, false, f[2], false, false, false, false, f[7] end
    _G.UnitRace = function() return race, race end
    _G.UnitLevel = function() return 45 end
    _G.GetMoney = function() return 500000 end
end
local function clearClient() _G.GetNumFactions, _G.GetFactionInfo, _G.UnitRace, _G.UnitLevel, _G.GetMoney = nil, nil, nil, nil, nil end

function T.test_darnassus_lists_nightsaber_mounts_with_the_mounts_filter()
    local ns = setup({ sets = SETS, rep = MOUNT_REP })
    mountClient("NightElf", 5)
    local st = { sel = "Darnassus", kind = "mount" }
    local m = ns.Armory.RepModel(st)
    local chip
    for _, c in ipairs(m.chips) do if c[1] == "Mounts" then chip = c end end
    assert(chip and chip[2], "Mounts chip on")
    local mounts = {}
    for _, r in ipairs(m.right) do if r.itemId then mounts[#mounts + 1] = r end end
    eq(#mounts, 2, "only mounts"); eq(mounts[1].itemId, 8629)
    assert(mounts[1].sub:find("Can buy now", 1, true), mounts[1].sub)
    assert(mounts[2].sub:find("Can buy at level 60", 1, true), mounts[2].sub)
    assert(mounts[1].show, "preview")
    eq(m.right[1].name, "Vendors"); eq(m.right[2].name, "Lelanai"); assert(m.right[2].show, "vendor on the map")
    clearClient()
end

function T.test_racial_mount_needs_exalted_for_another_race()
    local ns = setup({ sets = SETS, rep = MOUNT_REP })
    local A = ns.Armory
    local f, it = MOUNT_REP[1], MOUNT_REP[1].i[1]
    eq((A.MountStatus(it, f, { st = 6 }, "Human", 45, 500000)), "Can buy: Exalted needed")
    eq((A.MountStatus(it, f, { st = 8 }, "Human", 45, 500000)), "Can buy now", "Exalted: any race")
    eq((A.MountStatus(it, f, nil, "NightElf", 45, 100)), "Can buy: not enough gold")
    eq(A.NeedSt(it, f, "Human"), 7); eq(A.NeedSt(it, f, "NightElf"), 0)
    -- grouped under Exalted, not reached, for a human at Revered
    mountClient("Human", 7)
    local m = A.RepModel({ sel = "Darnassus", kind = "mount" })
    eq(m.right[3].name, "Exalted"); assert(m.right[3].val:find("Not reached yet", 1, true))
    clearClient()
end

function T.test_john_riding_goal_links_to_the_mounts()
    local ns = setup({ sets = SETS, rep = MOUNT_REP })
    local opened
    ns.UI = { Open = function(k) opened = k end }
    _G.UnitRace = function() return "Night Elf", "NightElf" end
    assert(loadfile(Mock.addon_dir .. "/Butler.lua"))("TorporSim", ns)
    local link = ns.Butler.MountLink()
    eq(link[1], "Mounts"); link[2]()
    eq(opened, "rep"); eq(ns.Armory.repState.sel, "Darnassus"); eq(ns.Armory.repState.kind, "mount")
    _G.UnitRace = function() return "Draenei", "Draenei" end
    eq(ns.Butler.MountLink()[1], "Mounts (Exalted)", "no city mount for this race")
    _G.UnitRace = nil
end

-- a dwarf shaman who did all four totem chains: owned totems complete every chain; a done later step marks the earlier ones
function T.test_totem_chains_done_by_owned_totem_or_later_step()
    Mock.reset()
    local ns = Mock.load("Panels", "ArmoryView", "Armory")
    local A = ns.Armory
    local chains = {
        { n = "Earth Totem", r = { 5175 }, s = { { q = 94373 }, { q = 94374 }, { q = 94375 } } },
        { n = "Fire Totem", r = { 5176 }, s = { { q = 94465 }, { q = 94466 }, { q = 94467 }, { q = 94468 } } },
        { n = "Water Totem", r = { 5177 }, s = { { q = 1 }, { q = 2 } } },
        { n = "Air Totem", r = { 5178 }, s = { { q = 3 } } },
    }
    local doneQ = {}
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return doneQ[q] or false end }
    local own = { [5175] = 1, [5176] = 1, [5177] = 1, [5178] = 1 }
    for _, c in ipairs(chains) do local d, n = A.ChainDone(c, own); eq(n, #c.s, c.n .. " complete"); eq(d[#c.s], true) end
    doneQ[94375] = true -- only the last Earth step is flagged (the log forgot the rest)
    local d, n = A.ChainDone(chains[1], {})
    eq(n, 3); eq(d[1], true); eq(d[2], true)
    doneQ = { [94466] = true }
    d, n = A.ChainDone(chains[2], {})
    eq(n, 2); eq(d[1], true); eq(d[3], nil)
    _G.C_QuestLog = nil
end

-- Pix Xizzix: costs in Tarnished Undermine Reals (AtlasLoot, the vendor's own price wins), EP per token order, wishlist total
function T.test_token_rewards_priced_sorted_and_learned_at_the_vendor()
    Mock.reset()
    local ns = Mock.load("Panels", "ArmoryView", "Armory")
    local A = ns.Armory
    local f = { n = "Tarnished Undermine Real", token = 226404, i = { { id = 1, n = "Cloak", c = 75 }, { id = 2, n = "Belt", c = 100 }, { id = 3, n = "Relic" } } }
    ns.Armory.Data = function() return { rep = { f } } end
    _G.TorporSimDB = {}
    local ep = { [1] = 3, [2] = 8 }
    local rows, wish = A.TokenRows(f, 0, function(id) return ep[id], 15 end, function(id) return id ~= 3 end)
    eq(rows[1].it.id, 2, "8 EP / 100 beats 3 EP / 75"); eq(rows[2].it.id, 1); eq(rows[3].it.id, 3, "unknown cost last")
    eq(rows[3].cost, nil); eq(wish, 175, "wishlist total")
    local api = { GetMerchantNumItems = function() return 1 end, GetMerchantItemLink = function() return "|Hitem:1:|h[Cloak]|h" end,
        GetMerchantItemInfo = function() return "Cloak", nil, 5000 end, GetMerchantItemCostInfo = function() return 1 end,
        GetMerchantItemCostItem = function() return nil, 60, "|Hitem:226404:|h[Tarnished Undermine Real]|h" end }
    eq(A.ReadTokenVendor(api), 1)
    local n, g, learned = A.TokenCost(f.i[1], 226404)
    eq(n, 60); eq(g, 5000); eq(learned, true)
    _G.TorporSimDB = nil
end

return T
