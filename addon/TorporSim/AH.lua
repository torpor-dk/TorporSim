-- TorporSim: /tsim ah. One full auction house scan (getAll: C_AuctionHouse.ReplicateItems, else QueryAuctionItems with getAll),
-- read BATCH rows per frame and only out of combat, aggregated per item (min and quantity-weighted median unit buyout, total
-- quantity) and kept in TorporSimDB.ah["Realm-Faction"]: the last scan, its listing distribution per item (dist, last scan only) and a
-- min/median history (one point per scan, the newest per hour, up to 60 points within 30 days: {at, min, median, qty}).
-- Faction = the auction house scanned: "Neutral" in Booty Bay, Gadgetzan, Everlook and Steamwheedle Port (zone name), else the player's.
-- Exported as TSIM-AH1 strings for aggro.torpor.dk (POST /api/ah/scan), split so each stays under the server's 256 KB cap.
-- Every client call runs under pcall; a missing API only means no scan. Nothing protected is called.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local A = {}
ns.AH = A

local BATCH, COOLDOWN, TIMEOUT, NO_GETALL = 500, 900, 120, 15 -- NO_GETALL: seconds without a getAll answer before the browse search -- rows per frame; getAll cooldown (s); seconds to wait for the scan result
local HIST_DAYS, HIST_MAX, DIST_N = 30, 60, 8 -- history: days kept, points kept; dist: price buckets per item
local CHUNK_JSON = 180000 -- JSON bytes per string: base64 makes 240,000 chars, under the server's 262,144 (256 KB)
local MAX_ITEMS = 20000   -- the server's item cap per TSIM-AH1 string

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local Safe = ns.Safe or tonumber
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return NS(a), NS(b), NS(c) end end
local function now() return tonumber((pc(_G.time))) or 0 end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end
local function after(sec, fn) local T = _G.C_Timer; if T and T.After then pcall(T.After, sec, fn) end end

-- the neutral (goblin) auction houses, by the English sub-zone/zone name
-- ponytail: English client names only; another locale reads as the player's faction AH until the names are added here
local NEUTRAL = { ["Booty Bay"] = true, ["Gadgetzan"] = true, ["Everlook"] = true, ["Steamwheedle Port"] = true }
-- the auction house open now: "Neutral" by the zone name, else by the auctioneer ("npc": Alliance / Horde, none = a goblin),
-- else the player's faction
function A.Faction()
    for _, f in ipairs({ "GetMinimapZoneText", "GetSubZoneText", "GetZoneText" }) do -- by name: a missing one must not end the list
        if NEUTRAL[pc(_G[f]) or ""] then return "Neutral" end
    end
    if pc(_G.UnitExists, "npc") then
        local npc = pc(_G.UnitFactionGroup, "npc")
        if npc == "Alliance" or npc == "Horde" then return npc end
        if npc == nil or npc == "Neutral" then return "Neutral" end
    end
    return A.Mine()
end
function A.Mine() return pc(_G.UnitFactionGroup, "player") or "?" end -- the player's faction AH key

-- TorporSimDB.ah["Realm-Faction"] = {realm, faction, ah (= faction: the AH key "Alliance" | "Horde" | "Neutral"), at, items = {[id] = {min, median, qty}}, hist = {[id] = {{at, min, median, qty}}},
-- dist = {[id] = {unit1, qty1, unit2, qty2, ...}}, scans = {{at, auctions, items, seconds}}}; items[id] also has mv (market
-- value) and n (auctions; not for a browse scan); history points {at, min, median, qty, mv}
-- TorporSimDB.ahLastQuery: the getAll cooldown is the client's, not one auction house's
function A.Store(faction)
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.ah) ~= "table" then d.ah = {} end
    local realm = pc(_G.GetRealmName) or "?"
    faction = faction or A.Faction()
    local k = realm .. "-" .. faction
    if type(d.ah[k]) ~= "table" then d.ah[k] = { realm = realm, faction = faction } end
    d.ah[k].ah = faction
    d.ah[k].region = d.ah[k].region or (ns.Region and ns.Region())
    if type(d.ah[k].hist) ~= "table" then d.ah[k].hist = {} end
    return d.ah[k]
end

-- this realm's scan list of one auction house (key "Alliance" | "Horde" | "Neutral"), nil when it has none. No key: the AH open
-- now (A.openKey), else the player's faction AH, else the newest list of any (a player who only scans in Booty Bay)
function A.Latest(key)
    local d, realm = _G.TorporSimDB, pc(_G.GetRealmName) or "?"
    local all = type(d) == "table" and type(d.ah) == "table" and d.ah or {}
    local function get(k)
        local st = all[realm .. "-" .. k]
        if type(st) == "table" and type(st.items) == "table" then st.ah = st.ah or st.faction or k; return st end -- older saves: ah = faction
    end
    if key then return get(key) end
    local st = get(A.open and A.openKey or A.Mine())
    if st then return st end
    local best
    for _, x in pairs(all) do
        if type(x) == "table" and x.realm == realm and type(x.items) == "table" and (not best or (tonumber(x.at) or 0) > (tonumber(best.at) or 0)) then best = x end
    end
    if best then best.ah = best.ah or best.faction end
    return best
end
-- the other list of st: the neutral one for a faction list, the player's faction list for the neutral one; nil when not scanned
function A.Other(st)
    if type(st) ~= "table" then return nil end
    return A.Latest((st.ah or st.faction) == "Neutral" and A.Mine() or "Neutral")
end

---------------------------------------------------------------- aggregation
-- one auction row: acc[id] = {qty = all listed, bq = qty with a buyout, p = {{unit, count}}}
function A.Add(acc, id, count, buyout)
    id, count, buyout = Safe(id), Safe(count), Safe(buyout)
    if not id or id <= 0 or not count or count <= 0 then return end
    local e = acc[id]
    if not e then e = { qty = 0, bq = 0, p = {} }; acc[id] = e end
    e.qty = e.qty + count
    if buyout and buyout > 0 then
        e.p[#e.p + 1] = { math.floor(buyout / count + 0.5), count }
        e.bq = e.bq + count
    end
end

-- -> {[id] = {min, median, qty}}, dist; items listed with no buyout at all are left out (no price). Median: weighted by quantity,
-- the lower one on a tie (10 x1 + 20 x1 -> 10; one stack of 5 at 10 + one at 100 -> 10).
-- dist[id] = flat {unit, qty, unit, qty, ...}: the DIST_N cheapest distinct unit prices with the quantity listed at each. Dearer
-- listings are dropped, not merged (a merged last bucket would claim a price nobody asked). Flat: one table per item keeps
-- SavedVariables small (~7,000 items). A browse row is one {minPrice, totalQuantity}, so the browse scan gives one bucket.
function A.Summarize(acc)
    local out, dist = {}, {}
    for id, e in pairs(acc) do
        if #e.p > 0 then
            table.sort(e.p, function(a, b) return a[1] < b[1] end)
            local cum, mid = 0, e.p[#e.p][1]
            for _, x in ipairs(e.p) do
                cum = cum + x[2]
                if cum * 2 >= e.bq then mid = x[1]; break end
            end
            -- market value: the average unit price of the cheapest 15% of the priced units (a browse row: its min)
            local want, got, sum = math.max(1, math.ceil(e.bq * 0.15)), 0, 0
            for _, x in ipairs(e.p) do
                local take = math.min(x[2], want - got)
                got, sum = got + take, sum + take * x[1]
                if got >= want then break end
            end
            out[id] = { min = e.p[1][1], median = mid, qty = e.qty, mv = math.floor(sum / got + 0.5), n = #e.p }
            local d = {}
            for _, x in ipairs(e.p) do
                if d[#d - 1] == x[1] then d[#d] = d[#d] + x[2]
                elseif #d < DIST_N * 2 then d[#d + 1] = x[1]; d[#d + 1] = x[2]
                else break end
            end
            dist[id] = d
        end
    end
    return out, dist
end

-- keeps the scan (and its dist) as the last one and adds one history point per item and scan; a scan in the same hour as the
-- item's newest point replaces it. Points older than 30 days go, and at most HIST_MAX stay. Old saves (one point per day) read the same.
-- ponytail: up to 60 points x every item seen; drop rarely seen items if SavedVariables grow too big
function A.Save(items, at, faction, dist)
    local st = A.Store(faction)
    st.at, st.items, st.dist = at, items, dist
    local cut, hour = at - HIST_DAYS * 86400, math.floor(at / 3600)
    for id, h in pairs(st.hist) do
        local keep = {}
        for _, p in ipairs(type(h) == "table" and h or {}) do if type(p) == "table" and (tonumber(p[1]) or 0) > cut then keep[#keep + 1] = p end end
        st.hist[id] = #keep > 0 and keep or nil
    end
    for id, p in pairs(items) do
        local h = st.hist[id] or {}
        st.hist[id] = h
        local last = h[#h]
        local point = { at, p.min, p.median, p.qty, p.mv }
        if last and math.floor((tonumber(last[1]) or 0) / 3600) == hour then h[#h] = point else h[#h + 1] = point end
        while #h > HIST_MAX do table.remove(h, 1) end
    end
    if ns.PriceHistory then pcall(ns.PriceHistory.Record, st, items, at) end -- the long history (14 days raw, then daily forever)
    return st
end

-- the last SCAN_LOG scans of this auction house: st.scans = {{at, auctions read, items priced, seconds taken}}, newest last
local SCAN_LOG = 10
function A.Log(st, e)
    if type(st.scans) ~= "table" then st.scans = {} end
    st.scans[#st.scans + 1] = e
    while #st.scans > SCAN_LOG do table.remove(st.scans, 1) end
end

---------------------------------------------------------------- export
-- -> list of TSIM-AH1 strings: {"ah" (the auction house: alliance | horde | neutral), "at", "faction" (alliance | horde | neutral), "items": [{"id", "median", "min", "qty"}], "realm" (type slug), "realmName",
-- "region", "v": 1} (keys sorted); raw: the JSON texts (TSIM-ALL1)
function A.Strings(st, raw)
    st = st or A.Latest()
    if type(st) ~= "table" or type(st.items) ~= "table" or not ns.PackString then return {} end
    local ids = {}
    for id in pairs(st.items) do if tonumber(id) then ids[#ids + 1] = tonumber(id) end end
    table.sort(ids)
    local J = ns.Json
    local head = '{"ah":' .. J.string((st.ah or st.faction or ""):lower()) .. ',"at":' .. J.number(st.at) .. ',"faction":' .. J.string((st.faction or ""):lower()) .. ',"items":['
    local slug = ns.RealmType and ns.RealmType(st.realm) or st.realm -- realm type (pvp, rp-pve, ...), else the realm name
    local tail = '],"realm":' .. J.string(slug or "") .. ',"realmName":' .. J.string(st.realm or "")
        .. (st.region and (',"region":' .. J.string(st.region)) or "") .. ',"v":1}'
    local out, parts, size = {}, {}, 0
    local function flush()
        local j = head .. table.concat(parts, ",") .. tail
        if #parts > 0 then out[#out + 1] = raw and j or ns.PackString("TSIM-AH1", j) end
        parts, size = {}, 0
    end
    for _, id in ipairs(ids) do
        local p = st.items[id]
        if type(p) ~= "table" or not (tonumber(p.min) and tonumber(p.median) and tonumber(p.qty)) then p = nil end -- damaged save
        local j = p and string.format('{"id":%d,"median":%d,"min":%d,"qty":%d}', id, p.median, p.min, p.qty)
        if j then
            if size + #j + 1 > CHUNK_JSON or #parts >= MAX_ITEMS then flush() end
            parts[#parts + 1] = j; size = size + #j + 1
        end
    end
    flush()
    return out
end

function A.ShowExport(n)
    local st = A.Latest()
    local list = A.Strings(st)
    if #list == 0 then return say("TorporSim AH: no scan yet. Open the auction house and type /tsim ah") end
    n = math.max(1, math.min(math.floor(tonumber(n) or 1), #list))
    local title = string.format(L["AH scan (%s) for aggro.torpor.dk: part %d of %d"], st.faction or "?", n, #list)
    if n < #list then title = title .. string.format(L[" (next: /tsim ah %d)"], n + 1) end
    local U = ns.UI
    if U and U.Show then U.Show(list[n], title) end
    return list[n]
end

---------------------------------------------------------------- scan
local scan -- {mode, at, faction, wait, total, i, acc}
function A.Running() return scan ~= nil end

local function mode()
    local C = _G.C_AuctionHouse
    if type(C) == "table" and type(C.ReplicateItems) == "function" and type(C.GetNumReplicateItems) == "function"
        and type(C.GetReplicateItemInfo) == "function" then return "replicate" end
    if type(_G.QueryAuctionItems) == "function" and type(_G.GetNumAuctionItems) == "function" and type(_G.GetAuctionItemInfo) == "function" then
        return "classic"
    end
end

-- rows of the last getAll snapshot the game still holds (ours or another addon's: Blackthornes TS asks for one on every visit);
-- the server answers a new request only every 15 minutes and may take well over 6 s to build it
local function held()
    local C = _G.C_AuctionHouse
    local ok, n = pcall(C and C.GetNumReplicateItems)
    return ok and math.floor(Safe(n) or 0) or 0
end
local function readHeld(s, n)
    s.mode, s.wait, s.total = "replicate", false, n
    say("TorporSim AH: reading %d auctions", n)
    if A.frame then A.frame:Show() end
    if A.PaintBars then A.PaintBars() end
end

-- seconds until the client allows the next full (getAll) scan, 0 when it does
function A.NextFullIn()
    return math.max(0, (tonumber(type(_G.TorporSimDB) == "table" and _G.TorporSimDB.ahLastQuery) or 0) + COOLDOWN - now())
end

-- -> true, mode | false, reason
function A.Ready()
    if scan then return false, L["a scan is already running"] end
    if not A.open then return false, L["open the auction house first"] end
    if inCombat() then return false, L["not in combat"] end
    local m = mode()
    if not m then return false, L["this client has no full-scan auction API"] end
    local left = (tonumber(type(_G.TorporSimDB) == "table" and _G.TorporSimDB.ahLastQuery) or 0) + COOLDOWN - now()
    if left > 0 and m == "replicate" and held() > 0 then return true, "held" end -- no new getAll now: the snapshot the game holds
    if left > 0 and m == "replicate" and type(_G.C_AuctionHouse.SendBrowseQuery) == "function" then return true, "browse" end -- else page by page
    if left > 0 then A.blocked = { at = now(), till = now() + left }; return false, string.format(L["the next full scan is allowed in %d:%02d"], math.floor(left / 60), left % 60) end
    if m == "classic" then
        local _, all = pc(_G.CanSendAuctionQuery)
        if not all then return false, L["the auction house does not allow a full scan right now"] end
    end
    return true, m
end

function A.Start()
    local ok, m = A.Ready()
    if not ok then
        say("TorporSim AH: %s", m)
        if not A.blocked or A.blocked.at ~= now() then A.failed = { at = now(), text = string.format(L["No scan: %s"], m) } end
        A.PaintBars()
        if not scan and A.Latest() then A.ShowExport(1) end
        return
    end
    local s = { mode = m, at = now(), faction = A.openKey or A.Faction(), wait = true, i = 0, total = 0, acc = {} }
    -- the bar shows the moment Scan is clicked (owner 2026-12-09: it came very late), before the request: the server can take a while
    scan, A.failed = s, nil
    A.PaintBars()
    local sent
    if m == "browse" or m == "held" then sent = true
    elseif m == "replicate" then sent = pcall(_G.C_AuctionHouse.ReplicateItems)
    else sent = pcall(_G.QueryAuctionItems, "", nil, nil, 0, nil, nil, true, false, nil) end
    if not sent then
        scan = nil
        A.failed = { at = now(), text = L["Scan failed: the auction house did not take the request"] }
        A.PaintBars()
        return say("TorporSim AH: the auction house did not take the scan request")
    end
    A.Store(s.faction)
    if m == "held" then readHeld(s, held())
    elseif m == "browse" then A.Browse(s)
    else _G.TorporSimDB.ahLastQuery = s.at; say("TorporSim AH: full scan requested, waiting for the auction house (up to a minute)") end
    if m == "replicate" then after(NO_GETALL, function()
        if scan ~= s or not s.wait or s.mode ~= "replicate" then return end
        local n = held()
        if n > 0 then readHeld(s, n) else A.Browse(s) end -- the game kept a snapshot (asked for within 15 min): read it
    end) end
    local function giveUp()
        if scan ~= s or not s.wait then return end
        if s.mode == "browse" and now() - (s.page or s.at) < 30 then return after(30, giveUp) end -- pages still coming in
        if (s.seen or 0) > 0 then -- a small auction house: its whole list fit in one page
            s.wait, s.total = false, s.seen
            if A.frame then A.frame:Show() end
            return
        end
        scan = nil; say("TorporSim AH: no answer from the auction house, try again later")
    end
    after(TIMEOUT, giveUp)
end

-- count, stack buyout, itemId of row i (1-based)
local function row(m, i)
    local _, ok, count, buyout, id -- local `_`: writing the global one taints
    if m == "browse" then
        local r = scan and scan.rows and scan.rows[i]
        if type(r) == "table" and type(r.itemKey) == "table" then
            local q, p = Safe(r.totalQuantity), Safe(r.minPrice)
            return q, q and p and p * q, r.itemKey.itemID -- the lowest unit price for the whole quantity: min = median
        end
        return
    elseif m == "replicate" then
        ok, _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = pcall(_G.C_AuctionHouse.GetReplicateItemInfo, i - 1)
    else
        ok, _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = pcall(_G.GetAuctionItemInfo, "list", i)
    end
    if ok then return count, buyout, id end
end

function A.Finish()
    local s = scan
    scan = nil
    if A.frame then A.frame:Hide() end
    if not s then return end
    local items, dist = A.Summarize(s.acc)
    local n, changes = 0, 0
    local prev = A.Latest(s.faction)
    prev = type(prev) == "table" and type(prev.items) == "table" and prev.items or {}
    for id, it in pairs(items) do
        n = n + 1
        if s.mode == "browse" then it.n = nil end -- one row per item: the number of auctions is unknown
        if not (type(prev[id]) == "table" and prev[id].min == it.min) then changes = changes + 1 end
    end
    A.lastDone = { at = now(), total = s.total, items = n, changes = changes, secs = math.max(0, now() - s.at), faction = s.faction }
    if n == 0 then return say("TorporSim AH: the scan returned no priced auctions; the last scan is kept") end
    local P = ns.Panels -- names, icons and quality of every priced item into the item-info cache (offline Browse, uncached names)
    if P and P.Remember then for id in pairs(items) do pcall(P.Remember, id) end end
    local st = A.Save(items, s.at, s.faction, dist)
    st.full = s.mode ~= "browse" or nil -- every listing read (getAll): its dist is a real ladder; a browse scan has one bucket per item (TorporSync uploads only full ones)
    local G = ns.GuildPrices -- guild price sharing (opt-in): the changed prices go to guildmates
    if G and G.OnScan then local ok, sh = pcall(G.OnScan, st, items, s.at); if ok and (tonumber(sh) or 0) > 0 then A.lastDone.shared = sh end end
    A.Log(st, { s.at, s.total, n, math.max(0, now() - s.at) })
    say("TorporSim AH: %s auction house scan done, %d auctions, %d items", s.faction, s.total, n)
    if ns.Fire then pcall(ns.Fire, "MARKET") end -- the Market tab and the AH dock read the new scan
    A.ShowExport(1)
end

-- one batch; the frame's OnUpdate calls it while a scan is being read
function A.Step()
    local s = scan
    if not s or s.wait or inCombat() then return end
    s.readAt = s.readAt or now()
    local last = math.min(s.total, s.i + BATCH)
    for i = s.i + 1, last do
        local count, buyout, id = row(s.mode, i)
        A.Add(s.acc, id, count, buyout)
    end
    s.i = last
    if last >= s.total then A.Finish() end
end

---------------------------------------------------------------- progress (owner 2026-12-09: a scan progress bar)
-- read from the scan itself (no polling of the AH API): the step while there is no count, then items read / total, the time left
-- from the rate so far; the done summary for a few seconds after; "Scan available in 12:34" after a refused start.
local function commas(n) local s = tostring(math.floor(n or 0)); repeat local k; s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0; return s end
local function mmss(t) t = math.max(0, math.floor(t)); return string.format("%d:%02d", math.floor(t / 60), t % 60) end
A.DONE_SHOW = 8
-- -> nil | {frac (0..1, nil = no count yet), text, cancel (a scan runs), alpha}
function A.Progress(t)
    t = t or now()
    local s = scan
    if s then
        local who = L[s.faction or "?"]
        if s.wait then
            return { text = s.mode == "browse" and string.format(L["Scanning %s AH: reading pages..."], who) or L["Starting scan... waiting for the server"], cancel = true, alpha = 1, pulse = true }
        end
        local done, total = s.i or 0, s.total or 0
        local p = { frac = total > 0 and done / total or 0, cancel = true, alpha = 1 }
        p.text = string.format(L["Scanning %s AH: %s / %s items (%d%%)"], who, commas(done), commas(total), math.floor(p.frac * 100))
        local el = s.readAt and (t - s.readAt) or 0
        if done > 0 and el > 0 and done < total then p.text = p.text .. "  " .. string.format(L["about %s left"], mmss((total - done) * el / done)) end
        if s.mode == "browse" or s.mode == "held" then
            local nf = A.NextFullIn()
            if nf > 0 then p.text = p.text .. "  |cff9AA0AD" .. string.format(L["full scan in %s"], mmss(nf)) .. "|r" end
        end
        return p
    end
    local B = ns.Browse
    if B and B.Waiting and B.Waiting() then return { text = L["Browse search: waiting for the auction house..."], alpha = 1 } end
    local d = A.lastDone
    if d and t - d.at < A.DONE_SHOW then
        return { frac = 1, alpha = math.min(1, (A.DONE_SHOW - (t - d.at)) / 2),
            text = string.format(L["Scan done: %s items, %s price changes, %ds"], commas(d.items), commas(d.changes), d.secs) .. (d.shared and ("  " .. L["shared with the guild"]) or "") }
    end
    local fl = A.failed
    if fl and t - fl.at < A.DONE_SHOW then return { frac = 0, alpha = 1, text = fl.text } end
    local b = A.blocked
    if b and t - b.at < A.DONE_SHOW and b.till > t then
        return { frac = 0, alpha = 1, text = string.format(L["Scan available in %s"], mmss(b.till - t)) }
    end
end
function A.Cancel()
    if not scan then return end
    scan = nil
    if A.frame then A.frame:Hide() end
    say("TorporSim AH: scan cancelled")
    A.PaintBars()
end
A.bars = {} -- every bar made: painted at once on Start (not on its next tick)
function A.PaintBars() for _, b in ipairs(A.bars) do pcall(b.Paint, b) end end
-- the bar: gold fill, the text over it, Cancel; it reads A.Progress four times a second while its parent is shown
function A.ProgressBar(parent, w)
    local T = ns.Theme
    if not (_G.CreateFrame and T and T.Bar) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetSize(w or 300, 20)
    local body = _G.CreateFrame("Frame", nil, f); body:SetAllPoints()
    local bg = T.Fill(body, T.C.bg, "BACKGROUND"); bg:SetAllPoints()
    local bar = T.Bar(body, w or 300, 16); bar:SetPoint("LEFT", 0, 0); bar:SetPoint("RIGHT", -70, 0)
    local txt = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); txt:SetPoint("LEFT", bar, "LEFT", 6, 0); txt:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
    txt:SetJustifyH("LEFT"); txt:SetWordWrap(false)
    local cancel = T.Button(body, L["Cancel"], 64, function() A.Cancel() end, false, 18); cancel:SetPoint("RIGHT", 0, 0)
    function f.Paint(_, t)
        local p = A.Progress(t)
        f.shown = p and true or false
        if not p then body:Hide(); return end
        body:Show(); body:SetAlpha(p.alpha or 1)
        if p.pulse then -- no count yet: a fill that moves (indeterminate)
            local g = tonumber(pc(_G.GetTime)) or os.clock()
            bar:Set(0.2 + 0.6 * (0.5 + 0.5 * math.sin(g * 3)), 1)
        else bar:Set(p.frac or 0, 1) end
        txt:SetText(p.text)
        cancel:SetShown(p.cancel and true or false)
    end
    f.body, f.txt = body, txt
    local acc = 0
    f:SetScript("OnUpdate", function(_, dt) acc = acc + (dt or 0); if acc >= 0.1 then acc = 0; pcall(f.Paint, f) end end)
    A.bars[#A.bars + 1] = f
    f:Paint()
    return f
end

-- WoW Forever's modern auction house may not answer getAll (TradeSkillMaster reads Forever through the browse search too):
-- an empty search, then RequestMoreBrowseResults until HasFullBrowseResults; one row per item
local BROWSE_SORTS -- built on first use: Enum exists only in game
function A.Browse(s)
    local C = _G.C_AuctionHouse
    if type(C.SendBrowseQuery) ~= "function" or type(C.GetBrowseResults) ~= "function" then return end
    local E = _G.Enum and _G.Enum.AuctionHouseSortOrder
    BROWSE_SORTS = BROWSE_SORTS or (E and { { sortOrder = E.Price, reverseSort = false }, { sortOrder = E.Name, reverseSort = false } } or {})
    s.mode = "browse"
    if pcall(C.SendBrowseQuery, { searchString = "", sorts = BROWSE_SORTS, filters = {} }) then
        say("TorporSim AH: reading the auction house page by page")
    elseif scan == s then
        scan = nil; say("TorporSim AH: the auction house did not take the search, try again later")
    end
end

local function browsePage()
    local C = _G.C_AuctionHouse
    scan.page = now()
    local okF, full = pcall(C.HasFullBrowseResults)
    if okF and not full and pcall(C.RequestMoreBrowseResults) then return end -- next page: BROWSE_RESULTS_ADDED
    local ok, rows = pcall(C.GetBrowseResults)
    rows = ok and type(rows) == "table" and rows or {}
    scan.rows, scan.wait, scan.total = rows, false, #rows
    say("TorporSim AH: reading %d items", scan.total)
    if A.frame then A.frame:Show() end
end

function A.OnEvent(e)
    if e == "AUCTION_HOUSE_SHOW" then
        A.open, A.openKey = true, A.Faction()
        A.Button()
    elseif e == "AUCTION_HOUSE_CLOSED" then
        A.open = false
        if scan then
            scan = nil
            if A.frame then A.frame:Hide() end
            say("TorporSim AH: the auction house closed, scan stopped")
        end
    elseif scan and scan.wait and scan.mode == "browse" and e == "REPLICATE_ITEM_LIST_UPDATE" and held() > 0 then
        readHeld(scan, held()) -- the full scan answered late: it beats the pages
    elseif scan and scan.wait and scan.mode == "browse" and (e == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or e == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED") then
        browsePage()
    elseif scan and scan.wait and ((e == "AUCTION_ITEM_LIST_UPDATE" and scan.mode == "classic")
        or (e == "REPLICATE_ITEM_LIST_UPDATE" and scan.mode == "replicate")) then
        local n, all
        if scan.mode == "classic" then
            n, all = pc(_G.GetNumAuctionItems, "list")
            -- the AH window's own browse query answers too: 0 rows, or one page of a longer list. A getAll answer has every row
            -- (batch = total). ponytail: a browse result that fits one page still passes; add a request-id check if that bites
            n = math.floor(Safe(n) or 0)
            scan.seen = math.max(scan.seen or 0, n)
            if n == 0 or (tonumber(Safe(all)) or n) > n then return end
        else n = pc(_G.C_AuctionHouse.GetNumReplicateItems) end
        scan.wait, scan.total = false, math.max(0, math.floor(Safe(n) or 0))
        say("TorporSim AH: reading %d auctions", scan.total)
        if A.frame then A.frame:Show() end
        A.PaintBars()
    end
end

-- "TorporSim scan" button on the auction house window, made once, out of combat. Modern AH: in the bottom strip, right of the
-- gold (the top row is the game's search bar and the title bar's edge); the old AH: top right as before.
local BUTTON_X, BUTTON_Y = -70, -14 -- old AH: offset from the window's top right corner
function A.ButtonAnchor(parent)
    local money = parent.MoneyFrameInset or parent.MoneyFrameBorder
    if money then return "LEFT", money, "RIGHT", 8, 0 end
    return "TOPRIGHT", parent, "TOPRIGHT", BUTTON_X, BUTTON_Y
end
function A.Button()
    if A.button or inCombat() or not _G.CreateFrame then return end
    local parent = _G.AuctionHouseFrame or _G.AuctionFrame
    if not parent then return end
    local ok, b = pcall(_G.CreateFrame, "Button", "TorporSimAHButton", parent, "UIPanelButtonTemplate")
    if not ok or not b then return end
    pcall(function()
        b:SetSize(120, 22)
        b:SetPoint(A.ButtonAnchor(parent))
        b:SetText(L["TorporSim scan"])
        b:SetScript("OnClick", function() pcall(A.Start) end)
    end)
    A.button = b
    local pb = A.ProgressBar(parent, 420)
    if pb then pb:SetPoint("BOTTOM", parent, "TOP", 0, 4) end
    if ns.Market and ns.Market.bigWithAH then pcall(b.Hide, b) end -- the big market window has the Scan button
end

-- /tsim ah: scan when the auction house is open, else show the last scan; /tsim ah N: part N of the last scan
function A.Command(arg)
    local n = tonumber(arg)
    if n then return A.ShowExport(n) end
    if A.open then return A.Start() end
    return A.ShowExport(1)
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_ITEM_LIST_UPDATE", "REPLICATE_ITEM_LIST_UPDATE",
        "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" }) do
        pcall(f.RegisterEvent, f, e) -- an event the client does not know raises
    end
    f:SetScript("OnEvent", Guard("AH.OnEvent", function(_, e) A.OnEvent(e) end))
    f:SetScript("OnUpdate", Guard("AH.OnUpdate", A.Step, function() scan = nil; f:SetScript("OnUpdate", nil) end))
    f:Hide()
    A.frame = f
end
