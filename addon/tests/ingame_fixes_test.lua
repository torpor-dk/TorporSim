-- 4.15.0 in-game screenshots: the Pages popup lists every page, nav labels fit the 150 px list, long sim-plan text moves to the tooltip.
-- (The guild pages' own fixes are in guild_data_test.lua.)
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function newFrame()
    local f = { text = "", shown = false, scripts = {}, evset = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetHeight" then return function(s, h) s.height = h end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "RegisterEvent" then return function(s, e) s.evset[e] = true end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end

local checks
local function setup()
    Mock.reset()
    _G.TorporSimCharDB, _G.GameTooltip, _G.C_Timer, _G.InCombatLockdown = nil, nil, nil, nil
    checks = 0
    _G.CreateFrame = function(_, name, _, template)
        local f = newFrame()
        if name then _G[name] = f end
        if template == "UICheckButtonTemplate" then checks = checks + 1 end
        return f
    end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList = newFrame(), nil, {}, {}
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Theme", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Data", "Level", "Raid", "BiS", "Tracker", "Chars",
        "Talents", "Attune", "Orders", "Zones", "Where", "GuildData", "GuildTabs" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    _G.TorporSim = ns
    return ns
end

-- the Pages box was cut off after 10 pages: every page needs a row and the box must be as tall as its rows
function T.test_pages_popup_has_a_row_for_every_page_and_fits_them()
    local ns = setup()
    local U = ns.UI
    U.Open("io")
    local pages = #U.AllTabKeys() - 1 -- Import/Export cannot be hidden
    assert(pages > 10, "the screenshot case: more than 10 pages, got " .. pages)
    local before = checks -- the Import/Export options are tick boxes too
    U.ToggleTabsBox()
    assert(U.tabsFrame and U.tabsFrame.shown)
    checks = checks - before
    assert(checks == pages, "one tick box per page: " .. checks .. " of " .. pages)
    assert(U.tabsFrame.height >= 50 + pages * 22 + 30, "box height " .. tostring(U.tabsFrame.height))
end

-- "Dungeons & raids" was cut to "Dungeons &..." beside its count: every label fits its room (12 chars beside a count, 17 alone)
function T.test_every_nav_label_fits_the_list()
    local ns = setup()
    local U = ns.UI
    local N, seen = U.NAV_CHARS, 0
    for _, g in ipairs(U.GROUPS) do -- the sub-menu shows one top tab's pages at a time
        local keys = U.GroupKeys(g.id)
        if keys[1] then U.Open(keys[1]) end
        for i = 1, 40 do
            local b = _G["TorporSimFrameTab" .. i]
            if b and b.shown and b.label then
                seen = seen + 1
                local room = (b.count.text ~= "" and N.counted or N.plain)
                assert(#b.label.text <= room, b.label.text .. " (" .. #b.label.text .. " > " .. room .. ")")
            end
        end
    end
    assert(seen > 10, "labels checked: " .. seen)
    local first
    for _, p in ipairs(ns.GuildTabs.PAGES) do if p[1] == "gdungeons" then first = p[2] end end
    assert(first == "Dungeons", first)
    -- the page's own title stays the long one
    assert(ns.GD.DungeonModel({ inst = {} }, 10, {}, "Alliance").head:find("Dungeons & raids", 1, true))
end

-- "57.0 EP (not in to...": the gain column keeps the number, the tooltip the wording; the worn item's name is in the tooltip too
function T.test_sim_plan_gain_is_short_and_full_text_in_tooltip()
    local ns = setup()
    local P = ns.Panels
    local d = P.SlotData({ slot = 1, slotName = "Head", badge = "ok", equippedId = 11, bestUnownedId = 7, top = { { id = 7, ep = 57.04, src = "Boss" } } })
    assert(d.right == 7 and d.gain and #d.gain <= 10 and not d.gain:find("top list", 1, true), tostring(d.gain))
    assert(d.tip and d.tip:find("not in top list", 1, true) and d.tip:find("57", 1, true), tostring(d.tip))
    _G.GetItemInfo = function(id) return "Item name " .. id, "|Hitem:" .. id .. "|h", 3 end
    local lines = {}
    _G.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, Show = function() end, AddLine = function(_, l) lines[#lines + 1] = l end }
    local row = P.Row(newFrame())
    row.d = d
    row.scripts.OnEnter(row)
    local all = table.concat(lines, "|")
    assert(all:find("Now: Item name 11", 1, true) and all:find("not in top list", 1, true), all)
    _G.GameTooltip, _G.GetItemInfo = nil, nil
end

-- 4.18 layout (owner, 2026-12-08: OneForAll-style): top tabs group the pages; the sub-menu shows only the open tab's pages;
-- a top tab reopens the page last used in it; every page belongs to exactly one top tab
function T.test_top_tabs_group_the_pages()
    local ns = setup()
    local U = ns.UI
    local all, seen = U.TabKeys(), {}
    for _, g in ipairs(U.GROUPS) do for _, k in ipairs(U.GroupKeys(g.id)) do assert(not seen[k], k .. " in two top tabs"); seen[k] = true end end
    for _, k in ipairs(all) do assert(seen[k], k .. " in no top tab") end
    assert(U.GroupOf("gdungeons") == "dungeons" and U.GroupOf("io") == "more" and U.GroupOf("some_new_page") == "more")
    U.Open("bis")
    local shown = {}
    for i = 1, 40 do local b = _G["TorporSimFrameTab" .. i]; if b and b.shown and b.key then shown[#shown + 1] = b.key end end
    for _, k in ipairs(shown) do assert(U.GroupOf(k) == "gear", "sub-menu shows " .. k .. " under Gear") end
    assert(#shown == #U.GroupKeys("gear"))
    U.Open("gdungeons"); U.Open("where")
    assert(TorporSimCharDB.groupTab.gear == "bis" and TorporSimCharDB.groupTab.dungeons == "gdungeons", "last page per top tab is kept")
end

return T
