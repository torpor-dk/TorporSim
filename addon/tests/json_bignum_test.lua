-- /tsim all failed in game with "integer overflow attempting to store 99999990110": WoW's string.format("%d") errors past 2^31.
-- The encoder must write big whole numbers without %d.
local DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../TorporSim/"
local T = {}
function T.test_big_whole_numbers_encode_without_percent_d()
    _G.TorporSim = {}
    local real = string.format
    string.format = function(f, ...)
        if f:find("%%d") then for _, v in ipairs({ ... }) do if type(v) == "number" and math.abs(v) >= 2 ^ 31 then error("integer overflow attempting to store " .. real("%.0f", v)) end end end
        return real(f, ...)
    end
    local ok, err = pcall(function()
        loadfile(DIR .. "Json.lua")("TorporSim", _G.TorporSim)
        local J = _G.TorporSim.Json
        local s = J.encode({ a = 99999990110, b = -5000000000, c = 42, d = 1.5 })
        assert(s:find('"a":99999990110') and s:find('"b":%-5000000000') and s:find('"c":42') and s:find('"d":1.5'), s)
    end)
    string.format = real
    assert(ok, err)
end
return T
