-- TorporSim: /tsim war. The guild's world PvP lists from the Warlords Forever addon (bounties and claims, Kill On Sight, blacklist,
-- members' kill counts, title ladder, war effort) as TSIM-WAR1 strings for aggro.torpor.dk (POST /api/pvp/import, officers).
-- Reads the global WarlordsForeverDB (its guild book "<Faction>:<Guild>" and kosSeen) under pcall and only reads it: every entry is
-- copied (scalar fields only) before it is encoded, nothing is ever written back. Without Warlords Forever it says so.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local W = {}
ns.War = W

local CHUNK_JSON = 180000 -- as TSIM-AH1 / TSIM-GUILD1: base64 stays under the server's 256 KB
local MAX_ROWS = 2000     -- the server takes at most 5000 rows per string
local COLLS = { "bl", "bounty", "claim", "kos", "pvp", "title", "cfg", "war", "wcount" }

local NS = ns.NoSecret or function(v) return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return NS(a), NS(b), NS(c) end end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end

-- a copy with only string/number/boolean fields
local function scalars(e)
    local o = {}
    for k, v in pairs(e) do
        local t = type(v)
        if type(k) == "string" and (t == "string" or t == "number" or t == "boolean") then o[k] = v end
    end
    return o
end

-- -> TSIM-WAR1 table, or nil and a reason. every: the whole guild book (raid warnings too; TSIM-ALL1), not just what the site reads
function W.Build(at, every)
    local db = rawget(_G, "WarlordsForeverDB")
    if type(db) ~= "table" then return nil, "Warlords Forever is not installed or not loaded" end
    local gname = pc(_G.GetGuildInfo, "player")
    if type(gname) ~= "string" or gname == "" then return nil, "you are not in a guild" end
    local faction = pc(_G.UnitFactionGroup, "player")
    local key = tostring(faction or "?") .. ":" .. gname
    local book = type(db.books) == "table" and db.books[key]
    if type(book) ~= "table" then return nil, "Warlords Forever has no guild lists for " .. key .. " yet" end
    local rows, colls = {}, COLLS
    if every then colls = {}; for c in pairs(book) do if type(c) == "string" then colls[#colls + 1] = c end end end
    for _, c in ipairs(colls) do
        if type(book[c]) == "table" then
            for k, e in pairs(book[c]) do
                if type(k) == "string" and type(e) == "table" then rows[#rows + 1] = { c = c, k = k, e = scalars(e) } end
            end
        end
    end
    if type(db.kosSeen) == "table" then
        for k, t in pairs(db.kosSeen) do if type(k) == "string" and type(t) == "number" then rows[#rows + 1] = { c = "seen", k = k, e = { t = t } } end end
    end
    table.sort(rows, function(a, b) if a.c ~= b.c then return a.c < b.c end return a.k < b.k end)
    local me = ns.Identity and ns.Identity("player") or {}
    return { v = 1, exportedAt = at, entries = rows,
        guild = { name = gname, region = me.region, realm = me.realm, realmName = me.realmName, faction = type(faction) == "string" and faction:lower() or nil } }
end

-- -> list of TSIM-WAR1 strings (raw: the JSON texts), each with the guild, exportedAt, part, parts and a share of the rows
function W.Strings(d, raw)
    local J, head = ns.Json, {}
    for k, v in pairs(d) do if k ~= "entries" then head[k] = v end end
    head.entries, head.part, head.parts = {}, 999, 999
    local room = CHUNK_JSON - #J.encode(head)
    local chunks, cur, size = {}, {}, 0
    for _, r in ipairs(d.entries) do
        local n = #J.encode(r) + 1
        if #cur > 0 and (size + n > room or #cur >= MAX_ROWS) then chunks[#chunks + 1] = cur; cur, size = {}, 0 end
        cur[#cur + 1] = r; size = size + n
    end
    chunks[#chunks + 1] = cur
    local out = {}
    for i, c in ipairs(chunks) do
        head.entries, head.part, head.parts = c, i, #chunks
        out[i] = raw and J.encode(head) or ns.PackString("TSIM-WAR1", J.encode(head))
    end
    return out
end

function W.Show(n)
    local list = W.last or {}
    if #list == 0 then return say("TorporSim war: nothing read yet, type /tsim war") end
    n = math.max(1, math.min(math.floor(tonumber(n) or 1), #list))
    local title = string.format(L["PvP lists for aggro.torpor.dk: part %d of %d"], n, #list)
    if n < #list then title = title .. string.format(L[" (next: /tsim war %d)"], n + 1) end
    local U = ns.UI
    if U and U.Show then U.Show(list[n], title) end
    return list[n]
end

-- /tsim war: read Warlords Forever's lists and show them; /tsim war N: part N of the last read
function W.Command(arg)
    local n = tonumber(arg)
    if n and W.last then return W.Show(n) end
    local ok, d, why = pcall(W.Build, tonumber((pc(_G.time))) or 0)
    if not ok then return say("TorporSim war: could not read Warlords Forever: %s", tostring(d)) end
    if not d then return say("TorporSim war: %s", why) end
    W.last = W.Strings(d)
    say("TorporSim war: %d entries", #d.entries)
    return W.Show(1)
end
