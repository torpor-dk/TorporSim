-- Talents tab: layout data (TalentData.lua from OneForAll) in string order, grid states, next talent, unknown-class fallback,
-- grid fits the pane at the minimum window size, and the tab builds and refreshes with mock frames.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "GetWidth" then return function() return 546 end end
        if k == "GetHeight" then return function() return 280 end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end

local function load(withUI)
    Mock.reset()
    _G.TorporSimCharDB, _G.TorporSimDB, _G.CreateFrame, _G.GetNumTalents, _G.GetTalentInfo = nil, nil, nil, nil, nil
    local ns = {}
    local tab
    if withUI then
        _G.CreateFrame = function() return newFrame() end
        ns.UI = { AddTab = function(key, label, build, refresh, count) tab = { key = key, build = build, refresh = refresh, count = count } end }
    end
    for _, f in ipairs({ "Theme", "TalentData", "TalentSpellIDs", "Talents" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    return ns, tab
end

local SHAMAN = { -- wow_mock.lua TREE (0-based row, col) per tree
    { {0,1},{0,2},{1,0},{1,1},{1,2},{1,3},{2,0},{2,1},{3,0},{3,1},{3,3},{4,0},{4,1},{4,2},{5,2},{6,1} },
    { {0,0},{0,1},{0,2},{1,0},{1,1},{1,2},{2,0},{2,2},{2,3},{3,0},{3,1},{3,2},{3,3},{4,0},{4,1},{4,2},{5,2},{6,1} },
    { {0,1},{0,2},{1,0},{1,1},{1,2},{1,3},{2,0},{2,1},{2,2},{3,0},{3,1},{3,2},{4,1},{4,2},{5,2},{6,1} },
}
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }

function T.test_layout_in_string_order_per_class()
    local ns = load()
    for _, cls in ipairs(CLASSES) do
        local lay = assert(ns.Talents.Layout(cls), cls)
        assert(#lay == 3, cls)
        for t, tree in ipairs(lay) do
            assert(#tree.talents >= 10 and tree.rows >= 5 and tree.rows <= 11, cls .. t)
            local seen = {}
            for i, c in ipairs(tree.talents) do
                assert(c.col >= 1 and c.col <= 4 and c.max >= 1 and c.max <= 5 and c.name, cls .. t .. ":" .. i)
                local key = c.row * 10 + c.col
                assert(not seen[key], cls .. " duplicate square " .. c.name); seen[key] = true
                local p = tree.talents[i - 1]
                assert(not p or p.row < c.row or (p.row == c.row and p.col < c.col), cls .. " order " .. c.name)
            end
        end
    end
    -- shaman squares = the client's trait positions the string is read from
    local lay = ns.Talents.Layout("shaman")
    for t = 1, 3 do
        assert(#lay[t].talents == #SHAMAN[t], t)
        for i, rc in ipairs(SHAMAN[t]) do assert(lay[t].talents[i].row == rc[1] + 1 and lay[t].talents[i].col == rc[2] + 1, t .. ":" .. i) end
    end
    assert(lay[2].talents[2].name == "Thundering Strikes" and lay[2].talents[2].spellId, "spell id from TalentSpellIDs")
end

function T.test_grid_states_and_diff()
    local ns = load()
    local TL = ns.Talents
    local g = TL.Grid("05-0530", "05-0350-1", "SHAMAN")
    local e = g[2].cells
    assert(e[2].have == 5 and e[2].want == 3 and e[2].state == "extra")
    assert(e[3].have == 3 and e[3].want == 5 and e[3].state == "need")
    assert(e[1].state == "none" and g[1].cells[2].state == "ok")
    assert(g[3].cells[1].state == "need" and g[3].cells[1].want == 1)
    assert(g[2].have == 8 and g[2].want == 8 and g[3].want == 1)
    local none = TL.Grid("05", nil, "SHAMAN")
    assert(none[1].cells[2].state == "ok" and none[1].cells[2].want == nil and none[1].want == nil)
    -- Diff names come from the layout now; 2 + 2 + 1 points differ
    local d = TL.Diff("05-0530", "05-0350-1")
    assert(#d == 3 and d[1].name == "Thundering Strikes" and d[1].max == 5, d[1].name)
    assert(TL.DiffPoints("05-0530", "05-0350-1") == 5)
end

function T.test_next_talent_tree_with_most_points_lowest_row_first()
    local ns = load()
    local TL = ns.Talents
    -- Enhancement (2nd tree) has most recommended points: its first missing point, rows before later rows
    local n, rank, tree = TL.NextTalent("5", "5-0530-1", "SHAMAN")
    assert(n == "Thundering Strikes" and rank == 1 and tree == 2, tostring(n))
    n, rank = TL.NextTalent("5-02", "5-0530-1", "SHAMAN")
    assert(n == "Thundering Strikes" and rank == 3)
    n = TL.NextTalent("5-053", "5-0530-1", "SHAMAN")
    assert(n == "Improved Healing Wave", tostring(n)) -- then the next tree
    assert(TL.NextTalent("5-053-1", "5-0530-1", "SHAMAN") == nil)
    assert(TL.NextTalent("5", nil, "SHAMAN") == nil)
end

function T.test_unknown_class_falls_back_to_plain_diff()
    local ns = load()
    local TL = ns.Talents
    assert(TL.Layout("FOO") == nil and TL.Grid("1", "2", "FOO") == nil)
    _G.UnitClass = function() return "Foo", "FOO" end
    local n, rank, tree = TL.NextTalent("0-1", "0-13", "FOO")
    assert(n == "talent 2" and rank == 1 and tree == 2, tostring(n))
end

function T.test_grids_fit_pane_at_min_window()
    local ns = load()
    local TL = ns.Talents
    local W, H = 720 - 150 - 24, 460 - 30 - 40 - 28 - 8 -- UI.MIN_W - SIDE_W - 24; MIN_H - title - head - foot - 8
    for _, cls in ipairs(CLASSES) do
        local rows = 0
        for _, tr in ipairs(TL.Layout(cls)) do rows = math.max(rows, tr.rows) end
        for _, bottom in ipairs({ TL.BOTTOM, TL.BOTTOM_ADV }) do
            local h = H - TL.TOP - bottom
            local cs = TL.CellSize(W, h, rows)
            assert(cs >= 20, cls .. " cell " .. cs)
            assert(12 * cs + 2 * TL.GAP <= W and TL.HEAD + rows * cs <= h, cls)
        end
    end
end

function T.test_tab_builds_refreshes_and_counts()
    local ns, tab = load(true)
    assert(tab and tab.key == "talents" and tab.count)
    local cur = "5-0530"
    ns.CollectTalents = function() return cur end
    local pane = newFrame()
    tab.build(pane)
    tab.refresh()
    assert(tab.count() == "")
    TorporSimDB = { plan = { talents = "5-0550-1" } }
    tab.refresh()
    assert(tab.count() == 3)
    assert(ns.Talents.SetRecommended("5-0530"))
    tab.refresh()
    assert(tab.count() == "")
    _G.UnitClass = function() return "Foo", "FOO" end -- no layout: the plain list
    tab.refresh()
    _G.CreateFrame = nil
end

-- guild Talents page: a build string -> per-talent ranks on the class layout, marked as a build, with level notes; the tree view
-- draws it, shows the build's rank text and lights a talent on Highlight
function T.test_build_grid_maps_string_to_ranks_and_view_draws_it()
    local ns = load(true)
    local TL = ns.Talents
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    local str = "053503001-055030310051002051-03"
    local g = TL.BuildGrid("0-5", str, nil, { ["Thundering Strikes"] = "lvl 10-14" })
    assert(g[1].want == 17 and g[2].want == 31 and g[3].want == 3, g[1].want .. "/" .. g[2].want .. "/" .. g[3].want)
    local c = g[2].cells[2]
    assert(c.name == "Thundering Strikes" and c.want == 5 and c.have == 0 and c.state == "need" and c.build and c.note == "lvl 10-14")
    assert(g[1].cells[2].want == 5 and g[2].cells[1].want == 0 and g[2].cells[1].have == 5 and g[2].cells[1].state == "extra")
    assert(g[2].cells[1].note == nil and g[3].cells[16].want == 0)
    for t, part in ipairs({ "053503001", "055030310051002051", "03" }) do -- every digit lands on its talent, the rest are 0
        for i, cell in ipairs(g[t].cells) do assert(cell.want == (tonumber(part:sub(i, i)) or 0), t .. ":" .. i) end
    end
    assert(TL.BuildGrid("", "1", "FOO") == nil, "no layout: nil")
    local v = TL.NewTrees(newFrame())
    v.Set(g)
    local b = v.cells[2][2]
    assert(b.data == c and b.rank.text == "5/5" and v.heads[2].pts.text:find("31"), tostring(b.rank.text))
    local marked
    b.mark.SetShown = function(_, on) marked = on end
    v.Highlight("Thundering Strikes"); assert(marked == true)
    v.Highlight(nil); assert(marked == false)
    _G.CreateFrame, _G.UnitClass = nil, nil
end

return T
