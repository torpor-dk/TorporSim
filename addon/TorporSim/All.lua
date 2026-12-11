-- TorporSim: /tsim all (alias /tsim officer). Everything the addon knows in one TSIM-ALL1 string for aggro.torpor.dk (POST /api/import),
-- split into parts under the server's 256 KB cap like /tsim ah. JSON: {v, exportedAt, part, parts, sections = [{kind, data}]}, where
-- data is what the existing builders make (docs/addon-strings.md): "char" (this character fresh, every other character from its
-- last logout or export), "chars" (the Characters overview), "raid" (the last /tsim raid), "guild" (a fresh roster read, per part),
-- "war" (the whole Warlords Forever guild book, per part), "ah" (every saved scan, per part), "ahHistory" (14-day min/median per
-- auction house), "tracker" (run cards, last run with kills and loot feed; one section per character). A section never spans two parts.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local AL = {}
ns.All = AL

local CHUNK = 190000 -- JSON per part: base64 stays under the server's 256 KB; the builders' own sections are at most 180000
local NS = ns.NoSecret or function(v) return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return NS(a), NS(b) end end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end

-- a section's JSON text
local function sec(kind, json) return '{"data":' .. json .. ',"kind":"' .. kind .. '"}' end

-- a tracker run with its kills ({[npc id or name] = seconds}: sparse keys the JSON encoder drops) as a list {{npc, at}}
local function runOf(r)
    if type(r) ~= "table" then return nil end
    local o, kills = {}, {}
    for k, v in pairs(r) do if k ~= "kills" then o[k] = v end end
    for npc, at in pairs(type(r.kills) == "table" and r.kills or {}) do kills[#kills + 1] = { npc = npc, at = at } end
    table.sort(kills, function(x, y) return (tonumber(x.at) or 0) < (tonumber(y.at) or 0) end)
    o.kills = kills
    return o
end

-- {sections (JSON texts in order), info} ; roster: Guild.Build's table or nil
function AL.Sections(at, roster)
    local J, out = ns.Json, {}
    local info = { chars = 0, missing = 0, members = roster and #roster.members, war = nil, ah = 0, houses = 0, runs = 0, raid = nil }
    local function add(kind, json) if type(json) == "string" and #json + 30 <= CHUNK then out[#out + 1] = sec(kind, json) end end
    local db = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    -- characters: this one fresh (marks the export like /tsim), the others from their cache
    local me = ns.Chars and ns.Chars.Key and ns.Chars.Key()
    if ns.BuildExport then
        local ok, json = pcall(ns.BuildExport, {})
        if ok and type(json) == "string" then
            if ns.Chars and ns.Chars.MarkExport then ns.Chars.MarkExport(json) end
            add("char", json); info.chars = 1
        end
    end
    local chars, overview, runs = type(db.chars) == "table" and db.chars or {}, {}, {}
    local keys = {}
    for k, e in pairs(chars) do if type(k) == "string" and type(e) == "table" then keys[#keys + 1] = k end end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local e = chars[k]
        if k ~= me then
            if type(e.charJson) == "string" then add("char", e.charJson); info.chars = info.chars + 1 else info.missing = info.missing + 1 end
        end
        overview[#overview + 1] = { key = k, name = e.name, realm = e.realm, class = e.class, level = e.level, spec = e.spec, ilvl = e.ilvl, seen = e.seen, export = e.export }
        local c = k == me and _G.TorporSimCharDB or e
        local cards = k == me and c.runs or e.cards -- the dungeon tracker's cards (chars[k].runs is RunCard's history)
        if type(c) == "table" and (type(cards) == "table" or type(c.run) == "table") then
            runs[#runs + 1] = { char = k, runs = cards, run = runOf(c.run) }
            info.runs = info.runs + (type(cards) == "table" and #cards or 0)
        end
    end
    if #overview > 0 then add("chars", J.encode({ v = 1, chars = overview })) end
    -- the last /tsim raid
    local R = ns.Raid
    if R and type(R.last) == "string" then
        local json = ns.UnpackString(R.last, { "TSIM-RAID1" })
        if json then add("raid", json); info.raid = true end
    end
    if roster and ns.Guild then for _, j in ipairs(ns.Guild.Strings(roster, true)) do add("guild", j) end end
    if ns.War then
        local ok, w = pcall(ns.War.Build, at, true)
        if ok and w then info.war = #w.entries; for _, j in ipairs(ns.War.Strings(w, true)) do add("war", j) end end
    end
    -- every saved auction house: its last scan, then its history in chunks of items
    local houses = {}
    for k, st in pairs(type(db.ah) == "table" and db.ah or {}) do if type(st) == "table" then houses[#houses + 1] = k end end
    table.sort(houses)
    for _, k in ipairs(houses) do
        local st = db.ah[k]
        if ns.AH and type(st.items) == "table" then
            local list = ns.AH.Strings(st, true)
            if #list > 0 then
                info.houses = info.houses + 1
                for id in pairs(st.items) do if tonumber(id) then info.ah = info.ah + 1 end end
                for _, j in ipairs(list) do add("ah", j) end
            end
        end
        if type(st.hist) == "table" then
            local head = '{"faction":' .. J.string(tostring(st.faction or ""):lower()) .. ',"realmName":' .. J.string(tostring(st.realm or ""))
                .. ',"region":' .. J.string(tostring(st.region or "")) .. ',"hist":{'
            local ids, cur, size = {}, {}, 0
            for id, h in pairs(st.hist) do if tonumber(id) and type(h) == "table" then ids[#ids + 1] = tonumber(id) end end
            table.sort(ids)
            local function flush() if #cur > 0 then add("ahHistory", head .. table.concat(cur, ",") .. "}}") end; cur, size = {}, 0 end
            for _, id in ipairs(ids) do
                local pts = {}
                for _, p in ipairs(st.hist[id]) do
                    if type(p) == "table" and tonumber(p[1]) then pts[#pts + 1] = string.format("[%d,%d,%d]", p[1], tonumber(p[2]) or 0, tonumber(p[3]) or 0) end
                end
                local j = '"' .. id .. '":[' .. table.concat(pts, ",") .. "]"
                if size + #j + 1 > 180000 then flush() end
                cur[#cur + 1] = j; size = size + #j + 1
            end
            flush()
        end
    end
    for _, r in ipairs(runs) do add("tracker", J.encode({ v = 1, chars = { r } })) end -- one per character: never too big for a part
    return out, info
end

-- sections -> TSIM-ALL1 strings, filled in order, none over CHUNK
function AL.Strings(sections, at)
    local groups, cur, size = {}, {}, 0
    for _, s in ipairs(sections) do
        if #cur > 0 and size + #s + 1 > CHUNK - 80 then groups[#groups + 1] = cur; cur, size = {}, 0 end
        cur[#cur + 1] = s; size = size + #s + 1
    end
    groups[#groups + 1] = cur
    local out = {}
    for i, g in ipairs(groups) do
        out[i] = ns.PackString("TSIM-ALL1", string.format('{"exportedAt":%d,"part":%d,"parts":%d,"sections":[%s],"v":1}', at, i, #groups, table.concat(g, ",")))
    end
    return out
end

-- one line of what is inside
function AL.Summary(info)
    local t = {}
    t[#t + 1] = info.chars == 1 and L["Character"] or string.format(L["%d characters"], info.chars)
    if info.raid then t[#t + 1] = L["raid"] end
    if info.members then t[#t + 1] = string.format(L["guild roster %d"], info.members) end
    if info.war then t[#t + 1] = L["Warlords lists"] end
    if info.ah > 0 then t[#t + 1] = string.format(info.houses > 1 and L["AH scans %d items (%d auction houses)"] or L["AH scan %d items"], info.ah, info.houses) end
    if info.runs > 0 then t[#t + 1] = string.format(L["%d dungeon runs"], info.runs) end
    local s = table.concat(t, ", ")
    if info.missing > 0 then s = s .. string.format(L[". %d more characters: log in once on each alt to include it"], info.missing) end
    return s
end

function AL.Show(n)
    local list = AL.last or {}
    if #list == 0 then return say("TorporSim all: nothing exported yet, type /tsim all") end
    n = math.max(1, math.min(math.floor(tonumber(n) or 1), #list))
    local title = string.format(L["For aggro.torpor.dk: %s. Guild and Warlords parts count only from officers. Part %d of %d"], AL.summary or "", n, #list)
    if n < #list then title = title .. string.format(L[" (next: /tsim all %d)"], n + 1) end
    local U = ns.UI
    if U and U.Show then U.Show(list[n], title) end
    return list[n]
end

function AL.Finish(roster)
    local at = tonumber((pc(_G.time))) or 0
    local sections, info = AL.Sections(at, roster)
    AL.last, AL.summary = AL.Strings(sections, at), AL.Summary(info)
    say("TorporSim all: %s", AL.summary)
    return AL.Show(1)
end

-- /tsim all: a fresh roster read (when in a guild), then everything; /tsim all N: part N of the last one
function AL.Command(arg)
    local n = tonumber(arg)
    if n and AL.last then return AL.Show(n) end
    if ns.Guild and pc(_G.IsInGuild) then return ns.Guild.Command("", AL.Finish) end
    return AL.Finish(nil)
end
