-- TorporSim: your own AH lists on the guild site (owner 2026-12-09): the Shopping list (Shop.lua's "Added by hand" lines) and Plan to
-- sell (Sell.lua: Transfer jobs of kind "sell"), synced both ways with Me > Only you > Gold on aggro.torpor.dk.
-- Down: TorporSync writes the site's lists into TorporSim_Guild/Sync.lua (TorporSimSync.lists, JSON; torporsync/src/mylists.rs).
-- Up: the lists ride in the export's personal block (Personal.lua, consent "personal"), which TorporSync uploads.
-- The account keeps a mirror (TorporSimDB.myLists = { shop = {[id] = {q, m, n, s, u, d}}, sell = {[id] = {q, c, u, d}} }): last write wins
-- per item by u (unix s, in the server's time: the PC clock is corrected by TorporSync's fetch; a tie keeps what is there, except a delete
-- beats a live one), a delete stays as a tombstone {d = true, u} for TOMB_DAYS (at most MAX_TOMBS, more than MAX_LIVE) to reach the other side.
-- Each local view (this character's shopping lines; the account's sell jobs) remembers, in the mirror's own file, the mirror's u it last took (applied): a view
-- that differs from the mirror it took is a local edit (the mirror takes it, u = now); a mirror newer than what the view took wins.
-- applied holds u for a live item the view took, -u for a delete it took (a pruned tombstone: a view that took the item deletes it, one
-- that took the delete keeps a re-add). The shopping views' applied carries the character file's epoch: a lost character file starts over.
-- ponytail: a live-vs-live tie keeps the mirror's copy while the server keeps the site's (same-second edits only; the next edit settles it).
-- ponytail: no local edit times, so an edit in game and a site edit of the same item between two syncs: the game wins (its export is stamped later).
-- Pure rules tested in tests/mylists_test.lua.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local ML = {}
ns.MyLists = ML

local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function int(v, lo, hi) v = num(v); if v and v == math.floor(v) and v >= lo and v <= hi then return v end end
local function str(v, max) if type(v) == "string" and #v >= 1 and #v <= max and not v:find("[%c|]") then return v end end
local floor, max = math.floor, math.max
ML.MAX_LIVE, ML.MAX_TOMBS, ML.TOMB_DAYS, ML.MAX_IN = 200, 400, 60, 600

---------------------------------------------------------------- rules (pure)
-- one server item {id, qty, maxEach, note, source, char, updated, del} -> id, mirror entry | nil
function ML.Entry(kind, x)
    if type(x) ~= "table" then return nil end
    local id, u = int(x.id, 1, 9999999), int(x.updated, 1500000000, 4e9)
    if not (id and u) then return nil end
    if x.del == true then return id, { d = true, u = u } end
    local q = int(x.qty, 1, 10000)
    if not q then return nil end
    if kind == "shop" then
        if x.maxEach ~= nil and not int(x.maxEach, 0, 1e10) then return nil end
        if x.note ~= nil and not str(x.note, 320) then return nil end -- bytes: the server counts 80 UTF-16 units
        return id, { q = q, m = int(x.maxEach, 0, 1e10), n = str(x.note, 320), s = (x.source == "site" or x.source == "addon") and x.source or nil, u = u }
    end
    if x.char ~= nil and not str(x.char, 256) then return nil end
    return id, { q = q, c = str(x.char, 256), u = u }
end
local function live(m) local n = 0; for _, e in pairs(m) do if not e.d then n = n + 1 end end return n end
-- the site's items into the mirror: newer wins, a tie only when it is a delete over a live one; no new live item over MAX_LIVE
function ML.Merge(mirror, kind, items)
    local n = live(mirror)
    for i, x in ipairs(type(items) == "table" and items or {}) do
        if i > ML.MAX_IN then break end
        local id, e = ML.Entry(kind, x)
        local cur = id and mirror[id]
        if e and (not cur or e.u > cur.u or (e.u == cur.u and e.d and not cur.d)) then
            local wasLive = cur and not cur.d
            if e.d or wasLive or n < ML.MAX_LIVE then
                mirror[id] = e
                n = n + (e.d and 0 or 1) - (wasLive and 1 or 0)
            end
        end
    end
end
-- tombstones: TOMB_DAYS days, at most MAX_TOMBS (the oldest go)
function ML.Prune(mirror, now)
    local t = {}
    for id, e in pairs(mirror) do
        if e.d then if e.u < now - ML.TOMB_DAYS * 86400 then mirror[id] = nil else t[#t + 1] = id end end
    end
    if #t > ML.MAX_TOMBS then
        table.sort(t, function(a, b) return mirror[a].u > mirror[b].u end)
        for i = ML.MAX_TOMBS + 1, #t do mirror[t[i]] = nil end
    end
end
local SAME = { shop = function(l, e) return l.q == e.q and l.m == e.m and (l.n or "") == (e.n or "") end,
    sell = function(l, e) return l.q == e.q end } -- the character is where it is planned, not a change (the site names it "First Surname")
-- three-way: mirror, view {[id] = {q, ...}}, applied {[id] = u | -u the view took}; apply(op "set" | "del", id, entry) -> true when done
function ML.Reconcile(kind, mirror, view, applied, now, apply)
    local ids, same = {}, SAME[kind]
    for id in pairs(mirror) do ids[id] = true end
    for id in pairs(view) do ids[id] = true end
    for id in pairs(ids) do
        local e, l = mirror[id], view[id]
        local a = applied[id]
        if e and a ~= (e.d and -e.u or e.u) then -- the mirror changed since this view took it (the site, another character): it wins
            local ok = true
            if e.d then if l then ok = apply("del", id) end
            elseif not (l and same(l, e)) then ok = apply("set", id, e) end
            applied[id] = ok and (e.d and -e.u or e.u) or nil
        elseif l and not e and (a or 0) > 0 then -- took the item once, its tombstone pruned since: it was deleted
            if apply("del", id) then applied[id] = nil end
        elseif l and (not e or e.d or not same(l, e)) then -- added or edited here
            local u = max(now, e and e.u + 1 or 0)
            local n = {}
            for k, v in pairs(l) do n[k] = v end
            n.u, n.s = u, kind == "shop" and "addon" or nil
            mirror[id], applied[id] = n, u
        elseif e and not e.d and not l then -- removed here
            local u = max(now, e.u + 1)
            mirror[id], applied[id] = { d = true, u = u }, -u
        elseif not e then applied[id] = nil end
    end
end
-- the mirror -> the export's list: {id, qty, maxEach, note, updated} | {id, char, ...} | {id, del = true, updated}, newest first
function ML.Items(kind, mirror)
    local out = {}
    for id, e in pairs(mirror) do
        if e.d then out[#out + 1] = { id = id, del = true, updated = e.u }
        elseif kind == "shop" then out[#out + 1] = { id = id, qty = e.q, maxEach = e.m, note = e.n, updated = e.u }
        else out[#out + 1] = { id = id, qty = e.q, char = e.c, updated = e.u } end
    end
    table.sort(out, function(a, b) if a.updated ~= b.updated then return a.updated > b.updated end return a.id < b.id end)
    return out
end

---------------------------------------------------------------- client side
-- the server's clock: the PC's plus the skew TorporSync's fetch showed (lists.pc on this PC, lists.now on the server, same moment)
local function now() local ok, t = pcall(_G.time); local d = _G.TorporSimDB; local sk = type(d) == "table" and type(d.myLists) == "table" and num(d.myLists.skew) or 0
    return floor((num(ok and t) or os.time()) + sk) end
function ML.DB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    d.myLists = type(d.myLists) == "table" and d.myLists or {}
    local m = d.myLists
    for _, k in ipairs({ "shop", "sell", "sellApplied" }) do m[k] = type(m[k]) == "table" and m[k] or {} end
    return m
end
-- per character, kept next to the mirror (a lost account file never deletes through the character's lines) and tied to the character
-- file's epoch (a lost character file starts its applied over: the mirror's items come back, nothing is read as removed)
local function shopApplied()
    local m, ok, n = ML.DB(), pcall(_G.UnitName, "player")
    local ok2, r = pcall(_G.GetRealmName)
    local k = tostring(ok and n or "?") .. "-" .. tostring(ok2 and r or "?")
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.myListsEpoch) ~= "string" then c.myListsEpoch = tostring(now()) .. "." .. tostring(math.random(1, 1e9)) end
    m.shopApplied = type(m.shopApplied) == "table" and m.shopApplied or {}
    local a = m.shopApplied[k]
    if type(a) ~= "table" or a.epoch ~= c.myListsEpoch or type(a.ids) ~= "table" then a = { epoch = c.myListsEpoch, ids = {} }; m.shopApplied[k] = a end
    return a.ids
end
-- the views against the mirror (both ways), then the tombstones pruned
function ML.Sync()
    local m, t = ML.DB(), now()
    local S, P = ns.Shop, ns.Sell
    if S and S.SyncView then ML.Reconcile("shop", m.shop, S.SyncView(), shopApplied(), t, S.SyncApply) end
    if P and P.SyncView then ML.Reconcile("sell", m.sell, P.SyncView(), m.sellApplied, t, P.SyncApply) end
    ML.Prune(m.shop, t); ML.Prune(m.sell, t)
end
-- TorporSimSync.lists (the site's lists, as TorporSync last fetched them) -> the mirror, then the views. Once a session.
function ML.Ingest()
    if ML.ingested then return false end
    local s = _G.TorporSimSync
    local j = type(s) == "table" and type(s.lists) == "string" and #s.lists <= 96 * 1024 and s.lists
    if not (j and ns.JsonDecode) then return false end
    local ok, v = pcall(ns.JsonDecode, j)
    if not (ok and type(v) == "table") then return false end
    ML.ingested = true
    local m, at = ML.DB(), num(v.now)
    if at and at ~= num(m.seenNow) then -- a snapshot taken before (TorporSync stopped, a failed fetch kept it) is not taken again
        m.seenNow = at
        if num(v.pc) and math.abs(at - v.pc) < 7 * 86400 then m.skew = at - v.pc end
        ML.Merge(m.shop, "shop", v.shop); ML.Merge(m.sell, "sell", v.sell)
    end
    ML.Sync()
    return true
end
-- for Personal.Export: the lists after a sync
function ML.Export()
    ML.Sync()
    local m = ML.DB()
    return { shop = ML.Items("shop", m.shop), sell = ML.Items("sell", m.sell) }
end

-- at login (and after combat): load TorporSim_Guild (it carries Sync.lua) and take the site's lists
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
        pcall(f.RegisterEvent, f, "PLAYER_REGEN_ENABLED")
        f:SetScript("OnEvent", function()
            local IL = _G.InCombatLockdown
            if ML.ingested or (type(IL) == "function" and IL()) then return end
            local GD = ns.GD
            if GD and GD.Installed and GD.Installed() and GD.Data then pcall(GD.Data) end
            if not pcall(ML.Ingest) or not ML.ingested then pcall(ML.Sync) end
        end)
    end)
end
