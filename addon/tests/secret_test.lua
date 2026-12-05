-- Secret values (UnitPower in combat) and the pcall-once handler guard.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")

local clock, frames = 0, {}
local function setup(over)
    Mock.reset(over)
    clock, frames = 0, {}
    _G.GetTime = function() return clock end
    _G.CreateFrame = function()
        local f = { scripts = {}, events = {} }
        function f:SetScript(n, fn) self.scripts[n] = fn end
        function f:RegisterEvent(e) self.events[e] = true end
        function f:RegisterUnitEvent(e) self.events[e] = true end
        frames[#frames + 1] = f
        return f
    end
    local ns = Mock.load("Json", "Export", "Track")
    return ns, frames[#frames]
end
local function eq(a, b, m) if a ~= b then error((m or "") .. " got " .. tostring(a) .. " want " .. tostring(b), 2) end end

function test_secret_unitpower_stops_sampler_and_logs_secret_fight()
    local ns, f = setup()
    ns.Track.OnEvent("UNIT_POWER_UPDATE") -- out of combat: the last readable value (3000)
    Mock.combat = true
    f.scripts.OnEvent(f, "PLAYER_REGEN_DISABLED")
    assert(f.scripts.OnUpdate == nil, "no sampler when power is secret from the start")
    clock = 30
    Mock.combat = false
    f.scripts.OnEvent(f, "PLAYER_REGEN_ENABLED")
    local e = ns.Track.Log()[1]
    eq(e.secret, true); eq(e.duration, 30); eq(e.manaStart, 3000, "last out-of-combat reading"); eq(e.manaEnd, 3000)
end

function test_power_turns_secret_mid_fight_sampler_stops_without_error()
    local ns, f = setup()
    f.scripts.OnEvent(f, "PLAYER_REGEN_DISABLED") -- readable at the pull
    assert(f.scripts.OnUpdate, "sampler armed")
    clock = 1; f.scripts.OnUpdate(f, 0.6)
    Mock.combat = true -- the client starts returning secrets
    clock = 2; f.scripts.OnUpdate(f, 0.6)
    assert(f.scripts.OnUpdate == nil, "sampler unregistered")
    assert(not next(ns.errors), "no handler error")
    clock = 10; Mock.combat = false
    f.scripts.OnEvent(f, "PLAYER_REGEN_ENABLED")
    local e = ns.Track.Log()[1]
    eq(e.secret, true); eq(e.manaStart, 3000); eq(e.duration, 10); eq(e.manaMin, nil)
end

function test_guard_disables_handler_after_first_error()
    local ns = setup()
    local n = 0
    local off = 0
    local h = ns.Guard("X", function() n = n + 1; error("boom") end, function() off = off + 1 end)
    h(); h(); h()
    eq(n, 1, "ran once"); eq(off, 1); assert(ns.errors.X:find("boom"))
end

function test_secret_helpers()
    local ns = setup()
    eq(ns.Safe(Mock.SECRET), nil); eq(ns.Safe("5"), 5); eq(ns.NoSecret(Mock.SECRET), nil); eq(ns.NoSecret("a"), "a")
    assert(not pcall(function() return Mock.SECRET < 1 end), "sentinel raises")
end

function test_export_in_combat_with_secret_power_does_not_error()
    local ns = setup()
    Mock.combat = true
    local ok, out = pcall(ns.BuildExport, {})
    assert(ok, tostring(out)); assert(out:find("TSIM%-CHAR1") or #out > 0)
end
