-- Plugin.lua: OneForAll plugin pages through a stub OneForAll_API.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "SetScript" or k == "HookScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end

-- stub API recording calls; over = fields to replace
local function stub(over)
    local a = { version = 1, panels = {}, bars = {}, opened = {} }
    a.RegisterPanel = function(p) a.panels[p.key] = p; return true end
    a.RegisterInfoBarElement = function(e) a.bars[e.key] = e; return true end
    a.OpenPanel = function(k) if not a.panels[k] then return false end a.opened[#a.opened + 1] = k; return true end
    for k, v in pairs(over or {}) do a[k] = v end
    return a
end

local printed
local function setup(api)
    Mock.reset()
    printed = {}
    _G.print = function(s) printed[#printed + 1] = s end
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList = newFrame(), nil, {}, {}
    _G.time = os.time
    _G.OneForAll_API = api
    return Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Chars", "Plugin")
end

function T.test_registers_pages_and_info_bar()
    local api = stub()
    local ns = setup(api)
    local m, s = api.panels.torporsim_main, api.panels.torporsim_settings
    assert(m and m.label == "Torpor Sim" and m.icon and type(m.create) == "function")
    assert(s and type(s.settings) == "table" and #s.settings > 3)
    assert(api.bars.torporsim and api.bars.torporsim.onClick)
    assert(ns.OFA.main and ns.OFA.settings and ns.OFA.infoBar)
    -- the page builds, buttons run slash commands, the status line reads the last export
    local panel = newFrame()
    m.create(panel)
    panel.scripts.OnShow()
    assert(ns.OFA.Status():find("never"), ns.OFA.Status())
    -- settings rows write TorporSimDB.ui
    for _, r in ipairs(s.settings) do
        if r.type == "slider" then r.set(80); assert(TorporSimDB.ui.scale == 0.8 and r.get() == 80) end
        if r.label == "Mark in bags" then assert(r.get() == false); r.set(true); assert(TorporSimDB.ui.bags == true) end
        if r.label == "Show minimap button" then r.set(false); assert(TorporSimDB.ui.minimap == false and r.get() == false) end
    end
    -- info bar click opens the page; tooltip is safe
    api.bars.torporsim.onClick()
    assert(api.opened[1] == "torporsim_main")
    local lines = {}
    api.bars.torporsim.tooltip({ AddLine = function(_, l) lines[#lines + 1] = l end })
    assert(lines[1] == "Torpor Sim")
end

function T.test_absent_or_version_0_does_nothing()
    for _, api in ipairs({ false, stub({ version = 0 }) }) do
        local ns = setup(api or nil)
        assert(ns.OFA == nil)
        if api then assert(next(api.panels) == nil and next(api.bars) == nil) end
        assert(ns.UI and ns.UI.Slash) -- the rest of the addon still loaded
    end
end

function T.test_register_panel_false_is_handled()
    local api = stub({ RegisterPanel = function() return false, "settings[4]: get" end })
    local ns = setup(api)
    assert(ns.OFA and ns.OFA.main == false and ns.OFA.settings == false)
    assert(ns.OFA.Open() == false)
    ns.UI.Slash("ofa")
    assert(printed[1] and printed[1]:find("OneForAll"), tostring(printed[1]))
    -- an API that raises is handled too
    local ns2 = setup(stub({ RegisterPanel = function() error("boom") end, RegisterInfoBarElement = function() error("boom") end }))
    assert(ns2.OFA.main == false and ns2.OFA.infoBar == false)
end

function T.test_slash_ofa_with_and_without()
    local api = stub()
    local ns = setup(api)
    ns.UI.Slash("ofa")
    assert(api.opened[1] == "torporsim_main" and #printed == 0)
    ns = setup(nil)
    ns.UI.Slash("ofa")
    assert(printed[1] and printed[1]:find("OneForAll is not loaded"), tostring(printed[1]))
end

-- restore the globals this file replaces, so later test files see the real ones
for k, f in pairs(T) do
    T[k] = function()
        local p, t = _G.print, _G.time
        local ok, err = pcall(f)
        _G.print, _G.time, _G.OneForAll_API = p, t, nil
        assert(ok, err)
    end
end
return T
