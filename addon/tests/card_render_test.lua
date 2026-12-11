-- The shared journal card (JournalView.lua) in a stricter frame mock: SetPoint refuses anchor cycles the way the game does
-- ("Cannot anchor to a region dependent on it"), GetWidth is 0 until the first layout, EJ_* throws. Cards must still be built
-- and shown on Dungeons & Raids (every selector) and on Where next. In-game 2026-12-08: cards never drew (anchor cycle).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local frames, widthCalls

local function depends(a, target, seen)
    seen = seen or {}
    if seen[a] then return false end
    seen[a] = true
    for _, r in ipairs(a.anchors) do if r == target or depends(r, target, seen) then return true end end
    return false
end
local function newFrame(parent)
    local f = { text = "", shown = true, scripts = {}, anchors = {}, parent = parent }
    frames[#frames + 1] = f
    local m = {}
    function m.SetPoint(s, point, rel)
        if type(rel) == "table" then
            if rel == s or depends(rel, s) then error("Action[SetPoint] failed because[Cannot anchor to a region dependent on it]", 2) end
            s.anchors[#s.anchors + 1] = rel
        end
    end
    function m.ClearAllPoints(s) s.anchors = {} end
    function m.SetText(s, x) s.text = x end
    function m.GetText(s) return s.text end
    function m.Show(s) s.shown = true end
    function m.Hide(s) s.shown = false end
    function m.SetShown(s, v) s.shown = v and true or false end
    function m.IsShown(s) return s.shown end
    function m.SetScript(s, n, fn) s.scripts[n] = fn end
    function m.HookScript(s, n, fn) s.scripts[n] = s.scripts[n] or fn end
    function m.CreateFontString(s) return newFrame(s) end
    function m.CreateTexture(s) return newFrame(s) end
    function m.GetWidth() widthCalls = widthCalls + 1; return widthCalls <= 3 and 0 or 560 end
    function m.GetHeight() return 0 end
    function m.GetStringHeight() return 12 end
    function m.GetStringWidth() return 80 end
    function m.GetFrameLevel() return 5 end
    function m.GetVerticalScroll() return 0 end
    function m.GetChecked() return false end
    return setmetatable(f, { __index = function(_, k) return m[k] or function(s) return s end end })
end

local function setup()
    Mock.reset({ level = 16 })
    frames, widthCalls = {}, 0
    _G.TorporSimGuildData = nil
    _G.CreateFrame = function(_, _, parent) return newFrame(parent) end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.GameTooltip = newFrame(), nil, {}, {}, nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitLevel = function() return 31 end
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function(id) return "Item" .. id end
    _G.EJ_GetNumTiers = function() error("EJ broke") end
    _G.EJ_GetInstanceByIndex = function() error("EJ broke") end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetLogIndexForQuestID = function() return nil end }
    _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function()
        _G.TorporSimGuildData = { meta = { build = "x", ver = 1 }, inst = {
            { n = "Hall of Thanes", lv = "13-20", b = { { n = "Magmatus", l = { { id = 1, n = "Girdle", s = "Waist" } } } }, q = { { id = 100, n = "First" } } } },
            ri = { ["Onyxia's Lair"] = { raid = 1, b = { "Lucifron" } } } }
        return true end }
    local errs = {}
    _G.geterrorhandler = function() return function(e) errs[#errs + 1] = e end end
    local ns = Mock.load("Diagnostics", "Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Settings", "Zones", "Where", "GuildData", "Attune", "Way", "Journal", "JournalView", "GuildTabs")
    return ns, errs
end
-- shown cards: frames that carry a card model and are shown
local function cards()
    local n = {}
    for _, f in ipairs(frames) do local c = rawget(f, "card"); if c and f.shown then n[#n + 1] = c.name end end
    return table.concat(n, ",")
end
-- the list pages draw table rows (pooled lines) whose click opens a card: their texts
local function rows()
    local n = {}
    for _, f in ipairs(frames) do local t = rawget(f, "text"); if f.shown and type(t) == "string" then n[#n + 1] = t end end
    return table.concat(n, ",")
end

function T.test_cards_draw_with_zero_width_first_and_a_broken_ej()
    local ns, errs = setup()
    ns.UI.Open("gdungeons")
    assert(#errs == 0, tostring(errs[1]))
    assert(rows():find("Hall of Thanes", 1, true), "dungeon row: " .. rows())
    ns.GD.state.jv.kind = "raid"; ns.JournalView.Refresh(true)
    assert(rows():find("Onyxia's Lair", 1, true), "raid row: " .. rows())
    for _, k in ipairs({ "history", "attune" }) do ns.GD.state.jv.kind = k; ns.JournalView.Refresh(true); assert(#errs == 0, tostring(errs[1])) end
    -- details under the strict mock too (lines, tabs, checklist)
    for _, tab in ipairs({ "bosses", "quests", "map" }) do
        ns.GD.state.jv.kind, ns.GD.state.jv.open, ns.GD.state.jv.tab = "dungeon", "Hall of Thanes", tab; ns.JournalView.Refresh(true)
    end
    ns.GD.state.jv.open = "Onyxia's Lair"; ns.JournalView.Refresh(true)
    ns.GD.state.jv.attune = true; ns.JournalView.Refresh(true) -- attunement chips and the inline chain
    ns.GD.state.jv.kind = "pvp"; ns.GD.state.jv.open = nil; ns.JournalView.Refresh(true)
    ns.GD.state.jv.open = "Arathi Basin"; ns.JournalView.Refresh(true)
    ns.GD.state.jv.open = nil
    assert(not (TorporSimDB.errors and TorporSimDB.errors[1]), TorporSimDB.errors and TorporSimDB.errors[1] and TorporSimDB.errors[1].msg)
    ns.GD.state.jv.kind = "pvp"; ns.JournalView.Refresh(true)
    assert(cards():find("Warsong Gulch", 1, true), "pvp card: " .. cards())
    TorporSimDB.plan = { meta = { char = "A" }, set = {}, top = {}, runs = { { 1584, 2.5 } }, drops = {}, names = { zone = { [1584] = "Hall of Thanes" }, npc = {}, token = {} } }
    ns.UI.Open("where")
    assert(#errs == 0, tostring(errs[1]))
    local s = cards()
    assert(s:find("Hall of Thanes", 1, true) and s:find("Wetlands", 1, true), "where cards: " .. s)
    assert(not (TorporSimDB.errors and TorporSimDB.errors[1]), TorporSimDB.errors and TorporSimDB.errors[1] and TorporSimDB.errors[1].msg)
    _G.geterrorhandler, _G.CreateFrame, _G.EJ_GetNumTiers, _G.EJ_GetInstanceByIndex = nil, nil, nil, nil
end
return T
