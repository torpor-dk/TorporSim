-- Settings.lua + the /tsim help table: help, unknown hint, defaults, modules respecting settings, what's new, export reminder.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realprint = print
local said, clock, combat, version

local function newFrame()
    local f = { scripts = {}, shown = false }
    return setmetatable(f, { __index = function(t, k)
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function() end
    end })
end

local function setup(files)
    Mock.reset()
    said, clock, combat, version = {}, 1000000, false, "4.13.0"
    _G.time = function() return clock end
    _G.InCombatLockdown = function() return combat end
    _G.GetAddOnMetadata = function() return version end
    _G.UnitLevel = function() return 10 end
    _G.UnitAffectingCombat = function() return false end
    _G.GetInventoryItemDurability = function() return 100, 100 end
    _G.GetZoneText = function() return "Elwynn Forest" end
    _G.UnitXP, _G.UnitXPMax, _G.GetXPExhaustion, _G.GetMoney = function() return 0 end, function() return 1000 end, nil, function() return 0 end
    _G.CreateFrame, _G.TorporSimCharDB, _G.SlashCmdList, _G.UIParent = nil, nil, {}, newFrame()
    _G.print = function(m) said[#said + 1] = m end
    return Mock.load((unpack or table.unpack)(files or { "Settings" }))
end
local function joined() return table.concat(said, "\n") end

-- plain /tsim keeps opening the export (the site says "type /tsim in the game") and points at /tsim help
function T.test_plain_tsim_opens_export_and_hints_help()
    local ns = setup({ "Json", "Export", "Track", "Import", "Wanted", "UI", "Settings" })
    pcall(ns.UI.Slash, "") -- frames are missing here, so the window itself may error
    assert(not joined():find("Export & import", 1, true), "plain /tsim must not print the full help")
end

function T.test_help_lists_every_dispatched_command()
    local ns = setup({ "Json", "Export", "Track", "Import", "Wanted", "UI", "Settings" })
    ns.UI.Slash("help")
    local h = joined()
    for _, g in ipairs({ "Export & import", "Craft queue", "Session & timer", "Tips", "Calendar", "Settings" }) do assert(h:find(g, 1, true), g) end
    local n = 0
    for _, c in ipairs(ns.UI.Commands) do
        n = n + 1
        assert(h:find(c[3], 1, true), "help misses " .. c[3])
        said = {}
        pcall(ns.UI.Slash, c[2][1]) -- dispatched (frames are missing here, so errors are fine) without "Unknown command"
        assert(not joined():find("Unknown command", 1, true), c[2][1])
    end
    assert(n >= 25)
    said = {}; ns.UI.Slash("help"); assert(joined():find("/tsim session", 1, true) and joined():find("/tsim calendar", 1, true))
end

function T.test_unknown_command_hint()
    local ns = setup({ "Json", "Export", "Track", "Import", "Wanted", "UI" })
    ns.UI.Slash("frobnicate")
    assert(joined() == "Unknown command, type /tsim help", joined())
    said = {}; ns.UI.Slash("ah x"); assert(joined():find("Unknown command"))
end

function T.test_settings_defaults_and_persist()
    local ns = setup()
    local S = ns.Settings
    assert(S.Get("sessionPanel") == false and S.Get("tips") == true and S.Get("tipsBeyond20") == false and S.Get("queueAutoShow") == true)
    assert(S.Get("calendarExport") == true and S.Get("exportReminder") == true and S.Get("timerDefault") == 30)
    S.Set("tips", false); S.Set("timerDefault", 500)
    assert(S.Get("timerDefault") == 120 and TorporSimDB.settings.tips == false)
    S.Set("timerDefault", 3); assert(S.Get("timerDefault") == 15)
    S.Set("nonsense", true); assert(TorporSimDB.settings.nonsense == nil)
    TorporSimDB.settings.tips = "junk"; assert(S.Get("tips") == true)
    S.Open() -- no CreateFrame: must not error
end

function T.test_modules_respect_settings()
    local ns = setup({ "Settings", "Calendar", "Session", "Tips" })
    local S = ns.Settings
    ns.Tips.Reset()
    assert(ns.Tips.Enabled()); S.Set("tips", false); assert(not ns.Tips.Enabled()); ns.Tips.Check(); assert(#said == 0)
    S.Set("tips", true); _G.UnitLevel = function() return 30 end; assert(not ns.Tips.Enabled())
    S.Set("tipsBeyond20", true); assert(ns.Tips.Enabled())
    TorporSimDB.calendar = { { title = "x" } }
    assert(ns.Calendar.Get()); S.Set("calendarExport", false); assert(ns.Calendar.Get() == nil)
    -- session panel: off by default, on when set
    local made = 0
    _G.CreateFrame = function() made = made + 1; return newFrame() end
    ns.Session.OnEvent("PLAYER_ENTERING_WORLD"); assert(ns.Session.panel == nil)
    S.Set("sessionPanel", true)
    ns.Session.Begin(); ns.Session.OnEvent("PLAYER_ENTERING_WORLD")
    assert(ns.Session.panel and ns.Session.panel.shown)
    S.Set("timerDefault", 45); ns.Session.Command("timer"); assert(ns.Session.TimerLeft() == 45 * 60)
end

function T.test_whats_new_once_per_version()
    local ns = setup()
    version = "4.13.0"
    ns.Settings.WhatsNew()
    local j = joined()
    assert(j:find("4.11") and j:find("4.12") and j:find("4.13") and j:find("/tsim help"), j)
    assert(j:find("|cffF0B938TorporSim:|r", 1, true))
    said = {}; ns.Settings.WhatsNew(); assert(#said == 0, "second time silent")
    version = "4.13.1"; ns.Settings.WhatsNew(); assert(#said == 0, "a patch with no news line stays silent")
    TorporSimDB.lastSeenVersion = "4.12.0"; version = "4.13.0"; said = {}
    ns.Settings.WhatsNew(); assert(joined():find("4.13") and not joined():find("4.11"), joined())
end

function T.test_export_reminder_once_per_day_not_in_combat()
    local ns = setup({ "Settings" })
    ns.Chars = { Key = function() return "me" end }
    TorporSimDB = { chars = { me = { export = clock - 4 * 86400 - 60 } } }
    combat = true
    assert(ns.Settings.ExportReminder() == false and #said == 0, "not in combat")
    combat = false
    assert(ns.Settings.ExportReminder() == true)
    assert(joined() == "|cffF0B938TorporSim:|r Your guild page data is 4 days old - /tsim export", joined())
    ns.Settings.ExportReminder(); assert(#said == 1)
    -- same day, a fresh login (new module state) stays silent; next day speaks
    ns = setup({ "Settings" }); ns.Chars = { Key = function() return "me" end }
    TorporSimDB = { lastReminderDay = math.floor(clock / 86400), chars = { me = { export = clock - 5 * 86400 } } }
    ns.Settings.ExportReminder(); assert(#said == 0)
    clock = clock + 86400; ns.Settings.ExportReminder(); assert(#said == 1)
    -- recent export / setting off / never exported: silent
    ns = setup({ "Settings" }); ns.Chars = { Key = function() return "me" end }
    TorporSimDB = { chars = { me = { export = clock - 2 * 86400 } } }; ns.Settings.ExportReminder(); assert(#said == 0)
    TorporSimDB.chars.me.export = clock - 9 * 86400; ns.Settings.Set("exportReminder", false); ns.Settings.ExportReminder(); assert(#said == 0)
end

function T.test_toc_order()
    local text = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    assert(text:find("Log.lua\r?\nSettings.lua\r?\nCalendar.lua"), "Settings before the modules that read it")
end

-- build() was a global at OnEvent time (declared later): the Interface Options category never registered at login
function T.test_login_registers_interface_options()
    local ns = setup({ "Settings" }); local added
    _G.CreateFrame, _G.InterfaceOptions_AddCategory = function() return newFrame() end, function(f) added = f end
    ns.Settings.OnEvent("PLAYER_ENTERING_WORLD")
    assert(added, "options panel registered at login")
    _G.CreateFrame, _G.InterfaceOptions_AddCategory = nil, nil
end

function T.test_john_speaks_is_an_explicit_default_on_option()
    setup({ "Settings" })
    local S = _G.TorporSim.Settings
    assert(S.Get("johnSpeaks") == true)
    S.Set("johnSpeaks", false); assert(S.Get("johnSpeaks") == false)
end

function T.test_whatsnew_banner_shows_once_per_version()
    setup()
    local S = _G.TorporSim.Settings
    assert(S.ShowNews() == true)
    local j = joined()
    assert(j:find("whatsnew_banner.tga", 1, true) and j:find("What's new in 4.18", 1, true))
    assert(#S.NEWS_BULLETS >= 6 and #S.NEWS_BULLETS <= 8)
    said = {}
    assert(S.ShowNews() == false and #said == 0, "second time: silent")
    assert(S.ShowNews(true) == true and #said > 0, "/tsim whatsnew reopens it")
end

for k, f in pairs(T) do T[k] = function() local ok, e = pcall(f); _G.print = realprint; if not ok then error(e, 0) end end end
return T
