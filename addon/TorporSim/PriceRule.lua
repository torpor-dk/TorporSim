-- TorporSim: the addon's one posting price rule (owner 2026-12-09), used by Market > Sell and the Market Post button.
--   avg = the item's average price over the window (Settings "priceWindow": 1, 7 or 14 days; default 7) on that auction house
--         (our scan history: market value, else median, per point), else TSM market, else the newest market value
--   suggested = max(avg, lowest - 1c): a lowest under the average ("John says wait") posts at the average, a high lowest is ridden
--   no listings now: max(avg, market value); a per-item "My price" (TorporSimDB.myPrice[id], copper) always wins
-- Pure rule in R.Rule (tested in tests/sell_test.lua); R.Suggest reads the saved scans.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local R = {}
ns.PriceRule = R

local DAY = 86400
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function db() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
R.WINDOWS = { 1, 7, 14 }

function R.Window()
    local S = ns.Settings
    local w = S and S.Get and num(pc(S.Get, "priceWindow"))
    return (w == 1 or w == 7 or w == 14) and w or 7
end
function R.WindowText(days) days = days or R.Window(); return days == 1 and L["24h"] or (days .. L["d"]) end

-- the per-item "My price" (copper or nil)
function R.My(id) local m = db().myPrice; return type(m) == "table" and num(m[num(id) or 0]) or nil end
function R.SetMy(id, copper)
    id, copper = num(id), num(copper)
    if not id then return end
    local d = db(); d.myPrice = type(d.myPrice) == "table" and d.myPrice or {}
    d.myPrice[id] = copper and copper > 0 and math.floor(copper) or nil
end

-- average of the history points {at, min, median, qty, mv} newer than now - days; nil without any
function R.Avg(hist, days, now)
    local from, sum, n = (num(now) or 0) - days * DAY, 0, 0
    for _, p in ipairs(type(hist) == "table" and hist or {}) do
        local v = type(p) == "table" and num(p[1]) and num(p[1]) >= from and (num(p[5]) or num(p[3]))
        if v and v > 0 then sum, n = sum + v, n + 1 end
    end
    return n > 0 and math.floor(sum / n + 0.5) or nil
end

-- -> price (copper or nil), why ("my" | "avg" | "lowest" | "mv" | nil)
function R.Rule(avg, lowest, mv, my)
    avg, lowest, mv, my = num(avg), num(lowest), num(mv), num(my)
    if my and my > 0 then return math.floor(my), "my" end
    if lowest and lowest > 0 then
        local under = math.max(1, math.floor(lowest) - 1)
        if avg and avg >= under then return math.floor(avg), "avg" end
        return under, "lowest"
    end
    if avg and (not mv or avg >= mv) then return math.floor(avg), "avg" end
    if mv then return math.floor(mv), "mv" end
    return nil
end

local function coin(c) local M = ns.Market; return M and M.Coin and M.Coin(c) or (tostring(c) .. "c") end
-- "avg 7d 1s 98c, lowest 1s 84c -> posting at 1s 98c"
function R.Reason(s)
    if not (s and s.price) then return L["No price yet: scan the auction house"] end
    if s.why == "my" then return string.format(L["My price -> posting at %s"], coin(s.price)) .. (s.floor and s.price < s.floor and (" · " .. string.format(L["under vendor (%s)"], coin(s.floor))) or "") end
    if s.why == "vendor" then return string.format(L["posting at %s: the vendor floor (the vendor pays %s; under this the AH gives less after the cut)"], coin(s.price), coin(s.vendor)) end
    if s.why == "vendorit" then
        return string.format(L["Vendor it: the AH pays less than the vendor after the cut (vendor %s, the AH gives %s at %s)"], coin(s.vendor), coin(R.AHNet(s.price, s.key)), coin(s.price))
    end
    local t = {}
    if s.avg then t[#t + 1] = string.format(L["avg %s %s"], R.WindowText(s.days), coin(s.avg)) end
    t[#t + 1] = s.lowest and string.format(L["lowest %s"], coin(s.lowest)) or L["no listings"]
    return table.concat(t, ", ") .. " -> " .. string.format(L["posting at %s"], coin(s.price))
end

-- the suggested unit price of item id on auction house ah ("Alliance" | "Horde" | "Neutral"; nil: the open one, else the faction's).
-- -> price (copper or nil), {price, why, avg, lowest, mv, my, days, key}
function R.Suggest(id, ah)
    id = num(id)
    local A, M = ns.AH, ns.Market
    local st = id and A and A.Latest and A.Latest(ah) or nil
    local key = type(st) == "table" and (st.ah or st.faction) or ah
    local cur = type(st) == "table" and type(st.items) == "table" and st.items[id] or nil
    local hist = type(st) == "table" and type(st.hist) == "table" and st.hist[id] or nil
    local days = R.Window()
    local now = num(pc(_G.time)) or os.time()
    local s = { days = days, key = key, my = id and R.My(id) }
    s.lowest = type(cur) == "table" and num(cur.min) or nil
    s.mv = type(cur) == "table" and (num(cur.mv) or num(cur.median)) or nil
    if not s.mv and type(hist) == "table" and type(hist[#hist]) == "table" then s.mv = num(hist[#hist][5]) or num(hist[#hist][3]) end
    s.avg = R.Avg(hist, days, now)
    if not s.avg and id and M and M.TSM then local t = pc(M.TSM, id, key); s.avg = type(t) == "table" and num(t.market) or nil end
    s.avg = s.avg or s.mv
    s.price, s.why = R.Rule(s.avg, s.lowest, s.mv, s.my)
    s.vendor = id and R.VendorPrice(id)
    s.floor = R.VendorFloor(s.vendor, key)
    if s.price and s.floor and s.price < s.floor and s.why ~= "my" then
        -- never under vendor + cut. Floor it only when the market reaches the floor; else nobody buys there: vendor it
        local ref = math.max(num(s.avg) or 0, num(s.lowest) or 0, num(s.mv) or 0)
        if ref >= s.floor then s.price, s.why = s.floor, "vendor" else s.why = "vendorit" end
    end
    return s.price, s
end

---------------------------------------------------------------- vendor price vs the AH (owner 2026-12-09: "below vendor", both ways)
-- the AH cut: 5% on the faction AHs, 15% at Blackwater (Neutral)
function R.Cut(key) local M = ns.Market; return M and M.Cut and M.Cut(key) or (key == "Neutral" and 0.15 or 0.05) end
-- what a merchant pays for one (GetItemInfo's sell price), nil when unknown or 0
function R.VendorPrice(id)
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if not f then return nil end
    local ok, v = pcall(function() return select(11, f(id)) end)
    v = ok and num(v) or nil
    return v and v > 0 and v or nil
end
-- one sold on the AH at price: what reaches the mailbox after the cut. The deposit comes back with a sale, so it is not a cost of
-- selling (owner 2026-12-09: Silk Cloth floored at 4s 42c because the 24 h Blackwater deposit was counted as lost)
function R.AHNet(price, key) return math.floor((num(price) or 0) * (1 - R.Cut(key))) end
-- the lowest unit price that still beats the vendor after the cut: vendor / (1 - cut); nil without a vendor price
function R.VendorFloor(vendor, key)
    vendor = num(vendor)
    if not vendor or vendor <= 0 then return nil end
    return math.ceil(vendor / (1 - R.Cut(key)))
end
-- the red warning of a row selling under vendor: nil when the AH pays more
function R.VendorWarn(vendor, price, key, dur)
    vendor, price = num(vendor), num(price)
    if not (vendor and price) then return nil end
    local net = R.AHNet(price, key)
    if net >= vendor then return nil end
    return string.format(L["Vendor pays %s, the AH gives you %s after the cut. Vendor it."], coin(vendor), coin(math.max(0, net)))
end
-- before a post under vendor: asks "List below vendor price anyway?" and runs go() on Yes. -> true when it asked (go not run yet)
function R.ConfirmBelowVendor(id, price, key, go)
    local v = R.VendorPrice(id)
    if not R.VendorWarn(v, price, key) then return false end
    local D = _G.StaticPopupDialogs
    if type(D) ~= "table" or type(_G.StaticPopup_Show) ~= "function" then return true end -- no popup: no post under vendor
    D.TORPORSIM_BELOW_VENDOR = { text = L["List below vendor price anyway?"] .. "\n%s", button1 = _G.YES or L["Yes"], button2 = _G.NO or L["No"],
        OnAccept = function() go() end, timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3 }
    _G.StaticPopup_Show("TORPORSIM_BELOW_VENDOR", R.VendorWarn(v, price, key))
    return true
end
-- buying: a listing under the vendor price is free money (no AH cut on vendoring) -> profit per one, total for qty; nil when none
function R.Flip(vendor, lowest, qty)
    vendor, lowest = num(vendor), num(lowest)
    if not (vendor and lowest) or lowest >= vendor then return nil end
    return vendor - lowest, (vendor - lowest) * math.max(1, num(qty) or 1)
end
-- the flips of a scan, by the ladder (only the units under vendor count): st = AH store -> {{id, n, profit}} best first, total
function R.Flips(st, vendorOf)
    vendorOf = vendorOf or R.VendorPrice
    local out, total = {}, 0
    for id, it in pairs(type(st) == "table" and type(st.items) == "table" and st.items or {}) do
        local v = type(it) == "table" and num(it.min) and vendorOf(id)
        if v and it.min < v then
            local d, n, p = type(st.dist) == "table" and st.dist[id], 0, 0
            if type(d) == "table" and #d >= 2 then
                for i = 1, #d - 1, 2 do if d[i] < v then n, p = n + d[i + 1], p + (v - d[i]) * d[i + 1] end end
            else n, p = 1, v - it.min end
            out[#out + 1] = { id = id, n = n, profit = p }
            total = total + p
        end
    end
    table.sort(out, function(a, b) return a.profit > b.profit end)
    return out, total
end
-- the green chip of a row under vendor: "Below vendor: buy and vendor for +2s"
function R.FlipChip(vendor, lowest, qty)
    local _, t = R.Flip(vendor, lowest, qty)
    return t and ("|cff4CC26A" .. L["Below vendor: buy and vendor for"] .. " +|r" .. coin(t)) or nil
end

---------------------------------------------------------------- buying: John's advice (owner 2026-12-09, the mirror of "John says wait")
R.WAIT_OVER, R.JUMP, R.CHEAP_BAND, R.CLIMB, R.MIN_POINTS = 1.20, 1.20, 1.10, 1.30, 3
local function pct(a, b) return math.floor((a / b - 1) * 100 + 0.5) end
-- x = {lowest, avg14, avg7, recent (average of the last 48 h), n (scans in 14 days), tiers {{unit, qty}} cheapest first, qty wanted}
-- -> {verdict = "buy" | "wait" | "split" | "thin", reason, fair, n (split: how many to buy now)}
function R.Advice(x)
    local fair = num(x.avg14) or num(x.avg7)
    if not fair or (num(x.n) or 0) < R.MIN_POINTS then return { verdict = "thin", fair = fair, reason = L["Not enough history yet to judge this price."] } end
    local tiers = type(x.tiers) == "table" and x.tiers or {}
    local lowest = num(x.lowest) or (tiers[1] and num(tiers[1].unit))
    if not lowest then return { verdict = "thin", fair = fair, reason = L["Nothing listed in your last scan."] } end
    local usual = coin(math.floor(fair + 0.5))
    -- a cheap first band and a steep climb after it
    local base, cheapN, next_ = num(tiers[1] and tiers[1].unit), 0, nil
    for _, t in ipairs(tiers) do
        if base and num(t.unit) and t.unit <= base * R.CHEAP_BAND then cheapN = cheapN + (num(t.qty) or 0) else next_ = num(t.unit); break end
    end
    if base and next_ and next_ >= base * R.CLIMB and (num(x.qty) or 0) > cheapN and cheapN > 0 and base <= fair * R.WAIT_OVER then
        return { verdict = "split", fair = fair, n = cheapN,
            reason = string.format(L["First %d are cheap (%s), then it climbs to %s: buy %d now."], cheapN, coin(base), coin(next_), cheapN) }
    end
    if lowest > fair * R.WAIT_OVER then
        local r = num(x.recent)
        local why = (r and r > fair * R.JUMP) and string.format(L["Price jumped %d%% in the last day; usually %s."], pct(r, fair), usual)
            or string.format(L["%d%% over the usual %s."], pct(lowest, fair), usual)
        return { verdict = "wait", fair = fair, reason = why .. " " .. L["Wait or buy only what you need now."] }
    end
    if lowest < fair then return { verdict = "buy", fair = fair, reason = string.format(L["Good buy: %d%% under the usual %s."], -pct(lowest, fair), usual) } end
    return { verdict = "buy", fair = fair, reason = string.format(L["Fair price: usually %s."], usual) }
end
-- the advice for buying qty of item id on auction house ah (nil: the open one, else the faction's); tiers: the live ladder when the
-- item view has one, else the last scan's (AH dist). History: PriceHistory.Stats (14 d, 7 d, 48 h), else our scan points.
function R.BuyAdvice(id, ah, qty, tiers)
    id = num(id)
    local A, H = ns.AH, ns.PriceHistory
    local st = id and A and A.Latest and pc(A.Latest, ah) or nil
    local key = type(st) == "table" and (st.ah or st.faction) or ah
    local x = { qty = qty, tiers = tiers }
    if not x.tiers and type(st) == "table" and type(st.dist) == "table" and type(st.dist[id]) == "table" then
        local d, t = st.dist[id], {}
        for i = 1, #d - 1, 2 do t[#t + 1] = { unit = d[i], qty = d[i + 1] } end
        x.tiers = t
    end
    local cur = type(st) == "table" and type(st.items) == "table" and st.items[id] or nil
    x.lowest = type(cur) == "table" and num(cur.min) or nil
    local now = num(pc(_G.time)) or os.time()
    if H and H.Stats then
        local s14, s7, s2 = pc(H.Stats, id, key, 14 * DAY, now), pc(H.Stats, id, key, 7 * DAY, now), pc(H.Stats, id, key, 2 * DAY, now)
        x.avg14, x.n = type(s14) == "table" and s14.avg or nil, type(s14) == "table" and s14.n or 0
        x.avg7, x.recent = type(s7) == "table" and s7.avg or nil, type(s2) == "table" and s2.avg or nil
    else
        local hist = type(st) == "table" and type(st.hist) == "table" and st.hist[id] or nil
        x.avg14, x.avg7, x.recent = R.Avg(hist, 14, now), R.Avg(hist, 7, now), R.Avg(hist, 2, now)
        local n = 0
        for _, p in ipairs(type(hist) == "table" and hist or {}) do if type(p) == "table" and (num(p[1]) or 0) >= now - 14 * DAY then n = n + 1 end end
        x.n = n
    end
    return R.Advice(x)
end
-- the John chip of a verdict: short coloured text
R.CHIP = { buy = "|cff4CC26AJohn: buy|r", wait = "|cffFF9F1CJohn: wait|r", split = "|cffF0B938John: split|r", thin = "|cff9AA0ADJohn: ?|r" }
-- John's to-do line after a scan: "3 vendor flips on the AH now (+1g 20s)", nil without any (st nil: the newest scan)
function R.FlipsText(st)
    local A = ns.AH
    st = st or (A and A.Latest and pc(A.Latest))
    local list, total = R.Flips(st)
    if #list == 0 then return nil end
    return string.format(L["%d vendor flips on the AH now (+%s)"], #list, coin(total)), list, total
end
