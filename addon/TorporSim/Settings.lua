-- TorporSim: settings (/tsim options, Interface Options), "what's new" once per update and the gentle export reminder.
-- Stored per account in TorporSimDB.settings (defaults below); other modules read ns.Settings.Get(key) lazily, so a missing
-- Settings.lua changes nothing. Every client call under pcall; nothing runs in combat.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.Settings = S

local DEFAULTS = { sessionPanel = false, tips = true, tipsBeyond20 = false, queueAutoShow = true, calendarExport = true,
    exportReminder = true, timerDefault = 30,
    guildLore = true, guildDrops = true, guildQuests = true, reduceMotion = false, fontScale = 100, johnVoice = false, johnSpeaks = true, johnFont = "normal" }
local TIMER_MIN, TIMER_MAX = 15, 120
local JOHN_FONTS = { small = true, normal = true, large = true } -- text size of the John window
-- label, key for the options panel checkboxes
local CHECKS = {
    { "sessionPanel", "Show the session panel at login" }, { "tips", "Tips for new players" },
    { "tipsBeyond20", "Show tips beyond level 20" }, { "queueAutoShow", "Show the craft queue beside the trade skill window" },
    { "calendarExport", "Send the game calendar with the export" }, { "exportReminder", "Remind me when my export is old" },
    { "guildLore", "Guild data: zone lore toast on entering a new zone" }, { "guildDrops", "Guild data: drop rate line on item tooltips" },
    { "guildQuests", "Guild data: quest chain lines on quest tooltips" }, { "reduceMotion", "Reduce motion (no fading toasts)" },
    { "johnVoice", "Read John's answers aloud (text to speech)" },
    { "johnSpeaks", "John speaks his answers (needs TorporSync voice)" },
}
local NEWS = { -- ascending: { major*1000+minor, line }
    { 4011, "4.11: craft queue - queue recipes on aggro.torpor.dk and craft them from a panel beside the trade skill window." },
    { 4012, "4.12: calendar export - holidays, battleground weekends and raid resets go to the guild site." },
    { 4013, "4.13: /tsim session (panel, play timer), /tsim tips for new players, and /tsim options." },
    { 4014, "4.14: every boss kill now counts for guild challenges and achievements, no matter how many you kill (dungeon, raid and boss challenges)." },
    { 4015, "4.15: one TorporSim window (/tsim guild open) with Dungeons & raids, Talents, Levelling, Challenges, Achievements and Calendar. Guild members: get TorporSim_Guild from aggro.torpor.dk for the data." },
}

local function now() return (_G.time or os.time)() end
local function call(name, ...)
    local f = _G[name]
    if type(f) ~= "function" then return nil end
    local ok, a = pcall(f, ...)
    if ok then return a end
end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.settings) ~= "table" then d.settings = {} end
    return d.settings
end

function S.Get(key)
    local v, d = db()[key], DEFAULTS[key]
    if type(v) ~= type(d) then return d end
    if key == "timerDefault" then return math.max(TIMER_MIN, math.min(TIMER_MAX, math.floor(v))) end
    return v
end
function S.Set(key, v)
    if DEFAULTS[key] == nil then return end
    if key == "timerDefault" then v = math.max(TIMER_MIN, math.min(TIMER_MAX, math.floor(tonumber(v) or DEFAULTS[key])))
    elseif key == "fontScale" then -- 90/100/115/130 %: the nearest step
        local best = 100
        for _, p in ipairs({ 90, 100, 115, 130 }) do if math.abs(p - (tonumber(v) or 100)) < math.abs(best - (tonumber(v) or 100)) then best = p end end
        v = best
    elseif key == "johnFont" then v = JOHN_FONTS[v] and v or DEFAULTS.johnFont
    else v = v and true or false end
    db()[key] = v
    return v
end

---------------------------------------------------------------- what's new + export reminder
local function toc()
    local get = (_G.C_AddOns and _G.C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
    if type(get) ~= "function" then return nil end
    local ok, v = pcall(get, "TorporSim", "Version")
    return ok and type(v) == "string" and v or nil
end
local function num(ver)
    local a, b = tostring(ver or ""):match("^(%d+)%.(%d+)")
    return a and tonumber(a) * 1000 + tonumber(b) or nil
end

function S.WhatsNew()
    local v = toc()
    local cur = num(v)
    if not cur then return end
    local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    _G.TorporSimDB = d
    if d.lastSeenVersion == v then return end
    local last = num(d.lastSeenVersion) or 0
    d.lastSeenVersion = v
    local lines = {}
    for _, n in ipairs(NEWS) do if n[1] > last and n[1] <= cur then lines[#lines + 1] = n[2] end end
    for i = math.max(1, #lines - 2), #lines do say(lines[i]) end
    if #lines > 0 then say("Type /tsim help for every command.") end
    return true
end

local function inCombat()
    local c = call("InCombatLockdown")
    return c and true or false
end
local reminded
-- returns true when the line was printed; waits (false) while in combat
function S.ExportReminder()
    if reminded or not S.Get("exportReminder") then return end
    local C = ns.Chars
    local chars = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.chars
    local key = type(C) == "table" and C.Key and C.Key()
    local e = type(chars) == "table" and key and chars[key]
    local t = type(e) == "table" and tonumber(e.export)
    if not t then return end
    local age = now() - t
    if age <= 3 * 86400 then return end
    local day = math.floor(now() / 86400)
    local d = _G.TorporSimDB
    if d.lastReminderDay == day then return end
    if inCombat() then return false end
    reminded, d.lastReminderDay = true, day
    say(string.format("Your guild page data is %d days old - /tsim export", math.floor(age / 86400)))
    return true
end

local build
function S.OnEvent(e)
    if e == "PLAYER_ENTERING_WORLD" then
        if S.started then return end
        S.started = true
        pcall(S.Register)
        S.WhatsNew()
        S.ExportReminder()
    elseif e == "PLAYER_REGEN_ENABLED" and S.started then S.ExportReminder() end
end

---------------------------------------------------------------- options panel (one frame: Interface Options category, else standalone)
function build()
    if S.panel then return S.panel end
    local CF = _G.CreateFrame
    if type(CF) ~= "function" then return nil end
    local okf, f = pcall(CF, "Frame", "TorporSimOptionsPanel", _G.UIParent)
    if not okf or not f then return nil end
    S.panel, S.boxes = f, {}
    pcall(function()
        f.name = "TorporSim"
        f:SetSize(380, 40 + #CHECKS * 26 + 110)
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", 16, -16); title:SetText("TorporSim")
        for i, c in ipairs(CHECKS) do
            local cb = CF("CheckButton", "TorporSimOpt" .. c[1], f, "InterfaceOptionsCheckButtonTemplate")
            cb:SetPoint("TOPLEFT", 16, -20 - i * 26)
            local t = cb.Text or _G["TorporSimOpt" .. c[1] .. "Text"]
            if t then t:SetText(c[2]) end
            cb:SetScript("OnClick", function(self) S.Set(c[1], self:GetChecked() and true or false) end)
            S.boxes[c[1]] = cb
        end
        local sl = CF("Slider", "TorporSimOptTimer", f, "OptionsSliderTemplate")
        sl:SetPoint("TOPLEFT", 20, -50 - #CHECKS * 26 - 14); sl:SetWidth(260)
        sl:SetMinMaxValues(TIMER_MIN, TIMER_MAX); sl:SetValueStep(5)
        if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
        local lbl = _G.TorporSimOptTimerText
        local function paint(v) if lbl then lbl:SetText("Parent timer default: " .. math.floor(v) .. " min") end end
        sl:SetScript("OnValueChanged", function(_, v) paint(v); S.Set("timerDefault", v) end)
        S.slider, S.paint = sl, paint
        local fb = CF("Button", "TorporSimOptJohnFont", f, "UIPanelButtonTemplate") -- John window text size: small > normal > large
        fb:SetSize(220, 22); fb:SetPoint("TOPLEFT", 20, -50 - #CHECKS * 26 - 50)
        fb:SetScript("OnClick", function()
            local nx = { small = "normal", normal = "large", large = "small" }
            S.Set("johnFont", nx[S.Get("johnFont")])
            S.Refresh()
            if ns.John and ns.John.ApplyFont then pcall(ns.John.ApplyFont) end
        end)
        S.fontBtn = fb
        f.refresh = S.Refresh
        f:SetScript("OnShow", S.Refresh)
    end)
    return f
end

function S.Refresh()
    if S.fontBtn then pcall(S.fontBtn.SetText, S.fontBtn, "John window text size: " .. S.Get("johnFont")) end
    for k, cb in pairs(S.boxes or {}) do pcall(cb.SetChecked, cb, S.Get(k)) end
    if S.slider then pcall(S.slider.SetValue, S.slider, S.Get("timerDefault")); if S.paint then pcall(S.paint, S.Get("timerDefault")) end end
end

-- Settings API (canvas category) when the client has it, else the deprecated InterfaceOptions category
function S.Register()
    local f = build()
    if not f or S.cat or S.registered then return end
    local St = _G.Settings
    if type(St) == "table" and type(St.RegisterCanvasLayoutCategory) == "function" and type(St.RegisterAddOnCategory) == "function" then
        local ok, cat = pcall(St.RegisterCanvasLayoutCategory, f, "TorporSim")
        if ok and cat then pcall(St.RegisterAddOnCategory, cat); S.cat = cat; return end
    end
    if _G.InterfaceOptions_AddCategory then S.registered = pcall(_G.InterfaceOptions_AddCategory, f) end
end

function S.Open(registerOnly)
    local f = build()
    if not f then return say("settings panel is not available - settings live in TorporSimDB.settings") end
    pcall(S.Register)
    if registerOnly then return end
    if S.cat and type(_G.Settings) == "table" and type(_G.Settings.OpenToCategory) == "function" then
        local id = type(S.cat.GetID) == "function" and S.cat:GetID() or S.cat.ID or S.cat
        if pcall(_G.Settings.OpenToCategory, id) then return end
    end
    if _G.InterfaceOptions_AddCategory then
        if not S.registered then S.registered = pcall(_G.InterfaceOptions_AddCategory, f) end
        local open = _G.InterfaceOptionsFrame_OpenToCategory
        if registerOnly then return end
        if S.registered and type(open) == "function" then pcall(open, f); pcall(open, f); return end -- the client needs it twice
    end
    if registerOnly then return end
    pcall(function()
        if not S.standalone then
            S.standalone = true
            f:SetPoint("CENTER"); f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton"); f:SetClampedToScreen(true)
            f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
            if ns.Theme and ns.Theme.Backdrop then pcall(ns.Theme.Backdrop, f, ns.Theme.C.panel, ns.Theme.C.border) end
            local x = _G.CreateFrame("Button", nil, f, "UIPanelCloseButton"); x:SetPoint("TOPRIGHT", 0, 0)
            if _G.UISpecialFrames then table.insert(_G.UISpecialFrames, "TorporSimOptionsPanel") end
        end
        if f:IsShown() then f:Hide() else f:Show() end
    end)
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(S.OnEvent, e) end)
        S.frame = f
    end)
end

return S
