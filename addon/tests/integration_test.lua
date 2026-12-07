-- Integration: every TOC file loaded together, SavedVariables migration on ADDON_LOADED, login hooks,
-- every slash command, import -> PLAN -> overlay, and the bag upgrade notice through the real Wanted.lua.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."
local function fixture() local f = assert(io.open(root .. "/tests/fixtures/plan-export.txt", "rb")); local s = f:read("*a"); f:close(); return s end
local function link(id) return "|cff0070dd|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h|r" end

local frames
local function newFrame()
    local f = { text = "", shown = false, scripts = {}, events = {} }
    frames[#frames + 1] = f
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "RegisterEvent" then return function(s, e) s.events[e] = true end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end

-- dispatch in reverse creation order: in game the order between frames is not guaranteed
local function fire(ev, ...)
    for i = #frames, 1, -1 do
        local f = frames[i]
        if f.events[ev] and f.scripts.OnEvent then f.scripts.OnEvent(f, ev, ...) end
    end
end

local function toc()
    local files = {}
    for l in assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a"):gmatch("[^\r\n]+") do
        local f = l:match("^([%w_]+)%.lua$"); if f then files[#files + 1] = f end
    end
    return files
end

local function boot()
    Mock.reset()
    frames = {}
    local named = {}
    _G.CreateFrame = function(_, name) local f = newFrame(); if name then named[name] = f end; return f end
    _G.UIParent, _G.Minimap, _G.CharacterFrame, _G.GameTooltip = newFrame(), newFrame(), newFrame(), newFrame()
    _G.GroupLootFrame1 = newFrame()
    _G.UISpecialFrames, _G.SlashCmdList = {}, {}
    _G.UnitPower, _G.GetTime = function() return 100 end, function() return 0 end
    _G.hooksecurefunc = function() end
    _G.LootFrame_Update = function() end
    local ns = {}
    for _, f in ipairs(toc()) do
        local path = Mock.addon_dir .. "/" .. f .. ".lua"
        local h = io.open(path)
        if h then h:close(); assert(loadfile(path))("TorporSim", ns) end
    end
    return ns, named
end

local function cleanup()
    _G.Minimap, _G.CharacterFrame, _G.GameTooltip, _G.GroupLootFrame1 = nil, nil, nil, nil
    _G.hooksecurefunc, _G.LootFrame_Update, _G.CreateFrame = nil, nil, nil
end

function T.test_full_stack_migrate_login_slash()
    local ns, named = boot()
    assert(_G.TorporSim == ns and ns.UI and ns.Wanted and ns.Overlay, "shared namespace")
    -- SavedVariables arrive after the files, then ADDON_LOADED
    local log = { { dur = 1 } }
    _G.TorporSimDB = { manaLog = log, minimapAngle = 123 }
    fire("ADDON_LOADED", "TorporSim")
    assert(TorporSimDB.schema == 2 and TorporSimDB.ui.tip == "on" and TorporSimDB.ui.minimap == true, "migrate")
    assert(TorporSimDB.manaLog == log and TorporSimDB.minimapAngle == 123, "kept")
    fire("PLAYER_LOGIN")
    assert(named.TorporSimMinimapButton and named.TorporSimCharButton, "login hooks")

    local realPrint, printed = print, {}
    _G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
    for _, m in ipairs({ "export", "bags", link(12345), "probe", "liste", "gear", "vis", "vis", "import", "hjælp", "help", "xyz" }) do
        SlashCmdList.TORPORSIM(m)
    end
    SlashCmdList.TORPORSIM("minimap"); assert(TorporSimDB.ui.minimap == false and not named.TorporSimMinimapButton.shown)
    SlashCmdList.TORPORSIM("minimap"); assert(TorporSimDB.ui.minimap == true and named.TorporSimMinimapButton.shown)

    ns.UI.ShowImport(); ns.UI.edit:SetText(fixture()); ns.UI.importBtn.scripts.OnClick()
    assert(ns.UI.status.text:find("^Plan for .* imported"), ns.UI.status.text)

    fire("PLAYER_EQUIPMENT_CHANGED"); assert(TorporSimDB.ui.dirty == true, "dirty")
    SlashCmdList.TORPORSIM("export"); assert(TorporSimDB.ui.dirty == false, "export clears dirty")

    -- a wanted item lands in the bags; slot 16 holds an unlisted item, so the gain is unknown but the notice must fire
    printed = {}
    Mock.with_bags({ link(12142) })
    fire("BAG_UPDATE_DELAYED"); fire("BAG_UPDATE_DELAYED")
    fire("LOOT_OPENED"); fire("LOOT_CLOSED")
    _G.print = realPrint
    cleanup()
    assert(#printed == 1, "notices: " .. #printed)
    assert(printed[1]:find("#2 for Main Hand", 1, true), printed[1])
end

-- TooltipDataProcessor path: no OnTooltipCleared hook exists, so the duplicate guard must not hide the
-- lines on the next build of the same tooltip (bag tooltips rebuild about 5 times a second).
function T.test_tdp_lines_on_every_build()
    Mock.reset()
    _G.CreateFrame, _G.GameTooltip = nil, nil
    local postFn
    _G.Enum = { TooltipDataType = { Item = 0 } }
    _G.TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) postFn = fn end }
    local ns = Mock.load("Json", "Import", "Wanted")
    assert(ns.ImportPlan(fixture()))
    local added = {}
    local tip = { GetItem = function() end, AddLine = function(_, l) added[#added + 1] = l end }
    postFn(tip, { id = 12142 }); postFn(tip, { id = 12142 })
    _G.Enum, _G.TooltipDataProcessor = nil, nil
    assert(#added == 4, #added)
end

return T
