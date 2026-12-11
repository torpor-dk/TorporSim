-- JournalView.lua smoke: the Dungeons & Raids page draws the card grid, a card opens the detail (checklist, Bosses, Quests with a chain),
-- Raids and PvP draw, search falls back to the item list, the Drop list jump opens a detail. Frames are a permissive mock.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local texts, buttons
local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn; if n == "OnClick" then buttons[#buttons + 1] = s end end end
        if k == "HookScript" then return function(s, n, fn) s.scripts[n] = s.scripts[n] or fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() local x = newFrame(); texts[#texts + 1] = x; return x end end
        if k == "GetChecked" then return function() return false end end
        if k == "GetWidth" then return function() return 560 end end
        if k == "GetHeight" or k == "GetStringHeight" or k == "GetStringWidth" or k == "GetFrameLevel" or k == "GetVerticalScroll" then return function() return 12 end end
        if k == "ScrollBar" then return nil end
        return function(s) return s end
    end })
end
local function shownText()
    local t = {}
    for _, f in ipairs(texts) do if f.text ~= "" then t[#t + 1] = tostring(f.text) end end
    for _, b in ipairs(buttons) do if b.text ~= "" then t[#t + 1] = tostring(b.text) end end
    return table.concat(t, "\n")
end
local function setup(data)
    Mock.reset({ level = 16 })
    texts, buttons = {}, {}
    _G.TorporSimGuildData = nil
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.GameTooltip = newFrame(), nil, {}, {}, nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitLevel = function() return 16 end
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function(id) return "Item" .. id end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return q == 100 end, GetLogIndexForQuestID = function() return nil end }
    _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function()
        _G.TorporSimGuildData = data or { meta = { build = "x", ver = 1 }, inst = {
            { n = "Hall of Thanes", lv = "13-20", loc = "Ironforge", d = "d", b = { { n = "Magmatus", lv = 16, l = { { id = 1, n = "Girdle", s = "Waist", p = 12 } } } },
              q = { { id = 100, n = "First", lv = 15, npc = "Ghost", z = "Ironforge", o = "Do it" }, { id = 101, n = "Second", npc = "Ghost, inside", pre = { 100 } } } } },
            ri = { ["Onyxia's Lair"] = { raid = 1, b = { "Lucifron" } } }, qgist = { [101] = "A note" } }
        return true end }
    local errs = {}
    _G.geterrorhandler = function() return function(e) errs[#errs + 1] = e end end
    local ns = Mock.load("Diagnostics", "Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Settings", "GuildData", "Attune", "Way", "Journal", "JournalView", "GuildTabs")
    return ns, errs
end
local function click(label)
    for i = #buttons, 1, -1 do local b = buttons[i]; if b.text == label and b.scripts.OnClick then b.scripts.OnClick(b); return true end end
    error("no button " .. label)
end

function T.test_grid_detail_raids_pvp_and_jump()
    local ns, errs = setup()
    ns.UI.Open("gdungeons")
    local s = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(s:find("Hall of Thanes", 1, true) and s:find("1 / 2", 1, true) and s:find("13-20", 1, true) and s:find("Levels 10-19", 1, true)
        and s:find("1 dungeon", 1, true) and s:find("Bosses, loot, quests and keys of every dungeon", 1, true) and s:find("NEW", 1, true), s) -- the table (owner 2026-12-09)
    -- open the card: checklist, bosses with loot
    ns.GD.state.jv.open = "Hall of Thanes"; ns.JournalView.Refresh(true)
    s = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(s:find("Checklist before you enter Hall of Thanes", 1, true) and s:find("Can drop 1 items", 1, true) and s:find("Item1", 1, true), s)
    -- quests tab with the chain expanded
    ns.GD.state.jv.tab = "quests"; ns.GD.state.jv.chains[101] = true; ns.GD.state.jv.quest = 2; ns.JournalView.Refresh()
    s = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(s:find("Quests  |  1/2", 1, true) and s:find("1. |TInterface\\RaidFrame\\ReadyCheck-Ready:12|t First", 1, true) and s:find("2. Second", 1, true) and s:find("A note", 1, true), s)
    -- the chain icon: hover says "Required quests", a click collapses the chain, a second click opens it again
    local function chainSpec() for _, b in ipairs(buttons) do local sp = rawget(b, "spec"); if sp and sp.btnClick and sp.shown ~= false and b.shown then return sp end end end
    local sp = chainSpec()
    assert(sp and sp.btnTip[1] == "Required quests")
    sp.btnClick()
    assert(not ns.GD.state.jv.chains[101], "collapsed")
    chainSpec().btnClick()
    assert(ns.GD.state.jv.chains[101], "expanded again")
    -- Track without coordinates: the button says so
    local track
    for _, b in ipairs(buttons) do if b.text == "Track" and b.shown then track = b end end
    assert(track and rawget(track, "tip"):find("No location data", 1, true), tostring(track and rawget(track, "tip")))
    -- raids and pvp
    ns.GD.state.jv.open = nil; ns.GD.state.jv.kind = "raid"; ns.JournalView.Refresh(true)
    assert(shownText():find("Onyxia's Lair", 1, true) and shownText():find("40 Players", 1, true) and shownText():find("Attunement", 1, true))
    ns.GD.state.jv.open = "Onyxia's Lair"; ns.JournalView.Refresh(true)
    -- before WoW: Forever's raids open: a countdown, after it the weekly reset
    local closed = select(2, ns.JournalView.RaidOpen())
    assert(shownText():find(closed and "Raids open in %d+d %d%dh %d%dm" or "Raid reset in"), shownText())
    local realTime = _G.time
    _G.time = function() return ns.Journal.RAID_OPEN + 60 end
    ns.JournalView.Refresh(true)
    assert(shownText():find("Raid reset in", 1, true) and not shownText():find("Raids open", 1, true))
    _G.time = function() return ns.Journal.RAID_OPEN - 86400 - 13 * 60 end
    assert(ns.JournalView.RaidClock():find("Raids open in 1d 00h 13m", 1, true), ns.JournalView.RaidClock())
    _G.time = realTime
    ns.GD.state.jv.open = nil; ns.GD.state.jv.kind = "pvp"; ns.JournalView.Refresh(true)
    assert(shownText():find("Warsong Gulch", 1, true))
    ns.GD.state.jv.open = "Arathi Basin"; ns.JournalView.Refresh(true)
    assert(shownText():find("Level bracket: 20-60", 1, true))
    assert(#errs == 0, tostring(errs[1]))
    -- an item search with no dungeon of that name: the overlay steps aside for the old item list
    ns.GD.state.jv.open = nil; ns.GD.state.jv.kind = "dungeon"; ns.GD.state.jf.q = "girdle"
    assert(not ns.JournalView.Covering())
    ns.GD.state.jf.q = "thanes"
    assert(ns.JournalView.Covering())
    -- the Drop list's jump
    ns.JournalView.Open("Hall of Thanes")
    assert(ns.GD.state.jv.open == "Hall of Thanes" and ns.GD.state.jf.q == "")
    assert(#errs == 0, tostring(errs[1]))
    assert(not (TorporSimDB.errors and TorporSimDB.errors[1]), TorporSimDB.errors and TorporSimDB.errors[1] and TorporSimDB.errors[1].msg)
    _G.geterrorhandler, _G.CreateFrame = nil, nil
end
-- owner 2026-12-08: chain steps open their own detail; no bogus (-1, -1) and no second "Starts at" line; Show on Map opens the world map;
-- "Needs first" names the quests and folds a long list into the chain; other classes' quests hidden by default; attunement chips + steps;
-- Forever raids only; PvP Call to Arms badge; recipes in their own area
function T.test_owner_round_chain_steps_map_classes_attune_pvp_recipes()
    local D = { meta = { build = "x", ver = 1 }, inst = {
        { n = "Blackfathom Deeps", lv = "24-32", b = { { n = "Lady Sarevess", l = { { id = 1, n = "Sword", p = 12.4 }, { id = 2, n = "Pattern: Gloves" }, { id = 3, n = "Plans: Mail" } } } },
          q = { { id = 1806, n = "The Test of Righteousness", cls = { "PALADIN" }, pre = { 1649, 1650, 1651, 1652, 1653, 1654 } },
                { id = 200, n = "Knowledge in the Deeps", s = { "Gerrig", "Dun Morogh", 52.5, 36.9 }, npc = "Gerrig, Ironforge", pre = { 199 }, pn = { "Gerrig's Request" },
                  ch = { { id = 199, n = "Gerrig's Request", o = "Talk to Gerrig", s = { "Celebras the Redeemed", "Maraudon", -1, -1 } }, { id = 200, n = "Knowledge in the Deeps" } } },
                { id = 300, n = "Long Chain", pre = { 1, 2, 3, 4, 5 }, ch = { { id = 1, n = "A" }, { id = 300, n = "Long Chain" } } } } } },
        ri = { ["Molten Core"] = { raid = 1, b = { "Lucifron" } } },
        pvp = { rep = { ["Arathi Basin"] = { A = { f = "The League of Arathor", i = { { id = 31, n = "Talisman of Arathor", st = 4, slot = "Trinket", lv = 30 }, { id = 32, n = "Highlander's Epaulets", st = 7, cls = { "SHAMAN", "HUNTER" }, arm = "Mail" } } },
            H = { f = "The Defilers", i = {} } } },
            rank = { { id = 41, n = "Sergeant's Cape", r = 3, gold = 44154, slot = "Back" }, { id = 42, n = "Grand Marshal's Longsword", r = 14, side = "A" },
                { id = 43, n = "Knight-Captain's Silk Tunic", r = 8, side = "A", cls = { "MAGE" }, arm = "Cloth" } },
            season = { { id = 51, n = "Premier Beasthide Gloves", q = 3, g = "Sets" } } } }
    local ns, errs = setup(D)
    local maps, opened = {}, {}
    ns.Way.MapByName = function(z) return z == "Dun Morogh" and 1426 or nil end
    local pinned
    ns.Way.Set = function(l) pinned = l[1]; return true end
    _G.WorldMapFrame = { IsShown = function() return false end, Show = function() opened.show = true end, SetMapID = function(_, m) opened.map = m end }
    ns.UI.Open("gdungeons")
    local s = ns.GD.state.jv
    s.open, s.tab = "Blackfathom Deeps", "quests"; ns.JournalView.Refresh(true)
    local t = shownText()
    assert(not t:find("Test of Righteousness", 1, true) and t:find("Show other classes (1)", 1, true), "paladin quest hidden for a shaman")
    -- chain step click: the step's own detail, highlighted, no (-1, -1), one Starts at line
    s.quest, s.chains[200] = 1, true; ns.JournalView.Refresh()
    local step
    for _, b in ipairs(buttons) do local sp = rawget(b, "spec"); if sp and b.shown and sp.text and sp.text:find("1. Gerrig's Request", 1, true) then step = b end end
    assert(step, shownText())
    step.scripts.OnClick(step)
    t = shownText()
    assert(s.step == 199 and t:find("Talk to Gerrig", 1, true) and t:find("Celebras the Redeemed, Maraudon", 1, true) and not t:find("-1.0", 1, true), t)
    assert(rawget(step, "spec").sel, "the selected step is highlighted")
    -- back to the quest: start point once, Show on Map pins and opens the map at Dun Morogh; Needs first by name
    s.step = nil; ns.JournalView.Refresh()
    t = shownText()
    assert(t:find("Gerrig, Dun Morogh (52.5, 36.9)", 1, true) and not t:find("Gerrig, Ironforge", 1, true) and t:find("Gerrig's Request (not done)", 1, true), t)
    click("Show on Map")
    assert(pinned and pinned.map == 1426 and opened.show and opened.map == 1426, "pin + map open")
    -- a long prerequisite list folds into the chain
    s.quest = 2; ns.JournalView.Refresh()
    t = shownText()
    assert(t:find("5 earlier steps of the chain", 1, true) and not t:find("quest 3", 1, true), t)
    click("Show chain"); assert(s.chains[300])
    -- other classes on
    click("Show other classes (1)")
    assert(shownText():find("The Test of Righteousness", 1, true) and shownText():find("Paladin only", 1, true))
    -- recipes: their own area with profession headings, drop % on the gear
    ns.GD.state.jf.allClasses = nil
    s.tab, s.boss = "bosses", 1; ns.JournalView.Refresh()
    t = shownText()
    assert(t:find("Recipes (2)", 1, true) and t:find("Tailoring", 1, true) and t:find("Blacksmithing", 1, true) and t:find("12.4%", 1, true) and t:find("Not your profession", 1, true), t)
    -- raids: Forever's three, attunement chip and steps
    s.open, s.kind = nil, "raid"; ns.JournalView.Refresh(true)
    t = shownText()
    assert(t:find("The Barrow Deeps", 1, true) and t:find("Hyjal Summit", 1, true) and not t:find("Molten Core", 1, true) and t:find("20 Players", 1, true), t)
    s.open = "Onyxia's Lair"; ns.JournalView.Refresh(true)
    t = shownText()
    assert(t:find("Attunement: Onyxia's Lair  0/16", 1, true) and t:find("show steps", 1, true), t)
    for _, b in ipairs(buttons) do local sp = rawget(b, "spec"); if sp and b.shown and sp.text == "Attunement: Onyxia's Lair  0/16" then b.scripts.OnClick(b) end end
    t = shownText()
    assert(s.attune and t:find("1. Dragonkin Menace", 1, true) and t:find("Your next step", 1, true) and t:find("Helendis Riverhorn", 1, true), t)
    -- pvp: Alterac Valley and the Call to Arms badge from the game calendar
    local n = (_G.time or os.time)()
    TorporSimDB.calendar = { { title = "Call to Arms: Darkspear Islands", start = n - 60, ["end"] = n + 86400, desc = "Battlegrounds award 25% more honor" },
        { title = "Call to Arms: Arathi Basin", start = n + 7 * 86400, ["end"] = n + 9 * 86400 } }
    s.open, s.kind = nil, "pvp"; ns.JournalView.Refresh(true)
    t = shownText()
    assert(t:find("Alterac Valley", 1, true) and t:find("40v40", 1, true) and t:find("Call to Arms +25% honor", 1, true) and t:find("CtA from", 1, true) and t:find("15v15  LV 30-60", 1, true), t)
    -- PvP reputation rewards (Friendly met, Exalted not) and Honor & Ranks gear by rank
    _G.GetNumFactions = function() return 1 end
    _G.GetFactionInfo = function() return "The League of Arathor", "", 5, 3000, 9000, 4000 end
    s.open = "Arathi Basin"; ns.JournalView.Refresh(true)
    t = shownText()
    -- squares by class: the shaman's own class first, then Everyone; standing sub-headings inside
    assert(t:find("Reputation rewards - The League of Arathor", 1, true) and t:find("- Shaman (1)", 1, true) and t:find("- Everyone (1)", 1, true)
        and t:find("Friendly (1)", 1, true) and t:find("Exalted (1)", 1, true) and t:find("can buy now", 1, true) and t:find("not yet", 1, true)
        and t:find("Visit the The League of Arathor quartermaster once to fill in the costs.", 1, true), t)
    assert(t:find("Shaman (1)", 1, true) < t:find("Everyone (1)", 1, true), "your class first")
    _G.UnitPVPRank = function() return 7 end -- rank 3
    s.open = nil; ns.JournalView.Refresh(true)
    s.open = "honor"; ns.JournalView.Refresh(true)
    t = shownText()
    assert(t:find("Forever Season gear: no rank needed (1)", 1, true) and t:find("Rank 3: Sergeant (1)", 1, true) and t:find("Rank 14: Grand Marshal (1)", 1, true)
        and t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):find("4g 41s", 1, true) and t:find("+ Other classes (1)", 1, true) and not t:find("Item43", 1, true), t)
    s.pvpOpen.others, s.pvpOpen.cMAGE = true, true; ns.JournalView.Refresh()
    assert(shownText():find("Mage (1)", 1, true) and shownText():find("Item43", 1, true), "other classes open on a click")
    _G.UnitPVPRank, _G.GetNumFactions, _G.GetFactionInfo = nil, nil, nil
    assert(#errs == 0, tostring(errs[1]) .. tostring(TorporSimDB.errors and TorporSimDB.errors[1] and TorporSimDB.errors[1].stack))
    _G.WorldMapFrame, _G.geterrorhandler, _G.CreateFrame = nil, nil, nil
end
-- UI harness 2026-12-11: History drew a run's fight replays only when the run also had loot rolls
function T.test_history_draws_fight_replay_without_rolls()
    local ns, errs = setup()
    local drawn = 0
    ns.FightReplay = { Draw = function(_, _, y) drawn = drawn + 1; return y end }
    ns.History = { Runs = function() return { { r = { id = "36-1", title = "Hall of Thanes", when = 1, dur = 600, bosses = 1, total = 1, inst = 36 }, h = { loot = {}, rolls = {} } } } end,
        Aggregate = function() return { n = 1 } end, Delete = function() end }
    ns.UI.Open("gdungeons"); ns.GD.state.jv.kind = "history"; ns.JournalView.Refresh(true)
    assert(#errs == 0, tostring(errs[1]))
    assert(drawn >= 1, "fight replays drawn for a run without rolls")
end

return T
