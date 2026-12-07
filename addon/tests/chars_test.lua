-- Chars.lua: display name without a dangling realm, spec label, stale export cell, the Characters tab (headers, Forget, count).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local texts
local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() local x = newFrame(); texts[#texts + 1] = x; return x end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end

function T.test_display_name_hides_empty_or_odd_realm()
    Mock.reset()
    local C = Mock.load("Chars").Chars
    eq(C.DisplayName({ name = "Maltahl", realm = "" }), "Maltahl", "empty realm")
    eq(C.DisplayName({ name = "Maltahl", realm = "?" }), "Maltahl", "? realm")
    eq(C.DisplayName({ name = "Maltahl", realm = "  " }), "Maltahl", "blank realm")
    eq(C.DisplayName({ name = "Maltahl", realm = "EU PvP" }), "Maltahl-EU PvP")
    eq(C.DisplayName({}, "Maltahl-"), "Maltahl", "from the key, trailing dash")
    eq(C.DisplayName({}, "Alt-?"), "Alt", "from the key, ? realm")
    eq(C.DisplayName({}, "Maltahl Furyvein-EU PvP"), "Maltahl Furyvein-EU PvP")
    eq(C.DisplayName({ name = "?" }, "?-?"), "unknown")
    local _, n, r = C.DisplayName({ name = "Alt", realm = "R" })
    eq(n, "Alt"); eq(r, "R")
    eq(C.SpecLabel("shaman-enhancement"), "Enhancement"); eq(C.SpecLabel("Enhancement"), "Enhancement")
    eq(C.SpecLabel("?"), ""); eq(C.SpecLabel(nil), "")
end

function T.test_export_cell_marks_stale()
    Mock.reset()
    local C = Mock.load("Chars").Chars
    local now = 1000000
    eq(C.ExportCell({}, now), "never")
    eq((C.ExportCell({ export = now - 120 }, now)), "2 min ago")
    local cell, why = C.ExportCell({ export = now - 9 * 86400 }, now)
    eq(why, "old"); assert(cell:find("^9 d ago %- over a week old"), cell)
    cell, why = C.ExportCell({ export = now - 60, level = 31, exportLevel = 30 }, now)
    eq(why, "level"); assert(cell:find("level up"), cell)
    -- another character's exportGear is not compared with the gear this character wears
    eq(select(2, C.ExportCell({ export = now - 60, exportGear = "1,2,3" }, now, false)), nil, "alt: no gear check")
    eq(select(2, C.ExportCell({ export = now - 60, exportGear = "1,2,3" }, now, true)), "gear", "me: gear changed")
end

function T.test_characters_tab_headers_rows_forget_and_count()
    Mock.reset()
    texts = {}
    _G.time = function() return 1000000 end
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.TorporSimCharDB, _G.C_Timer = newFrame(), nil, {}, {}, nil, nil
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels")
    _G.TorporSimDB = { chars = { ["Alt-"] = { name = "Alt", realm = "", level = 70, class = "mage", spec = "mage-frost", ilvl = 30,
        export = 1000000 - 8 * 86400 } } }
    assert(loadfile(Mock.addon_dir .. "/Chars.lua"))("TorporSim", ns)
    eq(ns.UI.CountOf("chars"), "1", "count before this character is saved")
    ns.UI.Open("chars")
    local all = {}
    for _, f in ipairs(texts) do all[#all + 1] = tostring(f.text) end
    local s = table.concat(all, "\n")
    for _, h in ipairs({ "Your characters", "Character", "Spec", "Level", "Item level", "Last export", "/tsim all" }) do
        assert(s:find(h, 1, true), h .. " missing:\n" .. s)
    end
    assert(s:find("|cff3FC7EBAlt|r", 1, true), "class-coloured name")
    assert(not s:find("Alt-|", 1, true) and not s:find("Alt-\n", 1, true), "no trailing dash")
    assert(s:find("Frost", 1, true) and s:find("over a week old", 1, true), s)
    eq(ns.UI.CountOf("chars"), "2", "this character added")
    ns.Chars.Forget("Alt-")
    eq(ns.UI.CountOf("chars"), "1")
    _G.CreateFrame, _G.UIParent, _G.time = nil, nil, nil
end

return T
