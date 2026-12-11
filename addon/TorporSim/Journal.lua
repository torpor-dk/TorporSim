-- TorporSim: dungeon journal logic (no frames): "usable by my class" loot filter, search, favourites, quest status, level band, boss kills,
-- upgrade marker. GuildData.lua's Dungeons page model calls it; GuildTabs.lua draws. Own code on our own TorporSim_Guild data. Client calls under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local J = {}
ns.Journal = J

local function lc(s) return tostring(s or ""):lower() end
local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end

---------------------------------------------------------------- class usability (armour type, weapon type; unknown item info = usable)
local ARMOR = { WARRIOR = 4, PALADIN = 4, HUNTER = 3, SHAMAN = 3, ROGUE = 2, DRUID = 2, PRIEST = 1, MAGE = 1, WARLOCK = 1 }
local ARMOR_RANK = { Cloth = 1, Leather = 2, Mail = 3, Plate = 4 }
local SHIELD = { WARRIOR = true, PALADIN = true, SHAMAN = true }
local RELIC = { Librams = "PALADIN", Idols = "DRUID", Totems = "SHAMAN", Sigils = "DEATHKNIGHT" }
local W = { -- ponytail: one/two-handed not told apart; add a per-class 2H list if players ask
    WARRIOR = "Axes Maces Swords Daggers Staves Polearms Fist Weapons Bows Crossbows Guns Thrown",
    PALADIN = "Axes Maces Swords Polearms", HUNTER = "Axes Swords Daggers Staves Polearms Fist Weapons Bows Crossbows Guns Thrown",
    ROGUE = "Axes Maces Swords Daggers Fist Weapons Bows Crossbows Guns Thrown", PRIEST = "Maces Daggers Staves Wands",
    MAGE = "Swords Daggers Staves Wands", WARLOCK = "Swords Daggers Staves Wands", DRUID = "Maces Daggers Fist Weapons Staves Polearms",
    SHAMAN = "Axes Maces Daggers Fist Weapons Staves",
}
local function instant(id)
    local C = _G.C_Item
    local f = (C and C.GetItemInfoInstant) or _G.GetItemInfoInstant
    local _, typ, sub, loc = call(f, id)
    return typ, sub, loc
end
-- itemType/subType as the client names them ("Armor","Mail"; "Weapon","One-Handed Axes"); nil type = unknown = usable
function J.UsableType(class, typ, sub, slot)
    if not typ or not sub then return true end
    if typ == "Armor" then
        if ARMOR_RANK[sub] then return slot == "Back" or ARMOR_RANK[sub] <= (ARMOR[class] or 4) end
        if sub == "Shields" then return SHIELD[class] or false end
        if RELIC[sub] then return RELIC[sub] == class end
        return true
    end
    if typ == "Weapon" then
        local base = sub:gsub("^One%-Handed ", ""):gsub("^Two%-Handed ", "")
        local list = " " .. (W[class] or "") .. " "
        return list:find(" " .. base .. " ", 1, true) ~= nil
    end
    return true
end
function J.Usable(class, id, slot)
    local typ, sub = instant(id)
    return J.UsableType(class, typ, sub, slot)
end

---------------------------------------------------------------- favourites (per character)
local function favs()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.fav) ~= "table" then c.fav = {} end
    return c.fav
end
function J.IsFav(id) return favs()[id] == true end
function J.ToggleFav(id)
    local f = favs()
    if f[id] then f[id] = nil; return false end
    local n = 0
    for _ in pairs(f) do n = n + 1 end
    if n >= 200 then return false end -- bounded SavedVariables
    f[id] = true
    return true
end
function J.FavIds() local l = {}; for id in pairs(favs()) do l[#l + 1] = id end; table.sort(l); return l end

---------------------------------------------------------------- quest status, level band, boss kills
-- "done" | "log" | "todo"
function J.QuestStatus(qid)
    local C = _G.C_QuestLog
    local done = call(C and C.IsQuestFlaggedCompleted or _G.IsQuestFlaggedCompleted, qid)
    if _G.issecretvalue and _G.issecretvalue(done) then done = nil end
    if done then return "done" end
    local idx = call(C and C.GetLogIndexForQuestID or _G.GetQuestLogIndexByID, qid)
    if type(idx) == "number" and idx > 0 then return "log" end
    return "todo"
end
-- "low" below the range, "grey" well above it, else "ok"
function J.LevelBand(level, range)
    local lo = tonumber(tostring(range or ""):match("^(%d+)"))
    local hi = tonumber(tostring(range or ""):match("(%d+)%s*$")) or lo
    if not lo then return nil end
    if level < lo then return "low" elseif level > hi + 6 then return "grey" end
    return "ok"
end
-- boss killed since `since` (epoch) according to the recorded ENCOUNTER_END kills (Log.lua)
function J.Killed(zone, boss, since)
    local g = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB.log
    local b = lc(boss)
    for _, k in ipairs(type(g) == "table" and g.kills or {}) do
        local n = lc(k.name)
        if k.zone == zone and (k.at or 0) >= since and (n == b or n:find(b, 1, true) or b:find(n, 1, true)) then return true end
    end
    return false
end
-- lockout start: raids reset weekly (EU Wednesday), 5-man dungeons allow a run per hour; ponytail: approximates the real lockout
function J.Since(inst, t)
    local GD = ns.GD
    if inst.r and GD and GD.NextReset then return GD.NextReset(t) - 604800 end
    return t - 3600
end

---------------------------------------------------------------- upgrade marker (EP gain over the worn item, ns.Delta from Wanted.lua)
function J.Upgrade(id)
    if type(ns.Delta) ~= "function" then return nil end
    local g = call(ns.Delta, id)
    if type(g) == "number" and g > 0 then return g end
end
function J.UpText(g) return string.format("|cff40e060^ +%.1f EP|r", g) end

---------------------------------------------------------------- search / favourites over all instances
-- f = { q, usable, slot, class }; rows capped at 50: { id, name, slot, p, inst, boss }
function J.Match(l, f)
    if f.slot and l.s ~= f.slot then return false end
    if f.q and f.q ~= "" and not lc(l.n):find(f.q, 1, true) then return false end
    if f.usable and not J.Usable(f.class, l.id, l.s) then return false end
    return true
end
function J.Scan(insts, f, ids)
    local out = {}
    for _, i in ipairs(insts) do
        for _, b in ipairs(i.b or {}) do
            for _, l in ipairs(b.l or {}) do
                if (not ids or ids[l.id]) and J.Match(l, f) then
                    out[#out + 1] = { id = l.id, name = l.n, slot = l.s, p = l.p, inst = i.n, boss = b.n }
                    if #out >= 50 then return out end
                end
            end
        end
    end
    return out
end
-- next slot name after cur among the slots present in the data (nil = all)
function J.NextSlot(insts, cur)
    local seen, list = {}, {}
    for _, i in ipairs(insts) do for _, b in ipairs(i.b or {}) do for _, l in ipairs(b.l or {}) do
        if l.s and not seen[l.s] then seen[l.s] = true; list[#list + 1] = l.s end
    end end end
    table.sort(list)
    if not cur then return list[1] end
    for k, s in ipairs(list) do if s == cur then return list[k + 1] end end
end

---------------------------------------------------------------- clicks: shift = link to chat, ctrl = dressing room, else star
-- the client through Compat.lua (Forever's C_* APIs where the classic globals are gone); a test's own api table keeps the classic names
local function cp(name, api, classic, ...)
    local CP = ns.Compat
    if (api == nil or api == _G) and CP and CP[name] then return CP[name](...) end
    return call((api or _G)[classic], ...)
end
function J.Link(id)
    local name, link = cp("ItemInfo", nil, "GetItemInfo", id)
    return type(link) == "string" and link or ("item:" .. id), name
end
function J.Click(id, shift, ctrl)
    local link = J.Link(id)
    if shift then
        if not call(_G.ChatEdit_InsertLink, link) and link:find("^item:") then call(_G.ChatEdit_InsertLink, "|Hitem:" .. id .. "|h[item " .. id .. "]|h") end
        return "link"
    elseif ctrl then call(_G.DressUpItemLink, link); return "dress" end
    J.ToggleFav(id)
    return "fav"
end

---------------------------------------------------------------- "Before you go" rows for one instance
local function attuneRow(inst)
    local a = J.AttuneFor(inst)
    if not a then return nil end
    local done = 0
    for _, x in ipairs(a.steps) do if x.status == "done" then done = done + 1 end end
    local of = #a.steps
    if a.done then done = of end
    return { k = "prep", ind = 1, chip = "attune", name = "Attunement: " .. a.name, sub = a.done and "attuned" or "show steps", val = done .. "/" .. of,
        frac = of > 0 and done / of or 0, done = a.done or nil, attune = a }
end
-- rows: level band, attunement, entrance waypoint (inst.ent = { map, x, y } when the data has it)
-- owner 2026-12-08: "before you go ?? before i go what?": the heading names the dungeon and says it is a checklist, each row says what it checks
function J.Prep(inst, level)
    local rows = { { k = "sec", name = "Checklist before you enter " .. tostring(inst.n or "the dungeon") } }
    local band = J.LevelBand(level, inst.lv)
    if band then
        local txt = { low = "you are too low", ok = "your level fits", grey = "too easy (grey loot and xp)" }
        rows[#rows + 1] = { k = "prep", ind = 1, chip = "level", name = "Recommended level " .. inst.lv, sub = "you are level " .. level, val = txt[band], band = band, done = band == "ok" or nil,
            tip = { "Recommended level", "Mobs inside are level " .. inst.lv .. ". Below it you miss and die a lot; above it the loot and xp are grey." } }
    end
    local a = attuneRow(inst)
    if a then rows[#rows + 1] = a end
    -- dungeon quests to pick up outside first (they are listed under Quests below)
    local todo, n = 0, 0
    for _, q in ipairs(J.Quests(inst)) do n = n + 1; if J.QuestStatus(q.id) == "todo" then todo = todo + 1 end end
    if n > 0 then
        rows[#rows + 1] = { k = "prep", ind = 1, chip = "quests", name = "Pick up the dungeon quests first", sub = todo > 0 and (todo .. " of " .. n .. " not in your log yet, see the quest list below") or "all in your log or done",
            val = todo > 0 and (todo .. " to get") or "ready", done = todo == 0 or nil }
    end
    local e = J.Entrance(inst)
    if e and ns.Way and ns.Way.Set then
        rows[#rows + 1] = { k = "prep", ind = 1, chip = "way", name = "Waypoint to the entrance", sub = "click", fn = function() ns.Way.Set({ e }) end }
    end
    return rows
end

-- quest rows for one instance: status, where to pick up, prerequisites (q.pre = list of quest ids)
function J.QuestRows(inst)
    local rows, byId = {}, {}
    for _, q in ipairs(inst.q or {}) do byId[q.id] = q end
    for _, q in ipairs(inst.q or {}) do
        local st = J.QuestStatus(q.id)
        local tip = { q.n, q.o, q.z and ("Zone: " .. q.z) or nil }
        local req = type(q.pre) == "table" and q.pre or {}
        if #req > 0 then
            local parts = {}
            for _, r in ipairs(req) do parts[#parts + 1] = (byId[r] and byId[r].n or ("quest " .. tostring(r))) .. " (" .. (J.QuestStatus(r) == "done" and "done" or "not done") .. ")" end
            tip[#tip + 1] = "Needs first: " .. table.concat(parts, ", ")
        end
        rows[#rows + 1] = { k = "quest", ind = 1, name = "Quest: " .. q.n, sub = "Pick up: " .. (q.npc or "?") .. (q.z and (", " .. q.z) or ""),
            val = st == "done" and "done" or st == "log" and "in log" or (q.lv and ("lvl " .. q.lv) or "to do"), done = st == "done" or nil, qstatus = st, tip = tip }
    end
    return rows
end
---------------------------------------------------------------- journal cards (the Dungeons & Raids grid, owner 2026-12-08). Pure models;
-- JournalView.lua draws them. `api` is _G in the game, a fake table in the tests. Every client call under pcall.
local function rlo(r) return tonumber(tostring(r or ""):match("^(%d+)")) or 0 end
local function rhi(r) return tonumber(tostring(r or ""):match("(%d+)%s*$")) or rlo(r) end
J.Lo, J.Hi = rlo, rhi
-- "The Deadmines" / "Deadmines" / "Dire Maul: East" -> keys tried in order
local function keys(name)
    local n = lc(name):gsub("^the ", "")
    local base = n:match("^(.-):") or n:match("^(.-) %- ")
    return base and { n, base } or { n }
end
J.NameKeys = keys
local function find(idx, name) for _, k in ipairs(keys(name)) do if idx[k] then return idx[k] end end end

-- done/total of an instance's quests
-- class quests (q.cls = class tokens, guild data): hidden for other classes unless the "other classes" toggle is on (GD.state.jf.allClasses)
function J.PlayerClass() local okc, _, c = pcall(_G.UnitClass, "player"); return okc and type(c) == "string" and c or nil end
function J.ForPlayer(q, cls)
    if type(q) ~= "table" or type(q.cls) ~= "table" or #q.cls == 0 then return true end
    cls = cls or J.PlayerClass()
    if not cls then return true end
    for _, c in ipairs(q.cls) do if c == cls then return true end end
    return false
end
function J.QuestVisible(q)
    local GD = ns.GD
    local jf = GD and GD.state and GD.state.jf
    return (type(jf) == "table" and jf.allClasses) or J.ForPlayer(q)
end
-- "Paladin only" (nil for quests anyone can take)
function J.ClassTag(q)
    if type(q) ~= "table" or type(q.cls) ~= "table" or #q.cls == 0 then return nil end
    local t = {}
    for _, c in ipairs(q.cls) do t[#t + 1] = c:sub(1, 1) .. c:sub(2):lower() end
    return table.concat(t, "/") .. " only"
end
-- the quests this character can take (all of them with the toggle on)
function J.Quests(inst)
    local out = {}
    for _, q in ipairs(inst.q or {}) do if J.QuestVisible(q) then out[#out + 1] = q end end
    return out
end
-- a quest by id: the instance's own quests, else a step of one of their chains (q.ch carries the step's detail); nil when unknown
function J.QuestById(inst, id)
    for _, q in ipairs(inst and inst.q or {}) do if q.id == id then return q end end
    for _, q in ipairs(inst and inst.q or {}) do for _, x in ipairs(type(q.ch) == "table" and q.ch or {}) do if x.id == id then return x end end end
end
-- a quest's name: the prerequisite names (q.pn), our data, the client, else "quest <id>"
function J.QuestName(inst, id, q, i)
    local pn = type(q) == "table" and type(q.pn) == "table" and q.pn[i]
    if type(pn) == "string" and pn ~= "" then return pn end
    local x = J.QuestById(inst, id)
    if x and x.n then return x.n end
    local C = _G.C_QuestLog
    local okc, t = pcall(C and C.GetTitleForQuestID or _G.QuestUtils_GetQuestName, id)
    if okc and type(t) == "string" and t ~= "" then return t end
    return "quest " .. tostring(id)
end
function J.QuestCount(inst)
    local n, d = 0, 0
    for _, q in ipairs(J.Quests(inst)) do n = n + 1; if J.QuestStatus(q.id) == "done" then d = d + 1 end end
    return d, n
end

-- encounter journal index (if the client has the API): name key -> { id, img, map, raid }; nil when there is no EJ
local ejCache
function J.EJIndex(api)
    api = api or _G
    if api == _G and ejCache ~= nil then return ejCache or nil end
    local get = api.EJ_GetInstanceByIndex
    local idx
    if type(get) == "function" then
        idx = {}
        local cur = call(api.EJ_GetCurrentTier)
        local tiers = tonumber((call(api.EJ_GetNumTiers))) or 1
        for t = 1, math.max(1, math.min(tiers, 20)) do
            call(api.EJ_SelectTier, t)
            for _, raid in ipairs({ false, true }) do
                for i = 1, 100 do
                    local id, name, _, bg, btn, lore, _, mapId = call(get, i, raid)
                    if not id then break end
                    local e = { id = id, img = lore or btn or bg, map = mapId, raid = raid }
                    for _, k in ipairs(keys(name)) do idx[k] = idx[k] or e end
                end
            end
        end
        if cur then call(api.EJ_SelectTier, cur) end
        if not next(idx) then idx = nil end
    end
    if api == _G then ejCache = idx or false end
    return idx
end
-- boss list from the EJ for one instance: { { name, icon (file), display (creature display id) } } or nil
function J.EJBosses(name, api)
    api = api or _G
    local e = find(J.EJIndex(api) or {}, name)
    if not e or type(api.EJ_GetEncounterInfoByIndex) ~= "function" then return nil end
    call(api.EJ_SelectInstance, e.id)
    local out = {}
    for i = 1, 40 do
        local bname, _, eid = call(api.EJ_GetEncounterInfoByIndex, i, e.id)
        if not bname then break end
        local _, _, _, display, icon = call(api.EJ_GetCreatureInfo, 1, eid)
        out[#out + 1] = { name = bname, icon = icon, display = display }
    end
    return #out > 0 and out or nil
end
-- LFG dungeon index: name key -> { tex = background path, players, lo, hi }; scanned once
local lfgCache
function J.LFGIndex(api)
    api = api or _G
    if api == _G and lfgCache ~= nil then return lfgCache or nil end
    local f, idx = api.GetLFGDungeonInfo, nil
    if type(f) == "function" then
        idx = {}
        for id = 1, 3000 do
            local name, _, _, mn, mx, _, _, _, _, _, tex, _, players = call(f, id)
            if type(name) == "string" and name ~= "" then
                local e = { tex = type(tex) == "string" and tex ~= "" and ("Interface\\LFGFrame\\UI-LFG-BACKGROUND-" .. tex) or nil, players = tonumber(players), lo = mn, hi = mx }
                for _, k in ipairs(keys(name)) do idx[k] = idx[k] or e end
            end
        end
        if not next(idx) then idx = nil end
    end
    if api == _G then lfgCache = idx or false end
    return idx
end
-- loading screens that exist in Classic-era clients. ponytail: best-effort names, a missing file draws nothing and the gradient shows
J.LOADING = {
    ["molten core"] = "LoadScreenMoltenCore", ["blackwing lair"] = "LoadScreenBlackwingLair", ["onyxia's lair"] = "LoadScreenOnyxiasLair",
    ["zul'gurub"] = "LoadScreenZulGurub", ["ahn'qiraj"] = "LoadScreenAhnQiraj", ["naxxramas"] = "LoadScreenNaxxramas",
    ["blackrock depths"] = "LoadScreenBlackrockDepths", ["blackrock spire"] = "LoadScreenBlackrockSpire", ["upper blackrock spire"] = "LoadScreenBlackrockSpire",
    ["lower blackrock spire"] = "LoadScreenBlackrockSpire", ["warsong gulch"] = "LoadScreenWarsongGulch", ["arathi basin"] = "LoadScreenArathiBasin",
    ["alterac valley"] = "LoadScreenPvPBattleground",
}
-- card art: texture (file id or path) and where it came from ("ej" | "lfg" | "loading"), or nil = draw the themed gradient
-- order: the game's own loading screen file id (JournalArt.lua, from the client's Map/LoadingScreens tables), the encounter journal,
-- the LFG background, the best-effort path table. Third return: the image's aspect (width / height) for the card's crop.
-- art = { LOADSCREEN = {...} } (default ns.JournalArt; tests pass their own)
function J.Art(name, api, art)
    api = api or _G
    art = art or ns.JournalArt or {}
    local f = find(art.LOADSCREEN or {}, name)
    if f then if type(f) == "table" then return f[1], "screen", 16 / 9 end return f, "screen", 4 / 3 end
    -- owner 2026-12-09: Forever's new raids have no loading screen in the client. When the player has ForeverDungeonJournal installed and
    -- loaded, show its card picture by path at runtime; nothing of it is copied into TorporSim (without it: the next sources / gradient)
    local o = find(art.OTHER_ADDON or {}, name)
    if o then
        local C = api.C_AddOns
        local loaded = (type(C) == "table" and C.IsAddOnLoaded) or api.IsAddOnLoaded
        local ok, on = pcall(loaded or function() return false end, o.addon)
        if ok and on then return "Interface\\AddOns\\" .. o.addon .. "\\" .. o.file, "addon", o.aspect or 3 end
    end
    local e = find(J.EJIndex(api) or {}, name)
    if e and e.img and e.img ~= 0 then return e.img, "ej", 2 end
    local l = find(J.LFGIndex(api) or {}, name)
    if l and l.tex then return l.tex, "lfg", 2 end
    local ls = find(J.LOADING, name)
    if ls then return "Interface\\Glues\\LoadingScreens\\" .. ls, "loading", 4 / 3 end
    return nil
end
-- tex coords showing the middle band of an image of aspect `img` in a box of aspect `box` (both width / height)
function J.Crop(img, box)
    if not (img and box and box > 0) then return 0, 1, 0, 1 end
    if box >= img then local f = img / box; return 0, 1, (1 - f) / 2, (1 + f) / 2 end
    local f = box / img
    return (1 - f) / 2, (1 + f) / 2, 0, 1
end
function J.RaidSize(name, art) return find((art or ns.JournalArt or {}).RAID_SIZE or {}, name) or (J.ForeverRaid(name) or {}).size end
-- creature display id of a boss (portrait), nil for Forever's own bosses
function J.BossDisplay(name, art) local t = (art or ns.JournalArt or {}).BOSS_DISPLAY; return t and t[lc(name)] end
-- the entrance as a waypoint { map = uiMapID, x, y (percent), zone, text }: inst.ent = { c = continent, x = world x, y = world y } (guild data,
-- OpenMap's entrance table) through C_Map.GetMapPosFromWorldPos, or the old { uiMapID, x, y } form; nil when there is none
function J.Entrance(inst, api)
    api = api or _G
    local e = inst and inst.ent
    if type(e) ~= "table" then return nil end
    if e[1] and e[2] and e[3] then return { map = e[1], x = e[2], y = e[3], text = inst.n .. " entrance" } end
    local C, V = api.C_Map, api.CreateVector2D
    if not (e.c and e.x and e.y and C and type(V) == "function") then return nil end
    local okv0, vec = pcall(V, e.x, e.y)
    if not okv0 then return nil end
    local map, pos = call(C.GetMapPosFromWorldPos, e.c, vec)
    if not (map and type(pos) == "table") then return nil end
    local px, py = pos.x, pos.y
    if type(pos.GetXY) == "function" then px, py = pos:GetXY() end
    if not (px and py) then return nil end
    -- GetMapPosFromWorldPos answers on the continent map; the arrow and the pin want the zone (Westfall, not Eastern Kingdoms):
    -- find the zone under that point and project the world position onto it
    local sub = call(C.GetMapInfoAtPosition, map, px, py)
    if type(sub) == "table" and sub.mapID and sub.mapID ~= map then
        local zmap, zpos = call(C.GetMapPosFromWorldPos, e.c, vec, sub.mapID)
        local zx, zy
        if type(zpos) == "table" then zx, zy = zpos.x, zpos.y; if type(zpos.GetXY) == "function" then zx, zy = zpos:GetXY() end end
        if zx and zy and zx >= 0 and zx <= 1 and zy >= 0 and zy <= 1 then map, px, py = zmap or sub.mapID, zx, zy end
    end
    local info = call(C.GetMapInfo, map)
    return { map = map, x = px * 100, y = py * 100, zone = type(info) == "table" and info.name or nil, text = inst.n .. " entrance" }
end
-- a quest's start / turn-in point { name, zone, x, y } (guild data q.s / q.t from QuestieDB) as a waypoint, nil without coordinates
-- QuestieDB writes -1 for an NPC without a world spawn: no point then
local unmapped = {}
function J.HasCoords(p) return type(p) == "table" and tonumber(p[3]) and tonumber(p[4]) and p[3] >= 0 and p[4] >= 0 or false end
function J.QuestPoint(p, label)
    if not (J.HasCoords(p) and p[2]) then return nil end
    local W = ns.Way
    local map = W and W.MapByName and W.MapByName(p[2])
    if not map then
        if not unmapped[p[2]] and ns.Diagnostics and ns.Diagnostics.Record then unmapped[p[2]] = true; pcall(ns.Diagnostics.Record, "TorporSim journal: no uiMapID for zone " .. tostring(p[2])) end
        return nil
    end
    return { map = map, x = p[3], y = p[4], zone = p[2], text = label or p[1] }
end
-- where Track points the arrow: the first quest you still have to pick up (with a start point), else the entrance; nil = no location data
function J.TrackTarget(inst)
    for _, q in ipairs(J.Quests(inst)) do
        if J.QuestStatus(q.id) == "todo" then local pt = J.QuestPoint(q.s, q.n .. ": " .. tostring(type(q.s) == "table" and q.s[1] or "")); if pt then return pt, q end end
    end
    return J.Entrance(inst)
end
-- dungeon map: uiMapID (EJ's dungeon area map, else a C_Map map of type Dungeon with that name) -> { tiles = {files}, cols, rows, w, h } or nil
local mapCache = {}
function J.MapArt(name, api)
    api = api or _G
    local C = api.C_Map
    if not (C and type(C.GetMapArtLayerTextures) == "function") then return nil end
    local e = find(J.EJIndex(api) or {}, name)
    local id = e and tonumber(e.map) and e.map > 0 and e.map or nil
    if not id and type(C.GetMapInfo) == "function" then
        local k = lc(name)
        if mapCache[k] == nil then
            mapCache[k] = false
            for m = 1, 3000 do
                local i = call(C.GetMapInfo, m)
                if type(i) == "table" and lc(i.name) == k and (i.mapType == 4 or i.mapType == 5) then mapCache[k] = m; break end
            end
        end
        id = mapCache[k] or nil
    end
    return J.MapTiles(id, api)
end
-- art tiles of one uiMapID (C_Map): { map, tiles = {files}, cols, rows, w, h, tw, th } or nil
function J.MapTiles(id, api)
    api = api or _G
    local C = api.C_Map
    if not (id and C and type(C.GetMapArtLayerTextures) == "function") then return nil end
    local layers = call(C.GetMapArtLayers, id)
    local L1 = type(layers) == "table" and layers[1]
    local tiles = call(C.GetMapArtLayerTextures, id, 1)
    if not (L1 and type(tiles) == "table" and #tiles > 0) then return nil end
    local cols = math.max(1, math.ceil((L1.layerWidth or 1002) / (L1.tileWidth or 256)))
    return { map = id, tiles = tiles, cols = cols, rows = math.ceil(#tiles / cols), w = L1.layerWidth or 1002, h = L1.layerHeight or 668, tw = L1.tileWidth or 256, th = L1.tileHeight or 256 }
end

-- wanted drops of the imported plan per instance, from Panels.DropModel (no EP recomputed): name key -> { have, total, gain, items = {[id] = it},
-- bosses = {[boss key] = { have, total }} }. Instance wings ("Scarlet Monastery: Armory") take the plan's "Scarlet Monastery" items of their own bosses.
function J.WantedFor(inst, m, delta)
    if type(m) ~= "table" then return nil end
    local exact, base
    for _, z in ipairs(m.instances or {}) do
        local k = lc(z.name):gsub("^the ", "")
        local ks = keys(inst.n)
        if k == ks[1] then exact = z elseif ks[2] and k == ks[2] then base = z end
    end
    local z = exact or base
    if not z then return nil end
    local mine = {}
    for _, b in ipairs(inst.b or {}) do mine[lc(b.n or b)] = true; for _, l in ipairs(b.l or {}) do mine[l.id] = true end end
    local w = { have = 0, total = 0, gain = 0, items = {}, bosses = {}, name = z.name }
    for _, b in ipairs(z.bosses or {}) do
        local bk = lc(b.name)
        for _, it in ipairs(b.items or {}) do
            if exact or mine[bk] or mine[it.id] then
                if not w.items[it.id] then
                    w.items[it.id] = it; w.total = w.total + 1
                    if it.owned then w.have = w.have + 1
                    else local g = delta and delta(it.id); if type(g) == "number" and g > 0 then w.gain = w.gain + g end end
                end
                local bb = w.bosses[bk] or { have = 0, total = 0, items = {} }
                w.bosses[bk] = bb
                if not bb.items[it.id] then bb.items[it.id] = it; bb.total = bb.total + 1; if it.owned then bb.have = bb.have + 1 end end
            end
        end
    end
    return w.total > 0 and w or nil
end

-- battlegrounds: the client's list when it has one, else the three WoW: Forever runs (Call to Arms weekends name them)
-- WoW: Forever's four (brackets and sizes from Blizzard's overview); the client's own list wins when it has one, these fill size / level / reps
J.BGS = { { n = "Warsong Gulch", size = "10v10", lv = "10-60", rep = { "Silverwing Sentinels", "Warsong Outriders" } },
    { n = "Arathi Basin", size = "15v15", lv = "20-60", rep = { "The League of Arathor", "The Defilers" } },
    { n = "Alterac Valley", size = "40v40", lv = "51-60", rep = { "Stormpike Guard", "Frostwolf Clan" } },
    { n = "Darkspear Islands", size = "15v15", lv = "30-60", rep = { "Theramore Expeditionary Force", "Darkspear Raiders" } } }
function J.Battlegrounds(api)
    api = api or _G
    local known = {}
    for _, b in ipairs(J.BGS) do known[lc(b.n)] = b end
    local out = {}
    local n = tonumber((cp("NumBattlegrounds", api, "GetNumBattlegroundTypes"))) or 0
    for i = 1, math.min(n, 20) do
        local name, _, _, _, _, _, _, maxP = cp("BattlegroundInfo", api, "GetBattlegroundInfo", i)
        if type(name) == "string" and name ~= "" then
            local k = known[lc(name)] or {}
            out[#out + 1] = { n = name, size = k.size or ((tonumber(maxP) and maxP > 0) and (maxP .. "v" .. maxP)) or nil, lv = k.lv, rep = k.rep, bg = true }
        end
    end
    -- the client lists only what it can queue right now (by level): Forever's others still show, after the client's
    local seen = {}
    for _, b in ipairs(out) do seen[lc(b.n)] = true end
    for _, b in ipairs(J.BGS) do if not seen[lc(b.n)] then out[#out + 1] = { n = b.n, size = b.size, lv = b.lv, rep = b.rep, bg = true } end end
    return out
end
-- honor rank: { r (1..14, 0 = none), rank (name), hk, prog?, points?, max?, season? } or nil when the client tells nothing.
-- Through Compat.PvPRank (classic UnitPVPRank, else Forever's UnitHonor / UnitHonorMax as rank points); api = a test's classic fake
function J.Honor(api)
    local pr
    if (api == nil or api == _G) and ns.Compat and ns.Compat.PvPRank then pr = ns.Compat.PvPRank()
    else
        local no = call((api or _G).UnitPVPRank, "player") -- UnitPVPRank: 0 = none, 5 = rank 1 (ranks 1-4 of the old table are the dishonoured ones)
        if type(no) == "number" then
            local A = api or _G
            local name = no > 0 and call(A.GetPVPRankInfo, no) or nil
            pr = { r = no >= 5 and no - 4 or 0, name = type(name) == "string" and name or nil, prog = tonumber((call(A.GetPVPRankProgress))) }
        end
    end
    if not pr then return nil end
    api = api or _G
    local hk = call(api.GetPVPLifetimeStats)
    local P = api.C_PvP
    local season = P and (tonumber((call(P.GetActiveSeason))) or tonumber((call(P.GetUIDisplaySeason))))
    return { no = pr.r, r = pr.r, rank = pr.name or (pr.r > 0 and ("Rank " .. pr.r) or "none yet (Civilian)"), hk = tonumber(hk),
        prog = pr.prog, points = pr.points, max = pr.max, season = season and season > 0 and season or nil }
end

-- PvP rewards (guild data d.pvp, tools/build-pvp-pack.mjs; vendor costs from the merchant cache TorporSimDB.pvpShop)
J.STANDING = ns.Rep.STANDING -- Rep.lua (shared with Chars and the Reputation page)
J.RANKS = {
    A = { "Private", "Corporal", "Sergeant", "Master Sergeant", "Sergeant Major", "Knight", "Knight-Lieutenant", "Knight-Captain", "Knight-Champion",
        "Lieutenant Commander", "Commander", "Marshal", "Field Marshal", "Grand Marshal" },
    H = { "Scout", "Grunt", "Sergeant", "Senior Sergeant", "First Sergeant", "Stone Guard", "Blood Guard", "Legionnaire", "Centurion", "Champion",
        "Lieutenant General", "General", "Warlord", "High Warlord" },
}
-- your standing with a faction: { name, st (game standing id, 5 = Friendly .. 8 = Exalted), label, cur, max (within the standing) } or nil
function J.Rep(name, api) return ns.Rep.Standing(name, api) end
-- a battleground's reputation rewards for a side, grouped by standing: { faction, groups = { { st, label, met, items } } } or nil.
-- item.st is the pack's 4 Friendly .. 7 Exalted; the game's standing id is one higher (5 Friendly .. 8 Exalted)
function J.RepRewards(d, bg, side, rep)
    local r = type(d) == "table" and type(d.pvp) == "table" and d.pvp.rep and d.pvp.rep[bg]
    local v = r and r[side or "A"]
    if not v then return nil end
    local list, have = {}, {}
    for _, it in ipairs(v.i or {}) do list[#list + 1] = it; have[it.id] = true end
    -- what the game showed at a quartermaster ("Requires <faction> - <standing>" on the vendor tooltip) fills what our data lacks
    local shop = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.pvpShop) == "table" and _G.TorporSimDB.pvpShop or {}
    for id, e in pairs(shop) do
        if type(e) == "table" and e.fac and lc(e.fac) == lc(v.f or "") and e.st and not have[id] then list[#list + 1] = { id = id, n = e.n, st = e.st } end
    end
    return { faction = v.f, groups = ns.Rep.Group(list, rep) }
end
-- rank gear for a side by required rank, then Forever's Premier season gear: { { key, label, reached, items, note? } }
function J.RankGear(d, side, myRank)
    local p = type(d) == "table" and type(d.pvp) == "table" and d.pvp
    if not p then return {} end
    side = side or "A"
    local out, by = {}, {}
    for _, it in ipairs(p.rank or {}) do
        if not it.side or it.side == side then
            local r = tonumber(it.r) or 0
            if not by[r] then
                by[r] = { key = "r" .. r, r = r, label = string.format("Rank %d: %s", r, J.RANKS[side][r] or "?"), reached = (myRank or 0) >= r, items = {} }
                out[#out + 1] = by[r]
            end
            table.insert(by[r].items, it)
        end
    end
    table.sort(out, function(a, b) return a.r < b.r end)
    local rare = { key = "season", label = "Forever Season gear: no rank needed", reached = true, items = {} }
    local epic = { key = "seasonEpic", label = "Forever Season epics: upgrade with an Emboldened Seal (the seal needs the rank in the item's name)", items = {} }
    for _, it in ipairs(p.season or {}) do
        if not it.side or it.side == side then
            local e = (tonumber(it.q) or 0) >= 4
            table.insert(e and epic.items or rare.items, it)
            if e and it.nr then it.reached = (myRank or 0) >= it.nr end
        end
    end
    table.sort(epic.items, function(a, b) return (a.nr or 0) < (b.nr or 0) end)
    if #rare.items > 0 then table.insert(out, 1, rare) end
    if #epic.items > 0 then out[#out + 1] = epic end
    return out
end
-- PvP gear by class (owner 2026-12-09: "sort it by class"): groups = { { key, label, items, ... } } (RankGear / RepRewards groups) ->
-- sections { { key, label, open, subs = { { label, items, met/reached } } } }: your class first (open), then Everyone (no class limit:
-- rings, cloaks, weapons; your armour type first), then "Other classes (N)" holding one section per class (closed)
J.ARMOR_OF = { WARRIOR = "Plate", PALADIN = "Plate", HUNTER = "Mail", SHAMAN = "Mail", ROGUE = "Leather", DRUID = "Leather", PRIEST = "Cloth", MAGE = "Cloth", WARLOCK = "Cloth" }
J.CLASS_NAME = { WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", SHAMAN = "Shaman", ROGUE = "Rogue", DRUID = "Druid", PRIEST = "Priest", MAGE = "Mage", WARLOCK = "Warlock" }
local CLASS_ORDER = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
function J.ByClass(groups, myClass)
    myClass = myClass or "WARRIOR"
    local myArm = J.ARMOR_OF[myClass]
    local function armRank(it) if not it.arm then return 1 end if it.arm == myArm then return 0 end return 2 end
    local secs, by = {}, {}
    local function sec(key, label)
        if not by[key] then by[key] = { key = key, label = label, subs = {}, n = 0, idx = {} }; secs[#secs + 1] = by[key] end
        return by[key]
    end
    for _, g in ipairs(groups) do
        for _, it in ipairs(g.items or {}) do
            local keys = {}
            if type(it.cls) == "table" and #it.cls > 0 then for _, c in ipairs(it.cls) do keys[#keys + 1] = c end else keys[1] = "ALL" end
            for _, k in ipairs(keys) do
                local sc = sec(k, k == "ALL" and "Everyone" or (J.CLASS_NAME[k] or k))
                local sub = sc.idx[g.key or g.label]
                if not sub then sub = { key = g.key, label = g.label, met = g.met, reached = g.reached, r = g.r, st = g.st, items = {} }; sc.idx[g.key or g.label] = sub; sc.subs[#sc.subs + 1] = sub end
                sub.items[#sub.items + 1] = it; sc.n = sc.n + 1
            end
        end
    end
    for _, sc in ipairs(secs) do
        for _, sub in ipairs(sc.subs) do
            local pos = {}
            for i, it in ipairs(sub.items) do pos[it] = i end
            table.sort(sub.items, function(a, b) local x, y = armRank(a), armRank(b); if x ~= y then return x < y end return pos[a] < pos[b] end)
        end
    end
    local out, others = {}, {}
    if by[myClass] then by[myClass].open = true; out[#out + 1] = by[myClass] end
    if by.ALL then by.ALL.open = true; out[#out + 1] = by.ALL end
    for _, c in ipairs(CLASS_ORDER) do if c ~= myClass and by[c] then others[#others + 1] = by[c] end end
    if #others > 0 then
        local n = 0
        for _, o in ipairs(others) do n = n + o.n end
        out[#out + 1] = { key = "others", label = string.format("Other classes (%d)", n), others = others, n = n }
    end
    return out
end
-- the same item twice (a plan that lists two level versions of one reward, e.g. Forest Stalker's Bracers 19590 lv60 and 19589 lv50):
-- one row per id, then one per name: the version you can wear now (highest required level <= yours), else the lowest
function J.DedupeVariants(items, level, reqLevel)
    local byId, list = {}, {}
    for _, it in ipairs(items or {}) do if not byId[it.id] then byId[it.id] = true; list[#list + 1] = it end end
    local best, order = {}, {}
    for _, it in ipairs(list) do
        local key = (it.n or (reqLevel and select(2, reqLevel(it.id))) or ("#" .. it.id))
        local lv = reqLevel and tonumber((reqLevel(it.id))) or 0
        local b = best[key]
        if not b then best[key] = { it = it, lv = lv }; order[#order + 1] = key
        else
            local fitsNew, fitsOld = lv <= level, b.lv <= level
            if (fitsNew and (not fitsOld or lv > b.lv)) or (not fitsNew and not fitsOld and lv < b.lv) then best[key] = { it = it, lv = lv } end
        end
    end
    local out = {}
    for _, k in ipairs(order) do out[#out + 1] = best[k].it end
    return out
end
-- vendor cost of an item as last seen at a merchant ("1200 Honor, 2 Arathi Basin Mark of Honor", "4g 41s"), else nil
local function money(c) return ns.Theme.Coin(c) end -- the coin colours (Theme.Coin)
J.Money = money
function J.ShopCost(id)
    local db = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.pvpShop
    local e = type(db) == "table" and db[tonumber(id)]
    if type(e) ~= "table" then return nil end
    local parts = {}
    if (tonumber(e.price) or 0) > 0 then parts[#parts + 1] = money(e.price) end
    for _, c in ipairs(e.cost or {}) do parts[#parts + 1] = tostring(c[2]) .. " " .. tostring(c[1]) end
    return #parts > 0 and table.concat(parts, ", ") or "free", e.npc
end
-- the reputation a vendor item needs, from its tooltip ("Requires Silverwing Sentinels - Honored") -> faction, standing (4 Friendly .. 7 Exalted)
local ST_BY_NAME = { friendly = 4, honored = 5, revered = 6, exalted = 7 }
function J.MerchantNeeds(api, i)
    local TI = api.C_TooltipInfo
    local okc, data = pcall(function() return TI and TI.GetMerchantItem and TI.GetMerchantItem(i) end)
    for _, l in ipairs(okc and type(data) == "table" and data.lines or {}) do
        local f, w = tostring(l.leftText or ""):match("^Requires (.+) %- (%a+)$")
        if f and ST_BY_NAME[lc(w)] then return f, ST_BY_NAME[lc(w)] end
    end
end
-- MERCHANT_SHOW: remember what a PvP vendor sells and for what (honor, marks, gold) -> number of items stored (0 = not a PvP vendor).
-- A vendor counts as PvP when an item costs honor or marks, or when our PvP lists have one of its items.
function J.ReadMerchant(api, d)
    api = api or _G
    local n = tonumber((call(api.GetMerchantNumItems))) or 0
    if n == 0 then return 0 end
    local known = {}
    local p = type(d) == "table" and d.pvp
    if type(p) == "table" then
        for _, l in ipairs({ p.rank or {}, p.season or {} }) do for _, it in ipairs(l) do known[it.id] = true end end
        for _, r in pairs(p.rep or {}) do for _, s in pairs(r) do for _, it in ipairs(s.i or {}) do known[it.id] = true end end end
    end
    local npc = call(api.UnitName, "npc") or "?"
    local rows, pvp = {}, false
    for i = 1, math.min(n, 300) do
        local id = tonumber((call(api.GetMerchantItemID, i)))
        if not id then local link = call(api.GetMerchantItemLink, i); id = type(link) == "string" and tonumber(link:match("item:(%d+)")) end
        if id then
            local mname, _, price, _, _, _, _, ext = cp("MerchantItemInfo", api, "GetMerchantItemInfo", i)
            local cost = {}
            if ext then
                for k = 1, math.min(tonumber((call(api.GetMerchantItemCostInfo, i))) or 0, 4) do
                    local _, val, link, cname = call(api.GetMerchantItemCostItem, i, k)
                    local nm = cname or (type(link) == "string" and link:match("%[(.-)%]")) or "Honor"
                    cost[#cost + 1] = { nm, tonumber(val) or 0 }
                    if lc(nm):find("honor", 1, true) or lc(nm):find("mark", 1, true) then pvp = true end
                end
            end
            if known[id] then pvp = true end
            local fac, st = J.MerchantNeeds(api, i)
            if fac then pvp = true end
            rows[#rows + 1] = { id = id, price = tonumber(price) or 0, cost = cost, fac = fac, st = st, n = mname }
        end
    end
    if not pvp then return 0 end
    local db = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    _G.TorporSimDB = db
    db.pvpShop = type(db.pvpShop) == "table" and db.pvpShop or {}
    local t = (_G.time or os.time)()
    for _, r in ipairs(rows) do db.pvpShop[r.id] = { price = r.price, cost = r.cost, npc = npc, t = t, known = known[r.id] or nil, fac = r.fac, st = r.st, n = r.n } end
    return #rows
end
-- "Call to Arms: Arathi Basin" running at t in the game calendar cache (Calendar.lua, TorporSimDB.calendar)
function J.CallToArms(cal, bg, t)
    for _, e in ipairs(type(cal) == "table" and cal or {}) do
        if type(e) == "table" and type(e.title) == "string" and lc(e.title):find("call to arms", 1, true) and lc(e.title):find(lc(bg), 1, true)
            and (tonumber(e.start) or 0) <= t and t < (tonumber(e["end"]) or 0) then return e end
    end
end
-- the next Call to Arms for that battleground starting after t, or nil
function J.CallToArmsNext(cal, bg, t)
    local best
    for _, e in ipairs(type(cal) == "table" and cal or {}) do
        if type(e) == "table" and type(e.title) == "string" and lc(e.title):find("call to arms", 1, true) and lc(e.title):find(lc(bg), 1, true)
            and (tonumber(e.start) or 0) > t and (not best or e.start < best.start) then best = e end
    end
    return best
end
-- the bonus as the event states it ("+50% honor"), never a made-up number: "Call to Arms: bonus honor" otherwise
function J.CtaText(e)
    local pct = type(e) == "table" and (tostring(e.desc or "") .. " " .. tostring(e.title or "")):match("([%+]?%d+%%)")
    return pct and ("Call to Arms " .. (pct:find("^%+") and pct or ("+" .. pct)) .. " honor") or "Call to Arms: bonus honor"
end
-- reputation standing with one of the faction names: "The League of Arathor: Friendly" or nil
function J.Standing(names, api)
    api = api or _G
    if type(names) ~= "table" then return nil end
    local want = {}
    for _, n in ipairs(names) do want[lc(n)] = true end
    local n = tonumber((cp("NumFactions", api, "GetNumFactions"))) or 0
    for i = 1, math.min(n, 300) do
        local name, _, st = cp("FactionInfo", api, "GetFactionInfo", i)
        if name and want[lc(name)] then
            local label = call(api.GetText, "FACTION_STANDING_LABEL" .. tostring(st)) or _G["FACTION_STANDING_LABEL" .. tostring(st)] or ("standing " .. tostring(st))
            return name .. ": " .. label
        end
    end
end

-- WoW: Forever's raids (Blizzard's raid overview, 2026: Barrow Deeps 10 players / 8 bosses, Hyjal Summit 20 / 13, Onyxia's Lair 40 / 1).
-- The rule data also lists Classic raids Forever does not have; only these show. Boss names: the raids' achievements (Blizzard).
J.FOREVER_RAIDS = {
    { n = "The Barrow Deeps", size = 10, b = { "Chillhowl", "Elder Tangleclaw", "Khalith the Dreadspinner", "Well of Sorrow", "Amethrax", "Del'lynar Songwood",
        "Ravus and Darlissa", "Sonya Darkhallow" } },
    { n = "Hyjal Summit", size = 20, b = { "Bandalar", "Ancient of Decay", "Time-Lost Battalion", "Sylvestris Dusksong", "Old Gloomlurker", "Gharalis the Abyssal",
        "Kathris the Haunted", "Anara Chillwind", "Elder Minderel", "Tracker Stillwind", "Council of Thorns", "Nythus the Dreambound", "The Wild King" } },
    { n = "Onyxia's Lair", size = 40, b = { "Onyxia" } },
}
function J.ForeverRaid(name) local k = keys(name)[1]; for _, r in ipairs(J.FOREVER_RAIDS) do if keys(r.n)[1] == k then return r end end end
-- raids open: Thursday 10 Dec 2026 00:00 CET (9 Dec 23:00 UTC, Blizzard); a calendar event "Raids open ..." (game or guild site) wins
J.RAID_OPEN = 1796857200
function J.RaidOpenAt(cal)
    for _, e in ipairs(type(cal) == "table" and cal or {}) do
        if type(e) == "table" and type(e.title) == "string" and lc(e.title):find("raids open", 1, true) and tonumber(e.start) then return tonumber(e.start) end
    end
    return J.RAID_OPEN
end
-- the attunement of an instance (Attune.lua) for your side: { name, done, step, of, steps = { {id, n, status, next, text, pt} } } or nil
function J.AttuneFor(inst)
    local A = ns.Attune
    if not (A and A.CHAINS) then return nil end
    local side = A.Side and A.Side() or "A"
    for _, c in ipairs(A.CHAINS) do
        if (not A.FOREVER or A.FOREVER[c.id]) and keys(c.name)[1] == keys(inst.n)[1] then
            local all = A.All and A.All()
            local p = all and all[c.id] or { step = 0, of = #c.steps }
            local steps, nextSet = {}, false
            local W = ns.Way and ns.Way.STEPS or {}
            for _, st in ipairs(c.steps) do
                if not st[3] or st[3] == side then
                    local id = type(st[1]) == "table" and st[1][1] or st[1]
                    local status = J.QuestStatus(id)
                    local w = W[id]
                    local e = { id = id, n = st[2], status = status, text = w and w[1] or nil,
                        pt = w and w[2] and { map = w[2][1], x = w[2][2], y = w[2][3], text = st[2] .. ": " .. tostring(w[1]) } or nil }
                    if status ~= "done" and not nextSet then e.next = true; nextSet = true end
                    steps[#steps + 1] = e
                end
            end
            if #steps == 0 and W[c.id] then local w = W[c.id]; steps[1] = { id = c.id, n = c.how or c.name, status = p.done and "done" or "todo", next = not p.done, text = w[1], pt = { map = w[2][1], x = w[2][2], y = w[2][3], text = w[1] } } end
            return { name = c.name, done = p.done, step = p.step or 0, of = p.of or #steps, how = c.how, steps = steps }
        end
    end
end

-- loot that is a recipe: { prof, rec (craft data: n, i = item it makes, req = skill), item = recipe item id } or nil.
-- The guild craft data's recipe items (rec.ri) first, else the name prefix ("Pattern: ...") with the profession guessed from it
local RECIPE_PREFIX = { ["Pattern"] = "Tailoring", ["Plans"] = "Blacksmithing", ["Formula"] = "Enchanting", ["Recipe"] = "Alchemy",
    ["Schematic"] = "Engineering", ["Manual"] = "First Aid", ["Design"] = "Jewelcrafting" }
local recIdx
-- the recipe item's subclass (GetItemInfoInstant classID 9) -> profession
J.RECIPE_SUB = { [1] = "Leatherworking", [2] = "Tailoring", [3] = "Engineering", [4] = "Blacksmithing", [5] = "Cooking", [6] = "Alchemy", [7] = "First Aid", [8] = "Enchanting", [9] = "Fishing" }
local PROFS = { "Leatherworking", "Tailoring", "Engineering", "Blacksmithing", "Cooking", "Alchemy", "First Aid", "Enchanting", "Fishing", "Jewelcrafting" }
-- slot = the journal's loot text ("Recipe, Leatherworking"), the best hint after our craft data
function J.Recipe(id, name, data, slot)
    if not recIdx or data then
        recIdx = {}
        local C = ns.Crafts
        local cd = data or (C and C.Data and C.Data())
        for prof, pd in pairs(type(cd) == "table" and cd.profs or {}) do
            for _, r in ipairs(type(pd) == "table" and pd.recipes or {}) do if r.ri then recIdx[r.ri] = { prof = prof, rec = r, item = r.ri } end end
        end
        if not data and not next(recIdx) then recIdx = nil end -- craft data not loaded yet: look again next time
    end
    local hit = recIdx and recIdx[tonumber(id)]
    if hit then return hit end
    if type(slot) == "string" and slot:find("^Recipe") then
        for _, p in ipairs(PROFS) do if slot:find(p, 1, true) then return { prof = p, item = id } end end
    end
    local f = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
    if type(f) == "function" then
        local okc, _, _, _, _, _, cls, sub = pcall(f, id)
        if okc and cls == 9 and J.RECIPE_SUB[sub] then return { prof = J.RECIPE_SUB[sub], item = id } end
    end
    local pre = type(name) == "string" and name:match("^(%a+):")
    if pre and RECIPE_PREFIX[pre] then
        local prof = RECIPE_PREFIX[pre]
        if pre == "Pattern" and lc(name):find("leather", 1, true) then prof = "Leatherworking" end
        return { prof = prof, item = id }
    end
end
-- "Learned" / "Can learn at skill N" / "Need skill N (you have M)" / "Not your profession"; known, skills from Crafts.Known()
function J.RecipeTag(r, known, skills)
    local sk = type(skills) == "table" and skills[r.prof]
    if not sk then return "Not your profession", "other" end
    local C = ns.Crafts
    if r.rec and C and C.WhoKnows and C.WhoKnows(type(known) == "table" and known[r.prof], r.rec) == "" then return "Learned", "learned" end
    local req = r.rec and tonumber(r.rec.req)
    if not req then return "Your profession", "mine" end
    if (tonumber(sk.skill) or 0) >= req then return "Can learn at skill " .. req, "can" end
    return string.format("Need skill %d (you have %d)", req, tonumber(sk.skill) or 0), "low"
end
-- drop chance of an item: the boss loot's own %, else the guild's observed drops (d.drops) -> pct, sample size
function J.DropPct(l, d)
    if tonumber(l.p) then return tonumber(l.p), l.w end
    local t = type(d) == "table" and type(d.drops) == "table" and d.drops[tonumber(l.id)]
    if type(t) == "table" and t[1] then return tonumber(t[1].p), t[1].w end
end

-- the grid for one selector: "dungeon" | "raid" | "pvp" -> { {head = "Levels 10-19"} | {card} ... }
-- card = { key, name, lv, kind, done, total, complete, bosses, players, wanted = {have,total,gain}, inst }
-- f = { q = search text, wantedOnly, model = DropModel, delta = ns.Delta, raidsExtra = d.ri }
function J.Cards(insts, kind, f)
    f = f or {}
    local q = lc(f.q)
    local list = {}
    local function add(c) if q == "" or lc(c.name):find(q, 1, true) then list[#list + 1] = c end end
    if kind == "pvp" then
        for _, b in ipairs(f.bgs or {}) do add({ key = b.n, name = b.n, lv = b.lv or "", kind = "pvp", size = b.size, bg = b }) end
        if f.honor then add({ key = "honor", name = "Honor & Ranks", lv = "", kind = "pvp", honor = f.honor, pvpWanted = f.pvpWanted }) end
        return list
    end
    local seen = {}
    for _, i in ipairs(insts) do
        local isRaid = i.r and true or false
        if (kind == "raid") == isRaid then
            seen[lc(i.n)] = true
            local d, n = J.QuestCount(i)
            local bosses = #(i.b or {})
            add({ key = i.n, name = i.n, lv = i.lv or "", kind = kind, done = d, total = n, complete = n > 0 and d == n, bosses = bosses,
                wanted = J.WantedFor(i, f.model, f.delta), inst = i })
        end
    end
    if kind == "raid" then -- WoW: Forever's raids only (J.FOREVER_RAIDS); bosses from our data, else the announced list
        local keep = {}
        for _, c in ipairs(list) do if J.ForeverRaid(c.name) then keep[#keep + 1] = c end end
        list = keep
        for _, fr in ipairs(J.FOREVER_RAIDS) do
            if not seen[lc(fr.n)] then
                local r = type(f.raidsExtra) == "table" and f.raidsExtra[fr.n]
                local bl = {}
                for _, b in ipairs(r and r.b or {}) do bl[#bl + 1] = { n = b, l = {} } end
                if #bl == 0 then for _, b in ipairs(fr.b) do bl[#bl + 1] = { n = b, l = {} } end end
                local inst = { n = fr.n, lv = "60", r = 1, b = bl, q = {} }
                add({ key = fr.n, name = fr.n, lv = "60", kind = "raid", done = 0, total = 0, bosses = #bl, players = fr.size, wanted = J.WantedFor(inst, f.model, f.delta), inst = inst })
            end
        end
        for _, c in ipairs(list) do c.players = c.players or (J.ForeverRaid(c.name) or {}).size end
        local order = {}
        for i, fr in ipairs(J.FOREVER_RAIDS) do order[lc(fr.n)] = i end
        table.sort(list, function(a, b) return (order[lc(a.name)] or 99) < (order[lc(b.name)] or 99) end)
        if not f.wantedOnly then return list end
    end
    if f.wantedOnly then
        local keep = {}
        for _, c in ipairs(list) do if c.wanted and c.wanted.have < c.wanted.total then keep[#keep + 1] = c end end
        table.sort(keep, function(a, b) if a.wanted.gain ~= b.wanted.gain then return a.wanted.gain > b.wanted.gain end return a.name < b.name end)
        return keep
    end
    table.sort(list, function(a, b) if rlo(a.lv) ~= rlo(b.lv) then return rlo(a.lv) < rlo(b.lv) end return a.name < b.name end)
    if kind == "raid" then return list end
    local out, cur = {}, nil
    for _, c in ipairs(list) do
        local band = math.min(60, math.floor(rlo(c.lv) / 10) * 10)
        if band ~= cur then cur = band; out[#out + 1] = { head = band >= 60 and "Level 60" or string.format("Levels %d-%d", band, band + 9) } end
        out[#out + 1] = c
    end
    return out
end

---------------------------------------------------------------- the Dungeons / Raids tables (OneForAll's layout as a pattern only)
-- the classic 5-man dungeons (game facts); every other dungeon in the data is one of Forever's new ones (the NEW tag)
J.CLASSIC = {}
for _, n in ipairs({ "ragefire chasm", "wailing caverns", "deadmines", "shadowfang keep", "blackfathom deeps", "stockade", "gnomeregan",
    "razorfen kraul", "scarlet monastery", "razorfen downs", "uldaman", "zul'farrak", "maraudon", "sunken temple", "temple of atal'hakkar",
    "blackrock depths", "lower blackrock spire", "upper blackrock spire", "dire maul", "scholomance", "stratholme" }) do J.CLASSIC[n] = true end
function J.IsNew(name) for _, k in ipairs(keys(name)) do if J.CLASSIC[k] then return false end end return true end

-- dungeon -> its zone in Zones.lua ({ name, faction = "Alliance" | "Horde" | "contested" }), else the guild data's location's last part
local zoneIdx
function J.ZoneOf(inst)
    if not zoneIdx then
        zoneIdx = {}
        for _, z in ipairs(ns.Zones or {}) do
            for _, dn in ipairs(z.dungeons or {}) do for _, k in ipairs(keys(dn:gsub("^Onyxias", "Onyxia's"))) do zoneIdx[k] = zoneIdx[k] or z end end
        end
    end
    local z = find(zoneIdx, inst.n or "")
    if z then return z.name, z.faction end
    local loc = tostring(inst.loc or "")
    return loc:match(",%s*([^,]+)$") or (loc ~= "" and loc or nil), nil
end

-- every key / attunement chain: Attune.lua's Forever chains, then the guild data's keys (OneForAll's Data/DungeonKeys.lua, GPL-3.0-or-later,
-- owner OK 2026-12-09: d.keys = { {item, n, d = {dungeons}, req, sum, s = { {q, n, lv, m, f, o, pk, tn, pt = {map, x, y}} }} }). A key Attune.lua
-- knows without steps (Stratholme, Dire Maul) takes the guild data's steps. -> { {id, name, item, key, how, req, dungeons, steps | ks} }
function J.KeyChains()
    local A, out, byItem = ns.Attune, {}, {}
    for _, c in ipairs(A and A.CHAINS or {}) do
        if not A.FOREVER or A.FOREVER[c.id] then
            local e = { id = c.id, name = c.name, item = c.item, how = c.how, steps = c.steps, dungeons = { c.name }, req = true }
            out[#out + 1] = e
            if c.item then byItem[c.item] = e end
        end
    end
    local GD = ns.GD
    local okd, d = pcall(function() return GD and GD.Data and GD.Data() end)
    local list = okd and type(d) == "table" and type(d.keys) == "table" and d.keys or {}
    local perDungeon = {}
    for _, k in ipairs(list) do -- keys per dungeon (Blackrock Depths has two: those chains go by the key's name)
        local seen = {}
        for _, dn in ipairs(k.d or {}) do local b = keys(dn)[#keys(dn)]; if not seen[b] then seen[b] = true; perDungeon[b] = (perDungeon[b] or 0) + 1 end end
    end
    for _, k in ipairs(list) do
        local e = byItem[k.item]
        if e then
            if #e.steps == 0 and type(k.s) == "table" and #k.s > 0 then e.ks = k.s end
            e.key, e.how = e.key or k.n, e.how or k.sum
            if type(k.d) == "table" and k.d[1] then e.dungeons = k.d end
        elseif type(k.d) == "table" and k.d[1] then
            local base = k.d[1]:match("^(.-):") or k.d[1]
            local one = perDungeon[keys(k.d[1])[#keys(k.d[1])]] == 1
            out[#out + 1] = { id = "k" .. tostring(k.item), name = one and base or (k.n or base), item = k.item, key = k.n, how = k.sum, req = k.req and true or false,
                dungeons = k.d, steps = {}, ks = k.s or {} }
        end
    end
    return out
end
local function chainFor(inst)
    local want = keys(inst.n or "")
    for _, c in ipairs(J.KeyChains()) do
        for _, dn in ipairs(c.dungeons) do
            local k = keys(dn)
            if k[1] == want[1] or (#k == 1 and k[1] == want[#want]) then return c end -- "Stratholme" opens both wings; "Dire Maul: West" not East
        end
    end
end
-- the dungeon key / raid attunement of an instance: true done or carried, false not yet ("?" the client cannot tell), nil none.
-- A key OneForAll marks as optional (Shadowforge, Workshop Key...) shows only when you carry it.
function J.KeyState(inst)
    local A = ns.Attune
    local c = A and chainFor(inst)
    if not c then return nil end
    if c.item and A.HasItem and A.HasItem(c.item) then return true end
    local all = A.All and A.All()
    if all and all[c.id] then return all[c.id].done and true or false end
    if c.ks then local a = J.AttuneChain(c.id); if a and a.complete then return true end end
    if c.req then return false end
end

local SORTS = {
    name = function(r) return r.name end, level = function(r) return rlo(r.lv) end, zone = function(r) return r.zone or "" end,
    terr = function(r) return r.terr or "" end, size = function(r) return r.size or 0 end,
    quests = function(r) return r.total > 0 and r.done / r.total or -1 end,
    key = function(r) return r.key == true and 2 or r.key == false and 1 or 0 end,
    -- the Drop list's numbers (r.ep, DropTable.Rows): first click = most first
    wanted = function(r) return r.ep and -(r.ep.total - r.ep.have) or 1 end, best = function(r) return r.ep and -r.ep.best or 1 end,
    need = function(r) return r.ep and -r.ep.need or 1 end,
}
-- J.Cards output -> table groups { { label, n, rows = { {name, lv, zone, terr, new, key | att, size, done, total, qtext, card} } } }.
-- f = { sort = column ("level"), desc, q = search in name, zone, location and boss names, ep = { [name] = DropTable row } -> r.ep }. Dungeons by level bracket
-- (10-19 .. 50-60), raids by size (10 / 20 / 40 players); empty dungeon brackets are left out.
function J.ListRows(cards, kind, f)
    f = f or {}
    local q = lc(f.q)
    local groups, byKey = {}, {}
    local brackets = kind == "raid" and { 10, 20, 40 } or { 10, 20, 30, 40, 50 }
    for _, b in ipairs(brackets) do
        byKey[b] = { key = b, label = kind == "raid" and (b .. " Players") or (b == 50 and "Levels 50-60" or string.format("Levels %d-%d", b, b + 9)), rows = {} }
        groups[#groups + 1] = byKey[b]
    end
    for _, c in ipairs(cards) do
        local i = c.inst
        if c.name and i then
            local zone, terr = J.ZoneOf(i)
            local hay = lc(c.name .. " " .. (zone or "") .. " " .. (i.loc or ""))
            for _, b in ipairs(i.b or {}) do hay = hay .. " " .. lc(b.n) end
            if q == "" or hay:find(q, 1, true) then
                local r = { name = c.name, lv = c.lv, zone = zone, terr = terr or "contested", done = c.done or 0, total = c.total or 0, card = c, inst = i,
                    ep = f.ep and f.ep[c.name] or nil }
                r.qtext = r.total > 0 and (r.done .. " / " .. r.total) or "-"
                local g
                if kind == "raid" then
                    r.size = tonumber(J.RaidSize(c.name)) or 40
                    r.att = J.KeyState(i)
                    g = byKey[r.size <= 10 and 10 or r.size <= 20 and 20 or 40]
                else
                    r.new = J.IsNew(c.name)
                    r.key = J.KeyState(i)
                    g = byKey[math.max(10, math.min(50, math.floor(rlo(c.lv) / 10) * 10))]
                end
                g.rows[#g.rows + 1] = r
            end
        end
    end
    local by = SORTS[f.sort or "level"] or SORTS.level
    local out = {}
    for _, g in ipairs(groups) do
        table.sort(g.rows, function(a, b)
            local x, y = by(a), by(b)
            if x ~= y then if f.desc then return x > y end return x < y end
            if rlo(a.lv) ~= rlo(b.lv) then return rlo(a.lv) < rlo(b.lv) end
            return a.name < b.name
        end)
        g.n = #g.rows
        if g.n > 0 or (kind == "raid" and q == "") then out[#out + 1] = g end
    end
    return out
end

-- an attunement chain as the Attunements page draws it: { id, name, item, key, how, done (n), of, complete, steps = { {id, n, state =
-- "done" | "log" | "next" | "todo", text, pt, lv, m, pk, tn} } }; the player's side only. "next" = the first step neither done nor in the log.
function J.AttuneChain(id)
    local A = ns.Attune
    if not A then return nil end
    local side = A.Side and A.Side() or "A"
    local W = ns.Way and ns.Way.STEPS or {}
    for _, c in ipairs(J.KeyChains()) do
        if c.id == id then
            local all = A.All and A.All()
            local p = all and all[c.id] or {}
            local has = c.item and A.HasItem and A.HasItem(c.item)
            local complete = (p.done or has) and true or false
            local steps, nextSet, n = {}, false, 0
            local function add(qid, name, extra)
                local state = qid and J.QuestStatus(qid) or "todo"
                if complete then state = "done" end
                if state == "done" then n = n + 1 elseif state == "todo" and not nextSet then state = "next"; nextSet = true end
                local e = extra or {}
                e.id, e.n, e.state = qid or (c.id .. ":" .. (#steps + 1)), name, state
                steps[#steps + 1] = e
            end
            if c.ks then
                for _, x in ipairs(c.ks) do
                    if not x.f or x.f == side then
                        local pt = type(x.pt) == "table" and x.pt[1] and { map = x.pt[1], x = x.pt[2], y = x.pt[3], text = (x.n or "?") .. ": " .. tostring(x.pk or "") } or nil
                        add(x.q, x.n or "?", { text = x.o or x.pk, pt = pt, lv = x.lv, m = x.m, pk = x.pk, tn = x.tn })
                    end
                end
            else
                for _, st in ipairs(c.steps) do
                    if not st[3] or st[3] == side then
                        local qid = type(st[1]) == "table" and st[1][1] or st[1]
                        local w = W[qid]
                        add(qid, st[2], { text = w and w[1] or nil, pt = w and w[2] and { map = w[2][1], x = w[2][2], y = w[2][3], text = st[2] .. ": " .. tostring(w[1]) } or nil })
                    end
                end
            end
            return { id = c.id, name = c.name, item = c.item, key = c.key, how = c.how, done = n, of = #steps, complete = complete, steps = steps }
        end
    end
end

-- the attunement chains of the Attunements page, raids first: { {id, name, raid, done, of, complete} }
function J.AttuneList()
    local raids, rest = {}, {}
    for _, c in ipairs(J.KeyChains()) do
        local a = J.AttuneChain(c.id)
        if a and (#a.steps > 0 or a.how) then
            local raid = J.ForeverRaid(c.name) and true or false
            table.insert(raid and raids or rest, { id = c.id, name = c.name, raid = raid, done = a.done, of = a.of, complete = a.complete })
        end
    end
    for _, c in ipairs(rest) do raids[#raids + 1] = c end
    return raids
end

-- guild members per step of a chain: members = { {name, class, at = { [chain id] = { step = steps done, done, has } }} } (the guild
-- data's roster when it carries attunements; none today) -> { at = { [step index] = { member... } }, has = n, haveNames = {...} }
function J.GuildAtStep(members, id)
    local out = { at = {}, has = 0, haveNames = {} }
    for _, m in ipairs(members or {}) do
        local a = type(m.at) == "table" and m.at[id]
        if type(a) == "table" then
            if a.done or a.has then out.has = out.has + 1; out.haveNames[#out.haveNames + 1] = m.name
            elseif tonumber(a.step) then local i = a.step + 1; out.at[i] = out.at[i] or {}; table.insert(out.at[i], m) end
        end
    end
    return out
end

-- the whole chain a quest belongs to, numbered: { name, steps = { {n, id, status, cur} } } or nil. The guild data's chains (attunements) first,
-- else the journal chain (q.ch), else the prerequisites (q.pre) walked back to the start.
function J.Chain(d, inst, q)
    local qc = type(d) == "table" and type(d.qchain) == "table" and d.qchain[q.id]
    local ch = qc and type(d.chains) == "table" and d.chains[qc[1]]
    local steps = {}
    if ch and ch.s then
        for i, s in ipairs(ch.s) do steps[#steps + 1] = { n = s.n, id = s.q, z = s.z, status = J.QuestStatus(s.q), cur = i == qc[2] } end
        return { name = ch.n, steps = steps }
    end
    if type(q.ch) == "table" and #q.ch >= 2 then -- the journal's whole chain { {id, n, lv} }
        for _, x in ipairs(q.ch) do steps[#steps + 1] = { n = x.n, id = x.id, lv = x.lv, status = J.QuestStatus(x.id), cur = x.id == q.id } end
        return { name = q.n, steps = steps }
    end
    local byId = {}
    for _, x in ipairs(inst.q or {}) do byId[x.id] = x end
    local list, at, guard = {}, q, 0
    while at and guard < 15 do -- else the prerequisites (q.pre) walked back
        table.insert(list, 1, at)
        local r = type(at.pre) == "table" and at.pre[1] or nil
        at = r and (byId[r] or { id = r, n = "Quest " .. tostring(r) }) or nil
        guard = guard + 1
    end
    if #list < 2 then return nil end
    for _, x in ipairs(list) do steps[#steps + 1] = { n = x.n, id = x.id, z = x.z, status = J.QuestStatus(x.id), cur = x == q } end
    return { name = q.n, steps = steps }
end
-- in the dungeon (picked up inside) vs out in the world
function J.QuestInside(q) return lc(q.npc):find("inside", 1, true) ~= nil end
return J
