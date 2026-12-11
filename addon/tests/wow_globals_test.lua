-- In game `os` is nil (only the globals date/time exist): a bare os.date(...) threw "attempt to index a nil value" and left the
-- Dungeons page blank (RunCard.lua:133, 2026-12-08, only once you own a trophy). Every os.* use must come after `_G.x or`.
local T = {}
local dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../TorporSim/"
function T.test_no_bare_os_calls_in_the_addon()
    local bad = {}
    local p = io.popen('ls "' .. dir .. '"')
    for f in p:lines() do
        if f:match("%.lua$") then
            local n = 0
            for line in io.lines(dir .. f) do
                n = n + 1
                local code = line:gsub("%-%-.*$", "")
                local i = 1
                while true do
                    local s = code:find("%f[%w_]os%.%a", i)
                    if not s then break end
                    if not code:sub(1, s - 1):match("or%s*$") then bad[#bad + 1] = f .. ":" .. n end
                    i = s + 3
                end
            end
        end
    end
    p:close()
    assert(#bad == 0, "bare os.* (nil in game): " .. table.concat(bad, ", "))
end
return T
