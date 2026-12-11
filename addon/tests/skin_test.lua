-- owner-art skin: page -> icon map, role icons, toast stack (max 3, 6 s, click), notice fallback to chat, level-up burst setting.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "SetTexture" then return function(s, x) s.tex = x end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "CreateAnimationGroup" or k == "CreateAnimation" then return nil end
        if k:find("^%l") then return nil end -- lowercase = data field (ag, gen, entry), not a method
        return function(s) return s end
    end })
end

local timers, printed
local function setup(files)
    Mock.reset()
    timers, printed = {}, {}
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.C_Timer = { After = function(s, fn) timers[#timers + 1] = { s = s, fn = fn } end }
    _G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
    local ns = Mock.load(unpack(files or { "Settings" }))
    return ns, ns.Theme
end

function T.test_page_icon_mapping()
    local _, Th = setup()
    local m = "Interface\\AddOns\\TorporSim\\Media\\page_"
    local want = { gdungeons = "dungeons", gtalents = "talents", glevel = "levelling", gchallenges = "challenges", gachievements = "achievements",
        gcalendar = "calendar", gear = "gear", liste = "droplist", io = "importexport", where = "map", journey = "journey", settings = "settings",
        guildmap = "map", trail = "map", guildroster = "guild", chars = "characters", attune = "attunements", bis = "bis" }
    for k, n in pairs(want) do assert(Th.PageIcon(k) == m .. n .. ".tga", k .. " -> " .. tostring(Th.PageIcon(k))) end
    for _, k in ipairs({ "nonsense", "" }) do assert(Th.PageIcon(k) == nil, k) end
end

function T.test_role_icons()
    local _, Th = setup()
    assert(Th.RoleIcon("TANK"):find("role_tank.tga", 1, true) and Th.RoleIcon("HEALER"):find("role_healer", 1, true))
    assert(Th.RoleIcon("DAMAGER"):find("role_dps", 1, true) and Th.RoleIcon("NONE") == nil and Th.RoleTag("NONE") == "")
    assert(Th.RoleTag("TANK", 12):find("|T.-role_tank.tga:12|t "))
end

function T.test_toast_stack_max_three_newest_first_and_expiry()
    local _, Th = setup()
    local e = {}
    for i = 1, 4 do e[i] = Th.Toast("t" .. i, "x", true, "icon" .. i) end
    assert(#Th.toasts == 3, #Th.toasts)
    assert(Th.toasts[1] == e[4] and Th.toasts[3] == e[2], "oldest dropped, newest on top")
    assert(e[1].frame == e[4].frame and e[4].frame.shown == true, "dropped toast frame is reused by the newest")
    assert(#Th.toastFrames == 3, "frames are reused: " .. #Th.toastFrames)
    -- every toast has a 6 s timer; firing the first one's removes only that toast
    local n6 = 0
    for _, t in ipairs(timers) do if t.s == 6 then n6 = n6 + 1 end end
    assert(n6 == 4, n6)
    timers[#timers - 3].fn() -- toast 1: already gone, no error, no effect
    assert(#Th.toasts == 3)
    timers[#timers - 2].fn() -- toast 2
    assert(#Th.toasts == 2 and Th.toasts[2] == e[3] and e[2].frame.entry ~= e[2])
    timers[#timers].fn(); timers[#timers - 1].fn()
    assert(#Th.toasts == 0)
end

function T.test_toast_click_dismisses()
    local _, Th = setup()
    local a, b = Th.Toast("a", "", true), Th.Toast("b", "", true)
    b.frame.scripts.OnClick(b.frame)
    assert(#Th.toasts == 1 and Th.toasts[1] == a and b.frame.shown == false)
end

function T.test_no_frames_no_toast()
    local _, Th = setup()
    _G.CreateFrame = nil
    assert(Th.Toast("a", "b") == nil)
end

function T.test_notice_falls_back_to_chat_when_toasts_off()
    local ns, Th = setup()
    assert(Th.Notice("John", "answer", "ic") == true and #Th.toasts == 1 and #printed == 0)
    ns.Settings.Set("toasts", false)
    assert(Th.Notice("John", "answer 2", "ic") == false and #Th.toasts == 1)
    assert(printed[1] and printed[1]:find("John: answer 2", 1, true), printed[1])
end

function T.test_level_up_burst_setting()
    local ns = setup({ "Settings", "LevelUp" })
    local LU = ns.LevelUp
    assert(ns.Settings.Get("levelBurst") == true, "default on")
    assert(LU.OnLevel(42) == true and LU.OnLevel(43) == true)
    ns.Settings.Set("levelBurst", false)
    assert(LU.Enabled() == false and LU.OnLevel(44) == false)
    ns.Settings.Set("levelBurst", true)
    assert(LU.OnLevel(45) == true)
end

return T
