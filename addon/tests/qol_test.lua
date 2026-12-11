-- addon 4.4: quest reward picker (Overlay), re-export nudge (Chars), end-of-run card (Tracker).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local frames
local function newFrame()
    local f = { text = "", shown = false, scripts = {}, evset = {}, hooks = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "HookScript" then return function(s, n, fn) s.hooks[n] = fn end end
        if k == "RegisterEvent" then return function(s, e) s.evset[e] = true end end
        if k == "UnregisterEvent" then return function(s, e) s.evset[e] = nil end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.TorporSimCharDB, _G.GameTooltip, _G.C_Timer, _G.GetItemStats, _G.InCombatLockdown = nil, nil, nil, nil, nil
    _G.GetInstanceInfo, _G.UnitIsDeadOrGhost, _G.QuestInfoRewardsFrame, _G.GetItemInfo = nil, nil, nil, nil
    _G.SendChatMessage = function() error("the addon must never send chat") end
    _G.GetQuestReward = function() error("the addon must never pick a quest reward") end
    frames = {}
    _G.CreateFrame = function(_, name) local f = newFrame(); frames[#frames + 1] = f; if name then _G[name] = f end; return f end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList = newFrame(), nil, {}, {}
    local level = o.level or 20
    _G.UnitLevel = function() return level end
    local gear = o.gear or { [10] = 500 }
    _G.GetInventoryItemLink = function(_, s) local id = gear[s]; return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h") end
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Theme", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Data" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.ItemData = o.data or { "500;hands;10;leather;;agi=5;Quest: Old", "501;hands;15;leather;;agi=9;The Deadmines - Rhahk'Zor",
        "502;head;15;cloth;;int=9;The Deadmines - Rhahk'Zor", "503;chest;15;leather;;agi=20;The Deadmines - Edwin VanCleef",
        "504;feet;15;leather;;sta=1;The Deadmines - Edwin VanCleef", "505;hands;15;plate;;str=50;Quest: Plate" }
    ns.Instances = { [1581] = { "The Deadmines", { { 644, "Rhahk'Zor", { 501, 502 } }, { 639, "Edwin VanCleef", { 503, 504 } } } } }
    for _, f in ipairs({ "Overlay", "Level", "Tracker", "Chars" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    _G.TorporSim = ns
    return ns, function(v) level = v end, gear
end
local function capture() local out, old = {}, _G.print; _G.print = function(s) out[#out + 1] = s end; return out, function() _G.print = old end end

---------------------------------------------------------------- #2 quest reward picker
function T.test_quest_pick_scores_by_plan_and_class_rules()
    local ns = setup()
    local O = ns.Overlay
    -- 505 plate hands: huge stats but a level-20 shaman cannot wear plate; 504 sta-only feet: no gain with melee weights
    local best, kind, pct = O.QuestPick({ { id = 505, price = 9000 }, { id = 504, price = 50 }, { id = 501, price = 10 } })
    assert(best == 3 and kind == "upgrade" and pct and pct > 0, tostring(best) .. " " .. tostring(kind))
    -- two upgrades: the bigger gain wins
    assert(O.QuestPick({ { id = 501 }, { id = 503 } }) == 2)
    -- a plan item with a positive EP gain beats a gear upgrade
    ns.Wanted = function(id) return id == 504 and { rank = 1, slot = "8" } or nil end
    ns.Delta = function(id) return id == 504 and 3 or nil end
    local b2, k2 = O.QuestPick({ { id = 503 }, { id = 504 } })
    assert(b2 == 2 and k2 == "upgrade", tostring(b2))
end

function T.test_quest_pick_vendor_fallback()
    local O = setup().Overlay
    local best, kind, pct = O.QuestPick({ { id = 505, price = 900 }, { id = 504, price = 1200 }, { id = 502, price = 300 } })
    assert(best == 2 and kind == "vendor" and pct == nil, tostring(best) .. " " .. tostring(kind))
    assert(O.QuestPick({ { id = 504 }, { id = 505 } }) == nil) -- no upgrade, no price: nothing marked
end

function T.test_quest_frame_marks_best_choice_with_tooltip_and_option()
    local ns = setup()
    local O = ns.Overlay
    local ids = { 504, 501, 505 }
    _G.GetNumQuestChoices = function() return #ids end
    _G.GetQuestItemLink = function(kind, i) return kind == "choice" and ("|cff1eff00|Hitem:" .. ids[i] .. "::::::::20|h[x]|h|r") or nil end
    _G.GetItemInfo = function(id) return "x", "link", 2, 15, 15, "Armor", "Leather", 1, "INVTYPE_HAND", "icon", id == 505 and 5000 or 10 end
    local btns = {}
    for i = 1, 3 do local b = newFrame(); b.type = "choice"; b.GetID = function() return i end; btns[i] = b end
    _G.QuestInfoRewardsFrame = { RewardButtons = btns }
    local btn = assert(O.RefreshQuest(false))
    assert(btn == btns[2], "the upgrade, not the pricier plate")
    local added = {}
    _G.GameTooltip = { AddLine = function(_, l) added[#added + 1] = l end, Show = function() end, IsOwned = function(_, f) return f == btn end }
    btn.hooks.OnEnter(btn)
    assert(added[1] and added[1]:find("^TorporSim: best for you %(%+"), tostring(added[1]))
    -- vendor fallback on the frame: no upgrade among the choices
    ids = { 504, 505 }
    assert(O.RefreshQuest(false) == btns[2])
    added = {}; btns[2].hooks.OnEnter(btns[2])
    assert(added[1] == "TorporSim: best vendor value", tostring(added[1]))
    -- option off and combat mark nothing
    added = {}; btns[2].hooks.OnEnter(btns[2]); assert(#added == 1) -- still marked: same button, new text
    _G.TorporSimDB = _G.TorporSimDB or {}; _G.TorporSimDB.ui = _G.TorporSimDB.ui or {}
    _G.TorporSimDB.ui.questReward = false
    assert(O.RefreshQuest(false) == nil)
    _G.TorporSimDB.ui.questReward = true
    _G.InCombatLockdown = function() return true end
    assert(O.RefreshQuest(false) == nil)
    _G.InCombatLockdown = nil
    -- the quest log reads the log's choices
    _G.GetNumQuestLogChoices = function() return 2 end
    _G.GetQuestLogItemLink = function(_, i) return "|Hitem:" .. ({ 501, 503 })[i] .. "|h[x]|h" end
    assert(O.RefreshQuest(true) == btns[2])
    _G.GetNumQuestChoices, _G.GetQuestItemLink, _G.GetNumQuestLogChoices, _G.GetQuestLogItemLink = nil, nil, nil, nil
end

---------------------------------------------------------------- #6 re-export nudge
function T.test_nudge_conditions()
    local t = 1000000
    _G.time = function() return t end
    -- never exported: no nudge
    local ns = setup()
    local out, restore = capture()
    assert(ns.Chars.Nudge() == nil and #out == 0)
    -- fresh export: nothing; a ding since: one line, once per session
    ns.Chars.MarkExport()
    assert(ns.Chars.Nudge() == nil)
    local _, setLevel = nil, nil
    ns, setLevel = setup()
    ns.Chars.MarkExport()
    setLevel(21); ns.Chars.Save()
    assert(ns.Chars.Nudge() == true and #out == 1 and out[1]:find("Your TorporSim export is old", 1, true), tostring(out[1]))
    assert(ns.Chars.Nudge() == nil and #out == 1)
    -- other gear since the export
    local gear
    ns, _, gear = setup()
    ns.Chars.MarkExport()
    gear[10] = 501
    assert(ns.Chars.Stale(TorporSimDB.chars["Torpor-Realm"], t) == "gear")
    -- older than 7 days; in combat it waits for PLAYER_REGEN_ENABLED
    ns = setup()
    ns.Chars.MarkExport()
    t = t + 8 * 86400
    _G.InCombatLockdown = function() return true end
    local n = #out
    assert(ns.Chars.Nudge() == nil and #out == n)
    _G.InCombatLockdown = function() return false end
    for _, f in ipairs(frames) do
        if f.evset.PLAYER_REGEN_ENABLED and f.evset.PLAYER_LEVEL_UP then f.scripts.OnEvent(f, "PLAYER_REGEN_ENABLED") end
    end
    assert(#out == n + 1, #out - n)
    -- option off
    ns = setup()
    ns.Chars.MarkExport(); t = t + 8 * 86400
    TorporSimDB.ui = { nudge = false }
    assert(ns.Chars.Nudge() == nil)
    restore()
    _G.InCombatLockdown = nil
end

---------------------------------------------------------------- #12 end-of-run card
local function inDeadmines() _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end end
local function outside() _G.GetInstanceInfo = function() return "Elwynn", "none" end end

function T.test_run_card_content_and_recap()
    local ns = setup()
    local TR = ns.Tracker
    local t = 1000
    _G.time = function() return t end
    ns.Wanted = function(id) return id == 502 and { rank = 1, slot = "1" } or nil end -- on the plan, not yet owned
    inDeadmines(); TR.OnEvent("PLAYER_ENTERING_WORLD")
    TR.OnEvent("CHAT_MSG_LOOT", "Bob receives loot: |cff1eff00|Hitem:503::::::::20|h[Vest]|h|r.")
    TR.OnEvent("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:504::::::::20|h[Boots]|h|r.") -- not an upgrade
    t = 1100; TR.OnEvent("BOSS_KILL", 1, "Rhahk'Zor")
    assert(not TorporSimCharDB.runs, "no card before the end")
    _G.InCombatLockdown = function() return true end
    t = 1395; TR.OnEvent("BOSS_KILL", 1, "Edwin VanCleef")
    local rec = TorporSimCharDB.runs[1]
    assert(rec and rec.secs == 395 and rec.dead == 2 and rec.total == 2, "card saved at the last boss")
    assert(not TR.card, "no frame in combat")
    _G.InCombatLockdown = nil
    TR.OnEvent("PLAYER_REGEN_ENABLED")
    assert(TR.card and TR.card.shown)
    assert(#rec.ups == 1 and rec.ups[1].who == "Bob" and rec.ups[1].pct > 0)
    assert(#rec.miss == 1 and rec.miss[1] == 502)
    local lines = TR.CardLines(rec)
    assert(lines[1][1] == "The Deadmines  6:35  2/2" and lines[2][1]:find("^6:35") and lines[3][1] == "Cleared", lines[1][1])
    assert(lines[4][1] == "Upgrades for you" and lines[5][1]:find("[Vest]", 1, true) and lines[5][1]:find("Bob", 1, true))
    assert(lines[6][1]:find("^Still missing here: "), lines[6][1])
    local recap = TR.Recap(rec)
    assert(recap == "TorporSim: The Deadmines 6:35, 2/2 bosses. Upgrades: |cff1eff00|Hitem:503::::::::20|h[Vest]|h|r (Bob)", recap)
    -- the button only fills the chat box
    local opened
    _G.ChatFrame_OpenChat = function(s) opened = s end
    for _, f in ipairs(frames) do if f.text == "Recap to chat" then f.scripts.OnClick(f) end end
    assert(opened == recap)
    -- leaving after the last boss adds no second card
    outside(); TR.OnEvent("ZONE_CHANGED_NEW_AREA")
    assert(#TorporSimCharDB.runs == 1)
    _G.ChatFrame_OpenChat = nil
end

function T.test_run_card_on_leaving_corpse_runs_and_keeps_ten()
    local ns = setup()
    local TR = ns.Tracker
    local t = 1000
    _G.time = function() return t end
    -- a wipe and corpse run (ghost outside) does not end the run; leaving alive does
    inDeadmines(); TR.OnEvent("PLAYER_ENTERING_WORLD")
    t = t + 60; TR.OnEvent("BOSS_KILL", 1, "Rhahk'Zor")
    _G.UnitIsDeadOrGhost = function() return true end
    outside(); TR.OnEvent("ZONE_CHANGED_NEW_AREA")
    assert(not TorporSimCharDB.runs)
    _G.UnitIsDeadOrGhost = function() return false end
    t = t + 120; inDeadmines(); TR.OnEvent("PLAYER_ENTERING_WORLD")
    t = t + 60; outside(); TR.OnEvent("ZONE_CHANGED_NEW_AREA")
    local rec = TorporSimCharDB.runs[1]
    assert(rec and rec.dead == 1 and rec.total == 2 and rec.secs == 240, rec and rec.secs)
    assert(TR.CardLines(rec)[2][1] == "Left the instance")
    -- a run without a kill leaves no card; 12 more runs keep the newest 10
    t = t + 4000; inDeadmines(); TR.OnEvent("PLAYER_ENTERING_WORLD"); outside(); TR.OnEvent("ZONE_CHANGED_NEW_AREA")
    assert(#TorporSimCharDB.runs == 1)
    for _ = 1, 12 do
        t = t + 4000; inDeadmines(); TR.OnEvent("PLAYER_ENTERING_WORLD")
        TR.OnEvent("BOSS_KILL", 1, "Rhahk'Zor"); outside(); TR.OnEvent("ZONE_CHANGED_NEW_AREA")
    end
    assert(#TorporSimCharDB.runs == 10 and TorporSimCharDB.runs[1].t0 == t, #TorporSimCharDB.runs)
    -- /tsim run 2 shows an older card
    ns.UI.Slash("run 2")
    local l1 = TR.CardLines(TorporSimCharDB.runs[2])[1]
    assert((l1[6] or l1[1]) == TR.card.lines[1].text, tostring(TR.card.lines[1].text))
    _G.UnitIsDeadOrGhost = nil
end

return T
