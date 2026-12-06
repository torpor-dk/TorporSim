-- TorporSim: /tsim ah. One full auction house scan (getAll: C_AuctionHouse.ReplicateItems, else QueryAuctionItems with getAll),
-- read BATCH rows per frame and only out of combat, aggregated per item (min and quantity-weighted median unit buyout, total
-- quantity) and kept in TorporSimDB.ah["Realm-Faction"]: the last scan plus a min/median history (14 days, one point per day).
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

local BATCH, COOLDOWN, TIMEOUT = 500, 900, 120 -- rows per frame; getAll cooldown (s); seconds to wait for the scan result
local HIST_DAYS = 14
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
function A.Faction()
    for _, f in ipairs({ _G.GetMinimapZoneText, _G.GetSubZoneText, _G.GetZoneText }) do
        if NEUTRAL[pc(f) or ""] then return "Neutral" end
    end
    return pc(_G.UnitFactionGroup, "player") or "?"
end

-- TorporSimDB.ah["Realm-Faction"] = {realm, faction, at, items = {[id] = {min, median, qty}}, hist = {[id] = {{at, min, median}}}};
-- TorporSimDB.ahLastQuery: the getAll cooldown is the client's, not one auction house's
function A.Store(faction)
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.ah) ~= "table" then d.ah = {} end
    local realm = pc(_G.GetRealmName) or "?"
    faction = faction or A.Faction()
    local k = realm .. "-" .. faction
    if type(d.ah[k]) ~= "table" then d.ah[k] = { realm = realm, faction = faction } end
    d.ah[k].region = d.ah[k].region or (ns.Region and ns.Region())
    if type(d.ah[k].hist) ~= "table" then d.ah[k].hist = {} end
    return d.ah[k]
end

-- this realm's most recent scan of any faction's auction house (what /tsim ah shows), nil when none
function A.Latest()
    local d, realm, best = _G.TorporSimDB, pc(_G.GetRealmName) or "?", nil
    for _, st in pairs(type(d) == "table" and type(d.ah) == "table" and d.ah or {}) do
        if type(st) == "table" and st.realm == realm and type(st.items) == "table" and (not best or (tonumber(st.at) or 0) > (tonumber(best.at) or 0)) then best = st end
    end
    return best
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

-- -> {[id] = {min, median, qty}}; items listed with no buyout at all are left out (no price). Median: weighted by quantity,
-- the lower one on a tie (10 x1 + 20 x1 -> 10; one stack of 5 at 10 + one at 100 -> 10).
function A.Summarize(acc)
    local out = {}
    for id, e in pairs(acc) do
        if #e.p > 0 then
            table.sort(e.p, function(a, b) return a[1] < b[1] end)
            local cum, mid = 0, e.p[#e.p][1]
            for _, x in ipairs(e.p) do
                cum = cum + x[2]
                if cum * 2 >= e.bq then mid = x[1]; break end
            end
            out[id] = { min = e.p[1][1], median = mid, qty = e.qty }
        end
    end
    return out
end

-- keeps the scan as the last one and adds one history point per item and day; points older than 14 days go
-- ponytail: up to 14 points x every item seen; drop rarely seen items if SavedVariables grow too big
function A.Save(items, at, faction)
    local st = A.Store(faction)
    st.at, st.items = at, items
    local cut, day = at - HIST_DAYS * 86400, math.floor(at / 86400)
    for id, h in pairs(st.hist) do
        local keep = {}
        for _, p in ipairs(type(h) == "table" and h or {}) do if type(p) == "table" and (tonumber(p[1]) or 0) > cut then keep[#keep + 1] = p end end
        st.hist[id] = #keep > 0 and keep or nil
    end
    for id, p in pairs(items) do
        local h = st.hist[id] or {}
        st.hist[id] = h
        local last = h[#h]
        local point = { at, p.min, p.median }
        if last and math.floor(last[1] / 86400) == day then h[#h] = point else h[#h + 1] = point end
        while #h > HIST_DAYS do table.remove(h, 1) end
    end
    return st
end

---------------------------------------------------------------- export
-- -> list of TSIM-AH1 strings: {"at", "faction" (alliance | horde | neutral), "items": [{"id", "median", "min", "qty"}], "realm" (type slug), "realmName",
-- "region", "v": 1} (keys sorted); raw: the JSON texts (TSIM-ALL1)
function A.Strings(st, raw)
    st = st or A.Latest()
    if type(st) ~= "table" or type(st.items) ~= "table" or not ns.PackString then return {} end
    local ids = {}
    for id in pairs(st.items) do if tonumber(id) then ids[#ids + 1] = tonumber(id) end end
    table.sort(ids)
    local J = ns.Json
    local head = '{"at":' .. J.number(st.at) .. ',"faction":' .. J.string((st.faction or ""):lower()) .. ',"items":['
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

-- -> true, mode | false, reason
function A.Ready()
    if scan then return false, L["a scan is already running"] end
    if not A.open then return false, L["open the auction house first"] end
    if inCombat() then return false, L["not in combat"] end
    local m = mode()
    if not m then return false, L["this client has no full-scan auction API"] end
    local left = (tonumber(type(_G.TorporSimDB) == "table" and _G.TorporSimDB.ahLastQuery) or 0) + COOLDOWN - now()
    if left > 0 then return false, string.format(L["the next full scan is allowed in %d:%02d"], math.floor(left / 60), left % 60) end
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
        if not scan and A.Latest() then A.ShowExport(1) end
        return
    end
    local s = { mode = m, at = now(), faction = A.Faction(), wait = true, i = 0, total = 0, acc = {} }
    local sent
    if m == "replicate" then sent = pcall(_G.C_AuctionHouse.ReplicateItems)
    else sent = pcall(_G.QueryAuctionItems, "", nil, nil, 0, nil, nil, true, false, nil) end
    if not sent then return say("TorporSim AH: the auction house did not take the scan request") end
    scan = s
    A.Store(s.faction); _G.TorporSimDB.ahLastQuery = s.at
    say("TorporSim AH: full scan requested, waiting for the auction house (up to a minute)")
    after(TIMEOUT, function() if scan == s and s.wait then scan = nil; say("TorporSim AH: no answer from the auction house, try again later") end end)
end

-- count, stack buyout, itemId of row i (1-based)
local function row(m, i)
    local _, ok, count, buyout, id -- local `_`: writing the global one taints
    if m == "replicate" then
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
    local items, n = A.Summarize(s.acc), 0
    for _ in pairs(items) do n = n + 1 end
    if n == 0 then return say("TorporSim AH: the scan returned no priced auctions; the last scan is kept") end
    A.Save(items, s.at, s.faction)
    say("TorporSim AH: %s auction house scan done, %d auctions, %d items", s.faction, s.total, n)
    A.ShowExport(1)
end

-- one batch; the frame's OnUpdate calls it while a scan is being read
function A.Step()
    local s = scan
    if not s or s.wait or inCombat() then return end
    local last = math.min(s.total, s.i + BATCH)
    for i = s.i + 1, last do
        local count, buyout, id = row(s.mode, i)
        A.Add(s.acc, id, count, buyout)
    end
    s.i = last
    if last >= s.total then A.Finish() end
end

function A.OnEvent(e)
    if e == "AUCTION_HOUSE_SHOW" then
        A.open = true
        A.Button()
    elseif e == "AUCTION_HOUSE_CLOSED" then
        A.open = false
        if scan then
            scan = nil
            if A.frame then A.frame:Hide() end
            say("TorporSim AH: the auction house closed, scan stopped")
        end
    elseif scan and scan.wait and ((e == "AUCTION_ITEM_LIST_UPDATE" and scan.mode == "classic")
        or (e == "REPLICATE_ITEM_LIST_UPDATE" and scan.mode == "replicate")) then
        local n
        if scan.mode == "classic" then n = pc(_G.GetNumAuctionItems, "list") else n = pc(_G.C_AuctionHouse.GetNumReplicateItems) end
        scan.wait, scan.total = false, math.max(0, math.floor(Safe(n) or 0))
        say("TorporSim AH: reading %d auctions", scan.total)
        if A.frame then A.frame:Show() end
    end
end

-- "TorporSim scan" button on the auction house window, made once, out of combat
local BUTTON_X, BUTTON_Y = -70, -14 -- offset from the window's top right corner
function A.Button()
    if A.button or inCombat() or not _G.CreateFrame then return end
    local parent = _G.AuctionHouseFrame or _G.AuctionFrame
    if not parent then return end
    local ok, b = pcall(_G.CreateFrame, "Button", "TorporSimAHButton", parent, "UIPanelButtonTemplate")
    if not ok or not b then return end
    pcall(function()
        b:SetSize(120, 22)
        b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", BUTTON_X, BUTTON_Y)
        b:SetText(L["TorporSim scan"])
        b:SetScript("OnClick", function() pcall(A.Start) end)
    end)
    A.button = b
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
    for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_ITEM_LIST_UPDATE", "REPLICATE_ITEM_LIST_UPDATE" }) do
        pcall(f.RegisterEvent, f, e) -- an event the client does not know raises
    end
    f:SetScript("OnEvent", Guard("AH.OnEvent", function(_, e) A.OnEvent(e) end))
    f:SetScript("OnUpdate", Guard("AH.OnUpdate", A.Step, function() scan = nil; f:SetScript("OnUpdate", nil) end))
    f:Hide()
    A.frame = f
end
