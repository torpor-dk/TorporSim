-- Strip.lua: the screenshot question channel. The cell matrix is the contract with torporsync/src/strip.rs: the golden files
-- torporsync/fixtures/strip_{payload,matrix}.txt are produced here (UPDATE_GOLDEN=1 luajit tests/run.lua) and decoded there after a JPEG round trip.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local fixtures = here .. "/../../torporsync/fixtures/"

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local fixedPayload = 'sess1234|q0001|{"q":"where do I get linen cloth, Bj\195\182rn? || \\"now\\"","zone":"Redridge Mountains","x":30.1,"y":44.6,"level":60,"quests":["Murloc Poachers: Murloc Raider slain: 3/8","Encroaching Gnolls: ready to turn in"],"ib":1}'

local timers, shots, cvars, filters, frames
local function fakeFrame()
    local f = { shown = false, scripts = {}, kids = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateTexture" then return function() return fakeFrame() end end
        if k == "GetEffectiveScale" then return function() return 0.5333 end end
        return function(s) return s end
    end })
end
local function setup(o)
    o = o or {}
    Mock.reset()
    timers, shots, cvars, filters, frames = {}, 0, { screenshotQuality = "3", screenshotFormat = "jpg" }, {}, {}
    if o.noFormat then cvars.screenshotFormat = nil end
    _G.C_Timer = { After = function(d, fn) timers[#timers + 1] = { d = d, fn = fn } end }
    _G.CreateFrame = function() local f = fakeFrame(); frames[#frames + 1] = f; return f end
    _G.UIParent = fakeFrame()
    _G.GetPhysicalScreenSize = function() return 1920, 1080 end
    _G.GetCVar = function(k) return cvars[k] end
    _G.SetCVar = function(k, v) cvars[k] = v end
    _G.Screenshot = function() shots = shots + 1 end
    _G.InCombatLockdown = function() return o.combat or false end
    _G.ChatFrame_AddMessageEventFilter = function(ev, fn) filters[ev] = fn end
    _G.SCREENSHOT_SUCCESS = 'Screenshot captured as "%s".'
    return Mock.load("Json", "Import", "Strip")
end
local function wrap(f) return function()
    local ok, err = pcall(f)
    for _, k in ipairs({ "C_Timer", "CreateFrame", "UIParent", "GetPhysicalScreenSize", "GetCVar", "SetCVar", "Screenshot", "InCombatLockdown", "ChatFrame_AddMessageEventFilter", "SCREENSHOT_SUCCESS" }) do _G[k] = nil end
    assert(ok, err)
end end

local function dump(m)
    local out = {}
    for i, r in ipairs(m) do out[i] = table.concat(r) end
    return table.concat(out, "\n") .. "\n"
end

T.test_matrix_layout_finders_header_and_capacity = wrap(function()
    local ns = setup()
    local S = ns.Strip
    local m = S.Matrix("hello")
    eq(#m, 3, "quiet row, one data row, quiet row")
    for _, r in ipairs(m) do eq(#r, 160) end
    eq(table.concat(m[1]), string.rep("0", 160), "top quiet row"); eq(table.concat(m[3]), string.rep("0", 160), "bottom quiet row")
    local r = m[2]
    eq(table.concat(r, "", 1, 4), "0101", "left quiet + B W B"); eq(table.concat(r, "", 157, 160), "1010", "right B W B + quiet")
    -- header bytes: version 1, length 5, crc32("hello") = 3610a686, then the text
    local bits = table.concat(r, "", 5, 156)
    local function byte(i) return tonumber(bits:sub(i * 8 + 1, i * 8 + 8), 2) end
    eq(byte(0), 1); eq(byte(1), 0); eq(byte(2), 5)
    eq(string.format("%02x%02x%02x%02x", byte(3), byte(4), byte(5), byte(6)), "3610a686")
    eq(string.char(byte(7), byte(8), byte(9), byte(10), byte(11)), "hello")
    eq(#S.Matrix(string.rep("x", 19 * 4 - 7)), 6, "exactly four data rows")
    eq(#S.Matrix(string.rep("x", 19 * 4 - 6)), 7, "one byte more: five data rows")
    eq(S.CellPx(), 12, "1920 / 160")
    eq(S.Capacity(), 19 * 43 - 7, "half the screen height, 12 px cells")
    _G.GetPhysicalScreenSize = function() return 3840, 2160 end
    eq(S.CellPx(), 24); eq(S.Capacity(), 19 * 43 - 7)
    _G.GetPhysicalScreenSize = function() return 800, 600 end
    eq(S.CellPx(), 5)
end)

T.test_runs_cover_exactly_the_black_cells = wrap(function()
    local ns = setup()
    local m = ns.Strip.Matrix(fixedPayload)
    local n = 0
    for _, r in ipairs(m) do for _, v in ipairs(r) do n = n + v end end
    local sum = 0
    for _, r in ipairs(ns.Strip.Runs(m)) do sum = sum + r[3]; for c = r[2] + 1, r[2] + r[3] do assert(m[r[1] + 1][c] == 1) end end
    eq(sum, n)
end)

T.test_golden_matrix_for_the_rust_decoder = wrap(function()
    local ns = setup()
    local m = ns.Strip.Matrix(fixedPayload)
    if os.getenv("UPDATE_GOLDEN") then
        for name, body in pairs({ strip_payload = fixedPayload, strip_matrix = dump(m) }) do
            local f = assert(io.open(fixtures .. name .. ".txt", "wb")); f:write(body); f:close()
        end
    end
    local f = assert(io.open(fixtures .. "strip_matrix.txt", "rb"), "run once with UPDATE_GOLDEN=1")
    eq(f:read("*a"), dump(m), "matrix drifted from torporsync/fixtures/strip_matrix.txt (UPDATE_GOLDEN=1 to refresh, then cargo test)")
    f:close()
    local p = assert(io.open(fixtures .. "strip_payload.txt", "rb")); eq(p:read("*a"), fixedPayload); p:close()
end)

T.test_capture_never_touches_cvars_they_are_set_at_login_and_restored_at_logout = wrap(function()
    local ns = setup()
    local S = ns.Strip
    -- a question: no CVar change anywhere near Screenshot() (that hung the GPU on D3D12)
    S.Send(fixedPayload)
    assert(S.Busy())
    eq(cvars.screenshotQuality, "3"); eq(cvars.screenshotFormat, "jpg")
    eq(shots, 0); S.OnUpdate(); eq(shots, 0, "one frame shown")
    S.OnUpdate(); eq(shots, 1, "second frame: capture")
    S.OnUpdate(); eq(shots, 1, "once")
    S.OnEvent("SCREENSHOT_SUCCEEDED")
    assert(not S.Busy())
    eq(cvars.screenshotQuality, "3"); eq(cvars.screenshotFormat, "jpg")
    -- login sets them once, logout puts them back
    S.OnEvent("PLAYER_LOGIN")
    eq(cvars.screenshotQuality, "10"); eq(cvars.screenshotFormat, "png")
    S.Send(fixedPayload); S.OnUpdate(); S.OnUpdate(); S.OnEvent("SCREENSHOT_SUCCEEDED")
    eq(cvars.screenshotQuality, "10", "a capture does not restore"); eq(cvars.screenshotFormat, "png")
    S.OnEvent("PLAYER_LOGOUT")
    eq(cvars.screenshotQuality, "3", "restored"); eq(cvars.screenshotFormat, "jpg", "restored")
end)

T.test_capture_guard_timer_hides_and_no_format_cvar_is_left_alone = wrap(function()
    local ns = setup({ noFormat = true })
    local S = ns.Strip
    S.Send("a|b|c")
    eq(cvars.screenshotFormat, nil, "no such CVar: not created")
    S.OnUpdate(); S.OnUpdate()
    for i = #timers, 1, -1 do if timers[i].d == S.GUARD then timers[i].fn(); break end end
    assert(not S.Busy(), "hidden after 1 s without an event")
    eq(cvars.screenshotQuality, "3")
    -- an error in Screenshot() also ends the capture
    _G.Screenshot = function() error("nope") end
    S.Send("a|b|d"); S.OnUpdate(); S.OnUpdate()
    assert(not S.Busy()); eq(cvars.screenshotQuality, "3")
end)

T.test_in_combat_waits_for_regen_enabled_and_queue_runs_in_order = wrap(function()
    local o = { combat = true }
    local ns = setup(o)
    local S = ns.Strip
    S.Send("one|q|1"); S.Send("two|q|2")
    assert(not S.Busy()); eq(S.Queued(), 2); eq(cvars.screenshotQuality, "3")
    eq(shots, 0)
    o.combat = false
    S.OnEvent("PLAYER_REGEN_ENABLED")
    assert(S.Busy()); eq(S.Queued(), 1)
    S.OnUpdate(); S.OnUpdate(); S.OnEvent("SCREENSHOT_SUCCEEDED")
    for _, t in ipairs(timers) do if t.d == 0.5 then t.fn() end end
    assert(S.Busy(), "second strip started"); eq(S.Queued(), 0)
    S.OnUpdate(); S.OnUpdate(); eq(shots, 2)
end)

T.test_screen_captured_message_suppressed_only_during_capture = wrap(function()
    local ns = setup()
    local S = ns.Strip
    local clock = 100
    _G.GetTime = function() return clock end
    S.Send("a|b|c")
    local f = assert(filters.CHAT_MSG_SYSTEM, "filter installed")
    eq(f(nil, "CHAT_MSG_SYSTEM", 'Screenshot captured as "WoWScrnShot_120726_183000.jpg".'), true)
    eq(f(nil, "CHAT_MSG_SYSTEM", "You are now Rested."), false)
    clock = 103
    eq(f(nil, "CHAT_MSG_SYSTEM", 'Screenshot captured as "WoWScrnShot_120726_183500.jpg".'), false, "a player's own screenshot shows its message")
    _G.GetTime = nil
end)

T.test_filter_swallows_only_one_message_and_a_matrix_error_leaves_cvars_alone = wrap(function()
    local ns = setup()
    local S = ns.Strip
    _G.GetTime = function() return 100 end
    S.Send("a|b|c")
    local f = filters.CHAT_MSG_SYSTEM
    eq(f(nil, "x", 'Screenshot captured as "a.jpg".'), true)
    eq(f(nil, "x", 'Screenshot captured as "b.jpg".'), false, "the player's own shot right after ours is shown")
    _G.GetTime = nil
    S.Finish()
    -- a payload that cannot be encoded: no CVar touched, not stuck busy
    S.Send(("x"):rep(70000))
    assert(not S.Busy(), "not stuck busy"); eq(cvars.screenshotQuality, "3"); eq(cvars.screenshotFormat, "jpg")
end)

return T
