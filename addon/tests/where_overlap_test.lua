-- Levelling > Where next: cards in columns 2 and 3 drew twice at slightly different x (in-game 2026-12-09). A frame mock with
-- geometry (parent, TOPLEFT offset, size, shown up the parent chain, widths, hooked scripts, C_Timer): after building and
-- rendering the page twice and after a resize, no two visible cards / item tiles on one parent overlap.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local frames, timers, pending

local function newFrame(parent, kind)
    local f = { kind = kind, text = "", shown = true, scripts = {}, hooks = {}, parent = parent, x = 0, y = 0, w = 0, h = 0 }
    frames[#frames + 1] = f
    local m = {}
    function m.SetPoint(s, point, a, b, c, d)
        local x, y = a, b
        if type(a) == "table" or type(a) == "string" then x, y = c, d end
        if point == "TOPLEFT" and (a == nil or type(a) == "number") then s.x, s.y = tonumber(x) or 0, tonumber(y) or 0 end
    end
    function m.SetSize(s, w, h) s.w, s.h = w, h end
    function m.SetWidth(s, w)
        local old = s.w; s.w = w
        if old ~= w then for _, fn in ipairs(s.hooks.OnSizeChanged or {}) do fn(s) end end
    end
    function m.SetHeight(s, h) s.h = h end
    -- the game resolves dirty layout when a size is read: a pending pane resize fires its OnSizeChanged right there, mid-render
    function m.GetWidth(s)
        local p = rawget(s, "addBtn") and pending -- a card reads its own size for the art crop (JournalView bindCard)
        if p then pending = nil end
        if p then p.f.w = p.w; for _, fn in ipairs(p.f.hooks.OnSizeChanged or {}) do fn(p.f) end end
        return rawget(s, "w")
    end
    function m.GetHeight(s) return s.h end
    function m.GetParent(s) return s.parent end
    function m.SetText(s, x) s.text = x end
    function m.GetText(s) return s.text end
    function m.Show(s) local was = s.shown; s.shown = true; if not was then for _, fn in ipairs(s.hooks.OnShow or {}) do fn(s) end end end
    function m.Hide(s) s.shown = false end
    function m.SetShown(s, v) if v then m.Show(s) else m.Hide(s) end end
    function m.IsShown(s) return s.shown end
    function m.SetScript(s, n, fn) s.scripts[n] = fn end
    function m.HookScript(s, n, fn) s.hooks[n] = s.hooks[n] or {}; table.insert(s.hooks[n], fn) end
    function m.CreateFontString(s) return newFrame(s, "fs") end
    function m.CreateTexture(s) return newFrame(s, "tex") end
    function m.SetScrollChild(s, c) c.parent = s end
    function m.GetStringHeight() return 12 end
    function m.GetStringWidth() return 80 end
    function m.GetFrameLevel() return 5 end
    function m.GetVerticalScroll() return 0 end
    function m.GetChecked() return false end
    return setmetatable(f, { __index = function(_, k) return m[k] or function(s) return s end end })
end
local function visible(f) while f do if not rawget(f, "shown") then return false end; f = rawget(f, "parent") end; return true end
local function resize(f, w) f.w = w; for _, fn in ipairs(f.hooks.OnSizeChanged or {}) do fn(f) end end
local function runTimers() local t = timers; timers = {}; for _, fn in ipairs(t) do fn() end end

-- every pair of visible cards / tiles under one parent that overlap -> "name@x vs name@x"
local function overlaps()
    local out, list = {}, {}
    for _, f in ipairs(frames) do
        local c, id = rawget(f, "card"), rawget(f, "id")
        if (c or (id and rawget(f, "icon"))) and visible(f) then list[#list + 1] = f end
    end
    for i = 1, #list do for j = i + 1, #list do
        local a, b = list[i], list[j]
        if rawget(a, "parent") == rawget(b, "parent") and a.x < b.x + b.w and b.x < a.x + a.w and -a.y < -b.y + b.h and -b.y < -a.y + a.h then
            out[#out + 1] = string.format("%s@%d,%d vs %s@%d,%d", tostring(rawget(a, "card") and a.card.name or a.id), a.x, a.y,
                tostring(rawget(b, "card") and b.card.name or b.id), b.x, b.y)
        end
    end end
    return out, #list
end

function T.test_where_next_cards_never_overlap_after_rerender_and_resize()
    Mock.reset({ level = 31 })
    frames, timers, pending = {}, {}, nil
    _G.TorporSimGuildData = nil
    _G.CreateFrame = function(_, _, parent) return newFrame(parent, "frame") end
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.GameTooltip = newFrame(nil), nil, {}, {}, nil
    _G.UIParent.w = 1200
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitLevel = function() return 31 end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function(id) return "Item" .. id end
    local errs = {}
    _G.geterrorhandler = function() return function(e) errs[#errs + 1] = e end end
    local ns = Mock.load("Diagnostics", "Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Settings", "Zones", "Where", "Attune", "Way", "Journal", "JournalView")
    TorporSimDB.plan = { meta = { char = "A" }, set = {}, top = {}, runs = { { 1584, 2.5 }, { 1583, 1.5 }, { 1585, 1 }, { 1586, 0.5 } }, drops = {},
        names = { zone = { [1584] = "Blackrock Depths", [1583] = "Blackrock Spire", [1585] = "Scholomance", [1586] = "Stratholme" }, npc = {}, token = {} } }
    ns.UI.Open("where")
    local pane
    for _, f in ipairs(frames) do if f.hooks.OnSizeChanged and f.hooks.OnShow and rawget(f, "parent") == ns.UI.frame then pane = f end end
    assert(pane, "Where pane")
    resize(pane, 860); runTimers()
    ns.Where.Refresh(); runTimers()
    resize(pane, 700); runTimers()
    resize(pane, 900); runTimers()
    ns.UI.Refresh(); ns.Where.Refresh(); runTimers()
    -- the window is dragged narrower; the game reports the new size while the page is still drawing the old one
    pending = { f = pane, w = 940 }
    ns.Where.Refresh(); runTimers()
    _G.geterrorhandler, _G.CreateFrame, _G.C_Timer = nil, nil, nil
    assert(#errs == 0, tostring(errs[1]))
    local o, n = overlaps()
    assert(n >= 4, "visible cards: " .. n)
    assert(#o == 0, #o .. " overlapping: " .. table.concat(o, "; "))
end
return T
