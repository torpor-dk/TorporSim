-- TorporSim: /tsim guild. The guild roster, offline members included, as TSIM-GUILD1 strings for aggro.torpor.dk (POST /api/import,
-- officers). Asks for a fresh roster (C_GuildInfo.GuildRoster, else GuildRoster) with offline members shown
-- (SetGuildRosterShowOffline(true), put back afterwards), reads it on GUILD_ROSTER_UPDATE (or after TIMEOUT s from what the client
-- has: the server answers at most every 10 s). Every client call runs under pcall; nothing protected is called.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local G = {}
ns.Guild = G

local TIMEOUT = 5
local CHUNK_JSON = 180000 -- as TSIM-AH1: base64 stays under the server's 256 KB
local MAX_MEMBERS = 1000  -- the server's member cap per TSIM-GUILD1 string

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local Safe = ns.Safe or tonumber
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d) end end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end
local function after(sec, fn) local T = _G.C_Timer; if T and T.After then pcall(T.After, sec, fn) end end

-- roster names may carry "-Realm"; only the player's own realm name is stripped (surnames can hold "-")
local function strip(name, realms)
    for _, r in ipairs(realms) do
        if type(r) == "string" and r ~= "" and #name > #r + 1 and name:sub(-#r - 1) == "-" .. r then return name:sub(1, -#r - 2) end
    end
    return name
end

-- member i -> {name, surname, rank, class, level, online | lastOnline}, rank name; nil when unreadable
local function read(i, at, realms)
    local ok, full, rankName, rankIndex, level, _, _, _, _, online, _, classFile = pcall(_G.GetGuildRosterInfo, i)
    if not ok then return nil end
    full, rankIndex, level, classFile = NS(full), Safe(rankIndex), Safe(level), NS(classFile)
    if type(full) ~= "string" or not rankIndex then return nil end
    local first, surname = ns.SplitName(strip(full, realms))
    if not first then return nil end
    local m = { name = first, surname = surname, rank = rankIndex, level = level or 0, class = type(classFile) == "string" and classFile:lower() or "" }
    if NS(online) then m.online = true
    else
        local y, mo, d, h = pc(_G.GetGuildRosterLastOnline, i)
        y, mo, d, h = Safe(y), Safe(mo), Safe(d), Safe(h)
        -- ponytail: months as 30 days, years as 365; the client gives no exact time
        if y or mo or d or h then m.lastOnline = at - (((y or 0) * 365 + (mo or 0) * 30 + (d or 0)) * 24 + (h or 0)) * 3600 end
    end
    return m, type(NS(rankName)) == "string" and rankName or nil
end

-- -> {v, guild = {name, region, realm (type slug), realmName, faction}, exportedAt, ranks = {{index, name}}, members}; nil when not in a guild
function G.Build(at)
    local gname = pc(_G.GetGuildInfo, "player")
    if type(gname) ~= "string" or gname == "" then return nil end
    local me = ns.Identity("player")
    local realms = { me.realmName, (pc(_G.GetNormalizedRealmName)) }
    local ranks, seen = {}, {}
    for i = 1, math.min(Safe((pc(_G.GuildControlGetNumRanks))) or 0, 10) do
        local n = pc(_G.GuildControlGetRankName, i) -- 1-based; GetGuildRosterInfo's rankIndex is 0-based
        if type(n) == "string" and n ~= "" then ranks[#ranks + 1] = { index = i - 1, name = n }; seen[i - 1] = true end
    end
    local members = {}
    for i = 1, Safe((pc(_G.GetNumGuildMembers))) or 0 do
        local m, rankName = read(i, at, realms)
        if m then
            members[#members + 1] = m
            if rankName and not seen[m.rank] then ranks[#ranks + 1] = { index = m.rank, name = rankName }; seen[m.rank] = true end
        end
    end
    table.sort(ranks, function(a, b) return a.index < b.index end)
    local faction = pc(_G.UnitFactionGroup, "player")
    return { v = 1, exportedAt = at, ranks = ranks, members = members,
        guild = { name = gname, region = me.region, realm = me.realm, realmName = me.realmName, faction = type(faction) == "string" and faction:lower() or nil } }
end

-- -> list of TSIM-GUILD1 strings (raw: the JSON texts, for TSIM-ALL1); each holds the guild, ranks, exportedAt, part, parts and a share of the members
function G.Strings(d, raw)
    local J, head = ns.Json, {}
    for k, v in pairs(d) do if k ~= "members" then head[k] = v end end
    head.members, head.part, head.parts = {}, 999, 999
    local room = CHUNK_JSON - #J.encode(head)
    local chunks, cur, size = {}, {}, 0
    for _, m in ipairs(d.members) do
        local n = #J.encode(m) + 1
        if #cur > 0 and (size + n > room or #cur >= MAX_MEMBERS) then chunks[#chunks + 1] = cur; cur, size = {}, 0 end
        cur[#cur + 1] = m; size = size + n
    end
    chunks[#chunks + 1] = cur -- an empty roster still sends one part
    local out = {}
    for i, c in ipairs(chunks) do
        head.members, head.part, head.parts = c, i, #chunks
        out[i] = raw and J.encode(head) or ns.PackString("TSIM-GUILD1", J.encode(head))
    end
    return out
end

function G.Show(n)
    local list = G.last or {}
    if #list == 0 then return say("TorporSim guild: no roster read yet, type /tsim guild") end
    n = math.max(1, math.min(math.floor(tonumber(n) or 1), #list))
    local title = string.format(L["Guild roster for aggro.torpor.dk: part %d of %d"], n, #list)
    if n < #list then title = title .. string.format(L[" (next: /tsim guild %d)"], n + 1) end
    local U = ns.UI
    if U and U.Show then U.Show(list[n], title) end
    return list[n]
end

local pending -- {prev = the show-offline setting before}
function G.Running() return pending ~= nil end

function G.Finish()
    local p = pending
    pending = nil
    if not p then return end
    local ok, d = pcall(G.Build, tonumber((pc(_G.time))) or 0)
    if p.prev == false then pc(_G.SetGuildRosterShowOffline, false) end -- put the player's setting back
    if not ok then say("TorporSim guild: could not read the roster: %s", tostring(d)); d = nil
    elseif not d then say("TorporSim guild: you are not in a guild")
    else G.last = G.Strings(d); say("TorporSim guild: %d members", #d.members) end
    if p.done then local ok2, err = pcall(p.done, d); if not ok2 then say("TorporSim all: %s", tostring(err)) end; return end -- /tsim all
    if d then return G.Show(1) end
end

-- /tsim guild: read the roster and show it; /tsim guild N: part N of the last read. done(roster | nil): called instead of showing it
function G.Command(arg, done)
    local n = tonumber(arg)
    if n and G.last then return G.Show(n) end
    if not pc(_G.IsInGuild) then say("TorporSim guild: you are not in a guild"); if done then done(nil) end; return end
    if pending then say("TorporSim guild: already reading the roster"); if done then done(nil) end; return end
    local p = { prev = pc(_G.GetGuildRosterShowOffline), done = done }
    pending = p
    if p.prev ~= true then pc(_G.SetGuildRosterShowOffline, true) end -- unknown (nil) too: a roster without offline members would mark them all as left on the server
    local C = _G.C_GuildInfo
    if type(C) == "table" and C.GuildRoster then pc(C.GuildRoster) else pc(_G.GuildRoster) end
    say("TorporSim guild: reading the guild roster")
    after(TIMEOUT, function() if pending == p then G.Finish() end end)
end

function G.OnEvent(e) if e == "GUILD_ROSTER_UPDATE" and pending then G.Finish() end end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    pcall(f.RegisterEvent, f, "GUILD_ROSTER_UPDATE")
    f:SetScript("OnEvent", Guard("Guild.OnEvent", function(_, e) G.OnEvent(e) end))
end
