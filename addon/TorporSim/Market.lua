-- TorporSim: market prices like a stock board. Site data (signed update kind "market": index, categories, movers, per-item price
-- points) merged with this client's own AH scans (AH.lua history; the own scan wins for a day it has). Pure maths first (Series,
-- Stats, Map, Hint, TipLines), then a small texture chart (CreateLine when the client has it, else dots + area bars), the item
-- tooltip lines (shift adds a sparkline), a bar chart of the current listings (AH.lua dist) with TradeSkillMaster's public online
-- prices (from TorporSim_Guild/Prices.lua) as reference lines and a second history line, the Market tab (search + list of scanned items | item detail with chart, suggested price,
-- Post/Cancel) and the same detail, compact, docked to the AH window.
-- Every client call under pcall; OnUpdate runs only while the cursor is over a chart.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local M = {}
ns.Market = M

local DAY = 86400
local GOLD, GREEN, RED, MUTED = { 0.94, 0.73, 0.22 }, { 0.30, 0.86, 0.42 }, { 0.86, 0.10, 0.22 }, { 0.6, 0.63, 0.68 }
local BLUE = { 0.40, 0.70, 1.00 } -- lowest buyout line; TSM line of the sparkline
local YELLOW = { 1.00, 0.86, 0.18 } -- market value line next to the blue lowest line
M.GOLD, M.GREEN, M.RED = GOLD, GREEN, RED
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function today() return math.floor((tonumber(pc(_G.time)) or os.time()) / DAY) end
local function db() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end

---------------------------------------------------------------- money, trend text
-- money as numbers with coloured coin letters ("55g 43s 85c": the letters gold, silver, copper), no coin icons
local CL = { g = "|cffF0B938g|r", s = "|cffC7C7CFs|r", c = "|cffC8834Bc|r" }
M.COIN_LETTER = CL
-- money: Theme.Coin / Theme.CoinShort, the one formatter (each part in its coin's colour)
function M.Coin(c) return ns.Theme.Coin(num(c) or 0) end
function M.CoinShort(c) return ns.Theme.CoinShort(num(c) or 0) end
-- profit: "+4.1g" green, "-7s" red (short form); margin (a fraction): "+9%" green, "-21%" red
function M.Signed(c)
    c = num(c)
    if not c then return "-" end
    c = math.floor(c + 0.5)
    return (c >= 0 and "|cff4CC26A+" or "|cffD92B2B-") .. M.CoinShort(math.abs(c)):gsub("|r", "|r" .. (c >= 0 and "|cff4CC26A" or "|cffD92B2B")) .. "|r"
end
function M.PctSigned(m)
    m = num(m)
    if not m then return "-" end
    local p = math.floor(m * 100 + 0.5)
    return string.format("%s%+d%%|r", p >= 0 and "|cff4CC26A" or "|cffD92B2B", p)
end
-- text without colour codes (tests, widths)
function M.Plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function hex(c) return string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255) end
-- 12.3 -> green arrow up "12% (7d)"; -8 -> crimson arrow down "8% (7d)"; nil -> nil
-- owner art (Media\<name>.tga) as an inline texture escape for text
M.MEDIA = "Interface\\AddOns\\TorporSim\\Media\\"
function M.Icon(name, px) px = px or 14; return "|T" .. M.MEDIA .. name .. ":" .. px .. ":" .. px .. ":0:0|t" end
function M.Trend(pct, days)
    pct = num(pct)
    if not pct then return nil end
    local n = math.floor(math.abs(pct) + 0.5)
    local kind = n == 0 and "flat" or pct > 0 and "up" or "down"
    return string.format("%s%s %d%% (%dd)|r", hex(kind == "up" and GREEN or kind == "down" and RED or MUTED), M.Icon("market_" .. kind, 14), n, days or 7)
end

---------------------------------------------------------------- site data
-- "YYYY-MM-DD" (or a day number) -> days since the epoch
local function dayOf(v)
    if num(v) then return math.floor(num(v)) end
    local y, m, d = tostring(v or ""):match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
    if not y then return nil end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
end
M.DayOf = dayOf
local function list(v, max) -- array of numbers, nil for anything else
    if type(v) ~= "table" then return nil end
    local out = {}
    for i = 1, math.min(#v, max or 30) do out[i] = num(v[i]) or 0 end
    return out
end
-- series values ending on day e -> {{d, v, v, 0}} (zero = no data that day)
function M.FromList(vals, e, keepZero)
    local out, n = {}, #(vals or {})
    for i, v in ipairs(vals or {}) do if v > 0 or keepZero then out[#out + 1] = { e - n + i, v, v, 0 } end end
    return out
end
-- id -> site item of chunks 1..n of the newest market (n unknown: all 8). Built from TorporSimDB.market.chunks when asked, never saved.
local index, indexOf
local function siteItem(m, id)
    if indexOf ~= m then
        index, indexOf = {}, m
        local ch = type(m.chunks) == "table" and m.chunks or {}
        for k = 1, math.min(num(m.n) or 8, 8) do
            for _, it in ipairs(type(ch[k]) == "table" and ch[k] or {}) do if type(it) == "table" and num(it.i) then local o = index[it.i]; if not o or (it.e or 0) > (o.e or 0) then index[it.i] = it end end end
        end
    end
    return index[id]
end
-- a 4.18 dev build kept items by id (m.items): drop them with the site slots mkt1..8 (their ts would make a resent chunk "old", their raw would count in Updates.Newest)
function M.Migrate()
    local m = db().market
    if type(m) ~= "table" or m.items == nil then return end
    m.items = nil
    local s = type(db().site) == "table" and db().site.items
    if type(s) == "table" then for k = 1, 8 do s["mkt" .. k] = nil end end
end
-- sanitises one signed "market" or "mkt1".."mkt8" update body into TorporSimDB.market; false when nothing usable.
-- Caps: 20 categories, 8 chunks x 25 items x 30 days.
-- market: {e, n, idx = {s, c1, c7, c30}, cats = {{c, s, c1, c7, c30}}, up1/dn1/up7/dn7 = {{i, p, c, s}}}; mktK: {e, items = {{i, p = {30 days}, c7}}}
-- Each chunk is kept whole, the newest of its kind (Updates.lua passes only newer ones); what shows is chunks 1..n of the newest market. So
-- the end state is the same in any order. A chunk above n is hidden, not dropped: the site sends it again unchanged (same ts) when n grows back.
function M.Ingest(kind, d, ts)
    if type(d) ~= "table" or type(kind) ~= "string" then return false end
    local e = dayOf(d.e)
    if not e then return false end
    local m = db().market
    if type(m) ~= "table" then m = { chunks = {}, cats = {}, up = {}, down = {} }; db().market = m end
    m.chunks = type(m.chunks) == "table" and m.chunks or {}
    M.Migrate()
    indexOf = nil
    local ok
    if kind == "market" then
        m.e, m.ts = e, num(ts) or 0
        m.n = num(d.n) and math.max(0, math.min(8, math.floor(num(d.n)))) or nil
        m.index = type(d.idx) == "table" and { s = list(d.idx.s) or {}, c1 = num(d.idx.c1), c7 = num(d.idx.c7), c30 = num(d.idx.c30) } or nil
        ok = m.index ~= nil or m.n ~= nil
        m.cats = {}
        for _, c in ipairs(type(d.cats) == "table" and d.cats or {}) do
            if type(c) == "table" and type(c.c) == "string" and #c.c <= 40 and #m.cats < 20 then
                m.cats[#m.cats + 1] = { name = c.c, s = list(c.s) or {}, c1 = num(c.c1), c7 = num(c.c7), c30 = num(c.c30) }
            end
        end
        for dir, k in pairs({ up = "up7", down = "dn7" }) do
            m[dir] = {}
            for _, x in ipairs(type(d[k]) == "table" and d[k] or {}) do
                if type(x) == "table" and num(x.i) and num(x.c) and #m[dir] < 10 then m[dir][#m[dir] + 1] = { id = num(x.i), pct = num(x.c), p = num(x.p), s = list(x.s, 14) } end
            end
        end
        ok = ok or #m.cats > 0
    elseif kind:find("^mkt[1-8]$") and type(d.items) == "table" then
        local c = {}
        for _, x in ipairs(d.items) do
            local id, p = type(x) == "table" and num(x.i), type(x) == "table" and list(x.p)
            if id and p and #c < 25 then c[#c + 1] = { i = id, p = p, e = e, c7 = num(x.c7) } end
        end
        m.chunks[tonumber(kind:sub(4))] = c
        ok = true
    end
    if ok and ns.Fire then pcall(ns.Fire, "MARKET") end
    return ok and true or false
end
function M.Site() local m = db().market; return type(m) == "table" and m or nil end

---------------------------------------------------------------- series maths
-- own scan history of an item: -> {{day, min, median, qty, mv}} (AH.lua stores {at, min, median, qty, mv}; mv since 4.16); fine: day with its fraction
local function own(id, fine, st)
    local A, out = ns.AH, {}
    if st == nil then st = A and A.Latest and A.Latest() end -- false: no list (an AH never scanned)
    for _, p in ipairs(st and type(st.hist) == "table" and type(st.hist[id]) == "table" and st.hist[id] or {}) do
        if type(p) == "table" and num(p[1]) and num(p[3]) then out[#out + 1] = { fine and p[1] / DAY or math.floor(p[1] / DAY), num(p[2]) or p[3], p[3], num(p[4]) or 0, num(p[5]) } end
    end
    return out
end
M.Own = own -- one auction house's own points only (the other AH's line in the chart: the site prices are the faction AH's)
-- site points + own scans merged by day (own wins), sorted: {{d, min, median, qty}}. fine (the detail chart): every own scan
-- point at its time of day (d has a fraction), site points only for days without an own scan. Stats stay on the day series.
-- st: whose scans (an AH.Latest(key) list; false: none), default AH.Latest(); noSite: own points only (the neutral AH: the
-- site's prices are the faction AH's)
function M.Series(id, siteOnly, fine, st, noSite)
    id = num(id)
    if not id then return {} end
    local by = {}
    local s = not noSite and M.Site()
    local it = s and siteItem(s, id)
    for _, p in ipairs(it and M.FromList(it.p, it.e) or {}) do by[p[1]] = p end
    if not it and s and s.e then -- a mover outside the chunks still has its 14-day spark
        for _, k in ipairs({ "up", "down" }) do for _, x in ipairs(s[k] or {}) do if x.id == id and x.s then for _, p in ipairs(M.FromList(x.s, s.e)) do by[p[1]] = p end end end end
    end
    if not siteOnly then
        local mine = own(id, fine, st)
        if fine then for _, p in ipairs(mine) do by[math.floor(p[1])] = nil end end
        for _, p in ipairs(mine) do by[p[1]] = p end
    end
    local out = {}
    for _, p in pairs(by) do out[#out + 1] = p end
    table.sort(out, function(a, b) return a[1] < b[1] end)
    return out
end
-- {last, ma7, ma30, low30, high30, change7 (%), qtyChange (% of listed quantity vs 7 days ago), n}
function M.Stats(ser)
    local n = #ser
    if n == 0 then return nil end
    local last = ser[n]
    local function avg(k)
        local from, s, c = math.max(1, n - k + 1), 0, 0
        for i = from, n do s, c = s + ser[i][3], c + 1 end
        return s / c
    end
    local st = { last = last[3], ma7 = avg(7), ma30 = avg(30), low30 = math.huge, high30 = 0, n = n, d = last[1] }
    for i = math.max(1, n - 29), n do st.low30 = math.min(st.low30, ser[i][2] > 0 and ser[i][2] or ser[i][3]); st.high30 = math.max(st.high30, ser[i][3]) end
    local ref
    for i = n - 1, 1, -1 do if ser[i][1] <= last[1] - 7 then ref = ser[i]; break end end
    ref = ref or (n > 1 and ser[1] or nil)
    if ref and ref[3] > 0 then st.change7 = (last[3] - ref[3]) / ref[3] * 100 end
    if ref and ref[4] and ref[4] > 0 and last[4] then st.qtyChange = (last[4] - ref[4]) / ref[4] * 100 end
    return st
end
-- plain words about the price against its 30-day average; nil inside +-10%
function M.Hint(name, price, ma30)
    price, ma30 = num(price), num(ma30)
    if not price or not ma30 or ma30 <= 0 then return nil end
    local pct = math.floor((ma30 - price) / ma30 * 100 + 0.5)
    if pct >= 10 then return string.format(L["%s is %d%% under its 30-day average: cheap to buy"], name, pct) end
    if pct <= -10 then return string.format(L["%s is %d%% over its 30-day average: a good time to sell"], name, -pct) end
end
-- qty falling = sells well, rising = slow seller
function M.Seller(qtyChange)
    qtyChange = num(qtyChange)
    if not qtyChange then return nil end
    if qtyChange <= -15 then return L["sells well"] end
    if qtyChange >= 25 then return L["slow seller"] end
end
-- an item's price on one auction house (key; default the player's faction): the faction AH = its scans merged with the site
-- prices (newest day's median); another AH (the neutral one) = its own newest scan point (market value, else median)
function M.PriceAt(id, key)
    local A = ns.AH
    local mine = A and A.Mine and A.Mine() or nil
    local st = A and A.Latest and A.Latest(key or mine) or false
    if not key or key == mine then local s = M.Stats(M.Series(id, nil, nil, st)); return s and s.last or nil end
    local h = st and type(st.hist) == "table" and st.hist[id]
    local p = type(h) == "table" and h[#h]
    return type(p) == "table" and (num(p[5]) or num(p[3])) or nil
end
-- current market value of an item (copper): newest merged point's median
function M.Price(id) local st = M.Stats(M.Series(id)); return st and st.last or nil end

-- chart points: x over 0..w by day, y over 0..h (0 = bottom of the box, y grows up), padded 1px; bars = quantity heights up to vh.
-- extra: prices the y range must also hold (TSM reference lines); span = {d0, d1}: the x range when it is shared with a second line
function M.Map(ser, w, h, vh, extra, span)
    local n = #ser
    local lo, hi = math.huge, -math.huge
    local qmax = 0
    for _, p in ipairs(ser) do
        lo, hi = math.min(lo, p[3]), math.max(hi, p[3])
        qmax = math.max(qmax, p[4] or 0)
    end
    for _, v in ipairs(n > 0 and extra or {}) do lo, hi = math.min(lo, v), math.max(hi, v) end
    if n == 0 then return {}, 0, 0 end
    if hi == lo then lo, hi = lo - 1, hi + 1 end
    local d0, d1 = ser[1][1], ser[n][1]
    if span then d0, d1 = span[1], span[2] end
    local out = {}
    for i, p in ipairs(ser) do
        out[i] = { x = d1 == d0 and w / 2 or (p[1] - d0) / (d1 - d0) * w, y = 1 + (p[3] - lo) / (hi - lo) * (h - 2), d = p[1], v = p[3],
            bar = qmax > 0 and (p[4] or 0) / qmax * (vh or 0) or 0 }
    end
    return out, lo, hi
end
function M.Nearest(pts, x)
    local best, bd = nil, math.huge
    for _, p in ipairs(pts) do if math.abs(p.x - x) < bd then best, bd = p, math.abs(p.x - x) end end
    return best
end
local function dateText(d) return (_G.date or os.date)(d == math.floor(d) and "%d %b" or "%d %b %H:%M", math.floor(d * DAY + 0.5)) end

---------------------------------------------------------------- price history chart maths, TradeSkillMaster
-- the two lines of the detail chart from the fine series (our scans + site days): market value = each point's mv (AH.lua: the
-- average of the cheapest 15% of listed units; the median for points from before mv and for site days), lowest buyout = its min.
-- No point of our own: the TSM history ({{d, m, m, 0}}) is the market value line. -> mv, lb: {{d, copper}} sorted by d
-- Each line is sorted by time with one point per time (the last one wins): owner 2026-12-09 saw the Silk Cloth line climb to 2.48s
-- and drop to 2.05s at the same x (the other AH's own scans came unsorted, and two scans can share a time).
local function tidy(line)
    for i, p in ipairs(line) do p[3] = p[3] or i end -- stable: equal times keep their order
    table.sort(line, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[3] < b[3] end)
    local out = {}
    for _, p in ipairs(line) do if out[#out] and out[#out][1] == p[1] then out[#out] = p else out[#out + 1] = p end end
    return out
end
function M.PriceLines(fine, tser)
    local mv, lb = {}, {}
    for i, p in ipairs(fine or {}) do
        if num(p[1]) then
            mv[#mv + 1] = { p[1], num(p[5]) or p[3], i, qty = num(p[4]), src = p[6] }
            if num(p[2]) and p[2] > 0 then lb[#lb + 1] = { p[1], p[2], i, qty = num(p[4]), src = p[6] } end
        end
    end
    if #mv == 0 then for i, p in ipairs(tser or {}) do if num(p[1]) then mv[#mv + 1] = { p[1], p[3], i } end end end
    mv, lb = tidy(mv), tidy(lb) -- equal times: the later point of the input wins
    for _, l in ipairs({ mv, lb }) do for _, p in ipairs(l) do p[3] = nil end end
    return mv, lb
end
-- y axis labels: 680000 -> "68.0g", 4230 -> "42.3s", 35 -> "35c"
function M.CoinAxis(c)
    c = num(c) or 0
    if c >= 10000 then return string.format("%.1fg", c / 10000) end
    if c >= 100 then return string.format("%.1fs", c / 100) end
    return string.format("%dc", math.floor(c + 0.5))
end
-- y range of both lines and the reference lines -> lo, hi, padded 10%; nil without points
function M.Range(mv, lb, refs)
    local lo, hi = math.huge, -math.huge
    for _, l in ipairs({ mv, lb }) do for _, p in ipairs(l) do lo, hi = math.min(lo, p[2]), math.max(hi, p[2]) end end
    if lo > hi then return nil end
    for _, r in ipairs(refs or {}) do lo, hi = math.min(lo, r.v), math.max(hi, r.v) end
    local pad = hi > lo and (hi - lo) * 0.1 or math.max(1, hi * 0.1) -- 10% so no line sits on an edge; flat: +-10% of the value
    return math.max(0, lo - pad), hi + pad
end
-- TSM context lines for the chart: historical (60-day) and market (14-day) -> {{v, text}}
function M.TSMRefs(t)
    local out = {}
    if type(t) ~= "table" then return out end
    local h, m = t.historical, t.market
    if h and m and math.abs(h - m) <= math.max(1, math.max(h, m) * 0.03) then -- (nearly) equal: one line, one label
        return { { v = m, text = "TSM 60d/14d " .. M.CoinShort(m), short = "TSM " .. M.Plain(M.CoinShort(m)) } }
    end
    if h then out[#out + 1] = { v = h, text = "TSM 60d " .. M.CoinShort(h), short = "60d " .. M.Plain(M.CoinShort(h)) } end
    if m then out[#out + 1] = { v = m, text = "TSM 14d " .. M.CoinShort(m), short = "14d " .. M.Plain(M.CoinShort(m)) } end
    return out
end
-- x ticks between the first and last label: n evenly spaced {d, text}; day names over 2 days, else the time
function M.XTicks(d0, d1, n)
    local out, f = {}, _G.date or os.date
    if not (num(d0) and num(d1)) or d1 <= d0 then return out end
    for k = 1, n do
        local d = d0 + (d1 - d0) * k / (n + 1)
        out[k] = { d = d, text = f(d1 - d0 > 2 and "!%d %b" or "!%H:%M", math.floor(d * DAY + 0.5)) }
    end
    return out
end
-- y of the reference labels pushed apart: ys (any order) -> same order, at least gap px between neighbours
function M.SpreadYs(ys, gap)
    local idx = {}
    for i = 1, #ys do idx[i] = i end
    table.sort(idx, function(a, b) return ys[a] < ys[b] end)
    local out = {}
    for k, i in ipairs(idx) do out[i] = ys[i]; if k > 1 and out[i] - out[idx[k - 1]] < gap then out[i] = out[idx[k - 1]] + gap end end
    return out
end
-- hover: the point of the market value line (else the lowest line) nearest day d, with the lowest buyout at that time
-- -> {d, mv, lb, qty, src, daily} or nil
function M.HoverPick(mv, lb, d)
    local base = (mv and #mv > 0) and mv or lb
    local best, bd
    for _, p in ipairs(base or {}) do local dd = math.abs(p[1] - d); if not bd or dd < bd then best, bd = p, dd end end
    if not best then return nil end
    local function at(l) for _, p in ipairs(l or {}) do if p[1] == best[1] then return p end end end
    local m, l = base == mv and best or at(mv), base == lb and best or at(lb)
    return { d = best[1], mv = m and m[2], lb = l and l[2], qty = best.qty or (l and l.qty), src = best.src or (l and l.src), daily = best.daily or (l and l.daily) }
end
-- the tooltip of a hovered point: {title, {label, value}...}; money in the coin colours
function M.HoverLines(h)
    local f = _G.date or os.date
    local t = { h.daily and f("!%d %b %Y", math.floor(h.d) * DAY) or f("!%d %b %H:%M", math.floor(h.d * DAY + 0.5)) }
    if h.lb then t[#t + 1] = { L["Lowest buyout"], M.Coin(h.lb) } end
    if h.mv then t[#t + 1] = { L["Market value"], M.Coin(h.mv) } end
    if h.qty then t[#t + 1] = { L["Listed"], M.Thousands and M.Thousands(h.qty) or tostring(h.qty) } end
    t[#t + 1] = { L["Source"], h.src or L["guild"] }
    return t
end
-- x labels: first day ("21 Sep") and the last point with its time ("24 Sep 07:22")
function M.XLabels(d0, d1)
    local f = _G.date or os.date
    return f("!%d %b", math.floor(d0) * DAY), f("!%d %b %H:%M", math.floor(d1 * DAY + 0.5))
end

-- TradeSkillMaster's public online prices (WoW Forever EU PvP), baked into TorporSim_Guild/Prices.lua by the guild site:
-- TorporSimGuildData.tsm = {at, realm, p = {[id] = {m = market (14-day), b = min buyout, r = recent, h = historical (60-day)}}}.
-- Read through ns.GD.Data() (load on demand, nil when not installed or in combat): only for the shown item, never over the list.
-- key "Neutral": TSM's neutral AH list (tsm.n), else the faction one
local function tsmData(key)
    local GD = ns.GD
    local g = GD and GD.Data and pc(GD.Data)
    local t = type(g) == "table" and g.tsm
    if key == "Neutral" then t = type(t) == "table" and t.n end
    return type(t) == "table" and type(t.p) == "table" and t or nil
end
-- -> {market, minBuyout, recent, historical, at} (copper, any may be nil), nil when TSM has no price for the item. key: the AH
function M.TSM(id, key)
    id = num(id)
    local t = id and tsmData(key)
    local e = t and t.p[id]
    if type(e) ~= "table" then return nil end
    local v, any = { at = num(t.at) }, false
    for k, f in pairs({ market = "m", minBuyout = "b", recent = "r", historical = "h" }) do
        local x = num(e[f])
        if x and x > 0 then v[k] = x; any = true end
    end
    return any and v or nil
end

-- TSM history: TorporSimDB.tsmHist = {at = newest Prices.lua build recorded, items = {[id] = {{day, market, historical}}}}, one point
-- per build day, only for items scanned here or viewed (SavedVariables stay small). Kept apart from the AH history: that one is
-- uploaded to the guild site as our own scans. ids: extra items to record (the viewed one).
local TSM_MAX = 60
local function tsmPoint(h, day, e)
    local m = num(e.m) or num(e.r)
    if not m or m <= 0 then return end
    local last = h[#h]
    local pt = { day, m, num(e.h) }
    if last and last[1] == day then h[#h] = pt elseif not last or last[1] < day then h[#h + 1] = pt end
    while #h > TSM_MAX do table.remove(h, 1) end
end
function M.TSMRecord(ids)
    local t = tsmData()
    local at = t and num(t.at)
    if not at then return end
    local d = db()
    if type(d.tsmHist) ~= "table" or type(d.tsmHist.items) ~= "table" then d.tsmHist = { at = 0, items = {} } end
    local th, day = d.tsmHist, math.floor(at / DAY)
    local function rec(id)
        local e = t.p[id]
        if type(e) ~= "table" then return end
        th.items[id] = th.items[id] or {}
        tsmPoint(th.items[id], day, e)
    end
    if at > (num(th.at) or 0) then -- a new build: every item scanned here and every item recorded before
        th.at = at
        local A = ns.AH
        local st = A and A.Latest and A.Latest()
        for id in pairs(st and type(st.hist) == "table" and st.hist or {}) do if num(id) then rec(num(id)) end end
        for id in pairs(th.items) do rec(id) end
    end
    for _, id in ipairs(ids or {}) do id = num(id); if id and not th.items[id] then rec(id) end end -- viewed first time
end
-- -> {{day, market, market, 0}} sorted, the TSM line of the chart
function M.TSMSeries(id)
    local d = db().tsmHist
    local h = type(d) == "table" and type(d.items) == "table" and d.items[num(id)]
    local out = {}
    for _, p in ipairs(type(h) == "table" and h or {}) do
        if type(p) == "table" and num(p[1]) and num(p[2]) then out[#out + 1] = { p[1], p[2], p[2], 0 } end
    end
    return out
end

---------------------------------------------------------------- tooltip text
-- name, icon, quality; the name is nil until the client has the item (asking starts the load: GET_ITEM_INFO_RECEIVED /
-- ITEM_DATA_LOAD_RESULT redraw the market views, see the event frame at the end). Panels.GetItem when loaded (it asks once per id).
local function info(id)
    local P = ns.Panels
    if P and P.GetItem then local n, _, ic, q = P.GetItem(id); return n, ic, q end
    local n, _, q = pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id)
    return n, nil, q
end
M.Info = info
-- what the player reads for an item: its name, "Item #id (loading)" until it has one; never the raw "item:id"
function M.NameOf(id) return (info(id)) or string.format(L["Item #%s (loading)"], tostring(id)) end
local itemName = M.NameOf
-- vendor sell price (GetItemInfo's 11th value; pc above keeps only 3). Not loaded yet: ask for it, ITEM_DATA_LOAD_RESULT redraws
local function vendorOf(id)
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local ok, sell = pcall(function() return select(11, f(id)) end)
    sell = ok and num(sell) or nil
    if not sell and _G.C_Item and _G.C_Item.RequestLoadItemDataByID then pc(_G.C_Item.RequestLoadItemDataByID, id) end
    return sell
end
function M.Stock(id)
    local own = ns.OwnedItems and ns.OwnedItems()[id]
    local n = num(pc(_G.GetItemCount, id, true))
    return n or (own and 1 or 0)
end
-- lines for an item tooltip; shift adds 30-day average, stock, seller speed and vendor hint. {} when nothing is known.
function M.TipLines(id, shift)
    local ser = M.Series(id)
    local st = M.Stats(ser)
    if not st then return {} end
    local out = { "|cffF0B938TorporSim|r " .. L["Market"] .. " " .. M.Coin(st.last) .. (M.Trend(st.change7) and ("  " .. M.Trend(st.change7)) or "") }
    if shift then
        out[#out + 1] = string.format("%s %s", L["30-day average"], M.Coin(st.ma30))
        local stock, seller = M.Stock(id), M.Seller(st.qtyChange)
        if stock > 0 then out[#out + 1] = string.format(L["You hold %d"], stock) end
        if seller then out[#out + 1] = seller end
        local v = vendorOf(id)
        if v and v > st.last * 0.95 then out[#out + 1] = M.Icon("vendor_coin", 12) .. " " .. string.format(L["Worth more at a vendor (%s)"], M.Coin(v)) end
    end
    return out
end

---------------------------------------------------------------- chart widget
local function fs(parent, size, r, g, b)
    local t = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pcall(t.SetTextColor, t, r or 1, g or 1, b or 1)
    return t
end
-- opt: mini (sparkline: no volume, no hover), vol (volume band height). Returns frame with :Set(series), nil without CreateFrame.
function M.Chart(parent, w, h, opt)
    if not _G.CreateFrame then return nil end
    opt = opt or {}
    local ok, f = pcall(_G.CreateFrame, "Frame", nil, parent)
    if not ok or not f then return nil end
    pcall(f.SetSize, f, w, h)
    local T = ns.Theme and ns.Theme.WHITE8 or "Interface\\Buttons\\WHITE8X8"
    local vh = opt.mini and 0 or math.floor(h * 0.22)
    if not opt.mini then local pnl = f:CreateTexture(nil, "BACKGROUND"); pnl:SetAllPoints(); pnl:SetTexture(M.MEDIA .. "chart_panel") end
    local tex, lines, used, usedL = {}, {}, 0, 0
    local canLine = type(f.CreateLine) == "function"
    local function tx(r, g, b, a, x, y, tw, th)
        used = used + 1
        local t = tex[used]
        if not t then t = f:CreateTexture(nil, "ARTWORK"); tex[used] = t end
        t:ClearAllPoints(); t:SetTexture(T); t:SetVertexColor(r, g, b, a); t:SetSize(math.max(tw, 1), math.max(th, 1))
        t:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, y); t:Show()
    end
    local function ln(c, a, thick, x1, y1, x2, y2)
        usedL = usedL + 1
        local l = lines[usedL]
        if not l then l = f:CreateLine(nil, "ARTWORK"); lines[usedL] = l end
        l:SetThickness(thick); l:SetColorTexture(c[1], c[2], c[3], a)
        l:SetStartPoint("BOTTOMLEFT", f, x1, y1); l:SetEndPoint("BOTTOMLEFT", f, x2, y2); l:Show()
    end
    local tip = not opt.mini and fs(f, 10, 1, 1, 1)
    if tip then tip:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -1) end
    -- dashed horizontal reference line at height y (textures: no CreateLine needed)
    local function dash(c, y) for x = 0, w - 4, 7 do tx(c[1], c[2], c[3], 0.85, x, y, 4, 1) end end
    -- ser: our scans (gold line); refs: TSM reference prices (dashed); ser2: TSM market over time (blue line, same scales)
    function f:Set(ser, refs, ser2)
        pcall(function()
            for i = 1, #tex do tex[i]:Hide() end
            for i = 1, #lines do lines[i]:Hide() end
            used, usedL = 0, 0
            ser2 = ser2 or {}
            if #ser == 0 and #ser2 > 0 then ser, ser2 = ser2, {} end -- only TSM: it is the main line
            self.ser = ser
            local extra, span = {}, nil
            for _, r in ipairs(refs or {}) do extra[#extra + 1] = r.v end
            if #ser2 > 0 and #ser > 0 then
                span = { math.min(ser[1][1], ser2[1][1]), math.max(ser[#ser][1], ser2[#ser2][1]) }
                for _, p in ipairs(ser2) do extra[#extra + 1] = p[3] end
            end
            self.pts = M.Map(ser, w, h - vh, vh, extra, span)
            local pts, st = self.pts, M.Stats(ser)
            if #pts == 0 then return end
            local up = not st or not st.change7 or st.change7 >= 0
            local col = up and GREEN or RED
            local step = math.max(2, w / math.max(#pts, 1))
            for _, p in ipairs(pts) do
                if not opt.mini then tx(0.5, 0.5, 0.6, 0.55, p.x - 1, 0, math.min(step - 1, 6), p.bar) end -- volume bars
                tx(col[1], col[2], col[3], 0.13, p.x - step / 2, vh, step, p.y) -- area under the line
            end
            -- 7-day average: dim line at the average level
            local _, lo, hi = M.Map(ser, w, h - vh, vh, extra, span)
            if st and #pts > 1 and canLine and not opt.mini then
                local y = 1 + (st.ma7 - lo) / (hi - lo) * (h - vh - 2)
                if y >= 0 and y <= h - vh then ln(MUTED, 0.5, 1, 0, y + vh, w, y + vh) end
            end
            for _, r in ipairs(refs or {}) do dash(r.c, 1 + (r.v - lo) / (hi - lo) * (h - vh - 2) + vh) end
            local ext2 = { lo, hi } -- same y scale as the gold line
            local p2 = #ser2 > 0 and M.Map(ser2, w, h - vh, 0, ext2, span) or {}
            for i, p in ipairs(p2) do
                if canLine and i > 1 then ln(BLUE, 0.9, 1.5, p2[i - 1].x, p2[i - 1].y + vh, p.x, p.y + vh) end
                tx(BLUE[1], BLUE[2], BLUE[3], 1, p.x - 1, p.y + vh - 1, 3, 3)
            end
            for i, p in ipairs(pts) do
                if canLine and i > 1 then ln(GOLD, 1, opt.mini and 1.5 or 2, pts[i - 1].x, pts[i - 1].y + vh, p.x, p.y + vh)
                elseif not canLine then tx(GOLD[1], GOLD[2], GOLD[3], 1, p.x - 1, p.y + vh - 1, 2, 2) end
            end
            local e = pts[#pts]
            tx(col[1], col[2], col[3], 1, e.x - 2, e.y + vh - 2, 4, 4) -- end dot by trend
        end)
    end
    if not opt.mini and f.EnableMouse then
        local function track() -- built once: the OnUpdate below runs every frame while hovered
            local cx = _G.GetCursorPosition() / f:GetEffectiveScale() - f:GetLeft()
            local p = f.pts and M.Nearest(f.pts, cx)
            if p then tip:SetText(dateText(p.d) .. "  " .. M.Coin(p.v)) end
        end
        local function hover() pcall(track) end
        f:EnableMouse(true)
        f:SetScript("OnEnter", function() f:SetScript("OnUpdate", hover) end)
        f:SetScript("OnLeave", function() f:SetScript("OnUpdate", nil); tip:SetText("") end)
    end
    return f
end

-- THE one read of an item's chart history. ns.PriceHistory (the Stats page's long-term store: hourly points rolled into daily
-- summaries) when it is loaded, else nil and the caller keeps our own scan series. Points are {at, min, median, qty, mv} as AH.lua
-- writes them. own: the other AH's list (st = that scan). We never prune or reshape the stored history here.
function M.HistoryPoints(id, st, own)
    local H = ns.PriceHistory
    if not (H and H.Range) then return nil end
    local key = type(st) == "table" and (st.ah or st.faction) or nil
    local pts = pc(H.Range, id, key, nil) -- one parse per redraw: the caller keeps the result in its model
    if type(pts) ~= "table" or #pts == 0 then return nil end
    local out = {} -- the chart's series shape {day, min, median, qty, mv}; daily summaries give avg for both lines
    for i, p in ipairs(pts) do
        if num(p.at) and num(p.min) then
            local src = p.guild and ("guild: " .. p.guild) or (p.imported and L["Your old scans"]) or (p.daily and L["daily summary of your scans"]) or L["your scan"]
            out[#out + 1] = { p.at / DAY, p.min, p.median or p.avg or p.close or p.min, p.qty, p.mv or p.avg, src, daily = p.daily }
        end
    end
    return #out > 0 and out or nil
end
-- the range's average for the dashed line: PriceHistory.Stats over the chosen window (nil: the chart averages its own line)
function M.RangeAvg(id, ah)
    local H = ns.PriceHistory
    if not (id and H and H.Stats) then return nil end
    local days = M.ChartRange()
    local s = pc(H.Stats, id, ah, days and days * DAY or nil)
    return type(s) == "table" and num(s.avg) or nil
end
-- chart range (owner 2026-12-09: "24 Hours | 7 Day | 14 Day", remembered): days shown back from now, nil = everything
M.RANGES = { { 1, "24h" }, { 7, "7d" }, { 14, "14d" }, { 30, "30d" }, { 60, "60d" }, { 90, "90d" }, { nil, "All" } } -- owner: more than 14 days
function M.ChartRange() local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.chartRange; return num(d) end
function M.SetChartRange(days) if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end _G.TorporSimDB.chartRange = num(days); M.RefreshViews() end
-- the points of a line {{d, v}} inside the last `days` days before nowD (days, with fraction); no days: all of them
function M.InRange(line, days, nowD)
    if not num(days) then return line or {} end
    local out, from = {}, (num(nowD) or 0) - days
    for _, p in ipairs(line or {}) do if p[1] >= from then out[#out + 1] = p end end
    return out
end
-- {min = lowest point, max = highest point, avg} of a line
function M.LineStats(line)
    local lo, hi, s, n = nil, nil, 0, 0
    for _, p in ipairs(line or {}) do
        if num(p[2]) then
            if not lo or p[2] < lo[2] then lo = p end
            if not hi or p[2] > hi[2] then hi = p end
            s, n = s + p[2], n + 1
        end
    end
    return { min = lo, max = hi, avg = n > 0 and s / n or nil }
end
-- the detail's "Price history" chart: market value (gold) and lowest buyout (blue) as thin point-to-point lines, 3 gold y labels
-- (max, middle, min) on faint grid lines, the first day bottom left and the last point's time bottom right, a dot on each last
-- point. One point: both dots with their values and "Next scan adds a point". Returns frame with :Set(mv, lb), nil without CreateFrame.
function M.PriceChart(parent, w, h, compact)
    if not _G.CreateFrame then return nil end
    local ok, f = pcall(_G.CreateFrame, "Frame", nil, parent)
    if not ok or not f then return nil end
    pcall(f.SetSize, f, w, h)
    local T = ns.Theme and ns.Theme.WHITE8 or "Interface\\Buttons\\WHITE8X8"
    local GL, BOT, TOP = compact and 32 or 40, 12, 5 -- y label gutter, x label band, top pad
    local RG = compact and 40 or 48 -- right gutter: the reference labels (avg, TSM) beside the plot, never on its lines
    local x0, x1, y0, y1 = GL, w - 4 - RG, BOT + 2, h - TOP
    f.box = { x0 = x0, x1 = x1, rg = RG, w = w } -- the right gutter's labels end at x1 + RG + 2 <= w
    local canLine = type(f.CreateLine) == "function"
    local tex, lines, labels, used, usedL, usedF = {}, {}, {}, 0, 0, 0
    local function tx(c, a, x, y, tw, th)
        used = used + 1
        local t = tex[used]
        if not t then t = f:CreateTexture(nil, "ARTWORK"); tex[used] = t end
        t:ClearAllPoints(); t:SetTexture(T); t:SetVertexColor(c[1], c[2], c[3], a); t:SetSize(math.max(tw, 1), math.max(th, 1))
        t:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, y); t:Show()
    end
    local function ln(c, x1_, y1_, x2_, y2_, sub)
        usedL = usedL + 1
        local l = lines[usedL]
        if not l then l = f:CreateLine(nil, "ARTWORK"); lines[usedL] = l end
        if l.SetDrawLayer then pcall(l.SetDrawLayer, l, "ARTWORK", sub or 1) end -- market value above the lowest line
        l:SetThickness(2); l:SetColorTexture(c[1], c[2], c[3], 1)
        l:SetStartPoint("BOTTOMLEFT", f, x1_, y1_); l:SetEndPoint("BOTTOMLEFT", f, x2_, y2_); l:Show()
    end
    local function label(text, c, point, x, y)
        usedF = usedF + 1
        local t = labels[usedF]
        if not t then t = fs(f, 9); labels[usedF] = t end
        t:ClearAllPoints(); t:SetText(text); t:SetTextColor(c[1], c[2], c[3]); t:SetPoint(point, f, "BOTTOMLEFT", x, y); t:Show()
        return t
    end
    -- a reference label at the right edge on a small dark plate, so it never sits on the lines
    local function plated(text, c, y)
        tx({ 0.05, 0.05, 0.07 }, 0.85, x1 + 2, y - 6, RG, 12)
        local t = label(text, c, "LEFT", x1 + 4, y)
        if t.SetWidth then pcall(t.SetWidth, t, RG - 2) end
        if t.SetWordWrap then pcall(t.SetWordWrap, t, false) end
        if t.SetDrawLayer then pcall(t.SetDrawLayer, t, "OVERLAY") end
    end
    -- hover (owner 2026-12-09: hovering showed nothing): a mouse layer over the plot, a guide line and dot on the nearest point
    local hov = _G.CreateFrame("Frame", nil, f)
    pcall(hov.SetPoint, hov, "BOTTOMLEFT", f, "BOTTOMLEFT", x0, y0); pcall(hov.SetPoint, hov, "TOPRIGHT", f, "BOTTOMLEFT", x1, y1)
    pcall(hov.SetFrameLevel, hov, (tonumber(pc(f.GetFrameLevel, f)) or 1) + 5)
    pcall(hov.EnableMouse, hov, true)
    local guide = hov:CreateTexture(nil, "OVERLAY"); pcall(guide.SetColorTexture, guide, 1, 1, 1, 0.35); pcall(guide.SetWidth, guide, 1); pcall(guide.Hide, guide)
    local dot = hov:CreateTexture(nil, "OVERLAY"); pcall(dot.SetColorTexture, dot, 1, 0.9, 0.3, 1); pcall(dot.SetSize, dot, 7, 7); pcall(dot.Hide, dot)
    f.hover = hov
    -- x: px from the plot's left edge -> the picked point (tooltip shown); nil when nothing is drawn
    function f:HoverAt(x)
        local g = f.geo
        if not g then return nil end
        local d = g.d1 > g.d0 and g.d0 + (x / math.max(1, x1 - x0)) * (g.d1 - g.d0) or g.d0
        local h = M.HoverPick(g.mv, g.lb, d)
        if not h then return nil end
        local px, v = g.X(h.d) - x0, h.mv or h.lb
        pcall(guide.ClearAllPoints, guide); pcall(guide.SetPoint, guide, "TOP", hov, "TOPLEFT", px, 0); pcall(guide.SetPoint, guide, "BOTTOM", hov, "BOTTOMLEFT", px, 0); pcall(guide.Show, guide)
        pcall(dot.ClearAllPoints, dot); pcall(dot.SetPoint, dot, "CENTER", hov, "BOTTOMLEFT", px, g.Y(v) - y0); pcall(dot.Show, dot)
        local G = _G.GameTooltip
        if G then
            local t = M.HoverLines(h)
            pcall(G.SetOwner, G, hov, "ANCHOR_CURSOR")
            pcall(G.SetText, G, t[1], 1, 0.82, 0)
            for i = 2, #t do pcall(G.AddDoubleLine, G, t[i][1], t[i][2], 0.7, 0.7, 0.7, 1, 1, 1) end
            pcall(G.Show, G)
        end
        f.hovered = h
        return h
    end
    local function track()
        local cx = tonumber((pc(_G.GetCursorPosition))) or 0
        local sc = tonumber(pc(hov.GetEffectiveScale, hov)) or 1
        local left = tonumber(pc(hov.GetLeft, hov)) or 0
        f:HoverAt(cx / sc - left)
    end
    pcall(hov.SetScript, hov, "OnEnter", function() pcall(hov.SetScript, hov, "OnUpdate", track); track() end)
    pcall(hov.SetScript, hov, "OnLeave", function()
        pcall(hov.SetScript, hov, "OnUpdate", nil); pcall(guide.Hide, guide); pcall(dot.Hide, dot)
        local G = _G.GameTooltip; if G then pcall(G.Hide, G) end
    end)
    -- mv, lb: the two lines {{d, copper}}; refs: TSM context lines {{v, text}} (dashed, labelled at the right)
    -- dashed segment: 2px dots every 5px (the other auction house's lines)
    local function dashed(c, ax, ay, bx, by)
        local n = math.max(1, math.floor(math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2) / 5))
        for k = 0, n do tx(c, 0.9, ax + (bx - ax) * k / n - 1, ay + (by - ay) * k / n - 1, 2, 2) end
    end
    -- mv, lb: the two lines {{d, copper}} of the AH shown; refs: TSM context lines {{v, text}} (dashed grey, labelled at the right);
    -- mv2, lb2: the other auction house's lines (dashed, same colours), name2 its name for the legend
    -- new size (the Market tab follows the window): the plot box moves with it, the last data is drawn again
    function f:Resize(nw, nh)
        w, h = nw, nh
        pcall(f.SetSize, f, w, h)
        x1, y1 = w - 4 - RG, h - TOP
        f.box = { x0 = x0, x1 = x1, rg = RG, w = w }
        pcall(hov.ClearAllPoints, hov); pcall(hov.SetPoint, hov, "BOTTOMLEFT", f, "BOTTOMLEFT", x0, y0); pcall(hov.SetPoint, hov, "TOPRIGHT", f, "BOTTOMLEFT", x1, y1)
        if type(rawget(f, "last")) == "table" then f:Set(unpack(f.last, 1, 8)) end
    end
    -- vol: {{d, listed quantity}} (faint bars); the chosen range (M.ChartRange) filters every line; avg dashed, the lowest point green
    function f:Set(mv, lb, refs, mv2, lb2, name2, vol, avg)
        f.last = { mv, lb, refs, mv2, lb2, name2, vol, avg }
        f.stats, f.geo = nil, nil
        pcall(function()
            local days = M.ChartRange()
            local nowD = (tonumber(pc(_G.time)) or os.time()) / DAY
            mv, lb, mv2, lb2, vol = M.InRange(mv, days, nowD), M.InRange(lb, days, nowD), M.InRange(mv2 or {}, days, nowD), M.InRange(lb2 or {}, days, nowD), M.InRange(vol or {}, days, nowD)
            for i = 1, #tex do tex[i]:Hide() end
            for i = 1, #lines do lines[i]:Hide() end
            for i = 1, #labels do labels[i]:Hide() end
            used, usedL, usedF = 0, 0, 0
            mv2, lb2 = mv2 or {}, lb2 or {}
            local function cat(a, b) local o = {} for _, p in ipairs(a) do o[#o + 1] = p end for _, p in ipairs(b) do o[#o + 1] = p end return o end
            local lo, hi = M.Range(cat(mv, mv2), cat(lb, lb2), refs)
            if not lo then -- no points: the empty frame (grid lines, baseline) so an unscanned AH looks like the other panel
                for k = 0, 3 do tx(MUTED, k == 0 and 0.5 or 0.16, x0, y0 + (y1 - y0) * k / 3, x1 - x0, 1) end
                return
            end
            local d0, d1 = math.huge, -math.huge
            for _, l in ipairs({ mv, lb, mv2, lb2 }) do for _, p in ipairs(l) do d0, d1 = math.min(d0, p[1]), math.max(d1, p[1]) end end
            local function X(d) return d1 > d0 and x0 + (d - d0) / (d1 - d0) * (x1 - x0) or x1 end
            local function Y(v) return y0 + (v - lo) / (hi - lo) * (y1 - y0) end
            f.geo = { d0 = d0, d1 = d1, X = X, Y = Y, mv = #mv > 0 and mv or mv2, lb = #lb > 0 and lb or lb2 }
            for k = 0, 3 do -- 4 grid lines; min and max labelled just left of the plot; the lowest is the baseline
                local v = lo + (hi - lo) * k / 3
                tx(MUTED, k == 0 and 0.5 or 0.16, x0, Y(v), x1 - x0, 1)
                if k == 0 or k == 3 then label(M.CoinAxis(v), GOLD, "RIGHT", x0 - 3, Y(v)) end
            end
            -- volume: faint bars up to a third of the plot for the listed quantity at each scan
            local vmax = 0
            for _, p in ipairs(vol) do vmax = math.max(vmax, num(p[2]) or 0) end
            if vmax > 0 then for _, p in ipairs(vol) do local bh = (y1 - y0) / 3 * (num(p[2]) or 0) / vmax; if bh >= 1 then tx(MUTED, 0.18, X(p[1]) - 1, y0, 3, bh) end end end
            -- the range's average (market value) dashed and labelled; the lowest point marked green
            local st = M.LineStats(mv)
            st.avg = num(avg) or st.avg
            local low = M.LineStats(#lb > 0 and lb or mv).min
            f.stats = { avg = st.avg, low = low, n = #mv }
            -- reference lines (avg dashed gold, TSM dashed grey); their labels at the right edge above the line, on a plate, apart
            local rl = {}
            if st.avg and #mv > 1 then
                local y = Y(st.avg)
                for x = x0, x1 - 4, 7 do tx(GOLD, 0.5, x, y, 3, 1) end
                rl[#rl + 1] = { y = y, text = string.format(L["avg %s"], M.Plain(M.CoinShort(math.floor(st.avg + 0.5)))), c = GOLD }
            end
            for _, r in ipairs(refs or {}) do
                local y = Y(r.v)
                for x = x0, x1 - 4, 8 do tx({ 0.85, 0.85, 0.85 }, 0.45, x, y, 4, 1) end
                rl[#rl + 1] = { y = y, text = r.short or r.text, c = MUTED }
            end
            local ys = {}
            for i, r in ipairs(rl) do ys[i] = math.max(y0 + 6, math.min(r.y, y1 - 6)) end
            ys = M.SpreadYs(ys, 11)
            local single = d1 <= d0 -- every point at one time: levels across the plot
            local MVC, lastY = (#lb > 0 or #lb2 > 0) and YELLOW or GOLD, nil -- both series: market value yellow against the blue lowest; lastY: one scan's lowest and market at one level share one value label
            for _, l in ipairs({ { lb2, BLUE, true }, { mv2, MVC, true }, { lb, BLUE }, { mv, MVC } }) do
                local pts, c, dash = l[1], l[2], l[3]
                if single and pts[1] then -- one scan: a level across the plot, dot and value at the right end
                    local y = Y(pts[1][2])
                    if dash then dashed(c, x0, y, x1, y)
                    elseif canLine then ln(c, x0, y, x1, y) else tx(c, 1, x0, y - 1, x1 - x0, 2) end
                    tx(c, 1, x1 - 3, y - 3, 6, 6)
                    local lt = M.CoinAxis(pts[1][2]); if not dash and not (lastY and math.abs(lastY[1] - y) < 11 and lastY[2] == lt) then label(lt, c, "BOTTOMRIGHT", x1 - 6, y + 2); lastY = { y, lt } end
                else
                    for i = 2, #pts do
                        local ax, ay, bx, by = X(pts[i - 1][1]), Y(pts[i - 1][2]), X(pts[i][1]), Y(pts[i][2])
                        if dash then dashed(c, ax, ay, bx, by) elseif canLine then ln(c, ax, ay, bx, by, c == MVC and 3 or 1) end
                    end
                    for i, p in ipairs(pts) do local big = i == #pts and 5 or 3; tx(c, 1, X(p[1]) - big / 2, Y(p[2]) - big / 2, big, big) end
                end
            end
            if low and not single then tx(GREEN, 1, X(low[1]) - 3.5, Y(low[2]) - 3.5, 7, 7) end
            for i, r in ipairs(rl) do plated(r.text, r.c, ys[i]) end
            if (#mv2 > 0 or #lb2 > 0) and name2 then label(string.format(L["dotted: %s"], name2), MUTED, "TOPLEFT", x0 + 2, y1) end
            local a, b = M.XLabels(d0, d1)
            if single then label(L["Next scan adds a point"], MUTED, "BOTTOMLEFT", x0, 0)
            else label(a, MUTED, "BOTTOMLEFT", x0, 0) end
            label(b, MUTED, "BOTTOMRIGHT", x1, 0)
            if not single then -- 3 ticks between the first and last date (4 when wide)
                for _, t in ipairs(M.XTicks(d0, d1, (x1 - x0) > 360 and 4 or 3)) do
                    tx(MUTED, 0.4, X(t.d), y0 - 3, 1, 3)
                    label(t.text, MUTED, "BOTTOM", X(t.d), 0)
                end
            end
        end)
    end
    return f
end

-- one cell of the grid (label + value) cw px wide: fixed label and value columns, the value right-aligned; short labels
-- ("Lowest", "Vendor", "TSM hist") when the cell is narrow -> {lw, vw, compact}
M.CELL_GAP = 8
function M.CellLayout(cw)
    cw = math.floor(cw or 0)
    local compact = cw < 260
    local lw = compact and 54 or 100 -- the longest label of each set ("Updated", "Vendor buys for:") fits
    -- owner 2026-12-11: labels left, gold right-aligned, never touching: an 8 px gap between the two columns
    return { lw = lw, vw = math.max(10, cw - lw - M.CELL_GAP), gap = M.CELL_GAP, compact = compact }
end
-- the grid of the "Auction house" section: rows {label, value, label, value}; compact: short labels and coins
function M.Grid(m, compact, t)
    local coin = compact and M.CoinShort or M.Coin
    local function c(v) return v and coin(v) or "-" end
    local mv = m.mv or m.median
    local listed = m.qty and (m.n and string.format(compact and L["%d in %d"] or L["%d in %d auctions"], m.qty, m.n) or tostring(m.qty)) or "-"
    local trend = L["needs 2 scans"]
    if m.st and m.st.change7 then
        local pct = math.floor(m.st.change7 + 0.5)
        trend = hex(pct >= 0 and GREEN or RED) .. string.format(compact and "%+d%%" or L["%+d%% vs recent scans"], pct) .. "|r"
    end
    local rows = {
        { compact and L["Listed"] or L["Listed:"], listed, compact and L["Updated"] or L["Updated:"], m.at and string.format(L["%s ago"], M.Age((t or tonumber(pc(_G.time)) or os.time()) - m.at)) or "-" },
        { compact and L["Market"] or L["Market value:"], c(mv), compact and L["Lowest"] or L["Lowest buyout:"], c(m.min) },
        { compact and L["Vendor"] or L["Vendor buys for:"], c(m.vendor), compact and L["Trend"] or L["Trend:"], trend },
    }
    if m.other and m.key then -- both auction houses: "market / lowest" each, the faction one first, the cheaper market value green
        local a, b = { key = m.key, mv = mv, min = m.min }, m.other
        if a.key == "Neutral" then a, b = b, a end
        local function cell(x, y)
            local t = (x.mv and M.CoinShort(x.mv) or "-") .. " / " .. (x.min and M.CoinShort(x.min) or "-")
            return (x.mv and y.mv and x.mv < y.mv) and (hex(GREEN) .. t .. "|r") or t
        end
        table.insert(rows, 3, { L[a.key] .. (compact and "" or ":"), cell(a, b), L[b.key] .. (compact and "" or ":"), cell(b, a) })
    end
    if m.tsm and (m.tsm.market or m.tsm.historical) then
        rows[#rows + 1] = { compact and L["TSM mkt"] or L["TSM market:"], c(m.tsm.market), compact and L["TSM hist"] or L["TSM historical:"], c(m.tsm.historical) }
    end
    return rows
end
-- "Search auction house": the item's name into the AH window's search bar and search; else a browse query. -> true when sent
function M.SearchAH(id)
    local name = M.RawName and M.RawName(id) or (info(id))
    if not name then return false end
    local F = _G.AuctionHouseFrame
    local bar = F and F.SearchBar
    if bar and bar.SearchBox and bar.StartSearch then
        pc(bar.SearchBox.SetText, bar.SearchBox, name)
        return pcall(bar.StartSearch, bar) and true or false
    end
    local C = _G.C_AuctionHouse
    if type(C) == "table" and C.SendBrowseQuery then
        return pcall(C.SendBrowseQuery, { searchString = name, sorts = {}, filters = {} }) and true or false
    end
    return false
end
-- "Link in chat": into the open chat line, else opens chat with it. -> true when linked
function M.LinkItem(id)
    local CP = ns.Compat
    local _, link = pc(CP and CP.ItemInfo or _G.GetItemInfo, id)
    if type(link) ~= "string" then return false end
    if pc(_G.ChatEdit_InsertLink, link) then return true end
    return pcall(_G.ChatFrame_OpenChat, link) and true or false
end

---------------------------------------------------------------- market list and item detail (the Market tab, the AH dock, /tsim price)
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local function nowT() return tonumber(pc(_G.time)) or os.time() end
-- seconds -> "now", "5m", "2h", "3d"; nil or negative -> "?"
function M.Age(sec)
    sec = num(sec)
    if not sec or sec < 0 then return "?" end
    if sec < 60 then return L["now"] end
    if sec < 3600 then return math.floor(sec / 60) .. "m" end
    if sec < DAY then return math.floor(sec / 3600) .. "h" end
    return math.floor(sec / DAY) .. "d"
end

M.SORTS = { "qty", "price", "name", "age", "mv" }
-- the list: one row per item of the own scans (its newest history point) plus site items never scanned here.
-- st = AH.Latest(); o = {query, sort ("qty" | "price" | "name" | "age"), nameOf(id) -> name | nil, site = M.Site()}.
-- -> rows {id, min, median, qty (nil: site price), at, name}, the count before the search. The search matches loaded names
-- (any part, any case) or the item id. ponytail: an unloaded name does not match until the game has it; GET_ITEM_INFO_RECEIVED redraws.
function M.Rows(st, o)
    o = o or {}
    local out, seen = {}, {}
    for id, h in pairs(st and type(st.hist) == "table" and st.hist or {}) do
        local p = type(h) == "table" and h[#h]
        id = num(id)
        if id and type(p) == "table" and num(p[1]) and num(p[3]) then
            out[#out + 1] = { id = id, min = num(p[2]) or p[3], median = p[3], qty = num(p[4]), at = p[1], mv = num(p[5]) or p[3] }
            seen[id] = true
        end
    end
    if type(o.site) == "table" then
        siteItem(o.site, 0)
        for id, it in pairs(index) do
            local v, k
            for i = #it.p, 1, -1 do if it.p[i] > 0 then v, k = it.p[i], i; break end end
            if v and not seen[id] then out[#out + 1] = { id = id, min = v, median = v, mv = v, at = (it.e - #it.p + k) * DAY } end
        end
    end
    if type(o.other) == "table" and type(o.other.hist) == "table" then -- the other AH: omv on each row; its own items too
        local by = {}
        for _, row in ipairs(out) do by[row.id] = row end
        for id, h in pairs(o.other.hist) do
            local p = type(h) == "table" and h[#h]
            id = num(id)
            if id and type(p) == "table" and num(p[1]) and num(p[3]) then
                local row = by[id]
                if not row then row = { id = id, min = num(p[2]) or p[3], at = p[1] }; out[#out + 1] = row end
                row.omv = num(p[5]) or p[3]
            end
        end
    end
    local total = #out
    local q = (tostring(o.query or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""))
    if (q ~= "" or o.sort == "name") and o.nameOf then for _, r in ipairs(out) do r.name = o.nameOf(r.id) end end
    if q ~= "" then
        local keep = {}
        for _, r in ipairs(out) do
            if (type(r.name) == "string" and r.name:lower():find(q, 1, true)) or tostring(r.id) == q then keep[#keep + 1] = r end
        end
        out = keep
    end
    local k = o.sort or "qty"
    table.sort(out, function(a, b)
        if k == "name" then
            if (a.name == nil) ~= (b.name == nil) then return a.name ~= nil end
            if a.name and a.name ~= b.name then return a.name < b.name end
        elseif k == "price" then if a.min ~= b.min then return a.min > b.min end
        elseif k == "mv" then if a.mv ~= b.mv then return (a.mv or 0) > (b.mv or 0) end
        elseif k == "omv" then if a.omv ~= b.omv then return (a.omv or 0) > (b.omv or 0) end
        elseif k == "age" then if a.at ~= b.at then return a.at > b.at end
        elseif (a.qty or -1) ~= (b.qty or -1) then return (a.qty or -1) > (b.qty or -1) end
        return a.id < b.id
    end)
    return out, total
end

-- what the list says instead of rows; nil when it has rows
function M.EmptyText(total, shown, query)
    if (total or 0) == 0 then return L["No auction house scan yet. Open the auction house and press Scan (top right of this window)."] end
    if (shown or 0) == 0 then return string.format(L["No item matches \"%s\". Try part of the name; names show once the game has loaded them."], tostring(query or "")) end
end

-- "12s 34c", "1g 5s", "250" (copper) -> copper | nil
function M.ParseCoin(s)
    s = tostring(s or ""):lower():gsub("%s+", "")
    if s == "" then return nil end
    if s:match("^%d+$") then return tonumber(s) end
    local total, rest = 0, s:gsub("[%d%.]+[gsc]", "")
    if rest ~= "" then return nil end
    for v, u in s:gmatch("([%d%.]+)([gsc])") do total = total + (tonumber(v) or 0) * (u == "g" and 10000 or u == "s" and 100 or 1) end
    return math.floor(total + 0.5)
end
-- the detail's "My price" row (only with the shared rule loaded)
function M.PaintMy(v, id)
    if not v.myL then return end
    local R = ns.PriceRule
    local on = R and R.My and R.SetMy and id and true or false
    for _, x in ipairs({ v.myL, v.my, v.myClear, v.myNote }) do if x then x:SetShown(on) end end
    if not on then return end
    local mine = R.My(id)
    if v.my and not v.my:HasFocus() then v.my:SetText(mine and (ns.Orders and ns.Orders.Money and ns.Orders.Money(mine) or tostring(mine)) or "") end
    v.myNote:SetText(mine and L["used for posting"] or L["Not set, the AH price is used"])
    v.myClear:SetEnabled(mine and true or false)
end
-- "Suggested: avg 7d 1s 98c, lowest 1s 84c -> posting at 1s 98c" (PriceRule.Reason), else the bare price
function M.PlanText(plan)
    if type(plan) ~= "table" or not plan.price then return "" end
    return L["Suggested: "] .. (plan.reason or string.format(L["%s each"], M.Coin(plan.price)))
end

-- everything the detail pane shows, without frames. env = {scan = AH.Latest(), bags, ahOpen, under (own undercut auctions of it), now,
-- tsm = M.TSM(id), tser = M.TSMSeries(id), vendor}. mv, lb: the chart's market value and lowest buyout lines (M.PriceLines);
-- n: auctions of the item in the last scan; mv: its market value (AH.lua)
-- auction house cut on the sale: 15% on the neutral AH, 5% on a faction AH (the client does not tell; the classic values)
local CUT = { Neutral = 0.15 }
function M.Cut(key) return CUT[key] or 0.05 end
-- the better way round between two AHs a, b ({key, mv, min}): buy at one's lowest buyout, sell at the other's market value after
-- its cut -> {buy, at, sell, price, net}, nil when neither way gains
function M.Arb(a, b)
    local best
    for _, d in ipairs({ { a, b }, { b, a } }) do
        local buy, sell = d[1], d[2]
        if buy and sell and num(buy.min) and num(sell.mv) then
            local net = math.floor(sell.mv * (1 - M.Cut(sell.key)) - buy.min)
            if net > 0 and (not best or net > best.net) then best = { buy = buy.key, at = buy.min, sell = sell.key, price = sell.mv, net = net } end
        end
    end
    return best
end
function M.ArbText(x)
    return x and string.format(L["Buy on %s at %s, sell on %s at %s: +%s after cut"], L[x.buy], M.Coin(x.at), L[x.sell], M.Coin(x.price), M.Coin(x.net)) or nil
end
---------------------------------------------------------------- flips and old scans (pure)
-- a flip: buy at one AH's lowest buyout, resell at the other's market value after the seller's cut (faction 5%, neutral 15%).
-- Flagged (shown greyed, sorted last): fewer than FLIP_MIN_SELL listed where you sell, or a scan older than STALE.
M.STALE, M.FLIP_CAP, M.FLIP_MIN_SELL = DAY, 20, 3
M.AMBER = "|cffFF9F1C"
function M.AHShort(key) return key == "Neutral" and L["Blackwater"] or L[key or "?"] end
-- "2d" when the scan made at `at` is older than a day, else nil
function M.OldTag(at, t)
    at = num(at)
    local a = at and (t or nowT()) - at
    return a and a > M.STALE and M.Age(a) or nil
end
-- the header warning for an AH whose latest scan is older than a day, else nil
function M.StaleText(key, at, t)
    if not M.OldTag(at, t) then return nil end
    local d = math.floor(((t or nowT()) - at) / DAY)
    return string.format(L["%s scan is %s old - prices may be wrong, scan again"], M.AHShort(key), d == 1 and L["1 day"] or string.format(L["%d days"], d))
end
-- buy = {key, min, dist, at}, sell = {key, mv, qty, at}; deposit: copper per item when known. -> {buy, at, sell, price, cut, each,
-- qty (listed at the buy price, from dist), total (each x qty up to FLIP_CAP), margin, age (of the older scan), warn} | nil (no gain)
function M.Flip(buy, sell, t, deposit)
    if not (buy and sell and num(buy.min) and num(sell.mv)) then return nil end
    local cut = M.Cut(sell.key)
    local each = math.floor(sell.mv * (1 - cut) - buy.min - (num(deposit) or 0))
    if each <= 0 then return nil end
    local qty, d = 0, type(buy.dist) == "table" and buy.dist or {}
    for i = 1, #d - 1, 2 do if (num(d[i]) or math.huge) <= buy.min then qty = qty + (num(d[i + 1]) or 0) end end
    qty = math.max(1, qty)
    local age = (t or nowT()) - math.min(num(buy.at) or 0, num(sell.at) or 0)
    local warn
    if age > M.STALE then warn = string.format(L["scan %s old"], M.Age(age))
    elseif (num(sell.qty) or 0) < M.FLIP_MIN_SELL then warn = string.format(L["under %d listed on %s"], M.FLIP_MIN_SELL, M.AHShort(sell.key)) end
    return { buy = buy.key, at = buy.min, sell = sell.key, price = sell.mv, cut = cut, each = each, qty = qty,
        total = each * math.min(qty, M.FLIP_CAP), margin = each / buy.min, age = age, warn = warn }
end
local function flipSide(st, id)
    local e = st and type(st.items) == "table" and st.items[id]
    if type(e) ~= "table" then return nil end
    return { key = st.ah or st.faction, min = num(e.min), mv = num(e.mv) or num(e.median), qty = num(e.qty), dist = type(st.dist) == "table" and st.dist[id] or nil, at = num(st.at) }
end
-- the better flip for item id between the faction scan fac and the neutral scan neu; dir: "both" | "toNeu" (faction -> Blackwater) | "toFac"
function M.ItemFlip(id, fac, neu, dir, t)
    local a, b = flipSide(fac, id), flipSide(neu, id)
    if not (a and b) then return nil end
    local x = (dir ~= "toFac") and M.Flip(a, b, t) or nil
    local y = (dir ~= "toNeu") and M.Flip(b, a, t) or nil
    if x and y then return (y.total > x.total) and y or x end
    return x or y
end
-- every flip of two scans -> rows (unflagged first, then total profit, high first), missing (the AH key with no scan: no flips)
function M.Flips(fac, neu, o)
    o = o or {}
    if not (fac and neu) then return {}, not neu and "Neutral" or (o.mine or "Alliance") end
    local q = tostring(o.query or ""):lower()
    local out = {}
    for id in pairs(type(fac.items) == "table" and fac.items or {}) do
        local n = q ~= "" and o.nameOf and o.nameOf(id)
        if q == "" or (n and n:lower():find(q, 1, true)) then
            local x = M.ItemFlip(id, fac, neu, o.dir, o.t)
            if x then x.id = id; out[#out + 1] = x end
        end
    end
    table.sort(out, function(x, y)
        if (x.warn == nil) ~= (y.warn == nil) then return x.warn == nil end
        if x.total ~= y.total then return x.total > y.total end
        return x.id < y.id
    end)
    return out
end
-- "Buy 12 on Blackwater at 1s 20c, sell on Alliance at 2s 50c: +1s 18c each after 5% cut (+14s 16c total)"
function M.FlipText(x)
    if not x then return nil end
    return string.format(L["Buy %d on %s at %s, sell on %s at %s: +%s each after %d%% cut (+%s total)"], math.min(x.qty, M.FLIP_CAP), M.AHShort(x.buy),
        M.Coin(x.at), M.AHShort(x.sell), M.Coin(x.price), M.Coin(x.each), math.floor(x.cut * 100 + 0.5), M.Coin(x.total))
end

-- env.other: the other AH's list (AH.Other); m.other = {key, mv, min, lines}, m.arb (M.Arb), m.key: the AH shown
function M.Model(id, env)
    env = env or {}
    id = num(id)
    if not id then return { empty = L["Pick an item in the list, or hover one in your bags while the auction house is open, to see its prices and post it."] } end
    local st, t = env.scan, num(env.now) or nowT()
    local m = { id = id, ser = M.Series(id, nil, nil, st, env.noSite), fine = M.Series(id, false, true, st, env.noSite), bags = num(env.bags) or 0, own = num(env.own) or num(env.under) or 0,
        tsm = type(env.tsm) == "table" and env.tsm or nil, tser = type(env.tser) == "table" and env.tser or {}, vendor = num(env.vendor) }
    m.st = M.Stats(m.ser)
    local cur = type(st) == "table" and type(st.items) == "table" and st.items[id]
    m.fine = M.HistoryPoints(id, st, env.noSite) or m.fine
    m.lines = { M.PriceLines(m.fine, m.tser) }
    local h = type(st) == "table" and type(st.hist) == "table" and st.hist[id]
    local last = type(h) == "table" and h[#h]
    m.key = type(st) == "table" and (st.ah or st.faction) or nil
    local o = env.other
    if type(o) == "table" and type(o.items) == "table" then
        local oc, oh = o.items[id], type(o.hist) == "table" and o.hist[id]
        local ol = type(oh) == "table" and oh[#oh]
        local omv, omin
        if type(oc) == "table" then omv, omin = num(oc.mv) or num(oc.median), num(oc.min)
        elseif type(ol) == "table" then omv, omin = num(ol[5]) or num(ol[3]), num(ol[2]) end
        if omv then m.other = { key = o.ah or o.faction, mv = omv, min = omin, lines = { M.PriceLines(M.HistoryPoints(id, o, true) or M.Own(id, true, o), {}) } } end
    end
    if type(cur) == "table" then
        m.min, m.median, m.qty, m.at, m.lowest = num(cur.min), num(cur.median), num(cur.qty), num(st.at), num(cur.min)
        m.n, m.mv = num(cur.n), num(cur.mv)
        m.ageText = string.format(L["Scanned %s ago"], M.Age(t - (m.at or t)))
    elseif type(last) == "table" then
        m.min, m.median, m.qty, m.at, m.mv = num(last[2]), num(last[3]), num(last[4]), num(last[1]), num(last[5])
        m.ageText = string.format(L["Not in your last scan; last seen %s ago"], M.Age(t - (m.at or t)))
    elseif m.st then
        m.median = m.st.last
        m.ageText = L["Site prices only (no scan of your own has it)"]
    elseif m.tsm then
        m.mv = m.tsm.market
        m.ageText = L["TradeSkillMaster prices only (no scan of your own has it)"]
    elseif m.other then
        m.ageText = string.format(L["Only in your %s auction house scan"], L[m.other.key])
    else
        m.empty = st and L["Not on the auction house in your last scan."] or L["No auction house scan yet. Open the auction house and press Scan."]
        return m
    end
    m.arb = m.other and M.Arb({ key = m.key, mv = m.mv or m.median, min = m.min }, m.other) or nil
    local A = ns.AuctionTools
    m.plan = A and A.Plan and (A.Plan(id, m.key)) or nil -- PriceRule.Suggest, the one posting price
    m.canPost = (env.ahOpen and m.bags > 0 and m.plan ~= nil) and true or false
    m.postTip = not env.ahOpen and L["Open the auction house to post"] or m.bags == 0 and L["None in your bags"]
        or m.plan and string.format(L["Posts one at %s (24 hours)"], M.Coin(m.plan.price)) or nil
    m.canCancel = (env.ahOpen and m.own > 0) and true or false
    m.cancelTip = not env.ahOpen and L["Open the auction house to cancel"] or m.own == 0 and L["You have no auctions of this item listed"]
        or L["Cancels one of your auctions of this item, undercut ones first"]
    return m
end

local function bagCount(id) return num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id)) or 0 end
function M.Env(id)
    local A, T = ns.AH, ns.AuctionTools
    local own = 0 -- all of the player's auctions of the item (Cancel takes undercut ones first)
    if id and A and A.open and T and T.Owned then for _, u in ipairs(T.Owned()) do if u.id == id then own = own + 1 end end end
    if id then pcall(M.TSMRecord, { id }) end -- the shown item only: GD.Data() is never called over the list
    local st = A and A.Latest and A.Latest() -- the AH open now, else the faction one
    local key = type(st) == "table" and (st.ah or st.faction) or nil
    return { scan = st, other = A and A.Other and A.Other(st), bags = id and bagCount(id) or 0, ahOpen = A and A.open or false, own = own,
        tsm = id and M.TSM(id, key), tser = id and key ~= "Neutral" and M.TSMSeries(id) or {}, vendor = id and vendorOf(id) } -- TSM history: faction AH
end
function M.StatsText(m)
    local t = {}
    if m.min then t[#t + 1] = L["Lowest"] .. " " .. M.Coin(m.min) end
    if m.median then t[#t + 1] = L["Median"] .. " " .. M.Coin(m.median) end
    if m.qty then t[#t + 1] = string.format(L["%d on the AH"], m.qty) end
    return table.concat(t, "   ")
end

-- the detail pane: full (Market tab) or compact (the AH dock). v:SetItem(id) paints it; M.views keeps them for redraws.
-- Top to bottom: item, "Auction house" grid, "Price history" chart with its legend, Search / Link buttons, TSM credit, bags,
-- suggested price, Post / Cancel. ("Open profession" is left out: opening a profession from an addon button needs a protected call.)
local LAY = {
    full = { icon = 36, w = 280, ah = -44, grid = -60, row = 14, hint = -130, ph = -146, chart = -162, chartH = 86, tools = -252, toolsH = 20,
        note = -276, bags = -290, plan = -304, planH = 28, btn = -334, h = 356 },
    compact = { icon = 28, w = 228, ah = -32, grid = -46, row = 12, ph = -108, chart = -122, chartH = 62, tools = -188, toolsH = 18,
        note = -208, bags = -222, plan = -236, planH = 26, btn = -264, h = 286 }, -- 5 grid rows; AuctionTools' dock lines start under h
}
M.LAY = LAY
-- a detail layout c resized to width w and chart height chartH: what sits under the chart moves by the change
function M.LayDetail(c, w, chartH)
    local n, d = {}, chartH - c.chartH
    for k, x in pairs(c) do n[k] = x end
    n.w, n.chartH, n.h = w, chartH, c.h + d
    for _, k in ipairs({ "tools", "note", "bags", "plan", "btn" }) do n[k] = c[k] - d end
    return n
end
-- the Market tab for a content pane of w x h: table width lw (~40%; ~34% from 900 px, then always two panels) | detail width dw; the detail shows the two auction houses
-- (faction, neutral) as panels: mode "two" (side by side, panel width pw), "stack" (one above the other) or "one" (too small:
-- one panel and a switch). Number columns from the row's right edge {r (offset), w}, the item name column takes the rest.
local PANEL_FIX, HEAD_H, SHARED_H = 126, 44, 150 -- a panel without its chart; the item header; hint, buttons, bags, plan, Post
M.PANEL_FIX = PANEL_FIX
M.SHARED_H = SHARED_H
function M.Layout(w, h, flips)
    local wide = w >= 900 and not flips -- room for both panels: list ~34%, the panels ~33% each; the Flips list takes half
    local lw = flips and math.max(440, math.floor(w * 0.5)) or math.max(300, math.floor(w * (wide and 0.34 or 0.40)))
    local dw = w - lw - 12 - 24 -- 24: the window's right border art
    if dw < 280 then dw = 280; lw = math.max(300, w - dw - 36) end
    local cols, right = {}, 4
    for _, c in ipairs({ { "age", 30 }, { "qty", 36 }, { "price", 62 }, { "mv", 62 } }) do cols[c[1]] = { r = right, w = c[2]; }; right = right + c[2] + 4 end
    local nameW = math.max(60, lw - 22 - right - 26) -- scroll bar 22, icon 18 + gaps
    local free = h - 28 - HEAD_H - SHARED_H - 18
    local o = { lw = lw, dw = dw, cols = cols, nameW = nameW, pw = dw }
    if wide or dw >= 2 * 250 + 12 then
        o.mode, o.pw, o.chartH = "two", math.floor((dw - 12) / 2), math.max(90, math.min(260, free - PANEL_FIX))
    elseif free >= 2 * (PANEL_FIX + 60) + 8 then
        o.mode, o.chartH = "stack", math.min(200, math.floor((free - 8) / 2) - PANEL_FIX)
    else
        o.mode, o.chartH = "one", math.max(60, math.min(260, free - PANEL_FIX - 20)) -- 20: the switch
    end
    return o
end
-- 234 -> "234", 23456 -> "23k", 2345678 -> "2.3m": quantities that never truncate in a 36 px column
function M.Short(n)
    n = math.floor(num(n) or 0)
    if n < 10000 then return M.Thousands(n) end
    if n < 1000000 then return math.floor(n / 1000) .. "k" end
    return string.format("%.1fm", n / 1000000)
end
M.DOCK_EXTRA_Y = -(28 + LAY.compact.h + 6) -- AuctionTools' dock lines: under the compact view (docked at -28)
M.views = {}
local function itemTip(owner, id)
    local G = _G.GameTooltip
    if not (id and G) then return end
    G:SetOwner(owner, "ANCHOR_RIGHT")
    M.ownTip = true -- our own hover does not move the focus (addTip)
    pcall(G.SetHyperlink, G, "item:" .. id)
    M.ownTip = false
    G:Show()
end
function M.View(parent, compact)
    local Th = ns.Theme
    if not (_G.CreateFrame and Th) then return nil end
    local c = compact and LAY.compact or LAY.full
    local v = _G.CreateFrame("Frame", nil, parent)
    v:SetSize(c.w, c.h)
    v.c, v.compact = c, compact and true or false
    local function text(y, h, color, font, x, w)
        local t = v:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
        t:SetPoint("TOPLEFT", x or 0, y); t:SetWidth(w or c.w); t:SetJustifyH("LEFT"); t:SetJustifyV("TOP")
        if h then t:SetHeight(h) end
        if color then Th.SetColor(t, color) end
        return t
    end
    local function section(y, label) -- heading + a thin divider under it
        local h = Th.Heading(v, label, 11); h:SetPoint("TOPLEFT", 0, y)
        local d = Th.Fill(v, Th.C.border); d:SetHeight(1); d:SetPoint("TOPLEFT", 0, y - 14); d:SetPoint("TOPRIGHT", v, "TOPRIGHT", 0, y - 14)
        return h, d
    end
    v.icon = Th.Icon(v, c.icon); v.icon:SetPoint("TOPLEFT", 0, 0); v.icon:EnableMouse(true)
    v.icon:SetScript("OnEnter", function(self) itemTip(self, v.id) end)
    v.icon:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    v.name = v:CreateFontString(nil, "OVERLAY", compact and "GameFontNormal" or "GameFontNormalLarge")
    v.name:SetPoint("TOPLEFT", v.icon, "TOPRIGHT", 8, -1); v.name:SetWidth(c.w - c.icon - 8); v.name:SetJustifyH("LEFT"); v.name:SetWordWrap(false)
    v.age = Th.Text(v, "", Th.C.muted); v.age:SetPoint("TOPLEFT", v.name, "BOTTOMLEFT", 0, -3); v.age:SetWidth(c.w - c.icon - 8); v.age:SetWordWrap(false)
    v.parts = { v.age }
    local function part(x) v.parts[#v.parts + 1] = x; return x end
    local h1, d1 = section(c.ah, L["Auction house"]); part(h1); part(d1)
    local cw = (c.w - 10) / 2
    v.grid = {}
    for r = 1, 5 do
        local y = c.grid - (r - 1) * c.row
        local row = {}
        for k = 0, 1 do
            local x = k * (cw + 10)
            local cl = M.CellLayout(cw)
            local key = part(text(y, nil, Th.C.muted, nil, x, cl.lw)); key:SetWordWrap(false)
            local val = part(text(y, nil, nil, nil, x + cw - cl.vw, cl.vw)); val:SetJustifyH("RIGHT"); val:SetWordWrap(false)
            row[#row + 1] = key; row[#row + 1] = val
        end
        v.grid[r] = row
    end
    if c.hint then v.hint = part(text(c.hint, 12, { 0.9, 0.9, 0.5 })); v.hint:SetWordWrap(false) end
    local h2, d2 = section(c.ph, L["Price history"]); part(h2); part(d2)
    -- legend at the right of the "Price history" heading: gold square Market value, blue square Lowest buyout
    local lowT = part(text(c.ph - 1, nil, Th.C.muted, nil, 0, c.w)); lowT:SetJustifyH("RIGHT")
    lowT:SetText(L[compact and "Lowest" or "Lowest buyout"])
    local mvT = part(v:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")); Th.SetColor(mvT, Th.C.muted)
    mvT:SetText(L[compact and "Market" or "Market value"])
    local okW, lw = pcall(lowT.GetStringWidth, lowT)
    lw = okW and num(lw) or 60
    local sq2 = part(Th.Fill(v, BLUE)); sq2:SetSize(7, 7); sq2:SetPoint("TOPRIGHT", v, "TOPRIGHT", -(lw + 4), c.ph - 3)
    mvT:SetPoint("TOPRIGHT", sq2, "TOPLEFT", -8, 2)
    local sq1 = part(Th.Fill(v, GOLD)); sq1:SetSize(7, 7); sq1:SetPoint("RIGHT", mvT, "LEFT", -4, 0)
    v.chart = part(M.PriceChart(v, c.w, c.chartH, compact)); v.chart:SetPoint("TOPLEFT", 0, c.chart)
    local bw = (c.w - 6) / 2
    v.search = part(Th.Button(v, L[compact and "Search AH" or "Search auction house"], bw, function() if v.id then M.SearchAH(v.id) end end, false, c.toolsH))
    v.search:SetPoint("TOPLEFT", 0, c.tools)
    v.link = part(Th.Button(v, L["Link in chat"], bw, function() if v.id then M.LinkItem(v.id) end end, false, c.toolsH))
    v.link:SetPoint("LEFT", v.search, "RIGHT", 6, 0)
    v.note = part(text(c.note, nil, Th.C.muted)); v.note:SetWordWrap(false)
    v.bags = part(text(c.bags))
    v.plan = part(text(c.plan, c.planH))
    v.post = part(Th.Button(v, L["Post"], 96, function()
        local A = ns.AuctionTools
        if A and A.Post then pcall(A.Post) end
        M.RefreshViews()
    end, true, 22))
    v.post:SetPoint("TOPLEFT", 0, c.btn)
    v.cancel = part(Th.Button(v, L["Cancel"], 96, function()
        local A = ns.AuctionTools
        if A and A.CancelNext then pcall(A.CancelNext, v.id) end
        M.RefreshViews()
    end, false, 22))
    v.cancel:SetPoint("LEFT", v.post, "RIGHT", 6, 0)
    -- "My price" per item (PriceRule: it always wins over the AH price); g/s/c, Enter saves, Clear removes it
    v.myL = Th.Text(sh, L["My price"], Th.C.muted); v.myL:SetPoint("TOPLEFT", 0, -128)
    local okM, my = pcall(_G.CreateFrame, "EditBox", nil, sh, "InputBoxTemplate")
    if okM and my then
        v.my = my
        my:SetSize(90, 20); my:SetPoint("LEFT", v.myL, "RIGHT", 10, 0); my:SetAutoFocus(false)
        my:SetScript("OnEnterPressed", function(self)
            local R = ns.PriceRule
            if R and R.SetMy and v.id then R.SetMy(v.id, M.ParseCoin(self:GetText())) end
            self:ClearFocus(); M.RefreshViews()
        end)
        my:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    end
    v.myClear = Th.Button(sh, L["Clear"], 56, function()
        local R = ns.PriceRule
        if R and R.SetMy and v.id then R.SetMy(v.id, nil) end
        M.RefreshViews()
    end, false, 20)
    v.myClear:SetPoint("LEFT", v.my or v.myL, "RIGHT", 6, 0)
    v.myNote = Th.Text(sh, "", Th.C.muted); v.myNote:SetPoint("LEFT", v.myClear, "RIGHT", 8, 0); v.myNote:SetWordWrap(false)
    v.myNote:SetPoint("RIGHT", sh, "RIGHT", 0, 0)
    for _, b in ipairs({ v.post, v.cancel, v.search, v.link }) do if b.SetMotionScriptsWhileDisabled then pcall(b.SetMotionScriptsWhileDisabled, b, true) end end
    v.empty = text(-(c.icon + 8), nil, Th.C.muted, "GameFontHighlight")
    -- width w and chart height chartH (the Market tab follows the window): widths follow w, everything under the chart moves down
    function v.Resize(w, chartH)
        local n = M.LayDetail(c, w, chartH)
        v.c = n
        v:SetSize(n.w, n.h)
        v.name:SetWidth(n.w - c.icon - 8); v.age:SetWidth(n.w - c.icon - 8)
        local cw2 = (n.w - 10) / 2
        for r, row in ipairs(v.grid) do
            for k = 0, 1 do
                for j = 1, 2 do
                    local t = row[k * 2 + j]
                    t:ClearAllPoints(); t:SetPoint("TOPLEFT", k * (cw2 + 10), n.grid - (r - 1) * n.row); t:SetWidth(cw2)
                end
            end
        end
        for _, t in ipairs({ v.hint, v.note, v.bags, v.plan, lowT, v.empty }) do if t then t:SetWidth(n.w) end end
        v.chart:Resize(n.w, n.chartH)
        local bw2 = (n.w - 6) / 2
        v.search:SetWidth(bw2); v.link:SetWidth(bw2)
        v.search:ClearAllPoints(); v.search:SetPoint("TOPLEFT", 0, n.tools)
        for _, x in ipairs({ { v.note, n.note }, { v.bags, n.bags }, { v.plan, n.plan }, { v.post, n.btn } }) do x[1]:ClearAllPoints(); x[1]:SetPoint("TOPLEFT", 0, x[2]) end
    end
    function v.SetItem(self, id) pcall(M.Paint, self, id) end
    M.views[#M.views + 1] = v
    return v
end

function M.Paint(v, id)
    local env = M.Env(num(id))
    local m = M.Model(id, env)
    local Th = ns.Theme
    v.id = m.id
    for _, p in ipairs(v.parts) do p:Hide() end
    if m.id then
        local n, ic, q = info(m.id)
        v.icon:SetItem(ic or QMARK, q); v.icon:Show()
        local col = q and Th.QualityColor(q) or Th.C.text
        v.name:SetText(n or string.format(L["Item #%s (loading)"], m.id)); v.name:SetTextColor(col[1], col[2], col[3]); v.name:Show()
    else v.icon:Hide(); v.name:Hide() end
    if m.empty then v.empty:SetText(m.empty); v.empty:Show(); return end
    v.empty:Hide()
    for _, p in ipairs(v.parts) do p:Show() end
    v.age:SetText(m.ageText or "")
    local rows = M.Grid(m, v.compact or M.CellLayout((v.c.w - 10) / 2).compact)
    for r, cells in ipairs(v.grid) do
        local g = rows[r]
        for k = 1, 4 do cells[k]:SetText(g and g[k] or "") end
    end
    local st = m.st
    local arb = M.ArbText(m.arb)
    local R = ns.PriceRule -- the lowest listing under the vendor price: buy and vendor
    local flip = R and R.FlipChip and m.min and R.FlipChip(m.vendor, m.min, 1)
    if v.hint then v.hint:SetText(flip or arb or st and (M.Hint(M.NameOf(m.id), st.last, st.ma30) or M.Seller(st.qtyChange) or "") or "") end
    local o = m.other
    v.chart:Set(m.lines[1], m.lines[2], M.TSMRefs(m.tsm), o and o.lines[1], o and o.lines[2], o and L[o.key])
    v.search:SetEnabled(env.ahOpen and true or false)
    v.search.tip = not env.ahOpen and L["Open the auction house to search"] or L["Searches the auction house for this item"]
    v.note:SetText((not v.hint and arb) or (m.tsm and L["Pricing data from TradeSkillMaster"]) or "") -- compact: the arbitrage line here
    v.bags:SetText(string.format(L["In your bags: %d"], m.bags))
    v.plan:SetText(M.PlanText(m.plan, m.lowest))
    M.PaintMy(v, m.id)
    v.post:SetEnabled(m.canPost); v.post.tip = m.postTip
    v.cancel:SetText(m.own > 0 and string.format(L["Cancel (%d)"], m.own) or L["Cancel"])
    v.cancel:SetEnabled(m.canCancel); v.cancel.tip = m.cancelTip
end

---------------------------------------------------------------- the Market tab's detail: both auction houses
-- the neutral AH's name: the owner's (and the guild's) name for it. ponytail: not read from the client, which does not name it
M.NEUTRAL_NAME = "Blackwater auction house (neutral)"
function M.AHTitle(key) return key == "Neutral" and L[M.NEUTRAL_NAME] or string.format(L["%s auction house"], L[key or "?"]) end
function M.NoScanText(key)
    return key == "Neutral" and L["No scan of this auction house yet: open it in Booty Bay, Gadgetzan or Everlook and press Scan."]
        or L["No scan of this auction house yet: open it in your capital and press Scan."]
end
-- one auction house's panel: title, its grid, its "Price history" with legend and chart; :Set(m, title, noScan) and :Resize(w, chartH).
-- extra: px left free between the title and the grid (Crafts puts its profit breakdown there, anchored at p.slot y = -20)
local function panel(parent, w, chartH, extra)
    local Th = ns.Theme
    extra = extra or 0
    local p = _G.CreateFrame("Frame", nil, parent)
    p.extra, p.slot = extra, -20
    p:SetSize(w, PANEL_FIX + extra + chartH)
    local function text(color, font)
        local t = p:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
        t:SetJustifyH("LEFT"); t:SetJustifyV("TOP"); t:SetWordWrap(false)
        if color then Th.SetColor(t, color) end
        return t
    end
    local function divider(y) local d = Th.Fill(p, Th.C.border); d:SetHeight(1); d:SetPoint("TOPLEFT", 0, y); d:SetPoint("TOPRIGHT", p, "TOPRIGHT", 0, y); return d end
    p.title = Th.Heading(p, "", 12); p.title:SetPoint("TOPLEFT", 0, 0)
    divider(-16)
    p.parts = {}
    local function part(x) p.parts[#p.parts + 1] = x; return x end
    p.grid = {}
    for r = 1, 5 do
        local row = {}
        for _ = 1, 2 do
            local key = part(text(Th.C.muted)); local val = part(text()); val:SetJustifyH("RIGHT")
            row[#row + 1] = key; row[#row + 1] = val
        end
        p.grid[r] = row
    end
    local ph = part(Th.Heading(p, L["Price history"], 11)); ph:SetPoint("TOPLEFT", 0, -92 - extra)
    p.ranges = {} -- 24h | 7d | ... | All on their own row under the heading; the chosen one gold
    for i, r in ipairs(M.RANGES) do
        local days = r[1]
        local b = part(Th.Button(p, L[r[2]], 32, function() M.SetChartRange(days) end, false, 14))
        b:SetPoint("TOPLEFT", (i - 1) * 34, -110 - extra)
        b.days, b.label = days, r[2]; p.ranges[#p.ranges + 1] = b
    end
    part(divider(-106 - extra))
    local lowT = part(text(Th.C.muted)); lowT:SetJustifyH("RIGHT"); lowT:SetText(L["Lowest buyout"])
    lowT:SetPoint("TOPRIGHT", p, "TOPRIGHT", 0, -93 - extra)
    local sq2 = part(Th.Fill(p, BLUE)); sq2:SetSize(7, 7); sq2:SetPoint("RIGHT", lowT, "LEFT", -4, 0)
    local mvT = part(text(Th.C.muted)); mvT:SetText(L["Market value"]); mvT:SetPoint("RIGHT", sq2, "LEFT", -8, 0)
    local sq1 = part(Th.Fill(p, GOLD)); sq1:SetSize(7, 7); sq1:SetPoint("RIGHT", mvT, "LEFT", -4, 0)
    p.chart = part(M.PriceChart(p, w, chartH, false)); p.chart:SetPoint("TOPLEFT", 0, -126 - extra)
    p.empty = text(Th.C.muted); p.empty:SetPoint("TOPLEFT", 8, -134 - extra); p.empty:SetWordWrap(true) -- over the empty chart
    function p.Resize(nw, nh)
        w, chartH = nw, nh
        p:SetSize(w, PANEL_FIX + extra + chartH)
        local cw = (w - 10) / 2
        local cl = M.CellLayout(cw)
        p.compact = cl.compact
        for r, row in ipairs(p.grid) do
            for k = 0, 1 do
                local x, y = k * (cw + 10), -20 - extra - (r - 1) * 14
                local key, val = row[k * 2 + 1], row[k * 2 + 2]
                key:ClearAllPoints(); key:SetPoint("TOPLEFT", x, y); key:SetWidth(cl.lw)
                val:ClearAllPoints(); val:SetPoint("TOPLEFT", x + cw - cl.vw, y); val:SetWidth(cl.vw)
            end
        end
        p.title:SetWidth(w); p.empty:SetWidth(w - 16)
        p.chart:Resize(w, chartH)
    end
    function p.Set(m, title, noScan)
        p.title:SetText(title)
        for _, x in ipairs(p.parts) do x:Show() end
        if noScan or m.empty then -- the same skeleton: dashes in the grid, the empty chart frame, the reason over it
            local rows = M.Grid({}, p.compact)
            for r, cells in ipairs(p.grid) do local g = rows[r]; for k = 1, 4 do cells[k]:SetText(g and (k % 2 == 0 and "-" or g[k]) or "") end end
            p.chart:Set({}, {})
            p.empty:SetText(noScan or m.empty); p.empty:Show()
            return
        end
        p.empty:Hide()
        local rows = M.Grid(m, p.compact)
        for r, cells in ipairs(p.grid) do local g = rows[r]; for k = 1, 4 do cells[k]:SetText(g and g[k] or "") end end
        local vol = {}
        for _, x in ipairs(m.fine or {}) do if num(x[4]) and x[4] > 0 then vol[#vol + 1] = { x[1], x[4] } end end
        local cur = M.ChartRange()
        for _, b in ipairs(p.ranges) do b:SetText((b.days == cur and "|cffF0B938" or "|cff9AA0AD") .. L[b.label] .. "|r") end
        p.chart:Set(m.lines[1], m.lines[2], M.TSMRefs(m.tsm), nil, nil, nil, vol, M.RangeAvg(m.id, m.key))
    end
    p.Resize(w, chartH)
    return p
end
-- the full detail: item header, the faction and the neutral panel, then what both share (buy/sell hint, Search / Link, bags,
-- Suggested, Post / Cancel for the open AH). :Resize(layout) places it; :SetItem(id) paints it (M.views redraws it too).
-- opts (Crafts.lua): noHeader (the caller draws the item header; panels start at y 0), extra (px in each panel under its title, at
-- panel.slot), and layout.mid (px of the v.mid frame between the panels and the shared part)
function M.Detail(parent, opts)
    local Th = ns.Theme
    if not (_G.CreateFrame and Th) then return nil end
    opts = opts or {}
    local head = opts.noHeader and 0 or HEAD_H
    local v = _G.CreateFrame("Frame", nil, parent)
    v.noHeader = opts.noHeader and true or false
    local lo = { dw = 280, pw = 280, chartH = 90, mode = "one" }
    v:SetSize(280, 400)
    v.icon = Th.Icon(v, 36); v.icon:SetPoint("TOPLEFT", 0, 0); v.icon:EnableMouse(true)
    v.icon:SetScript("OnEnter", function(self) itemTip(self, v.id) end)
    v.icon:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    v.name = v:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    v.name:SetPoint("TOPLEFT", v.icon, "TOPRIGHT", 8, -1); v.name:SetJustifyH("LEFT"); v.name:SetWordWrap(false)
    v.age = Th.Text(v, "", Th.C.muted); v.age:SetPoint("TOPLEFT", v.name, "BOTTOMLEFT", 0, -3); v.age:SetWordWrap(false)
    v.fac, v.neu = panel(v, 280, 90, opts.extra), panel(v, 280, 90, opts.extra)
    v.mid = _G.CreateFrame("Frame", nil, v); v.mid:SetSize(280, 1)
    v.switch = Th.Button(v, "", 200, function() v.showNeu = not v.showNeu; v.Resize(lo); v:SetItem(v.id) end, false, 18)
    v.switch.tip = L["Switch between the two auction houses (the window is too small for both)"]
    local sh = _G.CreateFrame("Frame", nil, v); sh:SetSize(280, SHARED_H)
    local function text(y, h, color)
        local t = sh:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        t:SetPoint("TOPLEFT", 0, y); t:SetJustifyH("LEFT"); t:SetJustifyV("TOP"); t:SetWordWrap(h ~= nil)
        if h then t:SetHeight(h) end
        if color then Th.SetColor(t, color) end
        return t
    end
    v.hint = text(0, nil, { 0.9, 0.9, 0.5 })
    v.search = Th.Button(sh, L["Search auction house"], 140, function() if v.id then M.SearchAH(v.id) end end, false, 20); v.search:SetPoint("TOPLEFT", 0, -16)
    v.link = Th.Button(sh, L["Link in chat"], 140, function() if v.id then M.LinkItem(v.id) end end, false, 20); v.link:SetPoint("LEFT", v.search, "RIGHT", 6, 0)
    v.note = text(-40, nil, Th.C.muted)
    v.bags = text(-54)
    v.plan = text(-68, 28)
    -- opts.buy (Cheap upgrades): the item is one to buy; the page's own Buy and Add to shopping list act on it, so no Post or Cancel here
    v.buy = opts.buy and true or false
    v.post = Th.Button(sh, L["Post"], 96, function()
        local A = ns.AuctionTools
        if A and A.Post then pcall(A.Post) end
        M.RefreshViews()
    end, true, 22)
    v.post:SetPoint("TOPLEFT", 0, -98)
    v.cancel = Th.Button(sh, L["Cancel"], 96, function()
        local A = ns.AuctionTools
        if A and A.CancelNext then pcall(A.CancelNext, v.id) end
        M.RefreshViews()
    end, false, 22)
    v.cancel:SetPoint("LEFT", v.post, "RIGHT", 6, 0)
    if v.buy then v.post:Hide(); v.cancel:Hide() end
    for _, b in ipairs({ v.post, v.cancel, v.search, v.link }) do if b.SetMotionScriptsWhileDisabled then pcall(b.SetMotionScriptsWhileDisabled, b, true) end end
    v.empty = Th.Text(v, "", Th.C.muted); v.empty:SetPoint("TOPLEFT", 0, -44)
    v.parts = { v.age, v.fac, v.neu, sh, v.switch, v.mid }
    function v.Resize(l)
        lo = l
        local pw, ph = l.pw, PANEL_FIX + (opts.extra or 0) + l.chartH
        v.name:SetWidth(l.dw - 44); v.age:SetWidth(l.dw - 44); v.empty:SetWidth(l.dw)
        v.fac.Resize(pw, l.chartH); v.neu.Resize(pw, l.chartH)
        v.fac:ClearAllPoints(); v.neu:ClearAllPoints(); v.switch:Hide()
        local y = -head
        if l.mode == "two" then
            v.fac:SetPoint("TOPLEFT", 0, y); v.neu:SetPoint("TOPLEFT", pw + 12, y); y = y - ph
        elseif l.mode == "stack" then
            v.fac:SetPoint("TOPLEFT", 0, y); v.neu:SetPoint("TOPLEFT", 0, y - ph - 8); y = y - 2 * ph - 8
        else
            v.switch:ClearAllPoints(); v.switch:SetPoint("TOPLEFT", 0, y); v.switch:Show()
            v.switch:SetText(v.showNeu and L["Show my faction auction house"] or L["Show the Blackwater auction house"])
            local shown = v.showNeu and v.neu or v.fac
            shown:SetPoint("TOPLEFT", 0, y - 22); y = y - 22 - ph
        end
        if (l.mid or 0) > 0 then v.mid:ClearAllPoints(); v.mid:SetPoint("TOPLEFT", 0, y - 6); v.mid:SetSize(l.dw, l.mid); y = y - 6 - l.mid end
        sh:ClearAllPoints(); sh:SetPoint("TOPLEFT", 0, y - 6); sh:SetWidth(l.dw)
        for _, t in ipairs({ v.hint, v.note, v.bags, v.plan }) do t:SetWidth(l.dw) end
        local bw = math.min(180, (l.dw - 6) / 2); v.search:SetWidth(bw); v.link:SetWidth(bw)
        v:SetSize(l.dw, -y + 6 + SHARED_H)
    end
    function v.SetItem(self, id) pcall(M.PaintDetail, self, id) end
    function v.Mode() return lo.mode end
    v.Resize(lo)
    M.views[#M.views + 1] = v
    return v
end
-- the two panels' models for item id: the faction AH list (with TSM, the site history) and the neutral one (own points only)
-- -> mf, mn, keys {fac, neu}, the open one's model (Post / Cancel / Suggested), the hint across the two
function M.Models(id, env)
    local A = ns.AH
    local mine = A and A.Mine and A.Mine() or "?"
    local fac, neu = A and A.Latest and A.Latest(mine) or false, A and A.Latest and A.Latest("Neutral") or false
    local function with(t) local e = {} for k, x in pairs(env) do e[k] = x end for k, x in pairs(t) do e[k] = x end return e end
    local mf = M.Model(id, with({ scan = fac, other = false }))
    local mn = M.Model(id, with({ scan = neu, other = false, tsm = false, tser = {}, noSite = true }))
    local open = (env.ahOpen and A and A.openKey == "Neutral") and mn or mf
    local arb = (not mf.empty and not mn.empty) and M.Arb({ key = mine, mv = mf.mv or mf.median, min = mf.min }, { key = "Neutral", mv = mn.mv or mn.median, min = mn.min }) or nil
    return mf, mn, { fac = fac and mine or (mine), neu = "Neutral", hasFac = fac and true or false, hasNeu = neu and true or false }, open, arb
end
function M.PaintDetail(v, id)
    id = num(id)
    local Th = ns.Theme
    v.id = id
    if not id then
        for _, p in ipairs(v.parts) do p:Hide() end
        v.icon:Hide(); v.name:Hide()
        v.empty:SetText(L["Pick an item in the list, or hover one in your bags while the auction house is open, to see its prices and post it."]); v.empty:Show()
        return
    end
    local env = M.Env(id)
    env.tsm = M.TSM(id) -- the faction list: TSM has no neutral one for Forever
    env.tser = M.TSMSeries(id)
    local mf, mn, k, mo, arb = M.Models(id, env)
    v.empty:Hide()
    for _, p in ipairs(v.parts) do p:Show() end
    local n, ic, q = info(id)
    v.icon:SetItem(ic or QMARK, q); v.icon:Show()
    local col = q and Th.QualityColor(q) or Th.C.text
    v.name:SetText(n or string.format(L["Item #%s (loading)"], id)); v.name:SetTextColor(col[1], col[2], col[3]); v.name:Show()
    v.age:SetText(mo.ageText or "")
    if v.noHeader then v.icon:Hide(); v.name:Hide(); v.age:Hide() end
    local A = ns.AH
    local sf, sn = A and A.Latest and A.Latest(k.fac) or nil, A and A.Latest and A.Latest("Neutral") or nil
    local function old(st) local tg = st and M.OldTag(st.at); return tg and ("  " .. M.AMBER .. string.format(L["Old scan (%s)"], tg) .. "|r") or "" end
    v.fac.Set(mf, M.AHTitle(k.fac) .. old(sf), not k.hasFac and M.NoScanText(k.fac) or nil)
    v.neu.Set(mn, M.AHTitle("Neutral") .. old(sn), not k.hasNeu and M.NoScanText("Neutral") or nil)
    if v.Mode() == "one" then if v.showNeu then v.fac:Hide() else v.neu:Hide() end else v.switch:Hide() end
    local fl = M.ItemFlip(id, sf, sn, "both")
    local flip = fl and ("|cffF0B938" .. L["Flip"] .. "|r  " .. M.FlipText(fl) .. (fl.warn and ("  " .. M.AMBER .. "! " .. fl.warn .. "|r") or ""))
        or (k.hasFac and not k.hasNeu and ("|cffF0B938" .. L["Flip"] .. "|r  " .. M.AMBER .. L["Scan Blackwater once to see flips"] .. "|r")) or nil
    v.hint:SetText(flip or M.ArbText(arb) or (mf.st and (M.Hint(M.NameOf(id), mf.st.last, mf.st.ma30) or M.Seller(mf.st.qtyChange)) or ""))
    v.search:SetEnabled(env.ahOpen and true or false)
    v.search.tip = not env.ahOpen and L["Open the auction house to search"] or L["Searches the auction house for this item"]
    local gp = ns.GuildPrices and ns.GuildPrices.DetailText and ns.GuildPrices.DetailText(id, k.fac) -- "Price from Bo Stone, 12 min ago"
    v.note:SetText(mf.tsm and L["Pricing data from TradeSkillMaster"] or gp or "")
    v.bags:SetText(string.format(L["In your bags: %d"], num(env.bags) or 0))
    v.plan:SetText(M.PlanText(mo.plan, mo.lowest))
    M.PaintMy(v, id)
    if v.buy then return end
    v.post:SetEnabled(mo.canPost and true or false); v.post.tip = mo.postTip
    local own = num(env.own) or 0
    v.cancel:SetText(own > 0 and string.format(L["Cancel (%d)"], own) or L["Cancel"])
    v.cancel:SetEnabled(mo.canCancel and true or false); v.cancel.tip = mo.cancelTip
end

function M.RefreshViews()
    for _, v in ipairs(M.views) do if v:IsVisible() then v:SetItem(v.pin or M.focus) end end -- an embedded detail keeps its row's item (pin)
end

-- item name without asking Panels (the search reads thousands): the game loads unknown ones itself
-- owner 2026-12-08: a search over ~7,000 scanned items asked the game for every name on each key and each GET_ITEM_INFO_RECEIVED,
-- so thousands of loads redrew and searched again in a loop (heavy lag while text was in the box). Now: names are cached once known,
-- an uncached name is not asked for in the search pass but queued, and the queue loads WARM_N names per WARM_S seconds.
local WARM_N, WARM_S = 40, 0.25
local names, warmQ, warmSet, warming = {}, {}, {}, false
M.names = names
local function warmTick()
    local C, n = _G.C_Item, 0
    while n < WARM_N and #warmQ > 0 do
        local id = table.remove(warmQ); warmSet[id] = nil; n = n + 1
        if C and C.RequestLoadItemDataByID then pc(C.RequestLoadItemDataByID, id) else pc(_G.GetItemInfo, id) end
    end
    local T = _G.C_Timer
    if #warmQ > 0 and T and T.After then pcall(T.After, WARM_S, warmTick) else warming = false end
end
local function warm(id)
    if warmSet[id] then return end
    warmSet[id] = true; warmQ[#warmQ + 1] = id
    if not warming then warming = true; local T = _G.C_Timer; if T and T.After then pcall(T.After, 0, warmTick) else warmTick() end end
end
local function rawName(id)
    local n = names[id]
    if n then return n end
    local C = _G.C_Item
    if C and C.IsItemDataCachedByID and not pc(C.IsItemDataCachedByID, id) then warm(id); return nil end
    n = pc((C and C.GetItemInfo) or _G.GetItemInfo, id)
    if n then names[id] = n end
    return n
end
M.RawName = rawName
-- 2286 -> "2,286"
function M.Thousands(n)
    local s = tostring(math.floor(num(n) or 0))
    local k
    repeat s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0
    return s
end
-- the Market tab's header line: "Neutral auction house open · last scan 20m ago · 2,286 prices" (dot coloured by open/closed)
function M.StatusText(open, st, t, key)
    local p = { (open and hex(GREEN) or hex(MUTED)) .. "*|r " .. (open and (key and string.format(L["%s auction house open"], L[key]) or L["Auction house open"]) or L["Auction house closed"]) }
    if type(st) == "table" and num(st.at) then
        local n = 0
        for _ in pairs(type(st.items) == "table" and st.items or {}) do n = n + 1 end
        p[#p + 1] = string.format(L["last scan %s ago"], M.Age((t or nowT()) - st.at))
        p[#p + 1] = string.format(L["%s prices"], M.Thousands(n))
    end
    local G = ns.GuildPrices; local gs = G and G.HeaderText and G.HeaderText(t) -- "Guild prices: 2 online sharing - last update 4 min ago"
    if gs then p[#p + 1] = gs end
    return table.concat(p, " - ")
end
-- the "Auction house scan" panel: status, the last scan in words, the recent scans newest first {{date, auctions, items, took}}
function M.ScanPanel(st, open, nextIn, t)
    local m = { rows = {} }
    nextIn = num(nextIn) or 0
    if not open then m.status, m.ready = L["Open the auction house to scan"], false
    elseif nextIn > 0 then m.status, m.ready = string.format(L["Next full scan in %s"], M.Age(nextIn)), false
    else m.status, m.ready = L["Ready to scan"], true end
    local log = type(st) == "table" and type(st.scans) == "table" and st.scans or {}
    local last = log[#log]
    if type(last) == "table" then
        m.last = string.format(L["Scanned %s auctions - %s items priced in %ss"], M.Thousands(last[2]), M.Thousands(last[3]), M.Thousands(last[4]))
    elseif type(st) == "table" and num(st.at) then
        m.last = string.format(L["Last scan %s ago"], M.Age((t or nowT()) - st.at))
    end
    for i = #log, 1, -1 do
        local e = log[i]
        if type(e) == "table" and num(e[1]) then
            m.rows[#m.rows + 1] = { (_G.date or os.date)("%d %b %H:%M", e[1]), M.Thousands(e[2]), M.Thousands(e[3]), M.Thousands(e[4]) .. "s" }
        end
    end
    return m
end

-- list columns: key (M.Rows sort), header; places and widths come from M.Layout (the name column left aligned, numbers right aligned)
local COLS = { { "name", "Item" }, { "mv", "Market" }, { "price", "Lowest" }, { "qty", "Qty" }, { "age", "Age" } }
-- the Flips list's columns (from the right edge): buy AH + price, sell AH + price, profit each, margin, qty at the buy price, scan age
local FCOLS = { { "buy", "Buy at", 62 }, { "sell", "Sell at", 62 }, { "each", "Profit", 46 }, { "margin", "Margin", 38 }, { "qty", "Qty", 28 }, { "age", "Age", 26 } }
local FR = 4
for i = #FCOLS, 1, -1 do FCOLS[i].r = FR; FR = FR + FCOLS[i][3] + 4 end
local DIRS = { { "both", "Both ways" }, { "toNeu", "%s -> Blackwater" }, { "toFac", "Blackwater -> %s" } }
-- the Market tab: header (search, status, Scan), the item table on the left, the item's detail or the scan panel on the right,
-- the site's categories at the bottom
function M.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local Lo = M.Layout(610, 400) -- until the pane has a size
    local LW = Lo.lw
    local left = _G.CreateFrame("Frame", nil, f)
    left:SetPoint("TOPLEFT"); left:SetPoint("BOTTOMLEFT"); left:SetWidth(LW)
    local S = { query = "", sort = "qty", rows = {} }
    f.S = S
    local ok, sb = pcall(_G.CreateFrame, "EditBox", nil, f, "SearchBoxTemplate")
    if not ok then sb = _G.CreateFrame("EditBox", nil, f, "InputBoxTemplate") end
    sb:SetSize(150, 20); sb:SetPoint("TOPLEFT", 6, -2); sb:SetAutoFocus(false)
    local typed = 0 -- search 0.3 s after the last key, not on every key
    sb:HookScript("OnTextChanged", function(self)
        S.query = self:GetText() or ""; typed = typed + 1
        local me, T = typed, _G.C_Timer
        if T and T.After then pcall(T.After, 0.3, function() if me == typed then f:Refresh(true) end end) else f:Refresh(true) end
    end)
    sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    -- Flips: buy on one AH, resell on the other; the direction button cycles both ways / faction -> Blackwater / Blackwater -> faction
    S.dir = 1
    local relayout
    local flipB = Th.Button(f, L["Flips"], 52, nil, false, 20); flipB:SetPoint("LEFT", sb, "RIGHT", 6, 0)
    flipB.tip = L["Items worth buying on one auction house and reselling on the other (after the 5% / 15% cut)"]
    local dirB = Th.Button(f, "", 150, nil, false, 20); dirB:SetPoint("LEFT", flipB, "RIGHT", 4, 0); dirB:Hide()
    local function dirLabel()
        local A = ns.AH
        dirB:SetText(string.format(L[DIRS[S.dir][2]], L[A and A.Mine and pc(A.Mine) or "Alliance"]))
    end
    flipB:SetScript("OnClick", function() S.flips = not S.flips; dirB:SetShown(S.flips and true or false); dirLabel(); pcall(relayout); f:Refresh(true) end)
    dirB:SetScript("OnClick", function() S.dir = S.dir % #DIRS + 1; dirLabel(); f:Refresh(true) end)
    -- header right: Scan (gold), the scan panel toggle, the status line
    local scanB = Th.Button(f, L["Scan"], 70, function() local A = ns.AH; if A and A.Start then pcall(A.Start) end; f:Refresh() end, true, 20)
    scanB:SetPoint("TOPRIGHT", 0, -2)
    if scanB.SetMotionScriptsWhileDisabled then pcall(scanB.SetMotionScriptsWhileDisabled, scanB, true) end
    local logB = Th.Button(f, L["Scans"], 56, function() S.panel = not S.panel; f:Refresh() end, false, 20)
    logB:SetPoint("RIGHT", scanB, "LEFT", -6, 0)
    logB.tip = L["Show the auction house scan status and the recent scans"]
    local status = Th.Text(f, "", Th.C.muted); status:SetPoint("LEFT", dirB, "RIGHT", 10, 0); status:SetPoint("RIGHT", logB, "LEFT", -8, 0)
    status:SetJustifyH("RIGHT"); status:SetWordWrap(false)
    local pb = ns.AH and ns.AH.ProgressBar and ns.AH.ProgressBar(f, 420) -- scan progress over the status line while a scan runs
    if pb then pb:SetPoint("RIGHT", logB, "LEFT", -8, 0) end
    local head = Th.Text(left, "", Th.C.muted); head:SetPoint("TOPLEFT", 4, -26); head:SetWidth(LW - 8); head:SetWordWrap(false)
    -- column headers: click to sort by that column
    local heads = {}
    for _, c in ipairs(COLS) do
        local b = _G.CreateFrame("Button", nil, left)
        local cl = Lo.cols[c[1]]
        if cl then b:SetSize(cl.w, 14); b:SetPoint("TOPRIGHT", left, "TOPRIGHT", -(22 + cl.r), -40)
        else b:SetSize(Lo.nameW + 22, 14); b:SetPoint("TOPLEFT", 4, -40) end
        local t = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); t:SetAllPoints(); t:SetJustifyH(c[1] == "name" and "LEFT" or "RIGHT"); t:SetWordWrap(false)
        b.t = t
        b:SetScript("OnClick", function() S.sort = c[1]; f:Refresh(true) end)
        heads[c[1]] = b
    end
    -- both auction houses scanned: column 2 = this AH's market value, column 3 = the other AH's (instead of Lowest)
    heads.price:SetScript("OnClick", function() S.sort = S.both and "omv" or "price"; f:Refresh(true) end)
    local function paintHeads()
        for _, c in ipairs(COLS) do
            local b = heads[c[1]]
            local sk = (S.both and c[1] == "price") and "omv" or c[1]
            b.t:SetText((S.both and c[1] == "mv") and L[S.both[1]] or (S.both and c[1] == "price") and L[S.both[2]] or L[c[2]])
            if S.sort == sk then b.t:SetTextColor(GOLD[1], GOLD[2], GOLD[3]) else b.t:SetTextColor(MUTED[1], MUTED[2], MUTED[3]) end
        end
    end
    local fheads = {}
    for _, c in ipairs(FCOLS) do
        local t = left:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        t:SetSize(c[3], 14); t:SetPoint("TOPRIGHT", left, "TOPRIGHT", -(22 + c.r), -40); t:SetJustifyH("RIGHT"); t:SetText(L[c[2]])
        t:SetTextColor(MUTED[1], MUTED[2], MUTED[3]); t:Hide()
        fheads[#fheads + 1] = t
    end
    local function showHeads()
        for _, b in pairs(heads) do b:SetShown(not S.flips) end
        heads.name:Show()
        for _, t in ipairs(fheads) do t:SetShown(S.flips and true or false) end
    end
    local hr = Th.Fill(left, Th.C.border); hr:SetHeight(1); hr:SetPoint("TOPLEFT", 0, -55); hr:SetPoint("TOPRIGHT", 0, -55)
    local empty = Th.Text(left, "", Th.C.text); empty:SetPoint("TOPLEFT", 4, -62); empty:SetWidth(LW - 12)
    local made = {} -- every row made (the list makes more as it grows): their name width follows the layout
    local function makeRow(p)
        local r = Th.Row(p, 22)
        r.icon:SetSize(18, 18); r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 4, 0)
        r.name:ClearAllPoints(); r.name:SetPoint("LEFT", r.icon, "RIGHT", 4, 0); r.name:SetWidth(Lo.nameW)
        r.sub:Hide(); r.val:Hide()
        r.cols = {}
        for i = 2, #COLS do
            local cl = Lo.cols[COLS[i][1]]
            local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            t:SetPoint("RIGHT", r, "RIGHT", -cl.r, 0); t:SetWidth(cl.w); t:SetJustifyH("RIGHT"); t:SetWordWrap(false)
            r.cols[i] = t
        end
        r.fc = {}
        for k, c in ipairs(FCOLS) do
            local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            t:SetPoint("RIGHT", r, "RIGHT", -c.r, 0); t:SetWidth(c[3]); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); t:Hide()
            r.fc[k] = t
        end
        made[#made + 1] = r
        r:SetScript("OnClick", function(self) if self.id then S.panel = false; M.SetFocus(self.id); f:Refresh() end end)
        r:SetScript("OnEnter", function(self)
            itemTip(self, self.id)
            local G = _G.GameTooltip
            if self.warn and G then pcall(G.AddLine, G, "! " .. self.warn, 1, 0.62, 0.11); G:Show() end
        end)
        return r
    end
    local function tag(key) return key == "Neutral" and "|cffC8834BBW|r " or "|cff7FB8FF" .. tostring(key):sub(1, 1) .. "|r " end
    local function render(r, i)
        local row = S.rows[i]
        r.id = row.id
        local n, ic, q = info(row.id)
        r.icon:SetItem(ic or QMARK, q)
        r.name:SetText(n or L["Loading..."])
        local c = q and Th.QualityColor(q) or Th.C.text
        r.name:SetTextColor(c[1], c[2], c[3])
        r.warn = S.flips and row.warn or nil
        r:SetAlpha(r.warn and 0.5 or 1)
        for k = 2, #COLS do r.cols[k]:SetShown(not S.flips) end
        for _, t in ipairs(r.fc) do t:SetShown(S.flips and true or false) end
        r.name:SetWidth(S.flips and math.max(60, Lo.lw - 22 - FR - 26) or Lo.nameW)
        if S.flips then -- greyed + "!" when the sell side is thin or a scan is old
            if r.warn then r.name:SetText((n or L["Loading..."]) .. " " .. M.AMBER .. "!|r") end
            r.fc[1]:SetText(tag(row.buy) .. M.CoinShort(row.at)); r.fc[2]:SetText(tag(row.sell) .. M.CoinShort(row.price))
            r.fc[3]:SetText(M.Signed(row.each)); r.fc[4]:SetText(M.PctSigned(row.margin))
            r.fc[5]:SetText(M.Short(row.qty)); r.fc[6]:SetText(M.Age(row.age))
            if row.id == M.focus then r.bg:Show() else r.bg:Hide() end
            return
        end
        if S.both then -- the cheaper AH's price in green
            local a, b = row.mv, row.omv
            r.cols[2]:SetText(a and ((b and a < b and hex(GREEN) or "") .. M.CoinShort(a)) or "-")
            r.cols[3]:SetText(b and ((a and b < a and hex(GREEN) or "") .. M.CoinShort(b)) or "-")
        else
            r.cols[2]:SetText(row.mv and M.CoinShort(row.mv) or "-")
            r.cols[3]:SetText(M.CoinShort(row.min))
        end
        r.cols[4]:SetText(row.qty and M.Short(row.qty) or "-")
        r.cols[5]:SetText(M.Age(nowT() - row.at))
        if row.id == M.focus then r.bg:Show() else r.bg:Hide() end
    end
    local list = P.NewList(left, "TorporSimMarketScroll", 10, 22, makeRow, render, 0, -58, LW).fill(22, 0)
    local view = M.Detail(f); view:SetPoint("TOPLEFT", LW + 12, -28)
    -- the "Auction house scan" panel (no item picked, or the Scans toggle)
    local pan = _G.CreateFrame("Frame", nil, f); pan:SetPoint("TOPLEFT", LW + 12, -28); pan:SetSize(LAY.full.w, 300)
    local ph = Th.Section(pan, L["Auction house scan"], 0, 0)
    local pDot = Th.Fill(pan, GREEN); pDot:SetSize(8, 8); pDot:SetPoint("TOPLEFT", 0, -24)
    local pStatus = Th.Text(pan, "", Th.C.text); pStatus:SetPoint("LEFT", pDot, "RIGHT", 6, 0); pStatus:SetWidth(LAY.full.w - 14)
    local pLast = Th.Text(pan, "", Th.C.muted); pLast:SetPoint("TOPLEFT", 0, -40); pLast:SetWidth(LAY.full.w)
    Th.Section(pan, L["Recent scans"], 0, -64)
    local RC = { { "Scanned", 0, 100, "LEFT" }, { "Auctions", 100, 64, "RIGHT" }, { "Items", 170, 50, "RIGHT" }, { "Took", 226, 50, "RIGHT" } }
    local cells = {}
    for r = 0, 10 do
        cells[r] = {}
        for k, c in ipairs(RC) do
            local t = pan:CreateFontString(nil, "OVERLAY", r == 0 and "GameFontNormalSmall" or "GameFontHighlightSmall")
            t:SetPoint("TOPLEFT", c[2], -84 - r * 14); t:SetWidth(c[3]); t:SetJustifyH(c[4]); t:SetWordWrap(false)
            if r == 0 then t:SetText(L[c[1]]); t:SetTextColor(MUTED[1], MUTED[2], MUTED[3]) end
            cells[r][k] = t
        end
    end
    local function paintPanel(st)
        local A = ns.AH
        local m = M.ScanPanel(st, A and A.open, A and A.NextFullIn and A.NextFullIn() or 0)
        pStatus:SetText(m.status)
        local c = m.ready and GREEN or MUTED
        pDot:SetVertexColor(c[1], c[2], c[3])
        pLast:SetText(m.last or L["No scan yet"])
        for r = 1, 10 do for k = 1, 4 do cells[r][k]:SetText(m.rows[r] and m.rows[r][k] or "") end end
    end
    local ticker = Th.Text(f, "", Th.C.muted); ticker:SetPoint("BOTTOMLEFT", LW + 12, 2); ticker:SetPoint("RIGHT", f, "RIGHT", 0, 0); ticker:SetWordWrap(false)
    -- follow the window: table | detail split, name column, chart height (at most once per resize burst)
    function relayout()
        local w, h = tonumber(f:GetWidth()) or 0, tonumber(f:GetHeight()) or 0
        if w < 100 or h < 100 then return end
        Lo = M.Layout(w, h, S.flips)
        left:SetWidth(Lo.lw); head:SetWidth(Lo.lw - 8)
        heads.name:SetWidth(Lo.nameW + 22)
        for _, r in ipairs(made) do r.name:SetWidth(Lo.nameW) end
        view:ClearAllPoints(); view:SetPoint("TOPLEFT", Lo.lw + 12, -28); view.Resize(Lo)
        pan:ClearAllPoints(); pan:SetPoint("TOPLEFT", Lo.lw + 12, -28); pan:SetWidth(Lo.dw)
        pStatus:SetWidth(Lo.dw - 14); pLast:SetWidth(Lo.dw)
        ticker:ClearAllPoints(); ticker:SetPoint("BOTTOMLEFT", Lo.lw + 12, 2); ticker:SetPoint("RIGHT", f, "RIGHT", 0, 0)
    end
    local due = false
    f:SetScript("OnSizeChanged", function()
        if due then return end
        due = true
        local T = _G.C_Timer
        local function go() due = false; pcall(relayout) end
        if T and T.After then pcall(T.After, 0.05, go) else go() end
    end)
    function f.Render() pcall(list.update, #S.rows) end
    function f.Refresh(_, top)
        pcall(function()
            local A = ns.AH
            local st = A and A.Latest and A.Latest()
            local other = A and A.Other and A.Other(st)
            S.both = other and { st.ah or st.faction, other.ah or other.faction } or nil
            if not S.both and S.sort == "omv" then S.sort = "price" end
            local s = M.Site()
            local rows, total = M.Rows(st, { query = S.query, sort = S.sort, site = s, nameOf = rawName, other = other })
            local mine = A and A.Mine and A.Mine() or "Alliance"
            local fac, neu = A and A.Latest and A.Latest(mine), A and A.Latest and A.Latest("Neutral")
            local missing
            if S.flips then
                rows, missing = M.Flips(fac, neu, { query = S.query, nameOf = rawName, dir = DIRS[S.dir][1], mine = mine })
                total = missing and 0 or 1
            end
            S.rows = rows
            paintHeads(); showHeads()
            head:SetText(S.flips and (not missing and string.format(L["%s flips · the best first (profit x qty, up to %d)"], M.Thousands(#rows), M.FLIP_CAP) or "")
                or total > 0 and string.format(L["Showing %s items"], M.Thousands(#rows)) or "")
            local warn = {}
            for _, x in ipairs({ { mine, fac }, { "Neutral", neu } }) do warn[#warn + 1] = x[2] and M.StaleText(x[1], x[2].at) or nil end
            status:SetText(#warn > 0 and (M.AMBER .. table.concat(warn, " · ") .. "|r") or M.StatusText(A and A.open, st, nil, A and A.open and A.openKey or nil))
            local open = A and A.open and not (A.Running and A.Running())
            scanB:SetEnabled(open and true or false)
            scanB.tip = not (A and A.open) and L["Open the auction house to scan"] or L["Scan the whole auction house (one full scan per 15 minutes)"]
            local e = S.flips and (missing and string.format(L["Scan %s once to see flips"], M.AHShort(missing)) or #rows == 0 and L["No flip pays right now."] or nil)
                or M.EmptyText(total, #rows, S.query)
            empty:SetText(e or ""); if e then empty:Show() else empty:Hide() end
            if top then list.scrollTo(0) else list.update(#rows) end
            if not M.focus and rows[1] then M.focus = rows[1].id end
            if S.panel or not M.focus then view:Hide(); pan:Show(); paintPanel(st)
            else pan:Hide(); view:Show(); view:SetItem(M.focus) end
            local t = {}
            for _, c in ipairs(s and s.cats or {}) do t[#t + 1] = c.name .. " " .. (M.Trend(c.c7) or "-") end
            ticker:SetText(#t > 0 and (L["Site:"] .. " " .. table.concat(t, "   ")) or "")
        end)
    end
    M.page = f
    pcall(relayout)
    return f
end

---------------------------------------------------------------- the market window with the auction house
-- left x (in screen px) for a window of width w beside the AH frame [l, r] and its dock (dockW px at its right), on a screen
-- sw px wide: right of the dock, else left of the AH, else flush with the screen's right edge (over the AH's right side;
-- the AH's own buttons sit bottom left and centre). ponytail: covers the AH's right side on a narrow screen
function M.BesideAH(l, r, w, sw, dockW)
    local right = r + (dockW or 0) + 4
    if right + w <= sw then return right, "right" end
    if l - w - 4 >= 0 then return l - w - 4, "left" end
    return math.max(0, sw - w), "over"
end
function M.OpenWithAH()
    local St, U = ns.Settings, ns.UI
    if St and St.Get and St.Get("marketWithAH") == false then return end
    if pc(_G.InCombatLockdown) or not (U and U.Open) then return end
    local was = U.frame and U.frame:IsShown()
    U.Open("market")
    M.openedByAH = not was
    if not (U.frame and U.frame:IsShown()) then return end
    M.bigWithAH = true
    local f, ah, UIP = U.frame, _G.AuctionHouseFrame or _G.AuctionFrame, _G.UIParent
    if not (f and ah and UIP) then return end
    pcall(function()
        local as, fs = ah:GetEffectiveScale(), f:GetEffectiveScale()
        local x = M.BesideAH(ah:GetLeft() * as, ah:GetRight() * as, f:GetWidth() * fs, UIP:GetWidth() * UIP:GetEffectiveScale(), M.dock and M.dock:IsShown() and 246 * as or 0)
        local top = ah:GetTop() * as
        f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIP, "BOTTOMLEFT", x / fs, top / fs)
    end)
end
function M.CloseWithAH()
    local U = ns.UI
    if M.openedByAH and U and U.frame and not pc(_G.InCombatLockdown) then pc(U.frame.Hide, U.frame) end
    M.openedByAH = false
end

---------------------------------------------------------------- tooltips
local hovered = {}
local function addTip(tip, id)
    if not id or hovered[tip] == id then return end
    hovered[tip] = id
    if M.dock and M.dock:IsShown() and not M.ownTip then M.SetFocus(id) end
    local shift = pc(_G.IsShiftKeyDown) and true or false
    local lines = (ns.Tooltip and ns.Tooltip.Block or M.TipLines)(id, shift) -- one block: drops, scan, TSM, vendor (Tooltip.lua)
    if #lines == 0 then return end
    for _, l in ipairs(lines) do tip:AddLine(l) end
    if shift and _G.CreateFrame then
        pcall(function()
            if not tip.tsimSpark then
                local bg = _G.CreateFrame("Frame", nil, tip)
                bg:SetSize(170, 44); bg:SetPoint("TOPLEFT", tip, "BOTTOMLEFT", 0, -2)
                local t = bg:CreateTexture(nil, "BACKGROUND"); t:SetAllPoints(); t:SetColorTexture(0.05, 0.05, 0.08, 0.9)
                bg.chart = M.Chart(bg, 164, 40, { mini = true }); bg.chart:SetPoint("CENTER")
                tip.tsimSpark = bg
            end
            tip.tsimSpark.chart:Set(M.Series(id)); tip.tsimSpark:Show()
        end)
    end
    pc(tip.Show, tip)
end
M.AddTip = addTip
local function hookTips()
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType then
        pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Item, function(tip, data)
            pcall(function()
                if tip ~= _G.GameTooltip and tip ~= _G.ItemRefTooltip then return end
                local id = data and num(data.id)
                if not id then local _, link = tip:GetItem(); id = num(tostring(link or ""):match("item:(%d+)")) end
                addTip(tip, id)
            end)
        end)
    end
    for _, name in ipairs({ "GameTooltip", "ItemRefTooltip" }) do
        local tip = _G[name]
        if tip and tip.HookScript then
            if not (TDP and TDP.AddTooltipPostCall) and (not tip.HasScript or tip:HasScript("OnTooltipSetItem")) then
                pcall(tip.HookScript, tip, "OnTooltipSetItem", function(t) pcall(function() local _, link = t:GetItem(); addTip(t, num(tostring(link or ""):match("item:(%d+)"))) end) end)
            end
            pcall(tip.HookScript, tip, "OnTooltipCleared", function(t) hovered[t] = nil; if t.tsimSpark then t.tsimSpark:Hide() end end)
            pcall(tip.HookScript, tip, "OnHide", function(t) hovered[t] = nil; if t.tsimSpark then t.tsimSpark:Hide() end end)
        end
    end
end

---------------------------------------------------------------- AH dock
function M.SetFocus(id)
    M.focus = num(id) or M.focus
    M.RefreshViews()
    if M.page and M.page:IsVisible() then M.page.Render() end
end
-- the compact detail pane docked to the right of the AH window (hovered/selected item); AuctionTools mounts its extras under it
function M.Dock()
    if M.dock or not (_G.CreateFrame and ns.Theme) then return M.dock end
    local parent = _G.AuctionHouseFrame or _G.AuctionFrame
    if not parent then return end
    local Th = ns.Theme
    local ok, f = pcall(_G.CreateFrame, "Frame", "TorporSimMarketDock", parent, "BackdropTemplate")
    if not ok or not f then return end
    pcall(function()
        Th.Backdrop(f, { 0.05, 0.05, 0.08, 0.95 }, Th.C.border)
        f:SetSize(244, 28 + LAY.compact.h + 104); f:SetPoint("TOPLEFT", parent, "TOPRIGHT", 2, -10) -- view, then AuctionTools' lines
        local hi = f:CreateTexture(nil, "ARTWORK"); hi:SetSize(14, 14); hi:SetPoint("TOPLEFT", 8, -7); hi:SetTexture(M.MEDIA .. "market_index")
        local head = Th.Heading(f, L["TorporSim market"], 12); head:SetPoint("TOPLEFT", 26, -7)
        f.view = M.View(f, true); f.view:SetPoint("TOPLEFT", 8, -28)
    end)
    M.dock = f
    if ns.AuctionTools and ns.AuctionTools.Mount then pcall(ns.AuctionTools.Mount, f) end
    if f.view then f.view:SetItem(M.focus) end
    return f
end

-- /tsim price <item link | id>: text summary, the chart in the main window's market section when it is open
function M.Command(arg)
    local id = num(tostring(arg or ""):match("item:(%d+)")) or num(arg) or M.focus
    if not id then return print(L["TorporSim: /tsim price <item link>"]) end
    M.SetFocus(id)
    local st = M.Stats(M.Series(id))
    if not st then return print(string.format(L["TorporSim: no price data for %s"], itemName(id))) end
    print(string.format("TorporSim: %s %s, %s", itemName(id), M.Coin(st.last), M.Trend(st.change7) or "-"))
end


-- redraw what is on screen once after a burst of item loads / bag / auction changes
local redrawDue
function M.Redraw()
    redrawDue = false
    if M.page and M.page:IsVisible() then
        local S = M.page.S -- a search or name sort reads names: run it again with the ones that just loaded
        if S.query ~= "" or S.sort == "name" then M.page:Refresh() else M.page.Render() end
    end
    M.RefreshViews()
end
local function later(e)
    if redrawDue then return end
    redrawDue = true
    -- names arriving while a search is open: one new search pass every 1.5 s at most (the warm queue trickles them in)
    local S = M.page and M.page.S
    local slow = (e == "GET_ITEM_INFO_RECEIVED" or e == "ITEM_DATA_LOAD_RESULT") and S and (S.query ~= "" or S.sort == "name")
    local T = _G.C_Timer
    if T and T.After then pcall(T.After, slow and 1.5 or 0.3, function() pcall(M.Redraw) end) else pcall(M.Redraw) end
end
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGIN", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT",
        "BAG_UPDATE_DELAYED", "AUCTION_OWNED_LIST_UPDATE" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", function(_, e)
        pcall(function()
            if e == "PLAYER_LOGIN" then hookTips(); return end
            if e == "AUCTION_HOUSE_SHOW" then
                -- owner 2026-12-08: the big market window replaces the dock and the AH's own "TorporSim scan" button (one Scan button,
                -- one item view); the dock + button come back only when "Open the market window with the auction house" is off
                M.bigWithAH = false
                pcall(M.OpenWithAH)
                local d = not M.bigWithAH and M.Dock()
                if d then d:Show() elseif M.dock then M.dock:Hide() end
                local b = ns.AH and ns.AH.button
                if b then if M.bigWithAH then b:Hide() else b:Show() end end
                local C = _G.C_AuctionHouse -- own auctions for Cancel / undercut (the game fills them only after this query)
                if type(C) == "table" and C.QueryOwnedAuctions then pcall(C.QueryOwnedAuctions, {}) end
            elseif e == "AUCTION_HOUSE_CLOSED" then
                if M.dock then M.dock:Hide() end
                pcall(M.CloseWithAH)
            end
            later(e)
        end)
    end)
end
if ns.On then ns.On("MARKET", function() if M.page and M.page:IsVisible() then pcall(M.page.Refresh, M.page) end; later() end) end

-- main window page: list + detail; the AH dock and the tooltip work without it
local U = ns.UI
if U and U.AddTab then
    local page
    U.AddTab("market", L["Market"], function(pane) page = M.Build(pane); if page then page:Refresh() end end,
        function() if page then page:Refresh() end end)
end
