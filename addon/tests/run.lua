-- Runs every addon/tests/*_test.lua with luajit. A test file returns a table of test_* functions,
-- or defines global test_* functions. Exit code 1 on any failure.
local dir = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local p = io.popen('ls "' .. dir .. '"/*_test.lua 2>/dev/null')
local files = {}
for l in p:lines() do files[#files + 1] = l end
p:close()
table.sort(files)

local print = print -- keep the real print: fixtures replace _G.print
local pass, fail = 0, 0
for _, f in ipairs(files) do
    local before = {}
    for k in pairs(_G) do before[k] = true end
    local ok, mod = pcall(dofile, f)
    local tests = {}
    if not ok then
        fail = fail + 1; print("FAIL " .. f .. ": " .. tostring(mod))
    else
        if type(mod) == "table" then for k, v in pairs(mod) do if type(v) == "function" and k:find("^test_") then tests[k] = v end end end
        for k, v in pairs(_G) do if not before[k] and type(v) == "function" and k:find("^test_") then tests[k] = v; _G[k] = nil end end
        local names = {}
        for k in pairs(tests) do names[#names + 1] = k end
        table.sort(names)
        for _, name in ipairs(names) do
            local ok2, err = pcall(tests[name])
            if ok2 then pass = pass + 1; print("ok   " .. name)
            else fail = fail + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
        end
    end
end
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
