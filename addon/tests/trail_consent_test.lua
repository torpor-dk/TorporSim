-- Consent "trail": off by default; its Settings box (under farms/podium) sets it; recording in game is a separate setting that stays on.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_trail_upload_is_opt_in_and_the_box_sets_it()
    Mock.reset()
    local ns = Mock.load("Settings", "Consent")
    eq(ns.Consent.Get("trail"), false, "off by default")
    eq(ns.Consent.Answered("trail"), false)
    eq(ns.Settings.Get("trail"), true, "recording in game stays on")
    assert(ns.Consent.TEXT.trail:find("deletes your uploaded trail") and ns.Consent.TEXT.trail:find("Off by default"))
    -- check buttons as plain tables (the mock frame answers every key with a function)
    _G.CreateFrame = function(_, name)
        local b = { scripts = {}, checked = false, Text = { SetText = function(self, t) self.t = t end } }
        function b:SetPoint() end
        function b:SetScript(k, f) self.scripts[k] = f end
        function b:GetScript(k) return self.scripts[k] end
        function b:SetChecked(v) self.checked = v and true or false end
        function b:GetChecked() return self.checked end
        if name then _G[name] = b end
        return b
    end
    local parent = {}
    eq(ns.Consent.FarmsRow(parent, -100), 84, "three boxes")
    local box = _G.TorporSimOptTrailUpload
    assert(box, "the Upload my trail box"); eq(box.Text.t, ns.Consent.TRAIL_LABEL)
    eq(not not box:GetChecked(), false)
    box:SetChecked(true); box:GetScript("OnClick")(box)
    eq(ns.Consent.Get("trail"), true)
    box:SetChecked(false); box:GetScript("OnClick")(box)
    eq(ns.Consent.Get("trail"), false); eq(ns.Consent.Answered("trail"), true, "an explicit No: TorporSync deletes the upload")
    eq(_G.TorporSimDB.comms.consent.trail, false)
    _G.CreateFrame, _G.TorporSimOptTrailUpload = nil, nil -- no leak into later test files
end
-- UI harness 2026-12-11: the panel grew to ~1100 px, so "Upload my trail" and the buttons under it fell below the Settings window's
-- canvas (~600-900 px). The registered panel scrolls: its content (every box) sits in a scroll frame, the panel itself stays short.
function T.test_settings_panel_scrolls()
    Mock.reset()
    local ns = Mock.load("Settings", "Consent")
    ns.Settings.Open(true)
    local S = ns.Settings
    assert(S.panel and S.scroll and S.content, "a scroll frame with the content")
    assert(S.content ~= S.panel, "the boxes are not on the registered panel")
    -- sizes: the UI harness render (04-settings-window) checks the fit; this mock keeps no sizes
end
return T
