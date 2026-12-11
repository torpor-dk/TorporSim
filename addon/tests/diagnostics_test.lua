-- Diagnostics: error filter, dedupe, cap, chaining, report. Loaded directly (the toc entry comes separately).
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")

local function setup()
    local saved = { _G.TorporSimDB, _G.geterrorhandler, _G.seterrorhandler, _G.GetBuildInfo, _G.GetLocale }
    local calls = {}
    local cur = function(m) calls[#calls + 1] = m end
    _G.TorporSimDB = {}
    _G.geterrorhandler = function() return cur end
    _G.seterrorhandler = function(f) cur = f end
    _G.GetBuildInfo = function() return "1.15.7", "63000", "Jan 1 2026", 11507 end
    _G.GetLocale = function() return "enUS" end
    local ns = {}
    local D = assert(loadfile(dir .. "/../TorporSim/Diagnostics.lua"))("TorporSim", ns)
    return D, function(m, ...) return cur(m, ...) end, calls
end

function T.test_filter_dedupe_chain_report()
    local D, fire, calls = setup()
    fire("Interface/AddOns/Other/x.lua:1: boom")
    eq(#calls, 1, "previous handler always called")
    eq(TorporSimDB.errors, nil, "foreign error not kept")
    fire("Interface/AddOns/TorporSim/UI.lua:5: bad")
    fire("Interface/AddOns/TorporSim/UI.lua:5: bad")
    eq(#calls, 3)
    eq(#TorporSimDB.errors, 1); eq(TorporSimDB.errors[1].count, 2)
    D.Record("plain", "stack\nInterface/AddOns/TorporSim/Foo.lua:2")
    eq(#TorporSimDB.errors, 2, "stack mention counts")
    D.Record("TorporSim " .. string.rep("x", 2000))
    eq(#TorporSimDB.errors[3].msg, 800)
    local r = D.Report()
    assert(r:find("1.15.7", 1, true) and r:find("63000", 1, true) and r:find("enUS", 1, true), r)
    assert(r:find("plain", 1, true) < r:find("UI.lua:5", 1, true), "newest first")
    assert(r:find("[2x", 1, true))
    D.Command("clear")
    eq(#TorporSimDB.errors, 0)
    assert(D.Report():find("No TorporSim errors", 1, true))
end

function T.test_cap_and_never_throws()
    local D = setup()
    for i = 1, 40 do D.Record("TorporSim err " .. i) end
    eq(#TorporSimDB.errors, 30); eq(TorporSimDB.errors[1].msg, "TorporSim err 11")
    TorporSimDB = { errors = "junk" }
    D.Record("TorporSim again"); eq(type(TorporSimDB.errors), "table")
    D.Record(nil, setmetatable({}, { __tostring = function() error("x") end }))
end
return T
