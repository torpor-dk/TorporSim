-- TorporSim: decode a plan string "TSIM-PLAN1:" (or old "TSIM1:") .. base64(JSON) .. "." .. crc32hex (made by the site, plan-export.js),
-- and pack/unpack the TSIM-CHAR1 / TSIM-RAID1 export strings (docs/addon-strings.md).
-- Pure Lua 5.1. Never raises: ImportPlan returns false + an error message on any bad input.
local _, ns = ...
ns = ns or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L

local MAX_STRING = 32768
local CAPS = { slots = 30, top = 15, drops = 400, runs = 50, pawn = 2000, names = 200, bis = 8, plans = 12, up = 400, upWorn = 20 }

local bit = _G.bit
if not bit then local ok, b = pcall(require, "bit"); if ok then bit = b end end

-- CRC32 (poly 0xEDB88320), bitwise, no table.
local function crc32(s)
    local c = 0xFFFFFFFF
    for i = 1, #s do
        c = bit.bxor(c, s:byte(i)) % 4294967296
        for _ = 1, 8 do
            local low = bit.band(c, 1)
            c = bit.rshift(c, 1) % 4294967296
            if low == 1 then c = bit.bxor(c, 0xEDB88320) % 4294967296 end
        end
    end
    return bit.bxor(c, 0xFFFFFFFF) % 4294967296
end
ns.crc32 = crc32

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64decode(s)
    s = s:gsub("=", "")
    local out, acc, bits = {}, 0, 0
    for i = 1, #s do
        local v = B64:find(s:sub(i, i), 1, true)
        if not v then return nil end
        acc = acc * 64 + (v - 1); bits = bits + 6
        if bits >= 8 then
            bits = bits - 8
            local p = 2 ^ bits
            out[#out + 1] = string.char(math.floor(acc / p))
            acc = acc % p
        end
    end
    return table.concat(out)
end

local function cpbytes(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64) end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64, 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

-- JSON decoder; errors are raised (caller pcalls).
local ESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
local function jdecode(s)
    local pos = 1
    local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
    local val
    local function str()
        local out = {}
        pos = pos + 1
        while true do
            local c = s:sub(pos, pos)
            if c == "" then error("eos") end
            if c == '"' then pos = pos + 1; return table.concat(out) end
            if c == "\\" then
                local e = s:sub(pos + 1, pos + 1)
                if e == "u" then
                    local cp = tonumber(s:sub(pos + 2, pos + 5), 16) or error("u")
                    pos = pos + 6
                    if cp >= 0xD800 and cp < 0xDC00 and s:sub(pos, pos + 1) == "\\u" then
                        local lo = tonumber(s:sub(pos + 2, pos + 5), 16) or error("u")
                        cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00); pos = pos + 6
                    end
                    out[#out + 1] = cpbytes(cp)
                else
                    out[#out + 1] = ESC[e] or error("esc"); pos = pos + 2
                end
            else out[#out + 1] = c; pos = pos + 1 end
        end
    end
    function val(depth)
        if depth > 12 then error("deep") end
        ws()
        local c = s:sub(pos, pos)
        if c == "{" then
            local t = {}; pos = pos + 1; ws()
            if s:sub(pos, pos) == "}" then pos = pos + 1; return t end
            while true do
                ws(); if s:sub(pos, pos) ~= '"' then error("key") end
                local k = str(); ws()
                if s:sub(pos, pos) ~= ":" then error(":") end
                pos = pos + 1; t[k] = val(depth + 1); ws()
                local d = s:sub(pos, pos); pos = pos + 1
                if d == "}" then return t elseif d ~= "," then error(",") end
            end
        elseif c == "[" then
            local t = {}; pos = pos + 1; ws()
            if s:sub(pos, pos) == "]" then pos = pos + 1; return t end
            local i = 0 -- explicit index: a JSON null keeps its position (t[#t + 1] = nil would shift later elements)
            while true do
                i = i + 1; t[i] = val(depth + 1); ws()
                local d = s:sub(pos, pos); pos = pos + 1
                if d == "]" then return t elseif d ~= "," then error(",") end
            end
        elseif c == '"' then return str()
        elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
        else
            local n = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
            if not n or n == "" then error("val") end
            pos = pos + #n; return tonumber(n) or error("num")
        end
    end
    local v = val(0); ws()
    if pos <= #s then error("trailing") end
    return v
end

local function num(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge and v or nil end
local function uint(v) return num(v) and v >= 0 and v == math.floor(v) and v or nil end -- ids: finite whole numbers
local function pint(v) return uint(v) and v > 0 and v or nil end -- item ids, levels: also > 0
local function str(v, max) return type(v) == "string" and v:sub(1, max) or nil end
-- shown text: "|" in pasted names would render as a WoW escape sequence; punctuation the game fonts cannot draw (dashes, curly
-- quotes, arrows) becomes ASCII (Theme.lua ns.Plain)
local function shown(v, max)
    v = str(v, max)
    if v and ns.Plain then v = ns.Plain(v) end
    return v and (v:gsub("|", "||"))
end

-- Rebuild a bounded, type-checked plan from decoded JSON.
local function clean(p)
    if type(p) ~= "table" or p.v ~= 1 or type(p.meta) ~= "table" then return nil end
    local out = { v = 1, set = {}, top = {}, drops = {}, runs = {},
        -- simDps: the site's last Simulate DPS (Fights.lua compares your real fights with it)
        meta = { char = shown(p.meta.char, 64) or "?", spec = shown(p.meta.spec, 64), at = shown(p.meta.at, 32),
            simDps = num(p.meta.simDps) and p.meta.simDps > 0 and p.meta.simDps < 1e6 and p.meta.simDps or nil },
        pawn = str(p.pawn, CAPS.pawn), names = { zone = {}, npc = {}, token = {} } }
    for src, dst in pairs({ z = "zone", n = "npc", t = "token" }) do
        local n = 0
        for k, name in pairs(type(p.names) == "table" and type(p.names[src]) == "table" and p.names[src] or {}) do
            local id = pint(tonumber(k))
            if n >= CAPS.names then break end
            if id and type(name) == "string" then out.names[dst][id] = shown(name, 64); n = n + 1 end
        end
    end
    local n = 0
    for k, id in pairs(type(p.set) == "table" and p.set or {}) do
        if n >= CAPS.slots then break end
        if type(k) == "string" and pint(id) then out.set[k:sub(1, 24)] = id; n = n + 1 end
    end
    n = 0
    for k, list in pairs(type(p.top) == "table" and p.top or {}) do
        if n >= CAPS.slots then break end
        if type(k) == "string" and type(list) == "table" then
            local l = {}
            for i = 1, math.min(#list, CAPS.top) do
                local e = list[i]
                if type(e) == "table" and pint(e[1]) then -- e[3] = reqLvl of a "soon" item (nil/0: none); e[4] = two-hander flag
                    l[#l + 1] = { e[1], num(e[2]) or 0, pint(e[3]), (e[4] == true or e[4] == 1) or nil }
                end
            end
            out.top[k:sub(1, 24)] = l; n = n + 1
        end
    end
    for i = 1, math.min(type(p.drops) == "table" and #p.drops or 0, CAPS.drops) do
        local d = p.drops[i]
        if type(d) == "table" and pint(d[1]) and uint(d[2]) then out.drops[#out.drops + 1] = { d[1], d[2], uint(d[3]) or 0, num(d[4]) or -1, pint(d[5]) } end -- d[5] = token item id (quest turn-in piece)
    end
    -- optional (docs/addon-strings.md): recommended talents, and named BiS lists (phases, pre-BiS) beside `set`
    if type(p.talents) == "string" and #p.talents <= 80 and p.talents:match("^[0-5]*%-?[0-5]*%-?[0-5]*$") then out.talents = p.talents end
    out.bis = {}
    for i = 1, math.min(type(p.bis) == "table" and #p.bis or 0, CAPS.bis) do
        local b = p.bis[i]
        if type(b) == "table" and type(b.s) == "table" then
            local set, n = {}, 0
            for k, id in pairs(b.s) do
                if n < CAPS.slots and type(k) == "string" and pint(id) then set[k:sub(1, 24)] = id; n = n + 1 end
            end
            out.bis[#out.bis + 1] = { name = shown(b.n, 32) or ("List " .. i), set = set }
        end
    end
    -- optional: the sim's gain of each candidate over the worn gear (% of the worn gear's dps/hps/tps), the worn ids it was measured on
    local up, nu = {}, 0
    for k, v in pairs(type(p.up) == "table" and p.up or {}) do
        if nu >= CAPS.up then break end
        local id = pint(tonumber(k))
        if id and num(v) and v > -100 and v < 1000 then up[id] = v; nu = nu + 1 end
    end
    if nu > 0 then
        out.up, out.upWorn = up, {}
        for i = 1, math.min(type(p.upWorn) == "table" and #p.upWorn or 0, CAPS.upWorn) do if pint(p.upWorn[i]) then out.upWorn[#out.upWorn + 1] = p.upWorn[i] end end
        local m = p.meta.metric
        out.meta.metric = (m == "dps" or m == "hps" or m == "tps") and m or "dps"
    end
    for i = 1, math.min(type(p.runs) == "table" and #p.runs or 0, CAPS.runs) do
        local r = p.runs[i]
        if type(r) == "table" and uint(r[1]) then out.runs[#out.runs + 1] = { r[1], num(r[2]) or 0 } end
    end
    return out
end

local BAD = L["Invalid plan string: copy the whole plan string (TSIM-PLAN1) from wowsim.torpor.dk again"]

local function b64encode(s)
    local out = {}
    for i = 1, #s, 3 do
        local a, b, c = s:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local q1, q2, q3, q4 = math.floor(n / 262144), math.floor(n / 4096) % 64, math.floor(n / 64) % 64, n % 64
        out[#out + 1] = B64:sub(q1 + 1, q1 + 1) .. B64:sub(q2 + 1, q2 + 1) .. (b and B64:sub(q3 + 1, q3 + 1) or "=") .. (c and B64:sub(q4 + 1, q4 + 1) or "=")
    end
    return table.concat(out)
end

-- "<PREFIX>:" .. base64(json) .. "." .. crc32hex(json): the shape of every string the addon writes (docs/addon-strings.md;
-- the site's decodeAddon checks the CRC of the JSON bytes)
function ns.PackString(prefix, json)
    return prefix .. ":" .. b64encode(json) .. "." .. string.format("%08x", crc32(json))
end

-- -> json, prefix | nil, error. prefixes: accepted prefixes (e.g. {"TSIM-RAID1"}); max: longest accepted string.
function ns.UnpackString(s, prefixes, max)
    if type(s) ~= "string" then return nil, L["Not a TorporSim string"] end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if #s > (max or 4194304) then return nil, L["The string is too long"] end
    -- standard base64 only (no "-"/"_", no whitespace inside), 8 hex digits: the same rules as site/plan-export.js decodeAddon
    local prefix, body, crc = s:match("^([%w%-]+):([%w+/]*=?=?)%.(%x%x%x%x%x%x%x%x)$")
    local known = false
    for _, p in ipairs(prefixes) do if p == prefix then known = true end end
    if not known then return nil, L["Not a TorporSim string"] end
    if not bit then return nil, L["The client has no bit library"] end
    local json = b64decode(body)
    if not json then return nil, L["Not a TorporSim string"] end
    local want = tonumber(crc, 16)
    if want ~= crc32(body) and want ~= crc32(json) then return nil, L["Checksum mismatch: the string is damaged, copy it again"] end
    if ns.Relay and ns.Relay.PickupJson then pcall(ns.Relay.PickupJson, json) end -- the site's optional "rk" relay key
    return json, prefix
end
ns.JsonDecode = function(json) return jdecode(json) end -- raises on bad JSON

-- plan string from the site: "TSIM-PLAN1:" (new name) or "TSIM1:" (old name), same payload
function ns.DecodePlan(s)
    if type(s) ~= "string" then return nil, BAD end
    local json, err = ns.UnpackString(s, { "TSIM-PLAN1", "TSIM1" }, MAX_STRING)
    if not json then
        if err == L["The string is too long"] then return nil, L["The plan string is too long"] end
        if err == L["Not a TorporSim string"] then return nil, BAD end
        return nil, err
    end
    local ok, p = pcall(jdecode, json)
    p = ok and clean(p) or nil
    if not p then return nil, BAD end
    return p
end

-- class token of a plan: the Pawn string's Class=, else the class importing it ("?" when unknown)
function ns.PlanClass(p)
    local LV = ns.Level
    local c = LV and LV.ParsePawn and select(2, LV.ParsePawn(p and p.pawn))
    if c and c ~= "" then return c end
    local pc = LV and LV.PlayerClass and LV.PlayerClass()
    return pc and pc ~= "" and pc or "?"
end

-- old saves keyed db.plans by spec name only ("Holy" of a priest and a paladin collided): rekey as class:spec
function ns.MigratePlans(db)
    if type(db) ~= "table" or type(db.plans) ~= "table" then return end
    local old = {}
    for k, p in pairs(db.plans) do if type(k) == "string" and not k:find(":", 1, true) and type(p) == "table" then old[#old + 1] = k end end
    for _, k in ipairs(old) do
        local nk = ns.PlanClass(db.plans[k]) .. ":" .. k
        if db.plans[nk] == nil then db.plans[nk] = db.plans[k] end
        db.plans[k] = nil
    end
end

function ns.ImportPlan(s)
    if type(s) == "string" and s:find("^%s*TSIM%-QUEUE1:") and ns.Queue then return ns.Queue.Import(s) end -- craft queue (Queue.lua)
    if type(s) == "string" and s:find("^%s*TSIM%-GUIDE1:") then -- a John guide (Guide.lua)
        if not ns.Guide then return false, L["Not loaded"] end
        local ok, done, msg = pcall(ns.Guide.Import, s)
        if not ok then return false, L["Invalid guide string: copy the whole guide string (TSIM-GUIDE1) again"] end
        return done, msg
    end
    local ok, p, msg = pcall(ns.DecodePlan, s)
    if not ok then return false, BAD end
    if not p then return false, msg end
    local slots, drops = 0, #p.drops
    for _ in pairs(p.set) do slots = slots + 1 end
    _G.TorporSimDB = _G.TorporSimDB or {}
    local db = _G.TorporSimDB
    db.plan = p
    -- every class+spec's latest plan is kept for the BiS tab (key "shaman:Enhancement", at most CAPS.plans)
    if type(db.plans) ~= "table" then db.plans = {} end
    local key, n = ns.PlanClass(p) .. ":" .. (p.meta.spec or "?"), 0
    for _ in pairs(db.plans) do n = n + 1 end
    if db.plans[key] or n < CAPS.plans then db.plans[key] = p end
    ns.Names = p.names
    if ns.Fire then ns.Fire("PLAN") end
    return true, string.format(L["Plan for %s imported: %d slots, %d drops"], p.meta.char, slots, drops)
end
