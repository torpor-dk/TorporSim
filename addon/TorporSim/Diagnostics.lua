-- TorporSim: own error log. Wraps the global error handler (always chains to the previous one), keeps only errors that mention
-- "TorporSim" (message or stack), deduped by message, newest 30 in TorporSimDB.errors. /tsim bug shows a copyable report.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local D = {}
ns.Diagnostics = D
D.MAX, D.CUT = 30, 800

local function wall() return (_G.time or os.time)() end
local function cut(s) return (tostring(s):sub(1, D.CUT)) end

function D.Record(msg, stack)
    pcall(function()
        msg = tostring(msg)
        stack = stack and tostring(stack) or ""
        if not (msg:find("TorporSim", 1, true) or stack:find("TorporSim", 1, true)) then return end
        if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
        local db = _G.TorporSimDB
        if type(db.errors) ~= "table" then db.errors = {} end
        local errs, now, m = db.errors, wall(), cut(msg)
        for i, e in ipairs(errs) do
            if e.msg == m then
                e.count = (tonumber(e.count) or 1) + 1; e.last = now
                table.remove(errs, i); errs[#errs + 1] = e -- newest last
                return
            end
        end
        errs[#errs + 1] = { msg = m, stack = cut(stack), count = 1, first = now, last = now }
        while #errs > D.MAX do table.remove(errs, 1) end
    end)
end

function D.Hook()
    if D.hooked or type(_G.geterrorhandler) ~= "function" or type(_G.seterrorhandler) ~= "function" then return end
    local ok, prev = pcall(_G.geterrorhandler)
    if not ok then return end
    D.hooked = true
    pcall(_G.seterrorhandler, function(msg, ...)
        local st
        if _G.debugstack then st = select(2, pcall(_G.debugstack, 2)) end
        D.Record(msg, st)
        if type(prev) == "function" then return prev(msg, ...) end
    end)
end

function D.Report()
    local out, build, locale = {}, "?", "?"
    pcall(function() local v, b = _G.GetBuildInfo(); build = tostring(v) .. " (" .. tostring(b) .. ")" end)
    pcall(function() locale = tostring(_G.GetLocale()) end)
    local ver = ns.Comm and ns.Comm.Version and select(2, pcall(ns.Comm.Version)) or "?"
    out[#out + 1] = "TorporSim " .. tostring(ver)
    out[#out + 1] = "Client " .. build .. ", locale " .. locale
    local errs = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.errors
    if type(errs) ~= "table" or #errs == 0 then out[#out + 1] = "No TorporSim errors recorded."; return table.concat(out, "\n") end
    out[#out + 1] = #errs .. " error(s), newest first:"
    for i = #errs, 1, -1 do
        local e = errs[i]
        out[#out + 1] = string.format("\n[%dx, first %s, last %s]\n%s", tonumber(e.count) or 1, tostring(e.first), tostring(e.last), tostring(e.msg))
        if e.stack and e.stack ~= "" then out[#out + 1] = tostring(e.stack) end
    end
    return table.concat(out, "\n")
end

function D.Command(rest)
    pcall(function()
        if (rest or ""):lower() == "clear" then
            if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.errors = {} end
            return print("TorporSim: error log cleared")
        end
        if ns.UI and ns.UI.Show then ns.UI.Show(D.Report(), "TorporSim bug report") else print(D.Report()) end
    end)
end

D.Hook()

-- "<addon> has been blocked from an action only available to the Blizzard UI": the game names the function in the event; log it
-- (any addon, so a shared cause shows up) and say it once per function, so the popup can be traced to a line
D.blocked = {}
function D.OnBlocked(event, addon, func)
    local key = tostring(addon) .. ":" .. tostring(func)
    if D.blocked[key] then return end
    D.blocked[key] = true
    local st = type(_G.debugstack) == "function" and _G.debugstack(3) or ""
    D.Record("TorporSim saw " .. tostring(event) .. ": " .. tostring(addon) .. " called " .. tostring(func), st)
    print(string.format("|cffff6060TorporSim: %s was blocked calling %s|r (/tsim bug for details)", tostring(addon), tostring(func)))
end
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        for _, e in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a, fn) pcall(D.OnBlocked, e, a, fn) end)
    end
end
return D
