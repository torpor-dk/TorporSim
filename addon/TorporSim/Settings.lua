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
    guildLore = true, guildDrops = true, guildQuests = true, reduceMotion = false, fontScale = 100, johnVoice = false, johnSpeaks = true, johnFont = "normal", trail = true, runCard = true, timer = true, toasts = true, levelBurst = true, marketWithAH = true,
    calendarMonth = false, keepGuildChat = true, priceWindow = 7, flightTimer = true, flightLock = false, flightArrow = true, farmPopup = true, farmTips = true,
    rollAdvice = true, rollAutoGreed = false, rollAutoPass = false, rollNeedPct = 1 } -- calendarMonth: the guild calendar opens on the month grid (else this week + next)
local TIMER_MIN, TIMER_MAX = 15, 120
local JOHN_FONTS = { small = true, normal = true, large = true } -- text size of the John window
-- label, key for the options panel checkboxes
local CHECKS = {
    { "sessionPanel", "Show the session panel at login" }, { "tips", "Tips for new players" },
    { "tipsBeyond20", "Show tips beyond level 20" }, { "queueAutoShow", "Show the craft queue beside the trade skill window" },
    { "calendarExport", "Send the game calendar with the export" }, { "exportReminder", "Remind me when my export is old" },
    { "guildLore", "Guild data: zone lore toast on entering a new zone" }, { "guildDrops", "Guild data: drop rate line on item tooltips" },
    { "guildQuests", "Guild data: quest chain lines on quest tooltips" }, { "reduceMotion", "Reduce motion (no fading toasts)" },
    { "toasts", "Show notices as toasts (off: chat lines)" }, { "levelBurst", "Golden burst when you level up" },
    { "johnVoice", "Read John's answers aloud (text to speech)" },
    { "johnSpeaks", "John speaks his answers (needs TorporSync voice)" },
    { "trail", "Record my movement trail in game (uploaded only with \"Upload my trail\")" },
    { "timer", "Dungeon timer: clock, medal times and boss splits in the tracker" },
    { "runCard", "End-of-run card with awards and 3D group models" },
    { "marketWithAH", "Open the market window with the auction house" },
    { "farmPopup", "Show top farms after a scan" }, { "farmTips", "Farm info on mob tooltips" },
    { "keepGuildChat", "Keep guild chat history (this computer only, 14 days)" },
    { "flightTimer", "Flight timer: countdown bar on flight paths" }, { "flightLock", "Lock the flight timer bar in place" },
    { "flightArrow", "After a flight, point the arrow to the next route step" },
    { "rollAdvice", "Loot rolls: John's advice beside the roll frame" },
    { "rollAutoGreed", "Loot rolls: auto greed (or disenchant) on greens that are no upgrade (never BoP)" },
    { "rollAutoPass", "Loot rolls: auto pass on items you cannot use (never BoP)" },
}
local NEED_STEPS = { 0.5, 1, 2, 3, 5 } -- Rolls.lua: John says Need from this gain (% of your gear value)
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
    elseif key == "rollNeedPct" then
        local best = 1
        for _, p in ipairs(NEED_STEPS) do if math.abs(p - (tonumber(v) or 1)) < math.abs(best - (tonumber(v) or 1)) then best = p end end
        v = best
    elseif key == "priceWindow" then v = ({ [1] = 1, [7] = 7, [14] = 14 })[tonumber(v)] or 7 -- PriceRule's average: 24h / 7d / 14d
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

-- the one-time "What's new in 4.18" notice: banner then bullets in chat (no window). Once per NEWS_VERSION; /tsim whatsnew shows it again.
S.NEWS_VERSION = "4.18"
S.BANNER = "|TInterface\\AddOns\\TorporSim\\Media\\whatsnew_banner.tga:72:144|t"
S.NEWS_BULLETS = {
    "Routes and a new arrow: pins for hearth, trainer and dungeon stops",
    "Guild map: guildmates as class-coloured dots",
    "Run card and awards after every dungeon",
    "Dungeon timer with gold, silver and bronze medals",
    "Hall of fame on the guild site",
    "Journey: your levels, deaths and boss kills",
    "Loot browser and dungeon prep in the Dungeons page",
    "John: upgrades and the route planner",
}
function S.ShowNews(force)
    local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    _G.TorporSimDB = d
    if not force and d.newsSeen == S.NEWS_VERSION then return false end
    d.newsSeen = S.NEWS_VERSION
    pcall(print, S.BANNER)
    say("What's new in " .. S.NEWS_VERSION .. ":")
    for _, b in ipairs(S.NEWS_BULLETS) do pcall(print, "  - " .. b) end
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
        S.ShowNews()
        S.ExportReminder()
    elseif e == "PLAYER_REGEN_ENABLED" and S.started then S.ExportReminder() end
end

---------------------------------------------------------------- options panel (one frame: Interface Options category, else standalone)
function build()
    if S.panel then return S.panel end
    local CF = _G.CreateFrame
    if type(CF) ~= "function" then return nil end
    local okf, outer = pcall(CF, "Frame", "TorporSimOptionsPanel", _G.UIParent)
    if not okf or not outer then return nil end
    -- the registered panel scrolls (UI harness 2026-12-11: ~1100 px of boxes ran past the Settings canvas, "Upload my trail" with them);
    -- the boxes sit on `f`, the scroll child
    local oks, sf = pcall(CF, "ScrollFrame", "TorporSimOptionsScroll", outer, "UIPanelScrollFrameTemplate")
    if not oks or not sf then oks, sf = pcall(CF, "ScrollFrame", "TorporSimOptionsScroll", outer) end
    local f = oks and sf and CF("Frame", nil, sf) or outer
    S.panel, S.scroll, S.content, S.boxes = outer, oks and sf or nil, f, {}
    outer.name = "TorporSim"
    pcall(function()
        outer:SetSize(400, 560)
        if S.scroll then sf:SetPoint("TOPLEFT", 0, -4); sf:SetPoint("BOTTOMRIGHT", -28, 4); sf:SetScrollChild(f) end
        f:SetSize(380, 40 + #CHECKS * 26 + 166)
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
        local cb = CF("Button", "TorporSimOptClearChat", f, "UIPanelButtonTemplate") -- wipes the kept guild chat (GuildChat.lua)
        cb:SetSize(130, 22); cb:SetPoint("LEFT", fb, "RIGHT", 8, 0); cb:SetText("Clear chat history")
        cb:SetScript("OnClick", function() if ns.GuildChat then ns.GuildChat.Clear() end end)
        local pw = CF("Button", "TorporSimOptPriceWindow", f, "UIPanelButtonTemplate") -- PriceRule.lua: the average for posting prices
        pw:SetSize(260, 22); pw:SetPoint("TOPLEFT", fb, "BOTTOMLEFT", 0, -6)
        pw:SetScript("OnClick", function() S.Set("priceWindow", ({ [1] = 7, [7] = 14, [14] = 1 })[S.Get("priceWindow")]); S.Refresh() end)
        S.windowBtn = pw
        local rn = CF("Button", "TorporSimOptRollNeed", f, "UIPanelButtonTemplate") -- Rolls.lua: John's Need threshold
        rn:SetSize(260, 22); rn:SetPoint("TOPLEFT", pw, "BOTTOMLEFT", 0, -6)
        rn:SetScript("OnClick", function()
            local cur, nx = S.Get("rollNeedPct"), NEED_STEPS[1]
            for i, p in ipairs(NEED_STEPS) do if p == cur then nx = NEED_STEPS[i % #NEED_STEPS + 1] end end
            S.Set("rollNeedPct", nx); S.Refresh()
        end)
        S.needBtn = rn
        -- the main window's scale, 50 % to 150 % in 10 % steps (left click up, right click down; wraps): UI.SetScale saves it
        local sc = CF("Button", "TorporSimOptScale", f, "UIPanelButtonTemplate")
        sc:SetSize(80, 22); sc:SetPoint("LEFT", rn, "RIGHT", 6, 0) -- ends at x 366, inside the 380 px panel
        if sc.RegisterForClicks then pcall(sc.RegisterForClicks, sc, "LeftButtonUp", "RightButtonUp") end
        sc:SetScript("OnClick", function(_, btn) S.StepScale(btn == "RightButton" and -1 or 1); S.Refresh() end)
        S.scaleBtn = sc
        outer.refresh = S.Refresh
        outer:SetScript("OnShow", S.Refresh)
        local extra = ns.Crafts and ns.Crafts.SettingsRows and select(2, pcall(ns.Crafts.SettingsRows, f, -50 - #CHECKS * 26 - 140)) -- legacy talent ranks (Crafts.lua)
        if tonumber(extra) then f:SetHeight(f:GetHeight() + extra) end
        local gx = ns.GuildPrices and ns.GuildPrices.SettingsRow and select(2, pcall(ns.GuildPrices.SettingsRow, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0))) -- "Share AH prices with the guild" (consent "prices")
        if tonumber(gx) then f:SetHeight(f:GetHeight() + gx) end
        local px = ns.Personal and ns.Personal.SettingsRow and select(2, pcall(ns.Personal.SettingsRow, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0) - (tonumber(gx) or 0))) -- consent "personal"
        if tonumber(px) then f:SetHeight(f:GetHeight() + px) end
        local fx = ns.Consent and ns.Consent.FarmsRow and select(2, pcall(ns.Consent.FarmsRow, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0) - (tonumber(gx) or 0) - (tonumber(px) or 0))) -- consent "farms"
        if tonumber(fx) then f:SetHeight(f:GetHeight() + fx) end
        local wx = ns.Rolls and ns.Rolls.SettingsRow and select(2, pcall(ns.Rolls.SettingsRow, f, -50 - #CHECKS * 26 - 140 - (tonumber(extra) or 0) - (tonumber(gx) or 0) - (tonumber(px) or 0) - (tonumber(fx) or 0))) -- consent "wants"
        if tonumber(wx) then f:SetHeight(f:GetHeight() + wx) end
    end)
    return outer
end

-- one 10 % step of the main window's scale (dir 1 up, -1 down), wrapping 150 % <-> 50 % -> the new scale
function S.StepScale(dir)
    local U = ns.UI
    if not (U and U.SetScale) then return nil end
    local d = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.ui) == "table" and _G.TorporSimDB.ui or {}
    local cur = tonumber(d.scale) or 1
    local nx = math.floor(cur * 10 + 0.5) / 10 + (dir or 1) * 0.1
    if nx > U.SCALE_MAX + 0.001 then nx = U.SCALE_MIN elseif nx < U.SCALE_MIN - 0.001 then nx = U.SCALE_MAX end
    return U.SetScale(nx)
end
function S.Refresh()
    if S.scaleBtn then
        local d = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.ui) == "table" and _G.TorporSimDB.ui or {}
        pcall(S.scaleBtn.SetText, S.scaleBtn, string.format("Scale %d%%", math.floor((tonumber(d.scale) or 1) * 100 + 0.5)))
        S.scaleBtn.tooltipText = "Window scale (50 % to 150 %): left click bigger, right click smaller"
    end
    if S.windowBtn then local w = S.Get("priceWindow"); pcall(S.windowBtn.SetText, S.windowBtn, "Posting price: average over " .. (w == 1 and "24 hours" or w .. " days")) end
    if S.needBtn then pcall(S.needBtn.SetText, S.needBtn, string.format("Loot rolls: John says Need from +%s%% gear", tostring(S.Get("rollNeedPct")))) end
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
