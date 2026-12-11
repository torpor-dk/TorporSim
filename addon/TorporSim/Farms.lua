-- TorporSim: Market tab > "Farm" (owner 2026-12-09: "add gold farms from the site to the addon as well"). The guild site's Gold farms data
-- (site/data/farms.json) like the site's page, as square cards (owner 2026-12-09: "like the site, with squares"). Default view: sections
-- Gathering (your gathering skills), Open-world mob farms (your level window), Group dungeons (per person of 5, "reported" or
-- "estimate"), Dungeon farms (solo: level >= top + 15), Craft to sell (Crafts.lua's top 5); each top 8 + "Show N more". A card: icon,
-- name, zone / type / levels, gold per hour (the site's model, kills / nodes per hour, gold.js MODEL) with its tag, a bar against the
-- section's best, "~ value per kill x n/h", item chips (tooltips), Map (our arrow + pins) and + Plan (a route step) when it has spots.
-- Search (an item, a zone, a mob or a place): the results as cards, or the table ("List"); "By Zone" groups them. Prices: the Alliance
-- or the Blackwater auction house (our scans, else TSM). "Mark all spots" pins the shown cards' spots.
-- Data: TorporSim_Guild/Farms.lua (tools/build-farms-pack.mjs): QuestieDB spawns and drops (GPL-3.0), OneForAll (GPL-3.0-or-later),
-- Everloot observed rates (CC BY-SA 4.0); the credit line is on the page. Pure rules tested in tests/farms_test.lua.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local F = {}
ns.Farms = F

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, max, min = math.floor, math.max, math.min

-- = site/guild/gold.js MODEL: kills per hour by mob level minus yours, the level window, nodes per hour
F.KPH = { { -6, 110 }, { -3, 90 }, { 0, 70 }, { 1, 55 } }
F.WINDOW = { -8, 1 }
F.NPH = { h = 20, o = 15 }
F.KIND = { m = "mob", s = "skin", h = "herb", o = "ore", d = "dungeon" }
F.MAX = 300 -- result rows shown (a one-letter search would list thousands)

-- row = { kind, source, zone, lo, hi, spawns, { {itemId, pct, qty, windows?} }, "x,y;x,y" }
function F.Data() local GD = ns.GD; local d = GD and GD.Data and pc(GD.Data); return type(d) == "table" and type(d.farms) == "table" and d.farms or nil end
function F.KillsPerHour(diff)
    for _, k in ipairs(F.KPH) do if diff <= k[1] then return k[2] end end
    return F.KPH[#F.KPH][2]
end
-- the level a row is "for": mobs their middle, nodes skill / 5 (the classic skill-per-level rule), dungeons the recommended middle
function F.Level(r)
    local lo, hi = num(r[4]) or 0, num(r[5]) or num(r[4]) or 0
    if r[1] == "h" or r[1] == "o" then return floor(lo / 5) end
    return floor((lo + hi) / 2 + 0.5)
end
function F.InWindow(level, r)
    if r[1] == "h" or r[1] == "o" then local l = F.Level(r); return l <= level and l >= level - 15 end
    local lo, hi = num(r[4]) or 0, num(r[5]) or num(r[4]) or 0
    return lo <= level + F.WINDOW[2] and hi >= level + F.WINDOW[1]
end
-- copper one drop is worth per kill / node: pct % x qty x price
function F.PerKill(d, price) local p = num(price); if not p then return nil end return (num(d[2]) or 0) / 100 * (num(d[3]) or 1) * p end
-- per hour from a per-kill value: kills (by level difference) or nodes per hour; dungeons have no per-kill rate here
function F.PerHour(r, perKill, level)
    if not perKill then return nil end
    if F.NPH[r[1]] then return perKill * F.NPH[r[1]] end
    if r[1] == "d" or not level then return nil end
    return perKill * F.KillsPerHour(F.Level(r) - level)
end
function F.Spots(r)
    local out = {}
    for x, y in tostring(r[8] or ""):gmatch("([%d%.]+),([%d%.]+)") do out[#out + 1] = { x = tonumber(x), y = tonumber(y) } end
    return out
end
local function lower(s) return tostring(s or ""):lower() end
local function has(s, q) return lower(s):find(q, 1, true) ~= nil end
-- q (any case) -> { {row, drop} }: an item name match keeps that drop; a source or zone match keeps every drop of the row
function F.Search(data, q)
    local out = {}
    q = lower(q):gsub("^%s+", ""):gsub("%s+$", "")
    if q == "" or type(data) ~= "table" then return out end
    local items = data.items or {}
    for _, r in ipairs(data.rows or {}) do
        local all = has(r[2], q) or has(r[3], q)
        for _, d in ipairs(r[7] or {}) do
            if all or has(items[d[1]], q) then out[#out + 1] = { row = r, drop = d } end
        end
    end
    return out
end
-- results + price(id) + level -> each gets .value (per kill) and .gph; sorted best per kill first (unpriced last, then by name)
function F.Rank(res, price, level)
    for _, e in ipairs(res) do e.value = F.PerKill(e.drop, price(e.drop[1])); e.gph = F.PerHour(e.row, e.value, level) end
    table.sort(res, function(a, b)
        if (a.value or -1) ~= (b.value or -1) then return (a.value or -1) > (b.value or -1) end
        return tostring(a.row[2]) < tostring(b.row[2])
    end)
    return res
end
-- grouped by zone: { {head = zone, n}, entry, entry, {head = ...}, ... } zones by their best entry (the input order)
function F.ByZone(res)
    local order, by = {}, {}
    for _, e in ipairs(res) do
        local z = e.row[3]
        if not by[z] then by[z] = {}; order[#order + 1] = z end
        table.insert(by[z], e)
    end
    local out = {}
    for _, z in ipairs(order) do
        out[#out + 1] = { head = z, n = #by[z] }
        for _, e in ipairs(by[z]) do out[#out + 1] = e end
    end
    return out
end
local function label(r) return (r[1] == "h" or r[1] == "o") and (r[2] .. " node") or r[2] end
-- marks for one row's spots ({zone, x, y, label}) and a one-step plan at its first spot
function F.Marks(r) local out = {}; for _, s in ipairs(F.Spots(r)) do out[#out + 1] = { zone = r[3], x = s.x, y = s.y, label = label(r) } end return out end
function F.PlanPins(r)
    local s = F.Spots(r)[1]
    if not s then return {} end
    return { { n = 1, zone = r[3], x = s.x, y = s.y, kind = "objective", label = ("Farm: " .. label(r)):sub(1, 60), where = (label(r) .. ", " .. r[3]):sub(1, 60) } }
end
function F.Mark(r) local M = ns.Marks; return M and M.Set and pc(M.Set, F.Marks(r)) or 0 end
function F.Plan(r) local W = ns.Way; return W and W.PlanStart and pc(W.PlanStart, "Farm: " .. label(r), F.PlanPins(r)) or 0 end
function F.MarkAll(res)
    local pts, seen = {}, {}
    for _, e in ipairs(res) do
        if e.row and not seen[e.row] then
            seen[e.row] = true
            for _, p in ipairs(F.Marks(e.row)) do if #pts < 24 then pts[#pts + 1] = p end end
        end
    end
    local M = ns.Marks
    return M and M.Set and #pts > 0 and pc(M.Set, pts) or 0
end
function F.LevelText(r)
    if r[1] == "h" or r[1] == "o" then return string.format(L["skill %d"], num(r[4]) or 0) end
    local lo, hi = num(r[4]), num(r[5])
    if not lo then return "" end
    return (hi and hi ~= lo) and (lo .. "-" .. hi) or tostring(lo)
end
-- kind "m" without a sample size: the site's assumed open-world chance, shown with ~ (nodes, skinning and dungeon chances are not assumed)
function F.DropText(d, kind)
    local p = num(d[2]) or 0
    local s = (p >= 10 or p == floor(p)) and string.format("%d%%", floor(p + 0.5)) or string.format("%.1f%%", p)
    if (num(d[3]) or 1) ~= 1 then s = s .. string.format(" x%.1f", d[3]) end
    return (kind == "m" and not d[4]) and ("~" .. s) or s
end


---------------------------------------------------------------- what an item is worth (owner 2026-12-09: "our own AH prices", "or vendor depending on what we are farming")
-- Per item the better of: the AH price after the cut (5 %, Blackwater 15 %) and the deposit, or the vendor price. Greys and Bind on Pickup:
-- vendor. AH price = our own data (PriceRule.Suggest on our scans, else PriceHistory's 7-day average); BoE gear (green+): Crafts'
-- robust median with its thin-market rule (thin: the vendor price, else the AH price x SELL_THROUGH). No AH data of ours: the site's
-- estimate (TSM market), marked "est". mode: "best" | "ah" (AH only) | "vendor" (vendor only).
F.SELL_THROUGH = 0.5 -- ponytail: one flat sell-through for thin markets; per-item demand if it matters
F.MODES = { { "best", "Value: Best" }, { "ah", "Value: AH only" }, { "vendor", "Value: Vendor only" } }
-- o = {key ("Neutral" = Blackwater), mode, src = {info(id) -> quality, bop, vendor, gear; ah(id); robust(id) -> price, thin; est(id);
-- deposit(id, vendor)}} -> price(id) -> net copper per item, source "ah" | "vendor" | "est" (nil: worth nothing we know)
function F.Valuer(o)
    local s, cache, cut = o.src, {}, o.key == "Neutral" and 0.15 or 0.05
    local mode = o.mode or "best"
    return function(id)
        local c = cache[id]
        if c then return c[1] or nil, c[2] end
        local q, bop, vend, gear = s.info(id)
        vend = num(vend); if vend and vend <= 0 then vend = nil end
        local v, src
        if q == 0 or bop then v, src = vend, "vendor"
        else
            local ah, thin
            if gear and (num(q) or 0) >= 2 then ah, thin = s.robust(id) else ah = s.ah(id) end
            ah = num(ah)
            local est = not ah and num(s.est(id)) or nil
            local raw = ah or est
            local net = raw and raw * (1 - cut) - (num(s.deposit(id, vend)) or 0) or nil
            if thin and net then if vend and mode ~= "ah" then net = nil else net = net * F.SELL_THROUGH end end
            local asrc = ah and "ah" or "est"
            if mode == "vendor" then v, src = vend, "vendor"
            elseif mode == "ah" then v, src = net, asrc
            elseif net and (not vend or net >= vend) then v, src = net, asrc
            else v, src = vend, "vendor" end
        end
        if not v or v <= 0 then v, src = nil, nil end
        cache[id] = { v or false, src }
        return v, src
    end
end
-- the client's side of the valuer for one AH key (nil = the player's faction)
function F.Sources(key)
    local M, A, PH, CB, S = ns.Market, ns.AH, ns.PriceHistory, ns.Crafts, ns.Sell
    local ahKey = key or (A and A.Mine and pc(A.Mine)) or nil
    local now = num(pc(_G.time)) or 0
    local function ours(id) -- our own scans or history for the item
        local st = A and A.Latest and pc(A.Latest, key)
        local e = type(st) == "table" and type(st.items) == "table" and st.items[id]
        if type(e) == "table" then return true end
        local h = PH and PH.Stats and pc(PH.Stats, id, ahKey, 7 * 86400)
        return type(h) == "table" and h, h
    end
    local env
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    return {
        info = function(id)
            local r = { pc(info, id) }
            if not r[1] then return nil end
            return num(r[3]), r[14] == 1, num(r[11]), type(r[9]) == "string" and r[9] ~= "" and r[9] ~= "INVTYPE_NON_EQUIP_IGNORE"
        end,
        ah = function(id)
            local okOurs, h = ours(id)
            if not okOurs then return nil end
            local p = ns.PriceRule and ns.PriceRule.Suggest and num(pc(ns.PriceRule.Suggest, id, ahKey))
            return p or (type(h) == "table" and num(h.avg)) or nil
        end,
        robust = function(id)
            if not ours(id) then return nil end
            if not env and CB and CB.Env and CB.Data then env = pc(CB.Env, pc(CB.Data), CB.MyRanks and pc(CB.MyRanks) or {}, key) or false end
            if not env then return nil end
            return pc(env.sell, id), pc(env.thin, id)
        end,
        est = function(id) local t = M and M.TSM and pc(M.TSM, id, key); return type(t) == "table" and (num(t.market) or num(t.recent)) or nil end,
        deposit = function(_, vend) return S and S.EstDeposit and vend and S.EstDeposit(vend, 1, 2, key) or 0 end,
        at = (function() local st = A and A.Latest and pc(A.Latest, key); return type(st) == "table" and num(st.at) or nil end)(),
        now = now,
    }
end

---------------------------------------------------------------- your own loot per mob (owner 2026-12-09: "your top 15 after your auction scan")
-- No combat log on Forever: LOOT_OPENED / LOOT_READY. Per slot GetLootSourceInfo -> the corpse GUID(s) and amounts (copper for a money
-- slot), the npc id from the GUID, the mob's name from the pack (farms.npcs). Each corpse counts once (its GUID); a corpse looted again
-- right after a Skinning cast is skinning loot, kept apart. TorporSimDB.farmLoot[mob name] = {k = kills, c = copper, i = {[item] = qty},
-- sk = {k, i}}. ponytail: a corpse with no loot never opens a window, so kills are corpses with loot (per kill runs a little high).
F.OWN_MIN, F.TOP_N = 20, 15
F.seen = {} -- GUID|kind already counted this session
-- "Creature-0-1-2-3-<npcId>-<spawn>" -> npcId (Creature or Vehicle; players, objects: nil)
function F.NpcOf(guid)
    local kind, id = tostring(guid or ""):match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    return (kind == "Creature" or kind == "Vehicle") and tonumber(id) or nil
end
-- slots = {{money = true | id = itemId, qty, sources = {{guid, qty}}}}, kind "kill" | "skin", names {[npcId] = mob} -> mobs counted
function F.RecordLoot(db, seen, slots, kind, names)
    local new = {}
    local function rec(name)
        local r = db[name]
        if not r then r = { k = 0, c = 0, i = {} }; db[name] = r end
        if kind == "skin" then r.sk = r.sk or { k = 0, i = {} }; return r.sk end
        return r
    end
    local n = 0
    for _, s in ipairs(slots or {}) do
        for _, src in ipairs(s.sources or {}) do
            local npc = F.NpcOf(src.guid)
            local name = npc and names and names[npc]
            local key = tostring(src.guid) .. "|" .. kind
            if name and (not seen[key] or new[key]) then
                local r = rec(name)
                if not new[key] then seen[key], new[key] = true, true; r.k = r.k + 1; n = n + 1 end
                local q = num(src.qty) or num(s.qty) or 1
                if s.money then r.c = (r.c or 0) + q elseif s.id then r.i[s.id] = (r.i[s.id] or 0) + q end
            end
        end
    end
    return n
end
-- one mob's own record -> per kill value (coin + items x value) / kills, parts, split; nil without kills
function F.OwnValue(r, price)
    if not (type(r) == "table" and (num(r.k) or 0) > 0) then return nil end
    local parts, split, v = {}, { coin = (r.c or 0) / r.k }, (r.c or 0) / r.k
    for id, q in pairs(r.i or {}) do
        local unit, src = price(id)
        src = src or "ah"
        if unit then
            local x = unit * q / r.k
            v = v + x; split[src] = (split[src] or 0) + x
            parts[#parts + 1] = { id = id, unit = unit, src = src, value = x }
        end
    end
    return v, parts, split
end
-- own records -> the top n by value per kill: {name, perKill, kills, learning (under OWN_MIN kills)}; mobs with 20+ kills first
function F.OwnRanking(own, price, n)
    local l = {}
    for name, r in pairs(own or {}) do
        local v = F.OwnValue(r, price)
        if v then l[#l + 1] = { name = name, perKill = v, kills = r.k, learning = r.k < F.OWN_MIN } end
    end
    table.sort(l, function(a, b)
        if a.learning ~= b.learning then return not a.learning end
        if a.perKill ~= b.perKill then return a.perKill > b.perKill end
        return a.name < b.name
    end)
    for i = #l, (n or F.TOP_N) + 1, -1 do l[i] = nil end
    return l
end
-- rank movement against the previous ranking (names in order): .move = places up (+) or down (-), .new when it was not ranked
function F.Movement(prev, list)
    local at = {}
    for i, name in ipairs(prev or {}) do at[name] = i end
    local moved = false
    for i, e in ipairs(list) do
        e.move = at[e.name] and (at[e.name] - i) or nil
        e.new = prev and #prev > 0 and not at[e.name] or nil
        if (e.move or 0) ~= 0 then moved = true end
    end
    return list, moved
end
local function adb() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
function F.Own() local d = adb(); d.farmLoot = type(d.farmLoot) == "table" and d.farmLoot or {}; return d.farmLoot end
-- after a scan: the ranking with the scan's prices; the previous scan's order is kept for the movement chips. scanAt: the scan's time
-- -> list, moved (true when a place changed against the previous scan)
function F.Rerank(price, scanAt)
    local d = adb()
    local st = type(d.farmRank) == "table" and d.farmRank or {}
    local list = F.OwnRanking(F.Own(), price)
    local order = {}
    for i, e in ipairs(list) do order[i] = e.name end
    if scanAt and st.at ~= scanAt then st.prev, st.cur, st.at = st.cur, order, scanAt end
    d.farmRank = st
    return F.Movement(st.prev, list)
end
-- a mob row's own data when it is good enough (OWN_MIN+ kills): value, parts, split, kills
function F.OwnFor(name, price, skin)
    local r = F.Own()[name]
    r = skin and r and r.sk or r
    if not (r and (num(r.k) or 0) >= F.OWN_MIN) then return nil end
    local v, parts, split = F.OwnValue(r, price)
    return v, parts, split, r.k
end
-- the open loot window -> slots for F.RecordLoot (client calls under pcall)
function F.ReadLoot()
    local slots = {}
    local n = num(pc(_G.GetNumLootItems)) or 0
    for i = 1, n do
        local s = {}
        local r = { pc(_G.GetLootSourceInfo, i) }
        s.sources = {}
        for j = 1, #r - 1, 2 do s.sources[#s.sources + 1] = { guid = r[j], qty = num(r[j + 1]) } end
        local t = num(pc(_G.GetLootSlotType, i))
        if t == 2 then s.money = true
        else
            local link = pc(_G.GetLootSlotLink, i)
            s.id = tonumber(tostring(link or ""):match("item:(%d+)"))
            s.qty = num(select(3, pc(_G.GetLootSlotInfo, i))) or 1
            if #s.sources == 1 and not s.sources[1].qty then s.sources[1].qty = s.qty end
        end
        if s.money or s.id then slots[#slots + 1] = s end
    end
    return slots
end
F.SKIN_SPELL, F.SKIN_WINDOW = "Skinning", 4
function F.OnLoot(names)
    local now = num(pc(_G.GetTime)) or 0
    local kind = F.skinAt and now - F.skinAt <= F.SKIN_WINDOW and "skin" or "kill"
    F.ClearTipCache()
    return F.RecordLoot(F.Own(), F.seen, F.ReadLoot(), kind, names)
end

---------------------------------------------------------------- sections (the default view, like the site's Gold farms page)
-- = site/guild/gold.js MODEL: gathering zones need 20+ spawn points; group / solo dungeon runs; coin per trash kill (assumption)
F.MIN_NODES = 20
F.GROUP = { size = 5, runsPerHour = 1, trash = 90 }
F.SOLO = { runsPerHour = 2, trash = 30, over = 15 }
F.COIN = { perLevelSq = 3.5, share = 0.7, vendor = 0.5 }
-- player-known gold per hour per person (gold), = gold.js REPORTED; mode: the list it applies to
F.REPORTED = { ["Zul'Farrak"] = { gph = { 15, 25 }, mode = "group" } }
F.SHOWN = 8 -- cards per section before "Show N more"
F.GENERIC_ROWS = 25 -- an item more mob rows than this drop (Linen Cloth, potions, meat): never a card's header, a chip only when it is the top
F.PROF_ICON = { h = "Interface\\Icons\\Trade_Herbalism", o = "Interface\\Icons\\Trade_Mining", s = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01" }
local GATHER = { h = "herbalism", o = "mining" }
local WHAT = { h = "Herbalism", o = "Mining", s = "Skinning", m = "Mob drops" }
-- skinning a mob of level L: 1 up to 10, (L - 10) x 10 up to 20, L x 5 above (gold.js skinSkill)
function F.SkinSkill(lv) if lv <= 10 then return 1 elseif lv <= 20 then return (lv - 10) * 10 end return lv * 5 end
function F.CoinPerKill(lv) return F.COIN.perLevelSq * lv * lv * F.COIN.share * (1 + F.COIN.vendor) end
-- {[itemId] = true} for the generic drops of the data (cached on it)
function F.Generic(data)
    if type(data) ~= "table" then return {} end
    if data._generic then return data._generic end
    local n, g = {}, {}
    for _, r in ipairs(data.rows or {}) do if r[1] == "m" then for _, d in ipairs(r[7] or {}) do n[d[1]] = (n[d[1]] or 0) + 1 end end end
    for id, c in pairs(n) do if c > F.GENERIC_ROWS then g[id] = true end end
    data._generic = g
    return g
end
-- a row's drops -> value per kill / node, parts {id, unit, src, value}, split {ah, vendor, est}
local function rowValue(r, price, mult)
    local v, parts, split = 0, {}, {}
    for _, d in ipairs(r[7] or {}) do
        local unit, src = price(d[1])
        src = src or "ah"
        local x = F.PerKill(d, unit)
        if x and x > 0 then
            x = x * (mult or 1)
            v = v + x; parts[#parts + 1] = { id = d[1], unit = unit, src = src, value = x }
            split[src] = (split[src] or 0) + x
        end
    end
    return v, parts, split
end
local function addSplit(a, b, f) for k, x in pairs(b) do a[k] = (a[k] or 0) + x * (f or 1) end return a end
-- parts best first, each item once (summed), at most n; a generic drop only when it is the most valuable
function F.TopItems(parts, generic, n)
    local by, l = {}, {}
    for _, p in ipairs(parts) do
        local e = by[p.id]
        if e then e.value = e.value + p.value else e = { id = p.id, unit = p.unit, src = p.src, value = p.value }; by[p.id] = e; l[#l + 1] = e end
    end
    table.sort(l, function(a, b) if a.value ~= b.value then return a.value > b.value end return a.id < b.id end)
    local out = {}
    for i, p in ipairs(l) do if #out < (n or 4) and (i == 1 or not (generic and generic[p.id])) then out[#out + 1] = p end end
    return out
end
-- the header picture: kind dungeon -> the Journal art (cropped square), else its boss icon; mob -> its creature family / type icon;
-- gathering -> the main item with the profession badge; else the most valuable non-generic item. -> {tex, coords, item, badge}
function F.HeaderIcon(card, data, art)
    local generic = F.Generic(data)
    local function item()
        for _, p in ipairs(card.items or {}) do if not generic[p.id] then return p.id end end
        return card.items and card.items[1] and card.items[1].id or nil
    end
    if card.kind == "dungeon" then
        local J = ns.Journal
        local a, _, asp = nil, nil, nil
        if art then a, _, asp = art(card.name) elseif J and J.Art then a, _, asp = pc(J.Art, card.name) end
        if a then
            local x0, x1, y0, y1 = 0, 1, 0, 1
            if J and J.Crop then x0, x1, y0, y1 = J.Crop(asp or 4 / 3, 1) else local f = 1 / (asp or 4 / 3); x0, x1 = (1 - f) / 2, (1 + f) / 2 end
            return { tex = a, coords = { x0, x1, y0, y1 } }
        end
        local ic = data and data.dicons and data.dicons[card.name]
        if ic then return { tex = "Interface\\Icons\\" .. ic } end
        return { item = item() }
    end
    if card.kind == "mob" and card.icon then return { tex = "Interface\\Icons\\" .. card.icon } end
    return { item = item(), badge = F.PROF_ICON[card.gather or ""] }
end
local function ranked(cards)
    table.sort(cards, function(a, b) if a.gph ~= b.gph then return a.gph > b.gph end return a.name < b.name end)
    return cards
end
local function spotsOf(rows, cap)
    local out = {}
    for _, r in ipairs(rows) do for _, m in ipairs(F.Marks(r)) do if #out < (cap or 12) then out[#out + 1] = m end end end
    return out
end
local function tagOf(split) return (split.est or 0) > 0 and "estimate" or "AH prices" end
-- one mob / skinning row -> a card
-- ctx.own(name, skin) -> value, parts, split, kills: your own loot of that mob once it has OWN_MIN+ kills (it replaces the estimate)
local function mobCard(r, ctx, kind, generic)
    local v, parts, split = rowValue(r, ctx.price)
    local ov, op, os, kills
    if ctx.own then ov, op, os, kills = ctx.own(r[2], kind == "skin") end
    if ov then v, parts, split = ov, op, os end
    if v <= 0 then return nil end
    local kph = F.KillsPerHour(F.Level(r) - ctx.level)
    return { kind = kind, gather = kind == "skin" and "s" or nil, icon = r[9], name = r[2], zone = r[3], what = WHAT[r[1]], lv = F.LevelText(r), unit = "kill",
        perUnit = v, perHour = kph, gph = v * kph, split = split, tag = kills and string.format("your data, %d kills", kills) or tagOf(split),
        ownKills = kills, items = F.TopItems(parts, generic), spots = spotsOf({ r }), row = r }
end
-- ctx = {level, skills = {herbalism, mining, skinning} (nil = not learned), price(id) -> unit, src}
function F.GatherCards(data, ctx)
    local by, cards, generic = {}, {}, F.Generic(data)
    for _, r in ipairs(data and data.rows or {}) do
        local skill = GATHER[r[1]] and num(ctx.skills[GATHER[r[1]]])
        if skill and skill >= (num(r[4]) or 0) then
            local k = r[1] .. "|" .. r[3]
            by[k] = by[k] or { kind = r[1], zone = r[3], rows = {}, n = 0 }
            table.insert(by[k].rows, r); by[k].n = by[k].n + (num(r[6]) or 0)
        end
    end
    for _, g in pairs(by) do
        if g.n >= F.MIN_NODES then -- value per node: the spawn-weighted average of what this skill gathers there
            local v, parts, split, lo, hi = 0, {}, {}, nil, nil
            for _, r in ipairs(g.rows) do
                local w = (num(r[6]) or 0) / g.n
                local x, ps, sp = rowValue(r, ctx.price, w)
                v = v + x; addSplit(split, sp)
                for _, p in ipairs(ps) do parts[#parts + 1] = p end
                lo, hi = min(lo or r[4], r[4]), max(hi or r[4], r[4])
            end
            if v > 0 then
                cards[#cards + 1] = { kind = "gather", gather = g.kind, name = g.zone, zone = g.zone, what = WHAT[g.kind], lv = lo == hi and ("skill " .. lo) or string.format("skill %d-%d", lo, hi),
                    unit = "node", perUnit = v, perHour = F.NPH[g.kind], gph = v * F.NPH[g.kind], split = split, tag = tagOf(split), items = F.TopItems(parts, generic), spots = spotsOf(g.rows) }
            end
        end
    end
    local sk = num(ctx.skills.skinning)
    for _, r in ipairs(sk and data and data.rows or {}) do
        if r[1] == "s" and sk >= F.SkinSkill(num(r[5]) or 1) and F.InWindow(ctx.level, r) then cards[#cards + 1] = mobCard(r, ctx, "skin", generic) end
    end
    return ranked(cards)
end
function F.MobCards(data, ctx)
    local cards, generic = {}, F.Generic(data)
    for _, r in ipairs(data and data.rows or {}) do
        if r[1] == "m" and F.InWindow(ctx.level, r) then cards[#cards + 1] = mobCard(r, ctx, "mob", generic) end
    end
    return ranked(cards)
end
-- dungeons: boss rows + the "Trash" row (per kill) per instance; lo/hi = the recommended range. mode "group": the level is in the range,
-- a fifth of a 90-kill run an hour; "solo": level >= top + 15, a 30-kill run twice an hour. Coin of the trash (F.COIN) included.
function F.DungeonCards(data, ctx, mode)
    local by, order = {}, {}
    for _, r in ipairs(data and data.rows or {}) do
        if r[1] == "d" then
            if not by[r[3]] then by[r[3]] = { lo = num(r[4]), hi = num(r[5]), boss = {}, trash = nil }; order[#order + 1] = r[3] end
            if r[2] == "Trash" then by[r[3]].trash = r else table.insert(by[r[3]].boss, r) end
        end
    end
    local G, generic = mode == "group" and F.GROUP or F.SOLO, F.Generic(data)
    local cards = {}
    for _, inst in ipairs(order) do
        local d = by[inst]
        local ok = d.lo and d.hi and (mode == "group" and ctx.level >= d.lo and ctx.level <= d.hi or mode ~= "group" and ctx.level >= d.hi + F.SOLO.over)
        if ok then
            local share = mode == "group" and 1 / F.GROUP.size or 1
            local v, parts, split = 0, {}, {}
            for _, r in ipairs(d.boss) do local x, ps, sp = rowValue(r, ctx.price, share); v = v + x; addSplit(split, sp); for _, p in ipairs(ps) do parts[#parts + 1] = p end end
            if d.trash then
                local x, ps, sp = rowValue(d.trash, ctx.price, G.trash * share)
                v = v + x; addSplit(split, sp)
                for _, p in ipairs(ps) do parts[#parts + 1] = p end
            end
            local coin = G.trash * F.CoinPerKill(floor((d.lo + d.hi) / 2)) * share
            v = v + coin; split.vendor = (split.vendor or 0) + coin
            local c = { kind = "dungeon", name = inst, zone = inst, what = mode == "group" and "Group of 5" or "Solo", lv = d.lo .. "-" .. d.hi, unit = mode == "group" and "person per run" or "run",
                perUnit = v, perHour = G.runsPerHour, gph = v * G.runsPerHour, split = split, tag = tagOf(split), items = F.TopItems(parts, generic), spots = {} }
            local rep = F.REPORTED[inst]
            if rep and (not rep.mode or rep.mode == mode) then c.gph, c.tag, c.reported = (rep.gph[1] + rep.gph[2]) / 2 * 10000, "reported", rep.gph end
            cards[#cards + 1] = c
        end
    end
    return ranked(cards)
end
-- the default view: {id, title, sub, cards}; crafts (impure, from Crafts.lua) are added by the page
function F.Sections(data, ctx)
    local lv, sk = ctx.level, ctx.skills
    local have = {}
    for _, p in ipairs({ { "herbalism", "Herbalism" }, { "mining", "Mining" }, { "skinning", "Skinning" } }) do
        if num(sk[p[1]]) then have[#have + 1] = p[2] .. " " .. sk[p[1]] end
    end
    local lo, hi = max(1, lv + F.WINDOW[1]), lv + F.WINDOW[2]
    return {
        { id = "gather", title = "Gathering", cards = F.GatherCards(data, ctx),
            sub = #have > 0 and (table.concat(have, ", ") .. ": herbs and ore by zone, skinnable mobs in your level range")
                or "No gathering profession found: Herbalism, Mining or Skinning show their farms here" },
        { id = "mobs", title = "Open-world mob farms", cards = F.MobCards(data, ctx),
            sub = string.format("You are level %d: normal mobs from level %d to %d", lv, lo, hi) },
        { id = "group", title = "Group dungeons", cards = F.DungeonCards(data, ctx, "group"),
            sub = "Gold per hour per person in a group of 5, one full run an hour; \"reported\" = a player's real figure" },
        { id = "solo", title = "Dungeon farms (solo)", cards = F.DungeonCards(data, ctx, "solo"),
            sub = string.format("Dungeons you can solo: your level %d is at least their top level + %d; two runs an hour", lv, F.SOLO.over) },
    }
end
-- the first n cards and how many more there are (expanded: all)
function F.Cut(cards, expanded, n)
    n = n or F.SHOWN
    if expanded or #cards <= n then return cards, 0 end
    local out = {}
    for i = 1, n do out[i] = cards[i] end
    return out, #cards - n
end
function F.HasSpots(card) return type(card.spots) == "table" and #card.spots > 0 end
-- a search result entry as a card (one item of one source); price(id) -> unit, src
function F.EntryCard(e, items, price)
    local r, d = e.row, e.drop
    local unit, src
    if price then unit, src = price(d[1]) end
    local per = F.NPH[r[1]] or (r[1] ~= "d" and e.gph and e.value and e.value > 0 and floor(e.gph / e.value + 0.5)) or nil
    local kind = r[1] == "d" and "dungeon" or (r[1] == "m" and "mob") or (r[1] == "s" and "skin") or "gather"
    local split = {}
    if e.value and src then split[src] = e.value end
    return { kind = kind, gather = (r[1] == "h" or r[1] == "o" or r[1] == "s") and r[1] or nil, icon = r[9],
        name = label(r) .. ": " .. ((items and items[d[1]]) or ("#" .. d[1])), zone = r[1] == "d" and r[3] or r[3], what = WHAT[r[1]] or "Dungeon",
        lv = F.LevelText(r), unit = (r[1] == "h" or r[1] == "o") and "node" or "kill", perUnit = e.value, perHour = per, gph = e.gph, split = split,
        tag = e.gph and tagOf(split) or nil, items = { { id = d[1], unit = unit, src = src, value = e.value or 0 } }, drop = F.DropText(d, r[1]),
        spots = r[1] == "d" and {} or F.Marks(r), row = r }
end
function F.MarkCard(c) local M = ns.Marks; return F.HasSpots(c) and M and M.Set and pc(M.Set, c.spots) or 0 end
function F.PlanCard(c)
    local W, s = ns.Way, c.spots and c.spots[1]
    if not (s and W and W.PlanStart) then return 0 end
    return pc(W.PlanStart, "Farm: " .. c.name, { { n = 1, zone = s.zone, x = s.x, y = s.y, kind = "objective", label = ("Farm: " .. c.name):sub(1, 60),
        where = (c.name .. ", " .. s.zone):sub(1, 60) } }) or 0
end
-- columns for a width: 2 to 4, cards at least 210 px wide
function F.Cols(w) return max(2, min(4, floor((num(w) or 0) / 210))) end
-- copper -> coloured "12g 34s" / "34s 5c" / "5c" (copper left out from 1g)
function F.Gold(c)
    c = floor(num(c) or 0)
    local M = ns.Market
    if c >= 10000 then c = c - c % 100 end
    return M and M.Coin and M.Coin(c) or tostring(c)
end
function F.Short(c) local M = ns.Market; return M and M.CoinShort and M.CoinShort(c) or tostring(floor(num(c) or 0)) end
local SRC = { ah = "AH", vendor = "vendor", est = "est.", coin = "coin" }
-- "(AH 14s · vendor 8s)": the split of a value by where it sells, empty with one source
function F.SplitText(split)
    local t = {}
    for _, k in ipairs({ "ah", "vendor", "coin", "est" }) do if (split and split[k] or 0) >= 1 then t[#t + 1] = SRC[k] .. " " .. F.Short(split[k]) end end
    return #t > 1 and ("(" .. table.concat(t, " · ") .. ")") or ""
end
-- a chip's label: "AH 1.2g" | "Vendor 85c" | "~ 1.2g" (the site's estimate)
function F.ChipText(p)
    if not p.unit then return "" end
    return (p.src == "vendor" and "Vendor " or p.src == "est" and "~ " or "AH ") .. F.Short(p.unit)
end
function F.Detail(c)
    if c.reported then return string.format("Reported %d-%dg/h per person (our prices: %s per run)", c.reported[1], c.reported[2], F.Gold(c.perUnit)) end
    if not c.perUnit then return c.drop and ("Drop " .. c.drop .. ", no price yet") or "No price yet" end
    local sp = F.SplitText(c.split)
    return string.format("~ %s per %s%s%s", F.Gold(c.perUnit), c.unit, sp ~= "" and (" " .. sp) or "", c.perHour and string.format(" x %d/h", c.perHour) or "")
        .. (c.drop and ("  |cff9AA0AD" .. c.drop .. "|r") or "")
end
-- the card's boxes {x, y, w, h} from its top-left (y down) for a card cw px wide: header icon, name (two lines, full width beside the
-- icon), type / level / zone, gold per hour, bar, detail, tag, item chips with their labels, Map and + Plan. Nothing overlaps at
-- any width >= F.MIN_CARD (tests/farms_test.lua).
F.CARD_H, F.MIN_CARD, F.CHIP, F.CHIP_W = 196, 140, 24, 58
function F.CardLayout(cw)
    local inner = cw - 16
    local b = {
        icon = { 8, 8, 32, 32 }, name = { 46, 8, cw - 54, 30 }, sub = { 8, 44, inner, 14 }, gph = { 8, 60, inner, 20 },
        bar = { 8, 84, inner, 4 }, detail = { 8, 94, inner, 14 }, tag = { 8, 108, inner, 14 },
        map = { 8, F.CARD_H - 28, 52, 20 }, plan = { 64, F.CARD_H - 28, 60, 20 }, chips = {},
    }
    local n = max(1, min(4, floor((inner + 4) / (F.CHIP_W + 4))))
    for i = 1, n do
        local x = 8 + (i - 1) * (F.CHIP_W + 4)
        b.chips[i] = { icon = { x, 126, F.CHIP, F.CHIP }, label = { x, 152, F.CHIP_W, 12 } }
    end
    return b
end

---------------------------------------------------------------- the page
local COLS = { { "Source", 170 }, { "Where", 150 }, { "Level", 48 }, { "Drop %", 52 }, { "Per kill", 62 }, { "Gold/h", 58 } }
local GAP = 8
local function itemIcon(id)
    local C = _G.C_Item
    return (C and C.GetItemIconByID and pc(C.GetItemIconByID, id)) or pc(_G.GetItemIcon, id) or "Interface\\Icons\\INV_Misc_QuestionMark"
end
local function itemQuality(id) local r = { pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id) }; return num(r[3]) end
local function place(fs, card, box) fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", card, "TOPLEFT", box[1], -box[2]); fs:SetSize(box[3], box[4]) end
local function newCard(parent, Th, onMap, onPlan)
    local c = Th.Panel(parent, Th.C.panel, Th.C.border, "Button")
    c:SetHeight(F.CARD_H)
    local hl = Th.Fill(c, { 1, 1, 1, 0.05 }, "HIGHLIGHT"); hl:SetAllPoints()
    c.icon = Th.Icon(c, 32)
    c.badge = c.icon:CreateTexture(nil, "OVERLAY"); c.badge:SetSize(14, 14); c.badge:SetPoint("BOTTOMRIGHT", c.icon, "BOTTOMRIGHT", 3, -3)
    c.name = Th.Heading(c, "", 12); c.name:SetWordWrap(true); if c.name.SetMaxLines then c.name:SetMaxLines(2) end; c.name:SetJustifyV("TOP")
    c.sub = Th.Text(c, "", Th.C.muted); c.sub:SetWordWrap(false)
    c.gph = c:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"); c.gph:SetJustifyH("LEFT"); c.gph:SetWordWrap(false)
    c.bar = Th.Bar(c, 100, 4)
    c.tag = Th.Text(c, "", Th.C.muted); c.tag:SetWordWrap(false)
    c.detail = Th.Text(c, "", Th.C.text); c.detail:SetWordWrap(false)
    c.chips = {}
    for i = 1, 4 do
        local ic = Th.Icon(c, F.CHIP)
        if ic.EnableMouse then ic:EnableMouse(true) end
        ic:SetScript("OnEnter", function(self)
            local G = _G.GameTooltip
            if G and self.id then G:SetOwner(self, "ANCHOR_RIGHT"); pc(G.SetHyperlink, G, "item:" .. self.id); G:Show() end
        end)
        ic:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        ic.label = Th.Text(c, "", Th.C.muted); ic.label:SetWordWrap(false)
        c.chips[i] = ic
    end
    c.map = Th.Button(c, L["Map"], 52, function() if c.card then onMap(c.card) end end, false, 20)
    c.map.tip = L["Our arrow and pins on this farm's spots"]
    c.plan = Th.Button(c, L["+ Plan"], 60, function() if c.card then onPlan(c.card) end end, false, 20)
    c.plan.tip = L["Add to plan: this farm as a route step for the arrow"]
    c.link = Th.Button(c, L["Open Crafts"], 96, function() if ns.UI and ns.UI.Open then ns.UI.Open("crafts") end end, false, 20); c.link:SetPoint("BOTTOMLEFT", 8, 8)
    c:SetScript("OnEnter", function(self) -- the whole text of a card whose lines are cut
        local G, d = _G.GameTooltip, self.card
        if not (G and d) then return end
        G:SetOwner(self, "ANCHOR_RIGHT"); G:AddLine(d.name, 1, 1, 1, true)
        G:AddLine(self.sub:GetText() or "", 0.6, 0.63, 0.68, true); G:AddLine(d.detailText or F.Detail(d), 0.9, 0.9, 0.9, true)
        for _, p in ipairs(d.items or {}) do G:AddLine(string.format("%s  %s", F.ChipText(p), F.Short(p.value)), 0.6, 0.63, 0.68) end
        G:Show()
    end)
    c:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return c
end
local function layoutCard(c, cw)
    local b = F.CardLayout(cw)
    c.icon:ClearAllPoints(); c.icon:SetPoint("TOPLEFT", c, "TOPLEFT", b.icon[1], -b.icon[2])
    for _, k in ipairs({ "name", "sub", "gph", "tag", "detail" }) do place(c[k], c, b[k]) end
    c.bar:ClearAllPoints(); c.bar:SetPoint("TOPLEFT", c, "TOPLEFT", b.bar[1], -b.bar[2]); c.bar:SetSize(b.bar[3], b.bar[4])
    c.map:ClearAllPoints(); c.map:SetPoint("TOPLEFT", c, "TOPLEFT", b.map[1], -b.map[2])
    c.plan:ClearAllPoints(); c.plan:SetPoint("TOPLEFT", c, "TOPLEFT", b.plan[1], -b.plan[2])
    for i, ic in ipairs(c.chips) do
        local s = b.chips[i]
        if s then
            ic:ClearAllPoints(); ic:SetPoint("TOPLEFT", c, "TOPLEFT", s.icon[1], -s.icon[2])
            place(ic.label, c, s.label); ic.slot = true
        else ic.slot = false end
    end
end
local function bindCard(c, d, best, data)
    c.card = d
    local h = F.HeaderIcon(d, data)
    local q = h.item and itemQuality(h.item)
    c.icon:SetItem(h.tex or (h.item and itemIcon(h.item)) or nil, q)
    if type(c.icon.tex) == "table" and c.icon.tex.SetTexCoord then
        if h.coords then c.icon.tex:SetTexCoord(h.coords[1], h.coords[2], h.coords[3], h.coords[4]) else c.icon.tex:SetTexCoord(.08, .92, .08, .92) end
    end
    if h.badge then c.badge:SetTexture(h.badge); c.badge:Show() else c.badge:Hide() end
    c.name:SetText(d.name)
    local parts = {}
    for _, t in ipairs({ d.what or "", d.lv or "", d.zone ~= d.name and d.zone or "" }) do if t ~= "" then parts[#parts + 1] = L[t] end end
    c.sub:SetText(table.concat(parts, " · "))
    c.gph:SetText(d.gph and (F.Gold(d.gph) .. (d.unitRight or L["/h"])) or "-")
    c.tag:SetText(d.tag and L[d.tag] or "")
    c.bar:Set(d.gph or 0, best or 0)
    c.detail:SetText(d.detailText or F.Detail(d))
    for i, ic in ipairs(c.chips) do
        local p = ic.slot and d.items and d.items[i]
        ic.id = p and p.id
        if p then ic:SetItem(itemIcon(p.id), itemQuality(p.id)); ic:Show(); ic.label:SetText(F.ChipText(p)); ic.label:Show()
        else ic:Hide(); ic.label:Hide() end
    end
    local sp = F.HasSpots(d)
    c.map:SetShown(sp); c.plan:SetShown(sp); c.link:SetShown(d.craft and true or false)
end
-- the character's top 5 profitable crafts (Crafts.lua's sums on this AH) as cards, or {}
function F.CraftCards(key)
    local CB = ns.Crafts
    if not (CB and CB.Data and CB.Rows and CB.Entries and CB.Env) then return {} end
    local data = pc(CB.Data)
    if not data then return {} end
    local ranks = CB.MyRanks and pc(CB.MyRanks) or {}
    local rows = pc(CB.Rows, pc(CB.Entries, data) or {}, pc(CB.Env, data, ranks, key), ranks, { profitable = true, hideThin = true }) or {}
    local out = {}
    for _, r in ipairs(rows) do
        if #out >= 5 then break end
        if r.learned and r.b and r.b.profit then
            out[#out + 1] = { kind = "craft", name = tostring(r.rec.n), zone = "", what = r.prof, gph = r.b.profit, unitRight = L[" each"], tag = "AH prices",
                items = { { id = r.rec.i, unit = r.b.sell, src = "ah", value = r.b.profit } }, detailText = string.format(L["Sells for %s, reagents %s"], F.Gold(r.b.sell), F.Gold(r.b.cost)), spots = {}, craft = true }
        end
    end
    return out
end

function F.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local V = { q = "", byZone = false, list = false, key = nil, mode = "best", shown = {}, res = {}, more = {}, items = {} }
    local coin = function(c) return c and F.Short(c) or "-" end
    -- header row 1: search, Cards/List, By Zone, Mark all spots; row 2: Prices, Value, scan age and the counts
    local ok, box = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
    if not ok then box = nil end
    if box then
        box:SetSize(220, 22); box:SetPoint("TOPLEFT", 16, -8); box:SetAutoFocus(false)
        box.hint = Th.Text(box, L["an item, a zone, a mob, or a place"], Th.C.muted); box.hint:SetPoint("LEFT", 4, 0)
        box:SetScript("OnTextChanged", function(self) V.q = self:GetText() or ""; box.hint:SetShown(V.q == ""); f:Refresh() end)
        box:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
        box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    end
    local listB = Th.Button(f, "", 56, function() V.list = not V.list; f:Refresh() end, false, 22); listB:SetPoint("TOPLEFT", 244, -8)
    listB.tip = L["Cards or the table"]
    local zoneB = Th.Button(f, "", 70, function() V.byZone = not V.byZone; f:Refresh() end, false, 22); zoneB:SetPoint("LEFT", listB, "RIGHT", 4, 0)
    local markB = Th.Button(f, L["Mark all spots"], 100, nil, false, 22); markB:SetPoint("LEFT", zoneB, "RIGHT", 4, 0)
    markB.tip = L["Pins every spot of the shown farms on the world map (up to 24); the arrow goes to the nearest"]
    local function menu(self, entries) local CB = ns.Crafts; if CB and CB.Menu then CB.Menu(self, entries) else for i, e in ipairs(entries) do if e.on then entries[i % #entries + 1].func(); return end end end end
    local ahB = Th.Button(f, "", 136, nil, false, 22); ahB:SetPoint("TOPLEFT", 12, -34)
    ahB.tip = L["Prices from this auction house: your own scans and their history; the site's estimate only where you have none"]
    ahB:SetScript("OnClick", function(self)
        local set = function(k) return function() V.key = k; f:Refresh() end end
        menu(self, { { text = L["Alliance auction house"], on = V.key == nil, func = set(nil) }, { text = L["Blackwater auction house"], on = V.key == "Neutral", func = set("Neutral") } })
    end)
    local valB = Th.Button(f, "", 126, nil, false, 22); valB:SetPoint("LEFT", ahB, "RIGHT", 4, 0)
    valB.tip = L["Best: per item the AH (after the cut and deposit) or the vendor, whichever pays more"]
    valB:SetScript("OnClick", function(self)
        local l = {}
        for _, m in ipairs(F.MODES) do local k = m[1]; l[#l + 1] = { text = L[m[2]], on = V.mode == k, func = function() V.mode = k; f:Refresh() end } end
        menu(self, l)
    end)
    local count = Th.Text(f, "", Th.C.muted); count:SetPoint("LEFT", valB, "RIGHT", 10, 0); count:SetPoint("RIGHT", f, "RIGHT", -12, 0)
    count:SetJustifyH("RIGHT"); count:SetWordWrap(false)
    -- footer: the short credit line + Credits (the full text in a panel over the page)
    local credB = Th.Button(f, L["Credits"], 64, nil, false, 18); credB:SetPoint("BOTTOMRIGHT", -12, 4)
    local credit = Th.Text(f, L["Data: QuestieDB, OneForAll, Everloot, the guild site"], Th.C.muted); credit:SetPoint("BOTTOMLEFT", 14, 8)
    credit:SetPoint("RIGHT", credB, "LEFT", -8, 0); credit:SetWordWrap(false)
    local credP = Th.Panel(f, Th.C.bg, Th.C.border); credP:SetPoint("TOPLEFT", 40, -60); credP:SetPoint("BOTTOMRIGHT", -40, 30); credP:Hide()
    if credP.SetFrameLevel then credP:SetFrameLevel((num(f.GetFrameLevel and f:GetFrameLevel()) or 1) + 30) end
    if credP.EnableMouse then credP:EnableMouse(true) end
    local credH = Th.Heading(credP, L["Credits"], 14); credH:SetPoint("TOPLEFT", 12, -10)
    local credT = Th.Text(credP, "", Th.C.text); credT:SetPoint("TOPLEFT", 12, -34); credT:SetPoint("RIGHT", credP, "RIGHT", -12, 0)
    credT:SetJustifyV("TOP"); credT:SetSpacing(3)
    local credX = Th.Button(credP, L["Close"], 64, function() credP:Hide() end, false, 20); credX:SetPoint("BOTTOMRIGHT", -10, 10)
    credB:SetScript("OnClick", function() credP:SetShown(not credP:IsShown()) end)
    -- body: a scroll area of sections / card grids, and the table (List)
    local okS, sf = pcall(_G.CreateFrame, "ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    if not okS then sf = _G.CreateFrame("ScrollFrame", nil, f) end
    sf:SetPoint("TOPLEFT", 14, -64); sf:SetPoint("BOTTOMRIGHT", -30, 28)
    local child = _G.CreateFrame("Frame", nil, sf); child:SetSize(600, 1)
    sf:SetScrollChild(child)
    if sf.EnableMouseWheel then sf:EnableMouseWheel(true) end
    sf:SetScript("OnMouseWheel", function(self, d)
        local top = max(0, (num(child:GetHeight()) or 0) - (num(self:GetHeight()) or 0))
        self:SetVerticalScroll(max(0, min(top, (num(self:GetVerticalScroll()) or 0) - d * 40)))
    end)
    local cards, heads, subs, mores, empties, tops = {}, {}, {}, {}, {}, {}
    local function pool(t, i, make) if not t[i] then t[i] = make() end return t[i] end
    local topH = Th.Section(child, "", 0, 0)
    local topFoot = Th.Text(child, "", Th.C.muted); topFoot:SetWordWrap(false)
    -- your top 15: the popup's rows (F.PaintRankRow) and its title and footer sentence
    local function topPanel(b, y, W)
        topH:ClearAllPoints(); topH:SetPoint("TOPLEFT", 0, -y); topH:SetText(L[F.PopupTitle(b.top, b.prevTop)]); topH:Show(); if topH.line then topH.line:Show() end
        y = y + 22
        local best = 0
        for _, e in ipairs(b.top) do if not e.learning then best = max(best, e.perKill) end end
        for i, e in ipairs(b.top) do
            local r = pool(tops, i, function() local x = _G.CreateFrame("Frame", nil, child); x:SetHeight(18); return x end)
            r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -y); r:SetWidth(W)
            F.PaintRankRow(Th, r, i, e, best, W); r:Show()
            y = y + 20
        end
        for i = #b.top + 1, #tops do tops[i]:Hide() end
        if #b.top == 0 then
            topFoot:SetText(L["Loot some mobs: each corpse you loot counts here (20 kills of a mob replace the estimate with your own drops)."])
        else topFoot:SetText(F.Footer(b.top, b.prevTop) .. (b.moved and ("  |cff9AA0AD" .. L["New prices from your auction scan moved your best mobs."] .. "|r") or "")) end
        topFoot:ClearAllPoints(); topFoot:SetPoint("TOPLEFT", 0, -(y + 2)); topFoot:SetPoint("RIGHT", child, "RIGHT", 0, 0); topFoot:Show()
        return y + 28
    end
    local function ceilRows(n, cols) return floor((n + cols - 1) / cols) end
    local onMap, onPlan = function(c) F.MarkCard(c) end, function(c) F.PlanCard(c) end
    -- list (table) view
    local tHead = {}
    do local x = 0; for _, c in ipairs(COLS) do local t = Th.Text(f, L[c[1]], Th.C.gold); t:SetPoint("TOPLEFT", 14 + x, -64); tHead[#tHead + 1] = t; x = x + c[2] end end
    local function makeRow(p)
        local r = _G.CreateFrame("Button", nil, p)
        r:SetHeight(20)
        local hl = Th.Fill(r, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
        r.c = {}
        local cx = 0
        for i, c in ipairs(COLS) do
            local t = r:CreateFontString(nil, "OVERLAY", i >= 3 and "TorporNum" or "TorporBody")
            t:SetPoint("LEFT", cx, 0); t:SetWidth(c[2] - 6); t:SetJustifyH("LEFT"); t:SetWordWrap(false)
            r.c[i] = t; cx = cx + c[2]
        end
        r.map = Th.Button(r, L["Map"], 40, function() if r.e and r.e.row then F.Mark(r.e.row) end end, false, 18); r.map:SetPoint("LEFT", cx, 0)
        r.plan = Th.Button(r, L["+ Plan"], 48, function() if r.e and r.e.row then F.Plan(r.e.row) end end, false, 18); r.plan:SetPoint("LEFT", r.map, "RIGHT", 4, 0)
        r:SetScript("OnEnter", function(self)
            local G, e = _G.GameTooltip, self.e
            if not (G and e and e.drop) then return end
            G:SetOwner(self, "ANCHOR_RIGHT"); pc(G.SetHyperlink, G, "item:" .. e.drop[1])
            if e.drop[4] then G:AddLine(string.format(L["Drop %% seen in %d loot windows (Everloot)"], e.drop[4]), 0.6, 0.63, 0.68, true)
            elseif e.row[1] == "m" then G:AddLine(L["Drop % assumed (the guild site's model): no observed sample"], 0.6, 0.63, 0.68, true) end
            G:Show()
        end)
        r:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        return r
    end
    local function render(r, i)
        local e = V.shown[i]
        r.e = e
        if e.head then
            for k = 1, #COLS do r.c[k]:SetText("") end
            r.c[1]:SetText("|cffF0B938" .. L[e.head] .. "|r  |cff9AA0AD" .. e.n .. "|r")
            r.map:Hide(); r.plan:Hide()
            return
        end
        local row, d = e.row, e.drop
        r.c[1]:SetText(label(row) .. " |cff9AA0AD" .. (V.items[d[1]] or ("#" .. d[1])) .. "|r")
        local s = F.Spots(row)[1]
        r.c[2]:SetText(L[row[3]] .. (s and string.format(" |cff9AA0AD%.0f, %.0f|r", s.x, s.y) or ""))
        r.c[3]:SetText(F.LevelText(row)); r.c[4]:SetText(F.DropText(d, row[1])); r.c[5]:SetText(coin(e.value)); r.c[6]:SetText(e.gph and coin(e.gph) or "")
        r.map:SetShown(s ~= nil and row[1] ~= "d"); r.plan:SetShown(s ~= nil and row[1] ~= "d")
    end
    local list = P.NewList(f, "TorporSimFarmsList", 12, 20, makeRow, render, 14, -82, 760).fill(nil, 28)
    local function level() return num(pc(_G.UnitLevel, "player")) or 1 end
    local function skills()
        local CB = ns.Crafts
        local live = CB and CB.LiveSkills and pc(CB.LiveSkills) or {}
        local function s(n) local x = live[n]; return type(x) == "table" and num(x.skill) or nil end
        return { herbalism = s("Herbalism"), mining = s("Mining"), skinning = s("Skinning") }
    end
    -- lay out blocks {head, sub, cards, more, id, empty} in the scroll child
    local function layout(blocks, data)
        local W = max(300, (num(sf:GetWidth()) or 0) > 50 and num(sf:GetWidth()) or (num(f:GetWidth()) or 700) - 44)
        child:SetWidth(W)
        local cols = F.Cols(W)
        local cw = max(F.MIN_CARD, floor((W - (cols - 1) * GAP) / cols))
        local y, nc, nh, nm, ne = 0, 0, 0, 0, 0
        for _, b in ipairs(blocks) do
            if b.top then y = topPanel(b, y, W) end
            if b.head then
                nh = nh + 1
                local h = pool(heads, nh, function() return Th.Section(child, "", 0, 0) end)
                h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, -y); h:SetText(L[b.head]); h:Show(); if h.line then h.line:Show() end
                local s = pool(subs, nh, function() local t = Th.Text(child, "", Th.C.muted); t:SetWordWrap(false); return t end)
                s:ClearAllPoints(); s:SetPoint("TOPLEFT", 0, -(y + 18)); s:SetPoint("RIGHT", child, "RIGHT", 0, 0); s:SetText(b.sub or ""); s:Show()
                y = y + (b.sub and b.sub ~= "" and 38 or 22)
            end
            local best = 0
            for _, d in ipairs(b.cards or {}) do best = max(best, num(d.gph) or 0) end
            for i, d in ipairs(b.cards or {}) do
                nc = nc + 1
                local c = pool(cards, nc, function() return newCard(child, Th, onMap, onPlan) end)
                local col, row = (i - 1) % cols, floor((i - 1) / cols)
                c:ClearAllPoints(); c:SetWidth(cw); c:SetPoint("TOPLEFT", col * (cw + GAP), -(y + row * (F.CARD_H + GAP)))
                layoutCard(c, cw); bindCard(c, d, best, data); c:Show()
            end
            local n = #(b.cards or {})
            if n > 0 then y = y + ceilRows(n, cols) * (F.CARD_H + GAP) end
            if b.empty and n == 0 then
                ne = ne + 1
                local s = pool(empties, ne, function() local t = Th.Text(child, "", Th.C.text); t:SetWordWrap(false); return t end)
                s:ClearAllPoints(); s:SetPoint("TOPLEFT", 0, -y); s:SetPoint("RIGHT", child, "RIGHT", 0, 0); s:SetText(b.empty); s:Show()
                y = y + 22
            end
            if b.more and b.more > 0 then
                nm = nm + 1
                local m = pool(mores, nm, function() return Th.Button(child, "", 140, nil, false, 22) end)
                m:ClearAllPoints(); m:SetPoint("TOPLEFT", 0, -y); m:SetText(string.format(L["Show %d more"], b.more))
                local id = b.id
                m:SetScript("OnClick", function() V.more[id] = true; f:Refresh() end); m:Show()
                y = y + 30
            end
            y = y + 10
        end
        local hasTop = false
        for _, b in ipairs(blocks) do if b.top then hasTop = true end end
        if not hasTop then topH:Hide(); if topH.line then topH.line:Hide() end; topFoot:Hide(); for _, r in ipairs(tops) do r:Hide() end end
        for i = nc + 1, #cards do cards[i]:Hide() end
        for i = nh + 1, #heads do heads[i]:Hide(); if heads[i].line then heads[i].line:Hide() end end
        for i = nh + 1, #subs do subs[i]:Hide() end
        for i = nm + 1, #mores do mores[i]:Hide() end
        for i = ne + 1, #empties do empties[i]:Hide() end
        child:SetHeight(max(1, y))
    end
    function f.Refresh()
        pcall(function()
            local data = F.Data()
            V.items = data and data.items or {}
            local src = F.Sources(V.key)
            local price = F.Valuer({ key = V.key, mode = V.mode, src = src })
            local searching = V.q:gsub("%s", "") ~= ""
            listB:SetText(V.list and L["Cards"] or L["List"]); listB:SetShown(searching)
            zoneB:SetText(V.byZone and ("|cffF0B938" .. L["By Zone"] .. "|r") or L["By Zone"]); zoneB:SetShown(searching)
            ahB:SetText((V.key and L["Prices: Blackwater"] or L["Prices: Alliance"]) .. " v")
            for _, m in ipairs(F.MODES) do if m[1] == V.mode then valB:SetText(L[m[2]] .. " v") end end
            local c = data and data.counts or {}
            local M = ns.Market
            local age = src.at and (string.format(L["Prices: your scan %s ago"], M and M.Age and M.Age((src.now or 0) - src.at) or "?")) or L["Prices: no scan of this AH yet (site estimate)"]
            count:SetText(data and (age .. "  ·  " .. string.format(L["%d items, %d spots"], c.items or 0, c.spots or 0)) or (ns.GD and ns.GD.INSTALL or L["Install TorporSim_Guild for the farm list"]))
            credT:SetText((data and data.credit or "") .. "\n\n" .. L["Values: per item the better of the AH (our own scans, after the cut and deposit) and the vendor; the guild site's estimate (TSM) only where we have no AH data. Gold per hour: the site's model (kills or nodes an hour). \"reported\" is a player's real figure."])
            local lv = level()
            local res = F.Rank(F.Search(data, V.q), price, lv)
            for i = #res, F.MAX + 1, -1 do res[i] = nil end
            V.res = res
            local tableView = searching and V.list
            list.show(tableView); for _, t in ipairs(tHead) do t:SetShown(tableView) end; sf:SetShown(not tableView)
            local blocks, shownCards = {}, {}
            if tableView then
                V.shown = V.byZone and F.ByZone(res) or res
                list.update(#V.shown)
            elseif searching then
                local groups = V.byZone and F.ByZone(res) or res
                local cur
                for _, e in ipairs(groups) do
                    if e.head then cur = { head = e.head, sub = string.format(L["%d results"], e.n), cards = {} }; blocks[#blocks + 1] = cur
                    else
                        if not cur then cur = { cards = {} }; blocks[#blocks + 1] = cur end
                        table.insert(cur.cards, F.EntryCard(e, V.items, price))
                    end
                end
                if #res == 0 then blocks[1] = { head = "No farms found", sub = L["Try an item (Mageweave Cloth), a zone (Arathi Highlands) or a mob (Dragonmaw)"] } end
            else
                local ctx = { level = lv, skills = skills(), price = price, own = function(name, skin) return F.OwnFor(name, price, skin) end }
                local d0 = _G.TorporSimDB
                local rk = type(d0) == "table" and type(d0.farmRank) == "table" and d0.farmRank or {}
                local top, moved = F.Movement(rk.prev, F.OwnRanking(F.Own(), price))
                blocks[#blocks + 1] = { top = top, moved = moved, prevTop = rk.prev and rk.prev[1] }
                for _, s in ipairs(data and F.Sections(data, ctx) or {}) do
                    local shown, more = F.Cut(s.cards, V.more[s.id])
                    blocks[#blocks + 1] = { head = s.title, sub = s.sub, cards = shown, more = more, id = s.id, empty = #s.cards == 0 and L["Nothing priced here at your level yet."] or nil }
                end
                local crafts = data and F.CraftCards(V.key) or {}
                blocks[#blocks + 1] = { head = "Craft to sell", sub = L["Your best crafts by profit after the AH cut (Crafts)"], cards = crafts,
                    empty = #crafts == 0 and L["No profitable recipe known yet: open your profession window once, or see Crafts."] or nil }
                if not data then blocks = { { head = "Gold farms", sub = ns.GD and ns.GD.INSTALL or L["Install TorporSim_Guild for the farm list"] } } end
            end
            for _, b in ipairs(blocks) do for _, d in ipairs(b.cards or {}) do shownCards[#shownCards + 1] = d end end
            V.cards = shownCards
            markB:SetScript("OnClick", function()
                local pts = {}
                for _, d in ipairs(V.cards) do for _, p in ipairs(d.spots or {}) do if #pts < 24 then pts[#pts + 1] = p end end end
                local Mk = ns.Marks
                if Mk and Mk.Set and #pts > 0 then pc(Mk.Set, pts) end
            end)
            if not tableView then layout(blocks, data) end
        end)
    end
    if f.HookScript then f:HookScript("OnSizeChanged", function() if f:IsVisible() then f.Refresh() end end) end
    F.page = f
    return f
end

---------------------------------------------------------------- farm lines on mob tooltips (owner 2026-12-09)
-- Up to 4 muted lines with yellow labels under a hostile or neutral NPC: Kills (red N/20 while learning, then "your data"), Greens /
-- Blues (1 in X kills, from your loot; "~" under 20 kills; hidden when none seen), Per kill (AH / vendor rule; your loot from 20
-- kills, else the pack's drops) with the notable top item, and its place in your top farms. Cached per npc until loot or prices change.
local Y, MUTED, RED = "|cffFFD100", "|cff9AA0AD", "|cffD92B2B"
local function lbl(k, v) return Y .. k .. "|r " .. MUTED .. v .. "|r" end
-- ctx = {name, own (record), row (pack row or nil), price(id) -> unit, src, quality(id), itemName(id), rank (1..15 or nil)} -> lines
function F.MobTipLines(ctx)
    local r, row = ctx.own, ctx.row
    local k = r and num(r.k) or 0
    if k == 0 and not row then return {} end
    local out = {}
    out[#out + 1] = k >= F.OWN_MIN and lbl("Kills:", string.format("%d · your data", k)) or (Y .. "Kills:|r " .. RED .. string.format("%d/%d", k, F.OWN_MIN) .. "|r")
    if k > 0 then
        local g, b = 0, 0
        for id, q in pairs(r.i or {}) do local ql = ctx.quality(id); if ql == 2 then g = g + q elseif ql == 3 then b = b + q end end
        local t, pre = {}, k < F.OWN_MIN and "~" or ""
        if g > 0 then t[#t + 1] = Y .. "Greens:|r " .. MUTED .. pre .. string.format("1 in %d kills", max(1, floor(k / g + 0.5))) .. "|r" end
        if b > 0 then t[#t + 1] = Y .. "Blues:|r " .. MUTED .. pre .. string.format("1 in %d", max(1, floor(k / b + 0.5))) .. "|r" end
        if #t > 0 then out[#out + 1] = table.concat(t, "  ") end
    end
    local v, parts, pctOf
    if k >= F.OWN_MIN then v, parts = F.OwnValue(r, ctx.price); pctOf = function(p) return (r.i[p.id] or 0) / k * 100 end
    elseif row then
        v, parts = rowValue(row, ctx.price)
        local pc_ = {}
        for _, d in ipairs(row[7] or {}) do pc_[d[1]] = num(d[2]) end
        pctOf = function(p) return pc_[p.id] or 0 end
    end
    if v and v > 0 then
        local t = (k >= F.OWN_MIN and "" or "~") .. F.Gold(v)
        local top
        for _, p in ipairs(parts or {}) do if not top or p.value > top.value then top = p end end
        if top and top.value >= v * 0.25 then
            local pct = pctOf(top)
            t = t .. string.format(" · Top: %s %s%%", ctx.itemName(top.id) or ("#" .. top.id), pct >= 10 and tostring(floor(pct + 0.5)) or string.format("%.1f", pct))
        end
        out[#out + 1] = lbl("Per kill:", t)
    end
    if ctx.rank then out[#out + 1] = MUTED .. string.format("#%d of your top farms", ctx.rank) .. "|r" end
    for i = #out, 5, -1 do out[i] = nil end
    return out
end
F.tipCache = {}
function F.ClearTipCache() F.tipCache = {} end
-- the lines for a unit token (nil for players, pets, guardians and friendly NPCs), cached per npc id
function F.UnitTipLines(unit)
    local S = ns.Settings
    if S and S.Get and S.Get("farmTips") == false then return nil end
    if pc(_G.UnitIsPlayer, unit) or pc(_G.UnitPlayerControlled, unit) then return nil end
    local react = num(pc(_G.UnitReaction, unit, "player"))
    if react and react > 4 then return nil end -- friendly
    local npc = F.NpcOf(pc(_G.UnitGUID, unit))
    if not npc then return nil end
    local c = F.tipCache[npc]
    if c then return c end
    local g = _G.TorporSimGuildData -- what is loaded already: a mouse-over never loads the guild data
    local data = type(g) == "table" and type(g.farms) == "table" and g.farms or nil
    local name = data and data.npcs and data.npcs[npc]
    if not name then F.tipCache[npc] = {}; return F.tipCache[npc] end
    local row
    for _, r in ipairs(data.rows or {}) do if r[2] == name and (r[1] == "m" or r[1] == "s") then row = r; break end end
    local price = F.Valuer({ src = F.Sources(nil) })
    local rank
    for i, e in ipairs(F.OwnRanking(F.Own(), price)) do if e.name == name then rank = i end end
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    c = F.MobTipLines({ own = F.Own()[name], row = row, price = price, rank = rank,
        quality = function(id) return num(select(3, pc(info, id))) end,
        itemName = function(id) return (data.items and data.items[id]) or pc(info, id) end })
    F.tipCache[npc] = c
    return c
end
function F.AddUnitTip(tip, unit)
    local lines = unit and F.UnitTipLines(unit)
    if not (lines and #lines > 0) then return end
    for _, l in ipairs(lines) do tip:AddLine(l) end
    pc(tip.Show, tip)
end
-- hooks only (a post-call or HookScript), never a replaced function: no taint
function F.HookTips()
    if F.hooked then return end
    F.hooked = true
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType and E.TooltipDataType.Unit then
        pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Unit, function(tip)
            pcall(function() if tip == _G.GameTooltip then local _, unit = tip:GetUnit(); F.AddUnitTip(tip, unit) end end)
        end)
        return "post"
    end
    local tip = _G.GameTooltip
    if tip and tip.HookScript then
        pcall(tip.HookScript, tip, "OnTooltipSetUnit", function(t) pcall(function() local _, unit = t:GetUnit(); F.AddUnitTip(t, unit) end) end)
        return "script"
    end
end
F.HookTips()

-- the post-scan popup and the panel (layout pattern after Blackthornes Farmer's popup; no code, art or text of it)
function F.PopupTitle(list, prevTop)
    local top = list and list[1]
    if top and prevTop and top.name ~= prevTop then return "New top farm · after your auction scan" end
    return "Your top farms · after your auction scan"
end
-- "<Mob> is your best farm now: 7s 50c a kill, 15% more than <next>." / "<Mob> stays your best farm: ..."
function F.Footer(list, prevTop)
    local a, b = list and list[1], list and list[2]
    if not a then return "" end
    local head = (prevTop and prevTop == a.name) and (a.name .. " stays your best farm: ") or (a.name .. " is your best farm now: ")
    local t = head .. F.Gold(a.perKill) .. " a kill"
    if b and (num(b.perKill) or 0) > 0 then
        t = t .. string.format(", %d%% more than %s", floor((a.perKill / b.perKill - 1) * 100 + 0.5), b.name)
    end
    return t .. "."
end
-- env = {combat, instance, setting (false: off)} -> the popup may show
function F.CanPopup(env) return env.setting ~= false and not env.combat and not env.instance end
function F.PopupEnv()
    local S = ns.Settings
    local inInst = pc(_G.IsInInstance)
    return { combat = pc(_G.InCombatLockdown) and true or false, instance = inInst and true or false, setting = S and S.Get and S.Get("farmPopup") }
end
F.POPUP_ROWS, F.POPUP_SECS = 5, 12
local MEDAL_C = { { 0.94, 0.73, 0.22 }, { 0.78, 0.78, 0.81 }, { 0.78, 0.51, 0.29 } }
-- one ranking row (rank, medal tile for the top 3, name, TOP on #1, movement, green bar against #1, per kill, kills) into frame r
local function paintRankRow(Th, r, i, e, best, w)
    if not r.tile then
        r.tile = Th.Fill(r, { 0.2, 0.2, 0.24, 1 }); r.tile:SetSize(18, 16); r.tile:SetPoint("LEFT", r, "LEFT", 0, 0)
        r.rank = Th.Text(r, "", Th.C.white); r.rank:SetPoint("CENTER", r.tile, "CENTER", 0, 0); r.rank:SetJustifyH("CENTER")
        r.name = Th.Text(r, "", Th.C.text); r.name:SetWordWrap(false)
        r.chip = Th.Text(r, "", Th.C.text); r.chip:SetWordWrap(false)
        r.track = Th.Fill(r, { 0.16, 0.17, 0.2, 1 }); r.fill = Th.Fill(r, { 0.3, 0.76, 0.42, 1 })
        r.per = Th.Text(r, "", Th.C.text); r.per:SetJustifyH("RIGHT"); r.per:SetWordWrap(false)
        r.kills = Th.Text(r, "", Th.C.muted); r.kills:SetJustifyH("RIGHT"); r.kills:SetWordWrap(false)
    end
    local m = MEDAL_C[i]
    if r.tile.SetVertexColor then if m then r.tile:SetVertexColor(m[1], m[2], m[3], 1) else r.tile:SetVertexColor(0.2, 0.2, 0.24, 1) end end
    r.rank:SetText((m and "|cff111111" or "") .. i .. (m and "|r" or ""))
    -- columns: tile 18 | name | chip 40 | bar | per kill 70 | kills 56
    local nameW = max(70, floor(w * 0.36))
    local barX = 24 + nameW + 4 + 40 + 4
    local barW = max(20, w - barX - 6 - 70 - 56)
    r.name:ClearAllPoints(); r.name:SetPoint("LEFT", r, "LEFT", 24, 0); r.name:SetWidth(nameW)
    r.name:SetText(e.learning and ("|cff9AA0AD" .. e.name .. "  " .. string.format(L["%d/%d kills: still learning"], e.kills, F.OWN_MIN) .. "|r") or e.name)
    r.chip:ClearAllPoints(); r.chip:SetPoint("LEFT", r, "LEFT", 24 + nameW + 4, 0); r.chip:SetWidth(40)
    local mv = e.move and e.move > 0 and ("|cff4CC26A+" .. e.move .. "|r") or e.move and e.move < 0 and ("|cffD92B2B" .. e.move .. "|r") or e.new and ("|cff66B3FF" .. L["new"] .. "|r") or ""
    r.chip:SetText(i == 1 and not e.learning and ("|cffF0B938" .. L["TOP"] .. "|r " .. mv) or mv)
    r.track:ClearAllPoints(); r.track:SetPoint("LEFT", r, "LEFT", barX, 0); r.track:SetSize(barW, 6)
    local frac = (not e.learning and best > 0) and min(1, e.perKill / best) or 0
    r.fill:ClearAllPoints(); r.fill:SetPoint("LEFT", r.track, "LEFT", 0, 0); r.fill:SetSize(max(1, barW * frac), 6); r.fill:SetShown(frac > 0)
    r.per:ClearAllPoints(); r.per:SetPoint("LEFT", r, "LEFT", barX + barW + 6, 0); r.per:SetWidth(70); r.per:SetText(F.Gold(e.perKill))
    r.kills:ClearAllPoints(); r.kills:SetPoint("LEFT", r.per, "RIGHT", 0, 0); r.kills:SetWidth(56); r.kills:SetText(string.format(L["%d kills"], e.kills))
end
F.PaintRankRow = paintRankRow
-- the popup: lower right above the action bars (never the top centre, where the game's zone and battleground text goes), movable
-- (position kept), hides after POPUP_SECS or on a click. -> true when shown
function F.ShowPopup(list, prevTop)
    local Th = ns.Theme
    if not (_G.CreateFrame and Th and list and list[1]) or not F.CanPopup(F.PopupEnv()) then return false end
    local f = F.popup
    if not f then
        f = Th.Panel(_G.UIParent, Th.C.bg, Th.C.border, "Button"); F.popup = f
        f:SetSize(380, 80); f:SetFrameStrata("DIALOG")
        if f.SetMovable then f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton") end
        f:SetScript("OnDragStart", function(self) self:StartMoving() end)
        f:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            local _, _, _, x, y = self:GetPoint(1)
            local d = _G.TorporSimDB
            if type(d) == "table" then d.farmPopupPos = { num(x) or 0, num(y) or 0 } end
        end)
        f:SetScript("OnClick", function(self) self:Hide() end)
        f.title = Th.Heading(f, "", 12); f.title:SetPoint("TOPLEFT", 10, -8); f.title:SetPoint("RIGHT", f, "RIGHT", -10, 0); f.title:SetWordWrap(false)
        f.foot = Th.Text(f, "", Th.C.text); f.foot:SetPoint("BOTTOMLEFT", 10, 8); f.foot:SetPoint("RIGHT", f, "RIGHT", -10, 0); f.foot:SetJustifyV("TOP")
        f.rows = {}
    end
    f:ClearAllPoints()
    local pos = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.farmPopupPos
    if type(pos) == "table" then f:SetPoint("BOTTOMRIGHT", _G.UIParent, "BOTTOMRIGHT", pos[1], pos[2]) else f:SetPoint("BOTTOMRIGHT", _G.UIParent, "BOTTOMRIGHT", -60, 170) end
    f.title:SetText(L[F.PopupTitle(list, prevTop)])
    local n = min(#list, F.POPUP_ROWS)
    local best = 0
    for _, e in ipairs(list) do if not e.learning then best = max(best, e.perKill) end end
    for i = 1, n do
        local r = f.rows[i] or _G.CreateFrame("Frame", nil, f); f.rows[i] = r
        r:SetSize(360, 18); r:ClearAllPoints(); r:SetPoint("TOPLEFT", 10, -28 - (i - 1) * 20)
        paintRankRow(Th, r, i, list[i], best, 360); r:Show()
    end
    for i = n + 1, #f.rows do f.rows[i]:Hide() end
    f.foot:SetText(F.Footer(list, prevTop))
    f:SetHeight(28 + n * 20 + 40)
    f:Show()
    local token = {}
    f.token = token
    local C = _G.C_Timer
    if C and C.After then C.After(F.POPUP_SECS, function() if f.token == token then f:Hide() end end) end
    return true
end
-- a finished scan (AH.lua) and guild prices (GuildPrices.lua) fire MARKET: your top 15 is re-ranked with the scan's prices (a toast when
-- places moved) and the page re-values while it is shown
function F.OnMarket()
    F.ClearTipCache()
    local A = ns.AH
    local st = A and A.Latest and pc(A.Latest)
    if next(F.Own()) then
        local list, moved = F.Rerank(F.Valuer({ src = F.Sources(nil) }), type(st) == "table" and num(st.at) or nil)
        local rk = _G.TorporSimDB.farmRank or {}
        if moved then pcall(F.ShowPopup, list, rk.prev and rk.prev[1]) end
    end
    local p = F.page
    if p and p.IsVisible and p:IsVisible() then pcall(p.Refresh, p) end
end
if ns.On then ns.On("MARKET", function() F.OnMarket() end) end
-- your loot: LOOT_OPENED / LOOT_READY (both may fire; the GUID counts once); a Skinning cast marks the next corpse window as skinning
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "LOOT_OPENED", "LOOT_READY", "UNIT_SPELLCAST_SUCCEEDED" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e, unit, _, spell)
        if e == "UNIT_SPELLCAST_SUCCEEDED" then
            if unit == "player" then
                local n = pc((_G.C_Spell and _G.C_Spell.GetSpellName) or _G.GetSpellInfo, spell)
                if n == F.SKIN_SPELL then F.skinAt = num(pc(_G.GetTime)) end
            end
            return
        end
        local d = F.Data()
        if d and d.npcs then pcall(F.OnLoot, d.npcs) end
    end)
end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("farms", L["Farm"], function(pane) pg = F.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end
