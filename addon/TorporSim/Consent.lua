-- TorporSim: opt-in for everything that talks to guildmates. Nothing is sent until the player said Yes (Comm.Send checks Consent.Get).
-- Adapted from the pattern of Olympus/Consent.lua (first-open question in plain words after login, never in combat or an instance,
-- asked once per question). Copyright (c) 2026 Olympus addon contributors, MIT (see NOTICE). Stored in TorporSimDB.comms.consent
-- (true / false / absent = never answered). Two questions:
--   net    talk to guildmates' TorporSim on the guild addon channel: version hello, pass on signed site news
--   activity  short activity notes to guildmates (level-ups, dungeon clears, profession milestones, /tsim lfg)
--   relay  let guildmates relay my progress (my export, encrypted and signed with my personal key) and my feedback
--   prices share my AH scan prices with guildmates and take theirs (GuildPrices.lua)
--   farms  TorporSync shares my own loot per mob (Farms.lua farmLoot) with the guild site's Gold farms page
--   trail  TorporSync uploads my movement trail and its events (Trail.lua, TrailEvents.lua) to the site's Map replay (only I see it);
--          recording in game stays on regardless (Settings "trail"); turning it off makes TorporSync delete what it uploaded
--   podium TorporSync adds the podium of my guild runs (RunCard.lua Entry podium/bossPods) to the run upload; asked after a guild run
--          and (text version 2) the guild run's boss fight replays (FightReplay.lua); my fight track to guildmates' TorporSim (Comm "F")
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = {}
ns.Consent = C

C.TEXT = {
    net = "TorporSim can talk to the TorporSim of your guildmates over the guild addon channel: it says hello (your TorporSim version, and whether TorporSync runs here) and passes on signed news from aggro.torpor.dk. Nothing goes outside your guild, nothing about your character is shared by this. Allow it?",
    relay = "Let guildmates relay your progress? Your export is encrypted and signed with your personal key, so the guildmates who pass it on cannot read or change it. Only a guildmate running TorporSync uploads it to aggro.torpor.dk. Allow it?",
    activity = "Share short activity notes with guildmates' TorporSim: level-ups, dungeon clears, profession milestones and your /tsim lfg note. Nothing else.",
    position = "Share your map position with guildmates' TorporSim and the guild site map (guild only). Off by default.",
    prices = "Share AH prices with the guild: after your auction house scans, the lowest price, market value and quantity per item go to guildmates' TorporSim, and theirs come to you. With TorporSync, your price history is also kept on the guild server (aggro.torpor.dk, guild only) for up to 400 days: hourly points for 14 days, daily summaries for 400 days. The price ladder of your newest scan (the cheapest listings per item) is kept there too, until a newer scan replaces it, at most 14 days. Turning this off deletes what you shared from the server. Off by default.",
    farms = "Share your loot per mob with the guild (needs TorporSync): kills, coin and items you looted per mob go to aggro.torpor.dk's Gold farms page (guild only), merged with guildmates'. Off by default.",
    podium = "Share the podium of your guild runs (needs TorporSync): when most of your group are guildmates, the run's top 3 in damage, healing, damage taken, interrupts and dispels (with their numbers), the numbers on everyone's run awards (like \"1.2M damage\") and the top 3 of each boss fight go to aggro.torpor.dk with the run, where only guild members can see them. Boss fights of those runs go too, as a fight replay: where each of you stood and your health, second by second, as far as the game shows it (your TorporSim also sends your own place in a fight to guildmates' TorporSim, after the fight). Players outside the guild are never named there, only their class. Off by default.",
    trail = "Upload my trail (needs TorporSync): where your characters went (map, position, time, dungeon visits) and the trail's events (level-ups, boss kills, rares, battlegrounds, your PvP kills and deaths, naming the other player or creature) go to aggro.torpor.dk's Map replay. Only you see them there; you may share the positions with the guild, never the events. Events are kept at most a year. Turning this off deletes your uploaded trail from the server at TorporSync's next sync (after a /reload or logout). TorporSim keeps recording in game either way. Off by default.",
    wants = "Show guildmates the items you want (needs TorporSync): the items in your Gear Planner, your current spec's gear sets and your journal stars, each with how much it would help you, go to aggro.torpor.dk for guild members only. Their TorporSim's loot roll advice can then say \"Bo wants it\". Nothing else of yours goes with it. Turning this off deletes the list from the site. Off by default.",
    personal = "Personal data, only you see it: your bags, bank, gold ledger, gear sets, reputation, quest and book progress, writ plan and John's to-do go into your export so your Me page on aggro.torpor.dk can show them. Only you see them there, never the guild. Off by default.",
}
C.LOGIN_WAIT = 45
C.PAD_GRACE = 2 -- seconds a pad-focused consent popup ignores A/B (Ask)
-- the text version a Yes was given under (TorporSimDB.comms.ver[key]); a Yes under an older text is asked again (C.Reask). prices 2: the
-- text names the guild server's retention and the ladder upload (TorporSync uploads ladders only under 2)
C.VERSION = { prices = 2, podium = 2 } -- podium 2: the text names fight replays (TorporSync uploads them only under 2)

local function now() return (_G.time or os.time)() end
local function state()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.comms) ~= "table" then d.comms = {} end
    local c = d.comms
    if type(c.consent) ~= "table" then c.consent = {} end
    if type(c.asked) ~= "table" then c.asked = {} end
    if type(c.ver) ~= "table" then c.ver = {} end
    return c
end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end

-- true only after an explicit Yes
function C.Get(key) return state().consent[key] == true end
function C.Answered(key) return state().consent[key] ~= nil end
function C.Set(key, v)
    if not C.TEXT[key] then return false end
    local s = state()
    s.consent[key] = v and true or false
    s.asked[key] = now()
    s.ver[key] = C.VERSION[key]
    if ns.Fire then ns.Fire("CONSENT") end
    return true
end

local function busy()
    local f = _G.InCombatLockdown
    if type(f) == "function" and f() then return true end
    local g = _G.IsInInstance
    if type(g) == "function" then local ok, inst = pcall(g); if ok and inst then return true end end
    return false
end

-- asks key once (never again after an answer or an earlier ask); false when it cannot ask now (busy, no popup API)
function C.Ask(key, after)
    local s = state()
    if not C.TEXT[key] or s.consent[key] ~= nil or s.asked[key] or busy() then return false end
    if type(_G.StaticPopup_Show) ~= "function" or type(_G.StaticPopupDialogs) ~= "table" then return false end
    -- one question at a time: showing another over a visible one would reuse it and fire its OnCancel ("override"), answering it No
    -- without a click; the caller retries later. Each answer goes to its own key. Only a click on No is a No: StaticPopup_Show also
    -- calls OnCancel (reason nil) when it shows nothing (dead/ghost: whileDead false, a cinematic, all popup frames busy) and with
    -- "override" from a reuse or the logout countdown
    local shownNow = _G.StaticPopup_Visible
    if type(shownNow) == "function" then local ok, up = pcall(shownNow, "TORPORSIM_CONSENT"); if ok and up then return false end end
    -- Forever's pad UI still hands focus to this popup when the panel the player was in closes (FrameControlsManager:FrameHidden
    -- focuses the next shown frame, skipGamepadAutoFocus or not); the popup then takes A (Yes) and B (No). A press in its first
    -- C.PAD_GRACE seconds of pad focus answers nothing and keeps it open (StaticPopup_OnClick hides only when the handler returns false)
    local padSince
    local function early(dlg)
        if not (type(dlg) == "table" and dlg.gamepadFocused) then return false end
        return not padSince or (_G.GetTime or os.clock)() - padSince < C.PAD_GRACE
    end
    _G.StaticPopupDialogs["TORPORSIM_CONSENT"] = {
        text = "TorporSim: %s", button1 = _G.YES or "Yes", button2 = _G.NO or "No", timeout = 0, whileDead = false, hideOnEscape = false,
        noCancelOnReuse = true, skipGamepadAutoFocus = true, -- not player-triggered: a stray pad press must not answer it
        OnUpdate = function(dlg)
            if type(dlg) == "table" and dlg.gamepadFocused then padSince = padSince or (_G.GetTime or os.clock)() else padSince = nil end
        end,
        OnAccept = function(dlg) if early(dlg) then return true end C.Set(key, true); if after then pcall(after, true) end end,
        OnCancel = function(dlg, _, reason)
            if reason == "override" then state().asked[key] = nil; return end -- taken away unanswered (logout countdown): asked again
            if reason ~= "clicked" then return end
            if early(dlg) then return true end
            C.Set(key, false); if after then pcall(after, false) end
        end,
    }
    s.asked[key] = now()
    local ok, dlg = pcall(_G.StaticPopup_Show, "TORPORSIM_CONSENT", C.TEXT[key])
    if not (ok and dlg) then s.asked[key] = nil; return false end -- nothing shown: not asked, the caller retries
    return true
end

-- a Yes under the current text
function C.Current(key) local s = state(); return s.consent[key] == true and (s.ver[key] or 1) >= (C.VERSION[key] or 1) end
-- a Yes given under an older text: asked again, once a login until answered (a popup lost to /reload or a disconnect comes back);
-- busy (combat, instance): retried every minute. Until answered it stays a Yes for the old use only. -> the key asked, or nil
function C.Reask()
    local s = state()
    if C.reaskShown then return nil end
    for key in pairs(C.VERSION) do
        if s.consent[key] == true and not C.Current(key) then
            local asked = s.asked[key]
            s.consent[key], s.asked[key] = nil, nil -- Ask only asks an unanswered, never asked question
            local ok = C.Ask(key)
            if s.consent[key] == nil then s.consent[key] = true end -- an answer given meanwhile stands
            if ok then C.reaskShown = key; return key end
            s.asked[key] = asked
            if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(60, C.Reask) end
            return nil
        end
    end
end

-- first run: one question after login, retried every minute until it could be asked
function C.FirstRun()
    if C.Answered("net") or state().asked.net then return C.Reask() end
    if not C.Ask("net") and _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(60, C.FirstRun) end
end

function C.Command(arg)
    arg = tostring(arg or ""):lower()
    local key, val = arg:match("^(%a+)%s+(%a+)$")
    if key and C.TEXT[key] and (val == "on" or val == "off") then
        C.Set(key, val == "on"); return say(key .. (val == "on" and " is on" or " is off"))
    end
    for _, k in ipairs({ "net", "relay", "activity", "position", "prices", "personal", "farms", "podium", "trail", "wants" }) do
        say(k .. ": " .. (C.Get(k) and "on" or (C.Answered(k) and "off" or "not asked yet")))
    end
    say("/tsim comms net on|off, /tsim comms relay on|off, /tsim comms activity on|off, /tsim comms position on|off, /tsim comms prices on|off, /tsim comms personal on|off, /tsim comms farms on|off, /tsim comms podium on|off, /tsim comms trail on|off, /tsim comms wants on|off")
end

-- the Settings panel boxes for consent "farms" and "podium" (Settings.lua puts them under the other consent boxes) -> their height
C.FARMS_LABEL = "Share my farm loot with the guild (kills and drops per mob)"
C.PODIUM_LABEL = "Share my guild runs' podium with the guild site (outsiders by class only)"
C.TRAIL_LABEL = "Upload my trail to my Map replay (only I see it; off deletes it from the server)"
function C.FarmsRow(parent, y)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptGuildFarms", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local t = cb.Text or _G.TorporSimOptGuildFarmsText
    if t then t:SetText(C.FARMS_LABEL) end
    cb:SetScript("OnClick", function(self) C.Set("farms", self:GetChecked() and true or false) end)
    cb:SetScript("OnShow", function(self) self:SetChecked(C.Get("farms")) end)
    cb:SetChecked(C.Get("farms"))
    local pb = _G.CreateFrame("CheckButton", "TorporSimOptGuildPodium", parent, "InterfaceOptionsCheckButtonTemplate") -- consent "podium", same box
    pb:SetPoint("TOPLEFT", 16, y - 28)
    local pt = pb.Text or _G.TorporSimOptGuildPodiumText
    if pt then pt:SetText(C.PODIUM_LABEL) end
    pb:SetScript("OnClick", function(self) C.Set("podium", self:GetChecked() and true or false) end)
    pb:SetScript("OnShow", function(self) self:SetChecked(C.Get("podium")) end)
    pb:SetChecked(C.Get("podium"))
    local tb = _G.CreateFrame("CheckButton", "TorporSimOptTrailUpload", parent, "InterfaceOptionsCheckButtonTemplate") -- consent "trail"
    tb:SetPoint("TOPLEFT", 16, y - 56)
    local tt = tb.Text or _G.TorporSimOptTrailUploadText
    if tt then tt:SetText(C.TRAIL_LABEL) end
    tb:SetScript("OnClick", function(self) C.Set("trail", self:GetChecked() and true or false) end)
    tb:SetScript("OnShow", function(self) self:SetChecked(C.Get("trail")) end)
    tb:SetChecked(C.Get("trail"))
    return 84
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
        f:SetScript("OnEvent", function(self)
            self:UnregisterEvent("PLAYER_ENTERING_WORLD")
            if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(C.LOGIN_WAIT, C.FirstRun) end
        end)
    end)
end
return C
