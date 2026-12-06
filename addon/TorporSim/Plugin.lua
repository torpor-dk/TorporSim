-- TorporSim: pages in OneForAll's "3rd party plugins" tab, through its public API only (OneForAll_API, version 1; see NOTICE).
-- Does nothing without OneForAll. Every API call is pcall'ed and its return value checked. Plain frames only (no secure
-- templates): the OneForAll window can be opened in combat. Buttons run the same /tsim commands (UI.Slash), values stay in TorporSimDB.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L

local api = _G.OneForAll_API
if type(api) ~= "table" or (tonumber(api.version) or 0) < 1 then return end

local P = {}
ns.OFA = P
local MAIN, SETTINGS = "torporsim_main", "torporsim_settings"
local ICON = "Interface\\Icons\\Spell_Nature_Lightning"

-- api.<name>(...) -> true, results | false; errors and missing functions count as false
local function call(name, ...)
    local f = api[name]
    if type(f) ~= "function" then return false end
    local ok, a, b = pcall(f, ...)
    if not ok then return false, a end
    return a ~= false and a ~= nil, b
end

local function slash(cmd) if ns.UI and ns.UI.Slash then ns.UI.Slash(cmd) end end
local function opt() return ns.UI and ns.UI.Opt and ns.UI.Opt() or {} end
local function changed() if ns.Fire then ns.Fire("OPTIONS") end end

-- "Last export: 3 d ago" (+ why it is stale); nil without Chars
function P.Status()
    local C = ns.Chars
    if not (C and C.Key and C.Ago) then return nil end
    local e = _G.TorporSimDB and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars[C.Key()]
    local t = type(e) == "table" and e.export or nil
    local s = string.format(L["Last export: %s"], C.Ago(t))
    local why = C.Stale and C.Stale(e, time and time() or 0)
    if why then s = s .. " – " .. L["/tsim to refresh the guild site"] end
    return s
end

local BUTTONS = {
    { L["Export character"], "" },
    { L["Export all for officers"], "all" }, -- the addon does not know the guild rank, so everyone sees it
    { L["Guild roster"], "guild" },
    { L["PvP lists"], "war" },
    { L["AH scan"], "ah", L["needs the auction house open; else shows the last scan"] },
    { L["Open Torpor Sim window"], "show" },
}

local function buildMain(panel)
    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16); title:SetText(L["Torpor Sim"])
    local status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    status:SetPoint("TOPLEFT", 16, -42)
    local y = -70
    for _, b in ipairs(BUTTONS) do
        local btn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        btn:SetSize(200, 22); btn:SetPoint("TOPLEFT", 16, y); btn:SetText(b[1])
        local cmd = b[2]
        btn:SetScript("OnClick", function() slash(cmd) end)
        if b[3] then
            local note = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            note:SetPoint("LEFT", btn, "RIGHT", 8, 0); note:SetText(b[3])
        end
        y = y - 28
    end
    local site = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    site:SetPoint("TOPLEFT", 16, y - 8)
    site:SetText(L["Paste the strings on aggro.torpor.dk/guild → Import."])
    local function refresh() status:SetText(P.Status() or "") end
    panel:HookScript("OnShow", refresh)
    refresh()
    P.mainBuilt = true
end

local function toggle(key, label, desc, offByDefault)
    return { type = "toggle", label = label, desc = desc,
        get = function() if offByDefault then return opt()[key] == true end return opt()[key] ~= false end,
        set = function(v) opt()[key] = v and true or false; changed() end }
end

local ROWS = {
    { type = "heading", text = L["General"] },
    { type = "toggle", label = L["Show minimap button"],
      get = function() return opt().minimap ~= false end,
      set = function(v) if ns.UI and ns.UI.SetMinimap then ns.UI.SetMinimap(v and true or false) end; changed() end },
    { type = "slider", label = L["Window scale"], min = 60, max = 140, step = 5, format = "%d %%",
      get = function() return math.floor((tonumber(opt().scale) or 1) * 100 + 0.5) end,
      set = function(v) if ns.UI and ns.UI.SetScale then ns.UI.SetScale((tonumber(v) or 100) / 100) end end },
    { type = "heading", text = L["Gear"] },
    toggle("paperdoll", L["Show on character sheet"]),
    toggle("bags", L["Mark in bags"], nil, true),
    toggle("questReward", L["Mark best quest reward"]),
    toggle("nudge", L["Old export reminder"], L["One chat line per session when your export is old"]),
    { type = "dropdown", label = L["Tooltip"], values = { { "on", L["On"] }, { "upgrades", L["Only upgrades"] }, { "off", L["Off"] } },
      get = function() return opt().tip or "on" end,
      set = function(v) opt().tip = v; changed() end },
}

function P.Open() return (call("OpenPanel", MAIN)) end

P.main = call("RegisterPanel", { addon = "TorporSim", key = MAIN, label = L["Torpor Sim"], icon = ICON,
    desc = L["Exports for wowsim.torpor.dk and aggro.torpor.dk"], create = buildMain })
P.settings = call("RegisterPanel", { addon = "TorporSim", key = SETTINGS, label = L["Torpor Sim settings"],
    icon = "Interface\\Icons\\INV_Misc_Gear_01", desc = L["Settings of TorporSim."], settings = ROWS })

-- info bar element, unless TorporSim has a LibDataBroker object (it has none today)
local okL, lib = pcall(function() return _G.LibStub and _G.LibStub("LibDataBroker-1.1", true) end)
local ldb = okL and type(lib) == "table" and lib.GetDataObjectByName and lib:GetDataObjectByName("TorporSim")
if not ldb then
    P.infoBar = call("RegisterInfoBarElement", { addon = "TorporSim", key = "torporsim", label = L["Torpor Sim"], icon = ICON,
        tooltip = function(tip) tip:AddLine(L["Torpor Sim"]); tip:AddLine(P.Status() or "", 1, 1, 1) end,
        onClick = function() P.Open() end })
end
