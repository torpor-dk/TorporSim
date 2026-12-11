-- UI shell: slash, import/export tab, minimap, UISpecialFrames. Real Json/Import/Wanted + fixture plan.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."
local function fixture() local f = assert(io.open(root .. "/tests/fixtures/plan-export.txt", "rb")); local s = f:read("*a"); f:close(); return s end

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end

local printed
local function setup(withMinimap)
    Mock.reset()
    _G.GameTooltip = nil
    printed = {}
    local made = {}
    _G.CreateFrame = function(_, name) local f = newFrame(); made[#made + 1] = name or false; return f end
    _G.UIParent = newFrame()
    _G.Minimap = withMinimap and newFrame() or nil
    _G.UISpecialFrames = {}
    _G.SlashCmdList = {}
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI")
    return ns, made
end

function T.test_slash_export_in_edit()
    local ns = setup()
    ns.UI.Slash("export")
    assert(ns.UI.edit.text:find("^TSIM%-CHAR1:[%w+/=]+%.%x%x%x%x%x%x%x%x$"), tostring(ns.UI.edit.text))
    assert(SLASH_TORPORSIM1 == "/tsim" and SlashCmdList.TORPORSIM)
end

function T.test_failed_import_keeps_text_and_shows_error()
    local ns = setup()
    ns.UI.ShowImport()
    ns.UI.edit:SetText("TSIM1:abc.00000000")
    ns.UI.importBtn.scripts.OnClick()
    assert(ns.UI.edit.text == "TSIM1:abc.00000000", ns.UI.edit.text)
    assert(ns.UI.status.text:find("Checksum") or ns.UI.status.text:find("Ugyldig"), ns.UI.status.text)
end

function T.test_successful_import_switches_to_gear()
    local ns = setup()
    local built = 0
    ns.UI.AddTab("gear", "Gear", function() built = built + 1 end, function() end)
    ns.UI.ShowImport()
    ns.UI.edit:SetText(fixture())
    ns.UI.importBtn.scripts.OnClick()
    assert(ns.UI.status.text:find("^Plan for .* imported"), ns.UI.status.text)
    assert(ns.UI.edit.text == "" and built == 1 and TorporSimDB.ui.tab == "gear", tostring(TorporSimDB.ui.tab))
end

function T.test_unknown_arg_prints_help_no_export()
    local ns = setup()
    local called, realPrint = false, print
    _G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
    ns.BuildExport = function() called = true; return "X" end
    ns.UI.Slash("nonsense")
    local n0 = #printed; _G.print = realPrint
    assert(not called and n0 == 1 and printed[1]:find("Unknown command"), n0)
    _G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
    printed = {}; ns.UI.Slash("hjælp"); local n = #printed
    _G.print = realPrint; assert(n >= 6)
end

function T.test_minimap_command_toggles()
    local ns = setup()
    ns.UI.Slash("minimap"); assert(TorporSimDB.ui.minimap == false)
    ns.UI.Slash("minimap"); assert(TorporSimDB.ui.minimap == true)
end

function T.test_special_frames_and_minimap_nil()
    local ns, made = setup(false)
    ns.UI.Show("hello")
    local found
    for _, n in ipairs(UISpecialFrames) do if n == "TorporSimFrame" then found = true end end
    assert(found, "UISpecialFrames")
    assert(not ns.UI.button)
    -- login with Minimap nil creates no button
    for _, n in ipairs(made) do assert(n ~= "TorporSimMinimapButton") end
end

function T.test_minimap_button_created_on_login()
    local ns, made = setup(true)
    local ev
    for _, n in ipairs(made) do assert(n ~= "TorporSimMinimapButton", "no button at load") end
    ns.UI.MinimapButton()
    assert(ns.UI.button)
end

function T.test_sidebar_lists_pages_with_counts_and_marks_active()
    local ns = setup()
    ns.UI.AddTab("gear", "Sim plan", function() end, function() end, function() return "3/16" end)
    ns.UI.AddTab("bad", "Broken count", function() end, function() end, function() error("x") end)
    ns.UI.Open("gear")
    local keys = ns.UI.TabKeys()
    assert(keys[#keys] == "io", "Import/Export last")
    assert(ns.UI.CountOf("gear") == "3/16" and ns.UI.CountOf("bad") == "" and ns.UI.CountOf("io") == "")
    assert(ns.UI.side, "sidebar")
end

function T.test_plan_line_never_shows_question_marks()
    local ns = setup()
    assert(ns.UI.PlanLine({ char = "Maltahl", spec = "shaman-enhancement" }) == "Plan: Maltahl · shaman-enhancement")
    assert(ns.UI.PlanLine({ char = "Maltahl", spec = "x", at = "2026-12-05" }) == "Plan: Maltahl · x · imported 2026-12-05")
    assert(not ns.UI.PlanLine({ char = "?", at = "?" }):find("?", 1, true))
    ns.UI.Open("io")
    TorporSimDB.plan = { meta = { char = "Maltahl", spec = "enh" } }
    ns.UI.Refresh()
    assert(not ns.UI.header.text:find("?", 1, true) and ns.UI.footer.text == "", ns.UI.footer.text)
end

function T.test_tab_build_error_is_retried_not_cached()
    local ns = setup()
    local n = 0
    _G.geterrorhandler = function() return function() end end
    ns.UI.AddTab("bad", "Bad", function() n = n + 1; error("boom") end, function() end)
    ns.UI.Open("bad"); ns.UI.Open("bad")
    _G.geterrorhandler = nil
    assert(n == 2, n)
end

function T.test_probe_twice_creates_no_extra_frames()
    local ns = setup()
    local n = 0
    _G.CreateFrame = function() n = n + 1; return newFrame() end
    ns.UI.Probe(); local first = n
    ns.UI.Probe(); ns.UI.Probe()
    assert(n == first, n .. " vs " .. first)
end

function T.test_probe_lists_new_dependencies()
    local ns = setup()
    local s = ns.UI.Probe()
    for _, k in ipairs({ "TooltipDataProcessor", "Item:", "LootFrame_Update", "ContainerFrame_Update", "GroupLootFrame1", "BackdropTemplate", "SearchBoxTemplate" }) do
        assert(s:find(k, 1, true), k)
    end
end

function T.test_net_tip_lines_plain_words()
    local ns = setup()
    ns.Comm = { Health = function() return { state = "off", peers = 0, syncers = {}, me = false } end }
    assert(ns.UI.NetTipLines()[1]:find("/tsim comms net on", 1, true))
    ns.Comm.Health = function() return { state = "ok", peers = 4, syncers = { "Bob" }, me = false } end
    ns.Activity = { List = function() return { { line = "Bob \194\183 reached level 32 \194\183 4m" } } end }
    local l = ns.UI.NetTipLines()
    assert(l[1]:find("4 guildmates with TorporSim online. TorporSync: via Bob", 1, true), l[1])
    assert(l[2]:find("Recent guild activity", 1, true) and l[3]:find("reached level 32", 1, true))
    ns.Comm.Health = function() return { state = "partial", peers = 1, syncers = {}, me = false } end
    assert(ns.UI.NetTipLines()[1]:find("nobody online", 1, true))
end

return T
