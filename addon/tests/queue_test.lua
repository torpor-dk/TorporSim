-- Queue.lua: TSIM-QUEUE1 import, the trade skill panel, Craft next, counting down.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function newFrame()
    local f = { text = "", shown = false, scripts = {}, events = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "RegisterEvent" then return function(s, e) s.events[e] = true end end
        if k == "UnregisterEvent" then return function(s, e) s.events[e] = nil end end
        if k == "SetEnabled" then return function(s, v) s.enabled = v end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if type(k) == "string" and k:match("^[A-Z]") then return function(s) return s end end
    end })
end

local ITEMS = '[{"spellId":100,"itemId":1000,"name":"Elixir","qty":5,"orderId":42},{"spellId":200,"itemId":2000,"name":"Potion","qty":2},{"spellId":300,"itemId":3000,"name":"Mystery","qty":1}]'
local function str(ns, char, items, crcFix)
    local json = '{"v":1,"at":"2026-12-07","char":' .. (char or '{"name":"Maltahl","realm":"R"}') .. ',"items":' .. (items or ITEMS) .. '}'
    local s = ns.PackString("TSIM-QUEUE1", json)
    if crcFix then s = s:sub(1, -2) .. (s:sub(-1) == "0" and "1" or "0") end
    return s
end

local sent, frames
-- rows: window recipes { name, itemId, spellId, reagents = { {need, have} } }
local function setup(o)
    o = o or {}
    Mock.reset({ name = "Maltahl" })
    _G.TorporSimCharDB = nil
    sent, frames = {}, {}
    _G.print = function(s) sent[#sent + 1] = s end
    _G.CreateFrame = function() local f = newFrame(); frames[#frames + 1] = f; return f end
    _G.UIParent, _G.SlashCmdList = newFrame(), {}
    _G.InCombatLockdown = function() return o.combat or false end
    local rec = o.recipes or {
        { name = "Elixir", itemId = 1000, spellId = 100, reagents = { { 2, 7 }, { 1, 3 } } },
        { name = "Potion", itemId = 2000, spellId = 200, reagents = { { 1, 1 } } },
    }
    _G.GetTradeSkillLine = function() return "Alchemy" end
    _G.GetNumTradeSkills = function() return #rec end
    _G.GetTradeSkillInfo = function(i) return rec[i].name, "optimal" end
    _G.GetTradeSkillItemLink = function(i) return "|cffffffff|Hitem:" .. rec[i].itemId .. ":0|h[x]|h|r" end
    _G.GetTradeSkillRecipeLink = function(i) return "|cffffd000|Henchant:" .. rec[i].spellId .. "|h[x]|h|r" end
    _G.GetTradeSkillNumReagents = function(i) return #rec[i].reagents end
    _G.GetTradeSkillReagentInfo = function(i, r) local x = rec[i].reagents[r]; return "R" .. r, "icon", x[1], x[2] end
    _G.GetItemIcon = function(id) if id == 2000 then error("no") end return "icon" .. id end
    _G.SelectTradeSkill = function(i) sent.sel = i end
    _G.DoTradeSkill = function(i, n) sent.do_ = { i, n } end
    local ns = Mock.load("Json", "Import", "Queue")
    return ns
end

function T.test_import_queue_string()
    local ns = setup()
    local ok, msg = ns.ImportPlan(str(ns)) -- the Import box routes through ImportPlan
    assert(ok, msg)
    eq(#_G.TorporSimCharDB.queue.items, 3); eq(_G.TorporSimCharDB.queue.items[1].orderId, 42)
end

function T.test_wrong_char_refused()
    local ns = setup()
    local ok, msg = ns.Queue.Import(str(ns, '{"name":"Other","realm":"R"}'))
    assert(not ok and msg == "This queue is for Other", tostring(msg))
    assert(not _G.TorporSimCharDB or not _G.TorporSimCharDB.queue)
end

function T.test_bad_crc_refused()
    local ns = setup()
    local ok, msg = ns.Queue.Import(str(ns, nil, nil, true))
    assert(not ok and msg:find("Checksum mismatch"), tostring(msg))
end

function T.test_panel_lists_profession_lines()
    local ns = setup()
    assert(ns.Queue.Import(str(ns)))
    _G.TorporSimCharDB.professions = { Tailoring = { recipes = { { spellId = 300 } } } } -- Mystery belongs to another profession
    ns.Queue.Open(true)
    local P = ns.Queue.Panel()
    assert(P.shown and P.rows[1].line:find("Elixir x5") and P.rows[1].line:find("7/2 3/1"), tostring(P.rows[1].line))
    assert(P.rows[2].line:find("Potion x2"), P.rows[2].line)
    assert(not P.rows[3].line, "other-profession line hidden")
    local v = ns.Queue.View()
    eq(v[1].icon, "icon1000"); eq(v[2].icon, "Interface\\Icons\\INV_Misc_QuestionMark", "icon fallback")
    _G.TorporSimCharDB.professions = nil
    ns.Queue.Refresh()
    assert(P.rows[3].line:find("not known"), tostring(P.rows[3].line))
    assert(P.title.text:find("Alchemy"), P.title.text)
end

function T.test_craft_next_calls_dotradeskill_with_reagent_limit()
    local ns = setup()
    assert(ns.Queue.Import(str(ns)))
    assert(ns.Queue.CraftNext())
    eq(sent.sel, 1); eq(sent.do_[1], 1); eq(sent.do_[2], 3, "min(7/2, 3/1, qty 5)")
end

function T.test_decrement_on_create()
    local ns = setup()
    assert(ns.Queue.Import(str(ns)))
    for _ = 1, 4 do ns.Queue.OnCast(100); ns.Queue.OnLoot("You create: |cff|Hitem:1000:0|h[Elixir]|h|r.") end
    eq(ns.Queue.Items()[1].qty, 1, "cast + loot count once")
    ns.Queue.OnLoot("You create: |cff|Hitem:1000:0|h[Elixir]|h|r.") -- loot only (no cast seen)
    eq(ns.Queue.Items()[1].name, "Potion", "done line removed")
    assert(sent[1] and sent[1]:find("Order #42 done") and sent[1]:find("mail it"), tostring(sent[1]))
    ns.Queue.OnCast(200); eq(ns.Queue.Items()[1].qty, 1)
end

function T.test_combat_no_action()
    local ns = setup({ combat = true })
    assert(ns.Queue.Import(str(ns)))
    assert(not ns.Queue.CraftNext()); assert(sent.do_ == nil)
    ns.Queue.OnCast(100); eq(ns.Queue.Items()[1].qty, 5)
end

function T.test_craft_events_only_while_window_open_and_anchor_fallback()
    local ns = setup()
    local f = frames[1]
    assert(not f.events.CHAT_MSG_LOOT and not f.events.UNIT_SPELLCAST_SUCCEEDED, "idle: no craft events")
    f.scripts.OnEvent(f, "TRADE_SKILL_SHOW")
    assert(f.events.CHAT_MSG_LOOT, "window open: registered")
    f.scripts.OnEvent(f, "TRADE_SKILL_CLOSE")
    assert(not f.events.CHAT_MSG_LOOT and not f.events.UNIT_SPELLCAST_SUCCEEDED, "closed: unregistered")
    -- no TradeSkillFrame (replaced by another addon): panel still anchors on screen, no error
    _G.TradeSkillFrame = nil
    assert(ns.Queue.Import(str(ns))); ns.Queue.Open(true)
    assert(ns.Queue.Panel().shown)
end

function T.test_toc_order()
    local text = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    local p, q = text:find("Professions.lua\nQueue.lua\n", 1, true)
    assert(p, "Queue.lua right after Professions.lua")
end
-- setup() replaces print: give it back after each test so run.lua can report
local realPrint = print
for k, fn in pairs(T) do
    T[k] = function() local ok, err = pcall(fn); _G.print = realPrint; if not ok then error(err, 0) end end
end
return T
