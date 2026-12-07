-- TorporSim: opt-in for everything that talks to guildmates. Nothing is sent until the player said Yes (Comm.Send checks Consent.Get).
-- Adapted from the pattern of Olympus/Consent.lua (first-open question in plain words after login, never in combat or an instance,
-- asked once per question). Copyright (c) 2026 Olympus addon contributors, MIT (see NOTICE). Stored in TorporSimDB.comms.consent
-- (true / false / absent = never answered). Two questions:
--   net    talk to guildmates' TorporSim on the guild addon channel: version hello, pass on signed site news
--   relay  let guildmates relay my progress (my export, encrypted and signed with my personal key) and my feedback
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = {}
ns.Consent = C

C.TEXT = {
    net = "TorporSim can talk to the TorporSim of your guildmates over the guild addon channel: it says hello (your TorporSim version, and whether TorporSync runs here) and passes on signed news from aggro.torpor.dk. Nothing goes outside your guild, nothing about your character is shared by this. Allow it?",
    relay = "Let guildmates relay your progress? Your export is encrypted and signed with your personal key, so the guildmates who pass it on cannot read or change it. Only a guildmate running TorporSync uploads it to aggro.torpor.dk. Allow it?",
}
C.LOGIN_WAIT = 45

local function now() return (_G.time or os.time)() end
local function state()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.comms) ~= "table" then d.comms = {} end
    local c = d.comms
    if type(c.consent) ~= "table" then c.consent = {} end
    if type(c.asked) ~= "table" then c.asked = {} end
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
    _G.StaticPopupDialogs["TORPORSIM_CONSENT"] = {
        text = "TorporSim: %s", button1 = _G.YES or "Yes", button2 = _G.NO or "No", timeout = 0, whileDead = false, hideOnEscape = false,
        OnAccept = function() C.Set(C.asking, true); if after then pcall(after, true) end end,
        OnCancel = function() C.Set(C.asking, false); if after then pcall(after, false) end end,
    }
    C.asking = key
    s.asked[key] = now()
    local ok = pcall(_G.StaticPopup_Show, "TORPORSIM_CONSENT", C.TEXT[key])
    return ok
end

-- first run: one question after login, retried every minute until it could be asked
function C.FirstRun()
    if C.Answered("net") or state().asked.net then return end
    if not C.Ask("net") and _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(60, C.FirstRun) end
end

function C.Command(arg)
    arg = tostring(arg or ""):lower()
    local key, val = arg:match("^(%a+)%s+(%a+)$")
    if key and C.TEXT[key] and (val == "on" or val == "off") then
        C.Set(key, val == "on"); return say(key .. (val == "on" and " is on" or " is off"))
    end
    for _, k in ipairs({ "net", "relay" }) do
        say(k .. ": " .. (C.Get(k) and "on" or (C.Answered(k) and "off" or "not asked yet")))
    end
    say("/tsim comms net on|off, /tsim comms relay on|off")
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
