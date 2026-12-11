-- TorporSim: /john, the in-game side of "two-way John" (docs/plans/2026-12-07-john-trained.md, wire formats: docs/plans/2026-12-07-sync-protocol.md
-- section 6). Question out: the question plus a live snapshot (zone, coordinates, level, target, quests, bags, last death...) is packed as JSON,
-- drawn as a strip of black/white cells at the top of the screen and captured with Screenshot() (Strip.lua); TorporSync decodes the screenshot.
-- Answer in: TorporSync writes the answer into a LoadOnDemand addon TorporSim_Inbox01..60 (Inbox.lua sets the global TorporSimInboxNN).
-- An addon loads once per session (an empty one stays empty), so a slot is read on a fixed SCHEDULE both sides compute: the strip carries
-- `ts` (game time() when the question was taken) and `ib` (the next never-read slot); slot ib is loaded at ts+3 s, ib+1 at ts+12, ib+2
-- at ts+30, ib+3 at ts+75, then we give up (the old schedule). A newer TorporSync advertises a denser one (2,4,7,11,16,23,33,50,75) in the
-- `## X-TorporSync-Reads` line of TorporSim_Inbox01.toc, read here at load without loading the addon; when it is valid we use it and the
-- strip carries it as `rs`, so TorporSync (old schedule when `rs` is absent) and addon always agree. A question that goes unanswered uses
-- one slot per read (9 of 60 with the dense schedule). TorporSync writes the answer into the slot of the first read still to come (inbox.rs pick).
-- A slot is used up when it is read: /reload gives all 60 back. One question is in flight at a time. An entry may carry voice = "slotNN": Voice/slotNN.ogg (60 shipped silent
-- placeholders that TorporSync overwrites with the spoken answer) is played once on the Dialog channel; a played slot is never replayed
-- (the game caches a sound after its first play). The answer shows in the John window; a `guide` field is offered as a guide (Guide.lua).
-- An answer may carry `copy` (the copy box) and `pins` (map points); coordinates in the text are clickable links. Marks.lua puts them on the maps.
-- Optional: read answers aloud with C_VoiceChat.SpeakText (off by default). Nothing protected is touched; every client call is under pcall.
-- Idea of the inbox addons: Forever AI Companion (MIT, github.com/lucasmenares/forever-ai-companion); no code taken (see NOTICE).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local J = {}
J.BUBBLE = "Interface\\AddOns\\TorporSim\\Media\\john_bubble.tga"
J.PORTRAIT = "Interface\\AddOns\\TorporSim\\Media\\john_portrait.tga"
J.SPIN = "Interface\\AddOns\\TorporSim\\Media\\loading_spinner.tga"
ns.John = J

J.SLOTS, J.WARN_AT = 60, 50
J.OLD_SCHEDULE = { 3, 12, 30, 75 } -- keep in step with torporsync inbox.rs READS
J.SCHEDULE = J.OLD_SCHEDULE -- seconds after the question's ts at which slot ib, ib+1, ... is read
J.advertised = false -- true when J.SCHEDULE came from the inbox toc (then the strip carries it as rs)
-- "2,4,7" -> { 2, 4, 7 } when strictly increasing, at most 12 ints within 1..120; else nil (same rules as torporsync inbox::parse_reads)
function J.ParseReads(s)
    if type(s) ~= "string" then return nil end
    local t, prev = {}, 0
    for v in (s .. ","):gmatch("([^,]*),") do
        local n = v:match("^%s*(%d+)%s*$") and tonumber(v)
        if not n or n <= prev or n > 120 or #t >= 12 then return nil end
        t[#t + 1], prev = n, n
    end
    return #t > 0 and t or nil
end
function J.LoadSchedule()
    J.SCHEDULE, J.advertised = J.OLD_SCHEDULE, false
    local ok, v = pcall(function()
        local get = (_G.C_AddOns and _G.C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
        return get("TorporSim_Inbox01", "X-TorporSync-Reads")
    end)
    local t = ok and J.ParseReads(v)
    if t then J.SCHEDULE, J.advertised = t, true end
    return J.SCHEDULE
end
local function now() return (_G.time or os.time)() end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function call(name, ...)
    local f = _G[name]
    if type(f) ~= "function" then return nil end
    local r = { pcall(f, ...) }
    if not r[1] then return nil end
    return unpack(r, 2)
end
local function safe(v) if ns.Safe then return ns.Safe(v) end return tonumber(v) end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function cut(s, n) s = tostring(s or ""); if #s > n then return (s:sub(1, n):gsub("[\128-\191]*$", "")) end return s end
local function setting(k) return ns.Settings and ns.Settings.Get(k) end

local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB.john
    if type(d) ~= "table" then d = {}; _G.TorporSimDB.john = d end
    if type(d.seen) ~= "table" then d.seen = {} end
    if type(d.log) ~= "table" then d.log = {} end
    return d
end

---------------------------------------------------------------- what the game says about the player (kept for the snapshot)
local last = {}
local function pct(a, b) a, b = safe(a), safe(b); if a and b and b > 0 then return math.floor(a / b * 100 + 0.5) end end
local function r1(v) return math.floor(v * 10 + 0.5) / 10 end

local function questLines()
    local C = _G.C_QuestLog
    if not (C and type(C.GetNumQuestLogEntries) == "function" and type(C.GetInfo) == "function") then return nil end
    local ok, n = pcall(C.GetNumQuestLogEntries)
    if not ok then return nil end
    local out, watched = {}, {}
    for i = 1, math.min(tonumber(n) or 0, 60) do
        local ok2, info = pcall(C.GetInfo, i)
        if ok2 and type(info) == "table" and not info.isHeader and info.questID then
            local line = cut(info.title or "?", 28)
            if info.isComplete then line = line .. ": ready to turn in"
            elseif type(C.GetQuestObjectives) == "function" then
                local ok3, objs = pcall(C.GetQuestObjectives, info.questID)
                local parts = {}
                for _, o in ipairs(ok3 and type(objs) == "table" and objs or {}) do
                    if type(o.text) == "string" and not o.finished then parts[#parts + 1] = cut(o.text, 40) end
                    if #parts >= 2 then break end
                end
                if #parts > 0 then line = line .. ": " .. table.concat(parts, "; ") end
            end
            local isW = type(C.GetQuestWatchType) == "function" and select(2, pcall(C.GetQuestWatchType, info.questID)) ~= nil
            if isW then watched[#watched + 1] = line else out[#out + 1] = line end
        end
    end
    for _, l in ipairs(out) do watched[#watched + 1] = l end
    local res = {}
    for i = 1, math.min(#watched, 5) do res[i] = watched[i] end
    return res
end

local function bagInfo(question)
    local C = _G.C_Container
    local freeFn = (C and C.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
    local slotsFn = (C and C.GetContainerNumSlots) or _G.GetContainerNumSlots
    local linkFn = (C and C.GetContainerItemLink) or _G.GetContainerItemLink
    local infoFn = (C and C.GetContainerItemInfo) or _G.GetContainerItemInfo
    local free, items = 0, {}
    local q = tostring(question or ""):lower()
    local seen, kinds = false, 0
    for _, bag in ipairs(ns.BagIDs()) do
        if type(freeFn) == "function" then local ok, f = pcall(freeFn, bag); if ok and tonumber(f) then free = free + f; seen = true end end
        if type(slotsFn) == "function" and type(linkFn) == "function" then
            local ok, n = pcall(slotsFn, bag)
            for s = 1, ok and tonumber(n) or 0 do
                local ok2, link = pcall(linkFn, bag, s)
                local name = ok2 and type(link) == "string" and link:match("%[(.-)%]")
                if name and q:find(name:lower(), 1, true) then
                    local count = 1
                    if type(infoFn) == "function" then
                        local ok3, info = pcall(infoFn, bag, s)
                        if ok3 and type(info) == "table" then count = tonumber(info.stackCount) or 1 elseif ok3 and tonumber(info) then count = info end
                    end
                    if items[name] == nil then kinds = kinds + 1 end
                    if kinds <= 5 then items[name] = (items[name] or 0) + count end
                end
            end
        end
    end
    return seen and free or nil, items
end

local function groupInfo()
    if not (call("IsInGroup")) then return nil end
    local n = tonumber((call("GetNumGroupMembers"))) or 0
    if n <= 1 then return nil end
    local roles = { TANK = 0, HEALER = 0, DAMAGER = 0 }
    local raid = call("IsInRaid")
    for i = 1, math.min(n, 40) do
        local unit = i == n and not raid and "player" or ((raid and "raid" or "party") .. i)
        local r = call("UnitGroupRolesAssigned", unit)
        if roles[r] then roles[r] = roles[r] + 1 end
    end
    return string.format("%d (T%d H%d D%d)", n, roles.TANK, roles.HEALER, roles.DAMAGER)
end

local function ago(t) local m = math.max(0, math.floor((now() - t) / 60)); return m < 1 and "now" or (m .. "m ago") end

-- shift-clicked links in a question -> plain text ("[Name]") and { {t = "quest", id = 96125, n = "Name"}, ... } (max 5, no repeats); every other escape
-- (colours |cAARRGGBB ... |r, |T textures |t, stray |H/|h) is dropped and "||" is one "|". The strip carries the ids, so John needs no guess from the name.
function J.Links(text)
    text = tostring(text or "")
    local out, links, i = {}, {}, 1
    while i <= #text do
        local c = text:sub(i, i)
        if c ~= "|" then
            local j = text:find("|", i, true) or #text + 1
            out[#out + 1] = text:sub(i, j - 1); i = j
        else
            local d = text:sub(i + 1, i + 1)
            local hex = text:match("^|c%x%x%x%x%x%x%x%x", i)
            local j, e, kind, rest, name = text:find("^|H(%a+):([^|]*)|h%[([^%]|]*)%]|h", i)
            if d == "|" then out[#out + 1] = "|"; i = i + 2
            elseif j then
                out[#out + 1] = "[" .. name .. "]"
                local id = tonumber(rest:match("^%d+"))
                local dup = false
                for _, l in ipairs(links) do if l.t == kind:lower() and l.id == id then dup = true end end
                if id and not dup and #links < 5 then links[#links + 1] = { t = kind:lower(), id = id, n = cut(name, 60) } end
                i = e + 1
            elseif hex then i = i + 10
            elseif d == "r" or d == "H" or d == "h" then i = i + 2
            elseif d == "T" then local k = text:find("|t", i + 2, true); i = k and k + 2 or #text + 1
            else out[#out + 1] = "|"; i = i + 1 end
        end
    end
    return J.Normalize(table.concat(out)), links
end
-- a question as John reads it: trimmed, one space between words, no space before punctuation ("Coldbringer ?" -> "Coldbringer?")
function J.Normalize(text)
    return (tostring(text or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""):gsub(" ([%?%.!,;:])", "%1"))
end

-- the live snapshot: compact keys, in the order they are dropped when the question and snapshot do not fit the chat lines (J.Pack)
function J.Snapshot(question, links)
    if links == nil then question, links = J.Links(question) end
    local s = { q = cut(question, 200) }
    if #links > 0 then s.links = links end
    local zone = call("GetRealZoneText") or call("GetZoneText")
    local sub = call("GetSubZoneText")
    if type(zone) == "string" and zone ~= "" then s.zone = zone end
    if type(sub) == "string" and sub ~= "" and sub ~= zone then s.subzone = sub end
    local W = ns.Way
    local map, x, y = nil, nil, nil
    if W and W.PlayerPos then map, x, y = W.PlayerPos() end
    if x and y then s.x, s.y = r1(x), r1(y) end
    local inI, ity = call("IsInInstance")
    if inI then s.inst = call("GetInstanceInfo") or ity end
    s.level = safe(call("UnitLevel", "player"))
    local xp = pct(call("UnitXP", "player"), call("UnitXPMax", "player"))
    if xp then s.xp = xp end
    local rest = pct(call("GetXPExhaustion"), call("UnitXPMax", "player"))
    if rest and rest > 0 then s.rest = rest end
    s.hp = pct(call("UnitHealth", "player"), call("UnitHealthMax", "player"))
    s.mp = pct(call("UnitPower", "player"), call("UnitPowerMax", "player"))
    local money = safe(call("GetMoney"))
    if money then s.gold = math.floor(money / 10000) end
    if call("UnitExists", "target") then
        local nm = call("UnitName", "target")
        local lv = safe(call("UnitLevel", "target"))
        local cl = call("UnitClassification", "target")
        if nm then s.target = string.format("%s (L%s%s)", cut(nm, 30), lv and lv > 0 and lv or "?", (cl == "elite" or cl == "rareelite" or cl == "worldboss") and (" " .. (cl == "worldboss" and "boss" or "elite")) or "") end
    end
    local qs = questLines()
    if qs and #qs > 0 then s.quests = qs end
    local free, items = bagInfo(question)
    if free then s.free = free end
    if next(items) then s.items = items end
    if last.death then s.death = string.format("%s in %s, %s", cut(last.death.k or "?", 24), cut(last.death.z or "?", 24), ago(last.death.t)) end
    if last.loot then s.loot = string.format("%s, %s", cut(last.loot.name, 30), ago(last.loot.t)) end
    if last.lvl then s.lvlup = string.format("%d, %s", last.lvl.lv, ago(last.lvl.t)) end
    local g = groupInfo()
    if g then s.group = g end
    s.ts, s.ib = now(), J.used + 1 -- the read schedule starts at ts with slot ib (never dropped from the strip)
    if J.advertised then s.rs = table.concat(J.SCHEDULE, ",") end -- an advertised schedule rides along (never dropped; <= 55 bytes of JSON)
    return s
end

---------------------------------------------------------------- packing: sid|qid|json for the strip
local DROP = { "lvlup", "loot", "group", "death", "items", "mp", "rest", "xp", "free", "inst", "gold", "target", "hp", "subzone", "links" }

-- -> payload, json | nil, message. Trims the snapshot (quests one by one, then the least useful fields, finally the question) until it fits `max` bytes.
function J.Pack(sid, qid, snap, max)
    if not (ns.Json and type(snap) == "table") then return nil, "no encoder" end
    max = max or (ns.Strip and ns.Strip.Capacity()) or 1000
    local head = sid .. "|" .. qid .. "|"
    local s = {}
    for k, v in pairs(snap) do s[k] = v end
    local json = ns.Json.encode(s)
    local function fits() return #head + #json <= max end
    while not fits() and type(s.quests) == "table" and #s.quests > 1 do table.remove(s.quests); json = ns.Json.encode(s) end
    while not fits() and type(s.links) == "table" and #s.links > 1 do table.remove(s.links); json = ns.Json.encode(s) end
    for _, k in ipairs(DROP) do
        if fits() then break end
        s[k] = nil; json = ns.Json.encode(s)
    end
    while not fits() and #(s.q or "") > 20 do s.q = cut(s.q, math.floor(#s.q * 0.8)); json = ns.Json.encode(s) end
    if not fits() then return nil, "too big" end
    return head .. json, json
end

---------------------------------------------------------------- session, pending questions, chat filters
J.used, J.burnt = 0, 0
local cur -- the question in flight: { ts =, ib =, step = reads done, sched = its read schedule }
local note -- why the last question got no answer (shown under the answers)
local pending, order = {}, {}
local ans
local qseq = 0

local function newId(n)
    local chars = "abcdefghijklmnopqrstuvwxyz0123456789"
    local t = {}
    for i = 1, n do local r = math.random(1, #chars); t[i] = chars:sub(r, r) end
    return table.concat(t)
end

function J.NewSession()
    J.sid, J.used, J.burnt, J.missing, J.started = newId(8), 0, 0, false, now()
    J.played = {}
    pending, order, qseq, cur = {}, {}, 0, nil
end
J.NewSession()
J.LoadSchedule()

function J.PendingCount() return #order end
function J.Used() return J.used end

function J.Send(question)
    local links
    question, links = J.Links(question)
    if question == "" then say(L["/john <question> - ask John; the answer opens in the John window"]); return false end
    if cur then say(L["John is still thinking about your last question."]); return false end
    if J.used >= J.SLOTS then say(string.format(L["John has used all %d answer slots this session. Type /reload to free them."], J.SLOTS)); return false end
    if not (ns.Json and ns.Strip) then say(L["John needs the Json and Strip files of TorporSim"]); return false end
    qseq = qseq + 1
    local qid = J.sid:sub(1, 6) .. string.format("%04d", qseq) -- unique across sessions: the site, server and TorporSync dedupe by id
    local snap = J.Snapshot(question, links)
    local payload, json = J.Pack(J.sid, qid, snap)
    if not payload then say(L["Could not pack the question: "] .. tostring(json)); return false end
    local okQ, enc = pcall(ns.Json.encode, question)
    if okQ and enc and not json:find(enc, 1, true) then say(L["Your question was too long for the strip and was shortened."]) end
    note = nil
    J.Remember(question)
    pending[qid] = { t = now(), q = question }
    order[#order + 1] = qid
    cur = { ts = snap.ts, ib = snap.ib, step = 1, sched = J.SCHEDULE }
    if ns.Strip then ns.Strip.Send(payload) end
    say(L["Asking John..."])
    J.Schedule()
    if J.Refresh then pcall(J.Refresh, "bottom") end
    return true
end

---------------------------------------------------------------- inbox reader
local function slotNames(n) return string.format("TorporSim_Inbox%02d", n), string.format("TorporSimInbox%02d", n) end
local function isLoaded(name)
    local f = (_G.C_AddOns and _G.C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded
    if type(f) ~= "function" then return false end
    local ok, v = pcall(f, name)
    return ok and (v == true or v == 1)
end
local function loadAddon(name)
    local f = (_G.C_AddOns and _G.C_AddOns.LoadAddOn) or _G.LoadAddOn
    if type(f) ~= "function" then return false end
    local ok, loaded = pcall(f, name)
    return ok and loaded and true or false
end

function J.Answers()
    if not ans then
        ans = {}
        for _, e in ipairs(db().log) do if type(e) == "table" and type(e.text) == "string" then ans[#ans + 1] = { id = e.id, ts = e.ts, text = e.text, q = e.q, old = true } end end
    end
    return ans
end

local function remember(a)
    local d = db()
    d.seen[#d.seen + 1] = J.sid .. ":" .. a.id -- question ids restart at q0001 every session: remember them per session
    while #d.seen > 60 do table.remove(d.seen, 1) end
    d.log[#d.log + 1] = { id = a.id, ts = a.ts, text = a.text, q = a.q }
    while #d.log > 10 do table.remove(d.log, 1) end
end
local function wasSeen(id) local k = J.sid .. ":" .. id; for _, v in ipairs(db().seen) do if v == k then return true end end return false end

function J.Speak(text)
    if not setting("johnVoice") then return false end
    local V = _G.C_VoiceChat
    if not (type(V) == "table" and type(V.SpeakText) == "function") then return false end
    text = tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("||", "|")
    text = cut(text, 500)
    local voice = 0
    if type(V.GetTtsVoices) == "function" then
        local ok, list = pcall(V.GetTtsVoices)
        if ok and type(list) == "table" and type(list[1]) == "table" and list[1].voiceID then voice = list[1].voiceID end
    end
    local dest = _G.Enum and _G.Enum.VoiceTtsDestination and _G.Enum.VoiceTtsDestination.LocalPlayback or 1
    return (pcall(V.SpeakText, voice, text, dest, 0, 100))
end

-- the answer's map points from the inbox: { { zone, x, y, label, n, kind, map } ... } (at most 30, x and y 0-100), or nil.
-- n (route step, int 1-30) and kind are kept only when valid; a pin may name a uiMapID instead of a zone. Numbered pins come sorted by n.
local KINDS = { pickup = true, objective = true, turnin = true, travel = true, hearth = true, train = true, entrance = true, boss = true }
local function cleanPins(v)
    if type(v) ~= "table" then return nil end
    local out, routed = {}, false
    for _, p in ipairs(v) do
        if #out >= 30 then break end
        local x, y = type(p) == "table" and tonumber(p.x), type(p) == "table" and tonumber(p.y)
        local map = type(p) == "table" and tonumber(p.map) or nil
        local zone = type(p) == "table" and type(p.zone) == "string" and p.zone ~= "" and cut(p.zone, 60) or nil
        if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 and (zone or map) then
            local n = tonumber(p.n)
            if n and (n < 1 or n > 30 or n ~= math.floor(n)) then n = nil end
            routed = routed or n ~= nil
            out[#out + 1] = { zone = zone or "", x = x, y = y, label = cut(p.label or "", 60), n = n, map = map, kind = KINDS[p.kind] and p.kind or nil, k = #out }
        end
    end
    if routed then table.sort(out, function(a, b) return (a.n or 99) < (b.n or 99) or ((a.n or 99) == (b.n or 99) and a.k < b.k) end) end
    return #out > 0 and out or nil
end

J.CleanPins = cleanPins

-- a read inbox value -> the shown answer (or nil + "empty" / "stale")
local function accept(v, slot)
    if type(v) ~= "table" or type(v.text) ~= "string" or v.text == "" then return nil, "empty" end
    local id = cut(tostring(v.id or ("slot" .. slot)), 40)
    local ts = tonumber(v.ts)
    if wasSeen(id) or (ts and ts < J.started - 10) then return nil, "stale" end
    local text = cut(v.text, 4000)
    if ns.Plain then text = ns.Plain(text) end
    local a = { id = id, ts = ts or now(), text = text, slot = slot, voice = type(v.voice) == "string" and v.voice or nil,
        copy = type(v.copy) == "string" and v.copy ~= "" and cut(v.copy, 200) or nil, pins = cleanPins(v.pins) }
    local p = pending[id]
    local key = p and id or order[1]
    if key then a.q = pending[key] and pending[key].q; pending[key] = nil; for i, k in ipairs(order) do if k == key then table.remove(order, i); break end end end
    if type(v.guide) == "string" and ns.Guide and ns.Guide.Decode then
        local g = ns.Guide.Decode(v.guide)
        if g then a.guide, a.guideSteps, a.guideTitle = v.guide, #g.steps, g.title
        else say(L["John sent a guide that could not be read; the answer is still shown."]) end
    end
    return a
end

-- load the next unused inbox addon and read it -> "answer" | "empty" | "stale" | "missing" | "full"
function J.PollOnce()
    if J.missing then return "missing" end
    if J.used >= J.SLOTS then return "full" end
    local n = J.used + 1
    local name, var = slotNames(n)
    if not isLoaded(name) and not loadAddon(name) then
        J.missing = true
        say(L["John's answers come through the TorporSim_Inbox addons that TorporSync installs (TorporSync install); they are not available."])
        return "missing"
    end
    J.used = n
    local v = _G[var]
    _G[var] = nil
    if n == J.WARN_AT then say(string.format(L["John has used %d of %d answer slots this session. Type /reload to free them."], n, J.SLOTS))
    elseif n == J.SLOTS then say(string.format(L["John has used all %d answer slots this session. Type /reload to free them."], J.SLOTS)) end
    local a, why = accept(v, n)
    if not a then J.burnt = J.burnt + (why == "empty" and 1 or 0); return why end
    ans = J.Answers()
    ans[#ans + 1] = a
    while #ans > 30 do table.remove(ans, 1) end
    remember(a)
    cur = nil -- the question in flight is answered
    J.OnAnswer(a)
    return "answer"
end

J.VOICE_SLOTS = 60
-- play Voice/slotNN.ogg once (never again this session); "John speaks" defaults on. True when played.
function J.PlayVoice(slot)
    if setting("johnSpeaks") == false or type(slot) ~= "string" then return false end
    local n = tonumber(slot:match("^slot(%d%d)$"))
    if not n or n < 1 or n > J.VOICE_SLOTS or J.played[slot] then return false end
    J.played[slot] = true
    local f = _G.PlaySoundFile
    if type(f) ~= "function" then return false end
    return (pcall(f, string.format("Interface\\AddOns\\TorporSim\\Voice\\%s.ogg", slot), "Dialog"))
end

-- coordinates in the answer's text with a zone: { { s, e, x, y, zone } ... } (cached on the answer)
function J.Parsed(a)
    if not a.pts then
        a.pts = {}
        if ns.Marks and ns.Marks.Parse then
            local ok, list = pcall(ns.Marks.Parse, a.text, call("GetRealZoneText") or call("GetZoneText"))
            for _, p in ipairs(ok and list or {}) do if p.zone then a.pts[#a.pts + 1] = p end end
        end
    end
    return a.pts
end

-- mark points on the maps (keep = add to the marks already there)
function J.Mark(points, keep)
    if not (ns.Marks and ns.Marks.Set) then return 0 end
    local ok, n = pcall(ns.Marks.Set, points, keep)
    n = ok and n or 0
    if n == 0 then say(L["John could not mark that on the map."]) end
    return n
end

-- the answer's points: the `pins` John sent, else the coordinates found in its text
local function pointsOf(a)
    if not a then return {} end
    if a.pins then return a.pins end
    local out = {}
    for _, p in ipairs(J.Parsed(a)) do out[#out + 1] = { zone = p.zone, x = p.x, y = p.y } end
    return out
end
function J.MarkAll()
    local list = J.Answers()
    local pts = pointsOf(list[#list])
    if #pts > 0 then J.Mark(pts, false) end
end

-- a click on |Htsimmark:<answer>:<point>|h in the window (shift: add to the marks)
function J.OnLink(link, button)
    local k, i = tostring(link or ""):match("^tsimmark:(%d+):(%d+)$")
    local a = k and J.Answers()[tonumber(k)]
    local p = a and J.Parsed(a)[tonumber(i)]
    if not p then return false end
    local shift = type(_G.IsShiftKeyDown) == "function" and _G.IsShiftKeyDown() and true or false
    J.Mark({ { zone = p.zone, x = p.x, y = p.y } }, shift)
    return true
end

function J.OnAnswer(a)
    if TH and TH.Notice then pcall(TH.Notice, "John", L["John's answer arrived"], J.PORTRAIT) end
    if J.Open then pcall(J.Open) end
    if J.Refresh then pcall(J.Refresh, "answer") end
    if a.pins then
        local W = ns.Way
        local routed = false
        for _, p in ipairs(a.pins) do if p.n then routed = true; break end end
        if not (routed and W and W.RouteStart and W.RouteStart(a.pins) > 0) then J.Mark(a.pins, false) end
    end
    if a.voice and J.PlayVoice(a.voice) then return end
    J.Speak(a.text)
end

function J.StartGuide(k)
    local list = J.Answers()
    local a = k and list[k]
    if not a then for i = #list, 1, -1 do if list[i].guide then a = list[i]; break end end end
    if not (a and a.guide and ns.Guide) then return false end
    local ok, msg = ns.Guide.Import(a.guide)
    say(msg)
    return ok
end

-- the question in flight is over: answered, or no read left / possible
local function finish(msg)
    cur = nil
    for i = #order, 1, -1 do pending[order[i]] = nil; order[i] = nil end
    if msg then say(msg); note = msg end
    if J.Refresh then pcall(J.Refresh) end
end

-- C_Timer fires no earlier than its delay and time() is floored, so a read never happens before ts + SCHEDULE[step]
local sched
local tick
function J.Schedule()
    local C = _G.C_Timer
    if sched or not cur or not (C and type(C.After) == "function") then return end
    sched = true
    C.After(math.max(0, cur.ts + cur.sched[cur.step] - now()), tick)
end
tick = (ns.Guard or function(_, f) return f end)("John.Poll", function()
    sched = false
    if not cur then return end
    local r = J.PollOnce()
    if r == "answer" then return end
    if r == "missing" or r == "full" then return finish() end
    cur.step = cur.step + 1
    if cur.step > #cur.sched then return finish(L["No answer from John - is TorporSync running and Ask John open?"]) end
    J.Schedule()
end)

---------------------------------------------------------------- window
local TH = ns.Theme
local function esc(s) return (tostring(s or ""):gsub("|", "||")) end
local DEF_W, DEF_H, MIN_W, MIN_H, MAX_W, MAX_H = 520, 440, 380, 280, 900, 800
J.DEF_W, J.DEF_H, J.MIN_W, J.MIN_H, J.MAX_W, J.MAX_H = DEF_W, DEF_H, MIN_W, MIN_H, MAX_W, MAX_H
local FONT_OBJ = { small = "TorporBody", normal = "TorporBodyBig", large = "TorporBodyLarge" } -- Theme font objects (follow fontScale)
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- size and position of the window, per character (TorporSimCharDB.john = { w, h, p, rp, x, y })
local function saved()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.john) ~= "table" then c.john = {} end
    return c.john
end
function J.SavedSize()
    local s = saved()
    local w, h = tonumber(s.w), tonumber(s.h)
    if w and h then return clamp(w, MIN_W, MAX_W), clamp(h, MIN_H, MAX_H) end
    return DEF_W, DEF_H
end
local function saveSize(w, h) local s = saved(); s.w, s.h = clamp(w, MIN_W, MAX_W), clamp(h, MIN_H, MAX_H) end
local function savePos(f)
    local p, _, rp, x, y = f:GetPoint()
    if type(p) == "string" and tonumber(x) and tonumber(y) then local s = saved(); s.p, s.rp, s.x, s.y = p, type(rp) == "string" and rp or p, x, y end
end
local function place(f)
    local s = saved()
    f:ClearAllPoints()
    if type(s.p) == "string" and tonumber(s.x) and tonumber(s.y) then f:SetPoint(s.p, _G.UIParent, type(s.rp) == "string" and s.rp or s.p, s.x, s.y)
    else f:SetPoint("CENTER", _G.UIParent, "CENTER", -260, 0) end
end

-- /john reset and the settings reset: default size and place again
function J.ResetWindow()
    _G.TorporSimCharDB = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or {}
    _G.TorporSimCharDB.john = {}
    local w = J.win
    if w then w:SetSize(DEF_W, DEF_H); place(w); J.Fit(w) end
    say(L["The John window is back to its default size and place."])
end

-- the answer text, escaped, with every coordinate found in it as a clickable link
local function linked(a, k)
    local pts = J.Parsed(a)
    if #pts == 0 then return esc(a.text) end
    local out, pos = {}, 1
    for i, p in ipairs(pts) do
        out[#out + 1] = esc(a.text:sub(pos, p.s - 1))
        out[#out + 1] = string.format("|cff6FB7FF|Htsimmark:%d:%d|h%s|h|r", k, i, esc(a.text:sub(p.s, p.e)))
        pos = p.e + 1
    end
    out[#out + 1] = esc(a.text:sub(pos))
    return table.concat(out)
end

-- chat look: every question and answer is a block (name line, then the text), blocks are a blank line apart
local function youBlock(q) return TH.Hex("blue", L["You"]) .. "\n" .. TH.Hex("text", esc(q)) end
local function transcript()
    local out, qi, ai = {}, nil, nil
    local list = J.Answers()
    for i = math.max(1, #list - 7), #list do
        local a = list[i]
        qi = a.q and #out + 1 or nil
        if a.q then out[#out + 1] = youBlock(a.q) end
        ai = #out + 1
        local when = tonumber(a.ts) and (" " .. TH.Hex("muted", (_G.date or os.date)("%H:%M", a.ts))) or ""
        out[#out + 1] = "|T" .. J.PORTRAIT .. ":14|t " .. TH.Hex("gold", "John") .. when .. "\n" .. linked(a, i)
    end
    for _, id in ipairs(order) do if pending[id] then out[#out + 1] = youBlock(pending[id].q) end end
    if #out == 0 then return TH.Hex("muted", L["Type a question below and press Enter. John's answer shows here."]), out end
    return table.concat(out, "\n\n"), out, qi, ai -- qi, ai: where the newest answer's question and "John" header are in `out`
end

-- "John is thinking... (answer in ~5 s, check 1 of 4)" (of 9 with the dense schedule) while a question is in flight (the next read of the schedule), else the last note
function J.StatusText()
    if not cur then return note and TH.Hex("warn", note) or "" end
    local left = math.ceil(cur.ts + (cur.sched[cur.step] or cur.sched[#cur.sched]) - now())
    if left > 0 then return string.format(L["John is thinking... (answer in ~%d s, check %d of %d)"], left, cur.step, #cur.sched) end
    return L["John is thinking... (looking for the answer)"]
end
-- spinner: one eighth turn per repaint while a question is in flight (rides the existing 1 s ticker), back to 0 when idle
local spin = 0
function J.Spin() spin = cur and (spin + 1) % 8 or 0; return spin * math.pi / 4, cur ~= nil end
function J.SetWait()
    local w = J.win
    if w and w.spin then
        local a, on = J.Spin()
        w.spin:SetShown(on); pcall(w.spin.SetRotation, w.spin, a)
    end
    if w and not w.copy:IsShown() then w.wait:SetText(J.StatusText()) end
end
local ticking, onTick
-- one timer a second repaints the status line while a question is in flight (no OnUpdate)
function J.Ticker()
    local C = _G.C_Timer
    if ticking or not cur or not J.win or not (C and type(C.After) == "function") then return end
    ticking = true
    C.After(1, onTick)
end
onTick = (ns.Guard or function(_, f) return f end)("John.Tick", function()
    ticking = false
    J.SetWait()
    J.Ticker()
end)

-- scrolling: stay at the bottom unless the player scrolled up to read
function J.AtBottom(w)
    local sf = w.scroll
    return (tonumber(sf:GetVerticalScrollRange()) or 0) - (tonumber(sf:GetVerticalScroll()) or 0) <= 6
end
local function scrollRange(w)
    local sf = w.scroll
    return math.max(0, tonumber(sf:GetVerticalScrollRange()) or 0, (tonumber(w.child:GetHeight()) or 0) - (tonumber(sf:GetHeight()) or 0))
end
local function scrollBottom(w) w.autoY = nil; pcall(w.scroll.SetVerticalScroll, w.scroll, scrollRange(w)) end
-- an answer arrived: its first line goes to the top of the view (y, as far as the text reaches)
local function scrollTo(w, y)
    w.autoY = y
    w.autoApplied = math.min(y, scrollRange(w))
    pcall(w.scroll.SetVerticalScroll, w.scroll, w.autoApplied)
end
-- still reading where the last auto-scroll put the view (the end, or the start of the newest answer)
function J.Following(w)
    return J.AtBottom(w) or (w.autoApplied ~= nil and math.abs((tonumber(w.scroll:GetVerticalScroll()) or 0) - w.autoApplied) <= 6)
end
-- y of the block that follows the first n blocks of `out` (the body's text is replaced while measuring)
local function offsetAfter(w, out, n)
    if n < 1 then return 0 end
    w.body:SetText("I"); local base = tonumber(w.body:GetStringHeight()) or 0
    w.body:SetText(table.concat(out, "\n\n", 1, n) .. "\n\nI")
    return math.max(0, (tonumber(w.body:GetStringHeight()) or 0) - base)
end
-- the newest answer's header, with its question above when that is short enough (a third of the view)
local function answerTop(w, out, qi, ai)
    if not ai then return nil end
    local y = offsetAfter(w, out, ai - 1)
    if qi then
        local yq = offsetAfter(w, out, qi - 1)
        if y - yq <= (tonumber(w.scroll:GetHeight()) or 0) / 3 then y = yq end
    end
    return y
end
function J.JumpDown()
    local w = J.win
    if not w then return end
    w.stick = true
    scrollBottom(w)
    w.newBtn:Hide()
end

-- text width follows the window; the scroll child is as tall as the text
function J.Fit(w)
    local cw = math.max(100, (tonumber(w:GetWidth()) or DEF_W) - 42)
    w.child:SetWidth(cw); w.body:SetWidth(cw - 8)
    w.child:SetHeight(math.max(20, (tonumber(w.body:GetStringHeight()) or 20) + 8))
end

function J.ApplyFont()
    local w = J.win
    if not w then return end
    pcall(w.body.SetFontObject, w.body, FONT_OBJ[setting("johnFont")] or FONT_OBJ.normal)
    J.Refresh()
end

-- mode: "bottom" (question sent, window shown: jump to the newest), "answer" (an answer arrived: follow it, or offer "New answer"), nil (repaint)
function J.Refresh(mode)
    local w = J.win
    if not w then return end
    local list = J.Answers()
    local a = list[#list]
    local stick = mode == "bottom" or J.Following(w)
    local text, out, qi, ai = transcript()
    local top = stick and mode == "answer" and answerTop(w, out, qi, ai) or nil
    w.body:SetText(text)
    J.Fit(w)
    local pts = pointsOf(a)
    local copy = a and (a.copy or (pts[1] and string.format("/way %s %.1f %.1f", pts[1].zone, pts[1].x, pts[1].y)) or a.text) or ""
    w.copy.value = esc(copy)
    w.copy:SetText(w.copy.value)
    w.copy:Hide()
    w.copyBtn:SetText(copy:find("^/way") and L["Copy /way"] or L["Copy text"])
    -- the buttons under the answer: only what the latest answer can use
    local show = { [w.markBtn] = #pts >= 2, [w.clearBtn] = #pts >= 1, [w.guideBtn] = a ~= nil and a.guide ~= nil, [w.copyBtn] = a ~= nil and (a.copy ~= nil or #pts >= 1) }
    local prev
    for _, b in ipairs({ w.markBtn, w.clearBtn, w.guideBtn, w.copyBtn }) do
        if show[b] then
            b:ClearAllPoints()
            if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("BOTTOMLEFT", w, "BOTTOMLEFT", 14, 44) end
            b:Show(); prev = b
        else b:Hide() end
    end
    if a and a.slot then
        w.info.tip = string.format(L["From John via TorporSync - inbox %02d of %d - %s"], a.slot, J.SLOTS, (_G.date or os.date)("%H:%M", a.ts)) .. "\n" .. L["Questions go to TorporSync as a screenshot strip."]
    else
        w.info.tip = string.format(L["Inbox slots used this session: %d of %d"], J.used, J.SLOTS) .. "\n" .. L["Questions go to TorporSync as a screenshot strip."]
    end
    w.status:SetText(J.missing and TH.Hex("warn", L["Inbox addons missing: run TorporSync install"]) or L["Ask anything about WoW: Forever. Answers come from the guild site."])
    w.stick = stick
    if stick then if top then scrollTo(w, top) else scrollBottom(w) end; w.newBtn:Hide() elseif mode == "answer" then w.newBtn:Show() end
    J.SetWait(); J.Ticker()
end

function J.Window()
    if J.win then return J.win end
    local CF = _G.CreateFrame
    if type(CF) ~= "function" or not TH then return nil end
    local ok, f = pcall(function()
        local f = TH.Panel(_G.UIParent, TH.C.bg, TH.C.border)
        local sw, sh = J.SavedSize()
        f:SetSize(sw, sh); place(f)
        f:SetFrameStrata("DIALOG"); f:SetClampedToScreen(true); f:SetMovable(true); f:EnableMouse(true)
        f:RegisterForDrag("LeftButton"); f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); pcall(self.SetUserPlaced, self, false); savePos(self) end)
        TH.Accent(f, "LEFT", 3)
        f.portrait = TH.Icon(f, 36); f.portrait:SetPoint("TOPLEFT", 14, -10); f.portrait:SetItem(J.PORTRAIT)
        f.title = TH.Heading(f, "John", 14); f.title:SetPoint("TOPLEFT", f.portrait, "TOPRIGHT", 8, -2)
        f.status = TH.Text(f, "", TH.C.muted); f.status:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -4); f.status:SetPoint("RIGHT", -124, 0); f.status:SetWordWrap(false)
        local close = TH.Button(f, "X", 22, function() f:Hide() end, false, 20); close:SetPoint("TOPRIGHT", -6, -6)
        close.tip = L["Close (Esc)"]
        f.info = TH.Button(f, "i", 20, nil, false, 20); f.info:SetPoint("RIGHT", close, "LEFT", -4, 0) -- the technical line is its tooltip (set in Refresh)
        f.todo = TH.Button(f, L["To-do"], 56, function() if ns.UI and ns.UI.Open then ns.UI.Open("john") end end, false, 20); f.todo:SetPoint("RIGHT", f.info, "LEFT", -4, 0)
        f.todo.tip = L["John's to-do list: jobs, what to sell, gold goals, and your bags on every character"]
        local rule = TH.Fill(f, TH.C.border); rule:SetHeight(1); rule:SetPoint("TOPLEFT", 12, -54); rule:SetPoint("TOPRIGHT", -12, -54)
        f.scroll = CF("ScrollFrame", "TorporSimJohnScroll", f, "UIPanelScrollFrameTemplate")
        local sf = f.scroll
        sf:SetPoint("TOPLEFT", 12, -60); sf:SetPoint("BOTTOMRIGHT", -30, 92)
        f.bubble = f:CreateTexture(nil, "BACKGROUND") -- owner art: john_bubble.tga, tail bottom-left, John's portrait sits at the tail
        f.bubble:SetTexture(J.BUBBLE); f.bubble:SetPoint("TOPLEFT", 6, -56); f.bubble:SetPoint("BOTTOMRIGHT", -6, 66)
        f.tail = f:CreateTexture(nil, "ARTWORK"); f.tail:SetSize(26, 26); f.tail:SetPoint("BOTTOMLEFT", 10, 64); f.tail:SetTexture(J.PORTRAIT)
        f.child = CF("Frame", nil, sf); f.child:SetSize(sw - 42, 20); sf:SetScrollChild(f.child)
        f.body = f.child:CreateFontString(nil, "OVERLAY", FONT_OBJ[setting("johnFont")] or FONT_OBJ.normal)
        f.body:SetPoint("TOPLEFT", 4, -4); f.body:SetWidth(sw - 50); f.body:SetJustifyH("LEFT"); f.body:SetJustifyV("TOP"); f.body:SetWordWrap(true)
        pcall(f.body.SetSpacing, f.body, 3) -- line spacing: long answers stay readable
        -- scrolling up to read: stay there; scrolling back to the end drops the "New answer" button
        local function onScroll() f.stick = J.Following(f); if f.stick then f.newBtn:Hide() end end
        local function onRange() if f.stick then if f.autoY then scrollTo(f, f.autoY) else scrollBottom(f) end end end
        if sf.HookScript then sf:HookScript("OnVerticalScroll", onScroll); sf:HookScript("OnScrollRangeChanged", onRange) end
        f.newBtn = TH.Button(f, L["New answer v"], 104, function() J.JumpDown() end, true, 20)
        f.newBtn:SetPoint("BOTTOM", sf, "BOTTOM", 0, 6); pcall(f.newBtn.SetFrameLevel, f.newBtn, (tonumber(f:GetFrameLevel()) or 1) + 10); f.newBtn:Hide()
        f.newBtn.tip = L["Jump to John's newest answer"]
        f.spin = f:CreateTexture(nil, "OVERLAY"); f.spin:SetSize(16, 16); f.spin:SetPoint("BOTTOMLEFT", 42, 68); f.spin:SetTexture(J.SPIN); f.spin:Hide()
        f.wait = TH.Text(f, "", TH.C.muted); f.wait:SetPoint("BOTTOMLEFT", 62, 70); f.wait:SetPoint("RIGHT", -16, 0); f.wait:SetWordWrap(false)
        f.copy = CF("EditBox", nil, f, "InputBoxTemplate") -- the Copy button shows it with the line selected: Ctrl-C
        f.copy:SetAutoFocus(false); f.copy:SetHeight(20); f.copy:SetPoint("BOTTOMLEFT", 42, 66); f.copy:SetPoint("RIGHT", -16, 0)
        f.copy.value = ""
        f.copy:SetScript("OnTextChanged", function(self) if self:GetText() ~= self.value then self:SetText(self.value) end end) -- a copy box: select and Ctrl-C only
        f.copy:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        f.copy:SetScript("OnEditFocusLost", function(self) self:Hide(); J.SetWait() end)
        f.copy:Hide()
        f.input = CF("EditBox", nil, f, "InputBoxTemplate")
        f.input:SetAutoFocus(false); f.input:SetHeight(20); f.input:SetMaxLetters(200)
        f.input:SetPoint("BOTTOMLEFT", 20, 14); f.input:SetPoint("RIGHT", -92, 0)
        pcall(f.input.SetAltArrowKeyMode, f.input, false) -- Up and Down reach OnArrowPressed without Alt
        local function ask() local q = f.input:GetText(); if q and q ~= "" then if J.Send(q) then f.input:SetText("") end end; f.input:ClearFocus() end
        f.input:SetScript("OnEnterPressed", ask); f.input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        f.input:SetScript("OnArrowPressed", function(self, key)
            local t = key == "UP" and J.Recall(-1) or key == "DOWN" and J.Recall(1)
            if t then self:SetText(t); pcall(self.SetCursorPosition, self, #t) end
        end)
        f.ask = TH.Button(f, L["Ask"], 60, ask, true); f.ask:SetPoint("BOTTOMRIGHT", -22, 13)
        f.markBtn = TH.Button(f, L["Mark all"], 72, function() J.MarkAll() end)
        f.markBtn.tip = L["Mark every place in the answer on the world map and the minimap, with an arrow to the nearest"]
        f.clearBtn = TH.Button(f, L["Clear marks"], 88, function() if ns.Marks then ns.Marks.Clear() end end)
        f.guideBtn = TH.Button(f, L["Start guide"], 92, function() J.StartGuide() end)
        f.guideBtn.tip = L["Follow the guide John sent with his answer (map pin and step list)"]
        f.copyBtn = TH.Button(f, L["Copy /way"], 84, function() J.ShowCopy() end)
        f.copyBtn.tip = L["Show the line selected: press Ctrl-C to copy it"]
        for _, b in ipairs({ f.markBtn, f.clearBtn, f.guideBtn, f.copyBtn }) do b:Hide() end
        pcall(f.child.SetHyperlinksEnabled, f.child, true) -- coordinates in the text are links: click marks it, shift-click adds
        f.child:SetScript("OnHyperlinkClick", (ns.Guard or function(_, fn) return fn end)("John.Link", function(_, link, _, button) J.OnLink(link, button) end))
        f.grip = TH.SizeGrip(f, MIN_W, MIN_H, MAX_W, MAX_H, function(w, h) saveSize(w, h); savePos(f); J.Fit(f) end)
        f:SetScript("OnSizeChanged", function() J.Fit(f) end)
        f:SetScript("OnShow", function() TH.FadeIn(f, setting("reduceMotion")); J.Refresh("bottom") end)
        f:Hide()
        _G.TorporSimJohnFrame = f
        if _G.UISpecialFrames then table.insert(_G.UISpecialFrames, "TorporSimJohnFrame") end
        return f
    end)
    if not ok or not f then return nil end
    J.win = f
    return f
end

-- the copy box with the answer's /way line (or text) selected: Ctrl-C
function J.ShowCopy()
    local w = J.win
    if not w then return end
    w.wait:SetText(""); w.copy:Show(); w.copy:SetFocus(); pcall(w.copy.HighlightText, w.copy)
end

-- questions asked, for the Up and Down keys in the input (the last answers' questions come first)
local hist, hpos, hseeded = {}, 1, false
local function histInit()
    if hseeded then return end
    hseeded = true
    local all = {}
    for _, e in ipairs(db().log) do if type(e) == "table" and type(e.q) == "string" and e.q ~= "" then all[#all + 1] = e.q end end
    for _, q in ipairs(hist) do all[#all + 1] = q end
    hist, hpos = all, #all + 1
end
function J.Remember(q)
    histInit()
    if hist[#hist] ~= q then hist[#hist + 1] = q end
    while #hist > 30 do table.remove(hist, 1) end
    hpos = #hist + 1
end
-- dir -1 (Up): the previous question, 1 (Down): the next one, "" past the last; nil when there is nothing to recall
function J.Recall(dir)
    histInit()
    if dir < 0 then
        if #hist == 0 then return nil end
        if hpos > 1 then hpos = hpos - 1 end
        return hist[hpos]
    end
    if hpos > #hist then return nil end
    hpos = hpos + 1
    return hist[hpos] or ""
end

-- out of combat only (frames are created then); in combat the window waits for PLAYER_REGEN_ENABLED. focus: the input takes the keyboard
function J.Open(focus)
    if inCombat() then J.openAfter = true; return end
    local w = J.Window()
    if not w then return end
    w:Show(); J.Refresh()
    if focus then pcall(w.input.SetFocus, w.input) end
end

function J.Slash(msg)
    msg = tostring(msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local low = msg:lower()
    if msg == "" then return J.Open(true) end
    if low == "reset" then return J.ResetWindow() end
    local size = low:match("^font (%a+)$")
    if size and FONT_OBJ[size] then
        if ns.Settings then ns.Settings.Set("johnFont", size) end
        J.ApplyFont()
        return say(string.format(L["John window text size: %s"], size))
    end
    J.Send(msg)
    J.Open()
end
_G.SLASH_TSIMJOHN1 = "/john"
if not _G.SlashCmdList then _G.SlashCmdList = {} end
_G.SlashCmdList["TSIMJOHN"] = J.Slash

---------------------------------------------------------------- events: what the snapshot remembers, deferred window
function J.OnEvent(e, a, ...)
    if e == "PLAYER_REGEN_DISABLED" or e == "PLAYER_TARGET_CHANGED" then
        if call("UnitExists", "target") and call("UnitCanAttack", "player", "target") then last.hostile = call("UnitName", "target") or last.hostile end
    elseif e == "PLAYER_DEAD" then
        last.death = { k = last.hostile, z = call("GetRealZoneText") or call("GetZoneText"), t = now() }
    elseif e == "PLAYER_LEVEL_UP" then
        last.lvl = { lv = tonumber(a) or safe(call("UnitLevel", "player")) or 0, t = now() }
    elseif e == "CHAT_MSG_LOOT" then
        local guid = select(11, ...) -- arg 12 of the event (a is arg 1)
        if guid and guid == call("UnitGUID", "player") and type(a) == "string" then
            local nm = a:match("%[(.-)%]")
            if nm then last.loot = { name = nm, t = now() } end
        end
    elseif e == "PLAYER_REGEN_ENABLED" then
        if J.openAfter then J.openAfter = nil; J.Open() end
    end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_TARGET_CHANGED", "PLAYER_DEAD",
            "PLAYER_LEVEL_UP", "CHAT_MSG_LOOT" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("John.OnEvent", function(_, e, ...) J.OnEvent(e, ...) end))
        J.frame = f
    end)
end

return J
