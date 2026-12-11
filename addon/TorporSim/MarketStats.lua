-- TorporSim: Market tab > "Stats" (owner 2026-12-09): one item's price history and your own selling, from ns.PriceHistory.
-- Left: a searchable list of items you scanned, own or sold, each with its price. Right: header (price, Search AH, Profit each when
-- craftable, Sold a day, You sold this week), the "Price, Hour by Hour" chart (24h .. All, min/max labels, dashed average, the lowest
-- point green, faint listed-qty bars, hover text), then cards: Cheapest Times This Week (heatmap), Your Listings, Sales by Week,
-- Last 90 Days, Listed at Each Scan, Who Else Sells It, Price by Source, How Fast Yours Sell, Last 30 Days by Method, Demand.
-- Layout pattern after another addon's Stats tab (patterns only, no code or text). Pure parts tested in tests/marketstats_test.lua.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local S = {}
ns.MarketStats = S

local floor, max, min = math.floor, math.max, math.min
local DAY, HOUR = 86400, 3600
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.time)) or os.time() end
local function date(fmt, t) return (_G.date or os.date)(fmt, t) end
local function coin(c) local M = ns.Market; return M and M.Coin and M.Coin(c) or tostring(floor(num(c) or 0)) .. "c" end
local function short(c) local M = ns.Market; return M and M.CoinShort and M.CoinShort(c) or tostring(floor(num(c) or 0)) .. "c" end
local function commas(n) local s = tostring(floor(num(n) or 0)); while true do local k; s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2"); if k == 0 then return s end end end
S.Commas = commas
local GREEN, GOLD, MUTED, RED = { 0.30, 0.86, 0.42 }, { 0.94, 0.73, 0.22 }, { 0.6, 0.63, 0.68 }, { 0.86, 0.10, 0.22 }

---------------------------------------------------------------- pure
S.RANGES = { { 1, "24h" }, { 7, "7d" }, { 14, "14d" }, { 30, "30d" }, { 60, "60d" }, { 90, "90d" }, { false, "All" } }
function S.Range()
    local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.statsRange
    if d == false or d == "all" then return false end
    return num(d) or 7
end
function S.SetRange(days) if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end _G.TorporSimDB.statsRange = days or "all" end

-- "Sat 9pm" (raw point), "Sat 3 Dec" (daily point)
function S.When(p)
    if p.daily then return date("%a %d %b", p.at) end
    local h = tonumber(date("%H", p.at)) or 0
    return date("%a", p.at) .. " " .. ((h % 12 == 0) and 12 or h % 12) .. (h < 12 and "am" or "pm")
end
-- the chart model for points of `days` back (false = all): {pts, lo, hi, avg, low (index of the cheapest), qmax}
function S.Model(pts, days, t)
    t = t or now()
    local from = days and (t - days * DAY) or -math.huge
    local m = { pts = {}, qmax = 0 }
    local sum = 0
    for _, p in ipairs(pts or {}) do
        if p.at >= from - (p.daily and DAY or 0) and p.min then
            m.pts[#m.pts + 1] = p
            sum = sum + p.min
            if not m.lo or p.min < m.lo then m.lo, m.low = p.min, #m.pts end
            if not m.hi or p.min > m.hi then m.hi = p.min end
            m.qmax = max(m.qmax, p.qty or 0)
        end
    end
    if #m.pts > 0 then m.avg = sum / #m.pts end
    -- the x axis is the chosen range (All: the points' span); history thinner than a quarter of it is said so, with the real span
    if #m.pts > 0 then
        local a, b = m.pts[1].at, m.pts[#m.pts].at
        m.t0, m.t1 = days and (t - days * DAY) or a, days and t or b
        if m.t1 - m.t0 < HOUR then m.t0, m.t1 = m.t0 - HOUR, m.t1 + HOUR end
        if days and (#m.pts < 3 or (b - a) < days * DAY / 4) then
            local fmt = (b - a) < DAY and "%H:%M" or "%d %b %H:%M"
            local span = #m.pts == 1 and date(fmt, a) or (date(fmt, a) .. "-" .. date(fmt, b))
            m.thin = string.format(L["Not enough history for %s yet: %d scans, %s"], S.RangeName(days), #m.pts, span)
        end
    end
    return m
end
function S.RangeName(days) for _, r in ipairs(S.RANGES) do if r[1] == days then return r[2] end end return tostring(days) .. "d" end
-- the hover line: "Sat 9pm, cheapest listed 1s 88c, listed 18,781, average shown 1s 76c"
function S.Tip(p, avg)
    return string.format(L["%s, cheapest listed %s, listed %s, average shown %s"], S.When(p), coin(p.min), commas(p.qty or 0), coin(avg))
end
function S.LearnText(hours, days)
    local P = ns.PriceHistory
    if P and P.Learning(hours, days) then
        return string.format(L["learning (%d of %d hours, %d of %d days)"], hours, P.LEARN_HOURS, days, P.LEARN_DAYS)
    end
end
local WD = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
S.WD = WD
-- "Best times" once learned: the cheapest cell, e.g. "Buy Tue 3am"
function S.BestText(best)
    if not best then return nil end
    local h = best.hour
    return string.format(L["Buy %s %d%s"], L[WD[best.wday]], (h % 12 == 0) and 12 or h % 12, h < 12 and "am" or "pm")
end
-- heatmap colour of rel in [lo, hi]: green (cheapest) -> dim -> gold (dearest)
function S.HeatColor(rel, lo, hi)
    if not rel then return { 0.13, 0.14, 0.17, 1 } end
    local f = (hi and lo and hi > lo) and (rel - lo) / (hi - lo) or 0.5
    if f < 0.5 then local k = 1 - f * 2; return { 0.20 + 0.10 * k, 0.24 + 0.62 * k, 0.22 + 0.20 * k, 0.35 + 0.6 * k } end
    local k = (f - 0.5) * 2
    return { 0.20 + 0.74 * k, 0.24 + 0.49 * k, 0.22, 0.35 + 0.6 * k }
end
function S.Duration(sec)
    sec = num(sec); if not sec then return "-" end
    if sec < HOUR then return string.format(L["%dm"], max(1, floor(sec / 60))) end
    if sec < 2 * DAY then return string.format(L["%dh %dm"], floor(sec / HOUR), floor(sec % HOUR / 60)) end
    return string.format(L["%.1f days"], sec / DAY)
end

-- the item list. Index: built once per scan (MARKET event) from every item with history (PriceHistory's book keys), the newest
-- scan's items, your sales and your bags; no history string is parsed and no item is asked for while building or searching.
-- Names come from Market's cache (M.RawName: an uncached name is queued on its warm queue, never asked in the loop) and are
-- filled in as they load. Search: lower-case substring over the cached names; at most S.MAX_RESULTS hits.
S.MAX_RESULTS = 200
function S.BuildIndex(ah)
    local P = ns.PriceHistory
    local seen, idx = {}, {}
    local A = ns.AH
    local st = A and A.Latest and pc(A.Latest, ah)
    local cur = type(st) == "table" and type(st.items) == "table" and st.items or {}
    local function add(id) id = num(id); if id and id > 0 and not seen[id] then seen[id] = true; idx[#idx + 1] = { id = id } end end
    for id in pairs(cur) do add(id) end
    if P then
        local book = P.DB().ah[(pc(_G.GetRealmName) or "?") .. "-" .. tostring(ah)]
        for id in pairs(type(book) == "table" and book or {}) do add(id) end
        for _, x in ipairs(P.DB().sales) do add(x.id) end
    end
    for id in pairs(ns.OwnedItems and pc(ns.OwnedItems) or {}) do add(id) end
    for _, e in ipairs(idx) do local c = cur[e.id]; e.price = type(c) == "table" and num(c.min) or nil end
    return { ah = ah, list = idx }
end
-- fills in names that loaded since (cheap: a table read per item still unnamed)
local function nameOf(id) local M = ns.Market; return M and M.RawName and M.RawName(id) end
function S.Names(index, rawName)
    rawName = rawName or nameOf
    local missing = 0
    for _, e in ipairs(index.list) do
        if not e.lname then
            local n = rawName(e.id)
            if n then e.name, e.lname = n, n:lower() else missing = missing + 1 end
        end
    end
    return missing
end
-- -> hits {id, name, price}: priced first, then by name; an empty query lists everything (names as known)
function S.Search(index, query, rawName)
    S.Names(index, rawName)
    query = (query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local out = {}
    for _, e in ipairs(index.list) do
        if query == "" or (e.lname and e.lname:find(query, 1, true)) then
            out[#out + 1] = e
            if query ~= "" and #out >= S.MAX_RESULTS then break end
        end
    end
    table.sort(out, function(a, b)
        if (a.price ~= nil) ~= (b.price ~= nil) then return a.price ~= nil end
        if (a.lname ~= nil) ~= (b.lname ~= nil) then return a.lname ~= nil end
        if a.lname ~= b.lname then return a.lname < b.lname end
        return a.id < b.id
    end)
    return out
end
-- a debouncer: :Poke() restarts the wait; fn runs once, `wait` seconds after the last poke (C_Timer.After; no timer: at once)
function S.Debounce(wait, fn)
    local d = { n = 0 }
    function d.Poke()
        d.n = d.n + 1
        local me, T = d.n, _G.C_Timer
        if T and T.After then pcall(T.After, wait, function() if me == d.n then fn() end end) else fn() end
    end
    return d
end
-- backwards-compatible one-shot list (tests, other callers)
function S.Items(ah, query, rawName) return S.Search(S.BuildIndex(ah), query, rawName) end

-- header numbers: sold a day (last 14 days), this week's qty and copper
function S.SoldNumbers(id, t)
    local P = ns.PriceHistory
    t = t or now()
    local q14, qw, cw = 0, 0, 0
    for _, x in ipairs(P and P.Sales(id, t - 14 * DAY) or {}) do
        if x.k == "sold" then
            q14 = q14 + (x.q or 1)
            if x.at >= t - 7 * DAY then qw, cw = qw + (x.q or 1), cw + (x.u or 0) * (x.q or 1) end
        end
    end
    return q14 / 14, qw, cw
end

-- profit each when you can craft it: the cheapest recipe making the item (Crafts' breakdown, this AH's prices)
function S.ProfitEach(id, ah)
    local CB = ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    if not data then return nil end
    local ranks = CB.MyRanks and pc(CB.MyRanks)
    local env, best
    for pname, pd in pairs(data.profs or {}) do
        for _, rec in ipairs(pd.recipes or {}) do
            if rec.i == id then
                env = env or CB.Env(data, ranks, ah)
                local b = CB.Breakdown(rec, pname, env, ranks)
                if b.profit and not b.partial then local each = b.profit / max(1, b.made); if not best or each > best then best = each end end
            end
        end
    end
    return best
end

-- the cheapest price each UTC day for the last n days {day, min} and the days you sold on
function S.Days(pts, n, t)
    t = t or now()
    local d0 = floor(t / DAY) - n + 1
    local out = {}
    for i = 1, n do out[i] = { day = d0 + i - 1 } end
    for _, p in ipairs(pts or {}) do
        local x = out[floor(p.at / DAY) - d0 + 1]
        if x and p.min and (not x.min or p.min < x.min) then x.min = p.min end
    end
    return out
end

---------------------------------------------------------------- drawing (textures only, pooled)
local function canvas(parent)
    local f = _G.CreateFrame("Frame", nil, parent)
    local Th = ns.Theme
    local W8 = Th and Th.WHITE8 or "Interface\\Buttons\\WHITE8X8"
    local tex, lines, fss, nt, nl, nf = {}, {}, {}, 0, 0, 0
    function f.Clear() for i = 1, nt do tex[i]:Hide() end for i = 1, nl do lines[i]:Hide() end for i = 1, nf do fss[i]:Hide() end nt, nl, nf = 0, 0, 0 end
    function f.Box(c, a, x, y, w, h)
        nt = nt + 1
        local t = tex[nt]
        if not t then t = f:CreateTexture(nil, "ARTWORK"); tex[nt] = t end
        t:ClearAllPoints(); t:SetTexture(W8); t:SetVertexColor(c[1], c[2], c[3], a or c[4] or 1)
        t:SetSize(max(w, 1), max(h, 1)); t:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, y); t:Show()
        return t
    end
    function f.Line(c, a, th, x1, y1, x2, y2)
        if type(f.CreateLine) ~= "function" then return f.Box(c, a, x2 - 1, y2 - 1, 2, 2) end
        nl = nl + 1
        local l = lines[nl]
        if not l then l = f:CreateLine(nil, "ARTWORK"); lines[nl] = l end
        l:SetThickness(th); l:SetColorTexture(c[1], c[2], c[3], a)
        l:SetStartPoint("BOTTOMLEFT", f, x1, y1); l:SetEndPoint("BOTTOMLEFT", f, x2, y2); l:Show()
    end
    function f.Label(text, x, y, anchor, c)
        nf = nf + 1
        local t = fss[nf]
        if not t then t = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); fss[nf] = t end
        t:ClearAllPoints(); t:SetPoint(anchor or "BOTTOMLEFT", f, "BOTTOMLEFT", x, y); t:SetText(text)
        c = c or MUTED; t:SetTextColor(c[1], c[2], c[3]); t:Show()
        return t
    end
    function f.Dash(c, y, w) for x = 0, w - 4, 7 do f.Box(c, 0.8, x, y, 4, 1) end end
    return f
end

-- bars: vals = {{v, c, label, tip}}; under each a label; hover shows tip
local function bars(parent, w, h)
    local f = canvas(parent)
    f:SetSize(w, h)
    function f:Set(vals, labelEvery)
        self.Clear()
        self.vals = vals
        local W = tonumber(self:GetWidth()) or w
        local top = 0
        for _, v in ipairs(vals) do top = max(top, v[1] or 0) end
        local n = max(1, #vals)
        local step = (W - 2) / n
        local bh = h - 14
        for i, v in ipairs(vals) do
            local x = 1 + (i - 1) * step
            if (v[1] or 0) > 0 then self.Box(v[2] or GOLD, v[2] and v[2][4] or 0.85, x + 1, 12, max(1, step - 2), max(1, (v[1] / max(top, 1)) * bh)) end
            if v[5] then self.Box(GREEN, 1, x + 1, 9, max(1, step - 2), 2) end -- a mark under the bar (a day you sold)
            if v[3] and (not labelEvery or (i - 1) % labelEvery == 0) then self.Label(v[3], x + step / 2, 0, "BOTTOM") end
        end
    end
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self) self:SetScript("OnUpdate", function()
        local G = _G.GameTooltip
        if not (G and self.vals and #self.vals > 0) then return end
        local cx = _G.GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
        local i = max(1, min(#self.vals, floor(cx / ((tonumber(self:GetWidth()) or w) / #self.vals)) + 1))
        local v = self.vals[i]
        if v[4] and self.tipI ~= i then self.tipI = i; G:SetOwner(self, "ANCHOR_CURSOR"); G:AddLine(v[4], 1, 1, 1, true); G:Show() end
    end) end)
    f:SetScript("OnLeave", function(self) self:SetScript("OnUpdate", nil); self.tipI = nil; if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return f
end

-- the price chart: gold line of the min price, faint qty bars, dashed average, green lowest point, min/max and day labels
local function priceChart(parent, h)
    local f = canvas(parent)
    f:SetHeight(h)
    local PADL, PADB = 54, 14
    function f:Set(m)
        self.Clear(); self.m = m; self.xy = nil
        local W = (tonumber(self:GetWidth()) or 400)
        if not m or #m.pts == 0 then self.Label(L["No scans in this range yet"], W / 2, h / 2, "CENTER"); return end
        local pw, ph = W - PADL - 4, h - PADB - 6
        local t0, t1 = m.t0, m.t1
        if m.thin then self.Label("|cffFF9F1C" .. m.thin .. "|r", PADL + 4, h - 14, "BOTTOMLEFT") end
        local lo, hi = m.lo, m.hi
        if hi <= lo then lo, hi = lo * 0.95, hi * 1.05 + 1 end
        local function X(t) return PADL + (t - t0) / (t1 - t0) * pw end
        local function Y(v) return PADB + (v - lo) / (hi - lo) * ph end
        self.Label(short(m.hi), PADL - 4, Y(m.hi) - 6, "BOTTOMRIGHT")
        self.Label(short(m.lo), PADL - 4, Y(m.lo), "BOTTOMRIGHT")
        local bw = max(1, min(8, pw / max(1, #m.pts) - 1))
        self.xy = {}
        for i, p in ipairs(m.pts) do
            local x = X(p.at)
            self.xy[i] = x
            if m.qmax > 0 and (p.qty or 0) > 0 then self.Box(MUTED, 0.18, x - bw / 2, PADB, bw, p.qty / m.qmax * ph * 0.45) end
        end
        for x = PADL, PADL + pw - 4, 7 do self.Box(MUTED, 0.6, x, Y(m.avg), 4, 1) end -- dashed average
        self.Label(L["avg"] .. " " .. short(m.avg), PADL + pw, Y(m.avg) + 2, "BOTTOMRIGHT")
        for i = 2, #m.pts do self.Line(GOLD, 1, 2, X(m.pts[i - 1].at), Y(m.pts[i - 1].min), X(m.pts[i].at), Y(m.pts[i].min)) end
        if #m.pts == 1 then self.Box(GOLD, 1, X(m.pts[1].at) - 2, Y(m.pts[1].min) - 2, 4, 4) end
        local lp = m.pts[m.low]
        self.Box(GREEN, 1, X(lp.at) - 3, Y(lp.min) - 3, 6, 6) -- the lowest point
        -- day labels: up to 7 evenly
        local span = (t1 - t0) / DAY
        local fmt = span <= 1.5 and "%H:%M" or "%a %d"
        for k = 0, 6 do local t = t0 + (t1 - t0) * k / 6; self.Label(date(fmt, t), X(t), 0, k == 0 and "BOTTOMLEFT" or k == 6 and "BOTTOMRIGHT" or "BOTTOM") end
    end
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self) self:SetScript("OnUpdate", function()
        local G = _G.GameTooltip
        if not (G and self.xy and self.m) then return end
        local cx = _G.GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
        local bi, bd
        for i, x in ipairs(self.xy) do local d = math.abs(x - cx); if not bd or d < bd then bi, bd = i, d end end
        if bi and bi ~= self.tipI then
            self.tipI = bi
            G:SetOwner(self, "ANCHOR_CURSOR"); G:AddLine(S.Tip(self.m.pts[bi], self.m.avg), 1, 1, 1, true); G:Show()
        end
    end) end)
    f:SetScript("OnLeave", function(self) self:SetScript("OnUpdate", nil); self.tipI = nil; if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return f
end

-- day x hour heatmap (rows Mon..Sun)
local function heatmap(parent, w, h)
    local f = canvas(parent)
    f:SetSize(w, h)
    function f:Set(grid)
        self.Clear(); self.grid = grid
        local W = tonumber(self:GetWidth()) or w
        local lo, hi
        for wd = 1, 7 do for _, c in pairs(grid and grid[wd] or {}) do lo = lo and min(lo, c.rel) or c.rel; hi = hi and max(hi, c.rel) or c.rel end end
        local cw, ch = (W - 30) / 24, (h - 12) / 7
        for row = 1, 7 do
            local wd = row % 7 + 1 -- Mon first
            self.Label(L[WD[wd]], 0, h - row * ch, "BOTTOMLEFT")
            for hr = 0, 23 do
                local c = grid and grid[wd] and grid[wd][hr]
                local col = S.HeatColor(c and c.rel, lo, hi)
                self.Box(col, col[4], 30 + hr * cw, h - row * ch, max(1, cw - 1), max(1, ch - 1))
            end
        end
        for hr = 0, 23, 6 do self.Label(hr .. "", 30 + hr * cw, 0, "BOTTOMLEFT") end
        self.cw, self.ch = cw, ch
    end
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if G then G:SetOwner(self, "ANCHOR_TOP"); G:AddLine(L["Buy in the green and sell in the gold."], 1, 1, 1, true); G:Show() end
    end)
    f:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return f
end

---------------------------------------------------------------- the page
local CARD_H = 150
function S.Build(parent)
    local Th, Pn, M, P = ns.Theme, ns.Panels, ns.Market, ns.PriceHistory
    if not (_G.CreateFrame and Th and Pn and Pn.NewList and M and P) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local V = { items = {}, sel = nil, query = "" }
    local LW = 230
    local function ahKey() local st = ns.AH and pc(ns.AH.Latest); return st and (st.ah or st.faction) or (ns.AH and pc(ns.AH.Mine)) end
    -- left: search + list
    local ok, eb = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
    if ok and eb then
        eb:SetSize(LW - 16, 20); eb:SetPoint("TOPLEFT", 10, -4); eb:SetAutoFocus(false)
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        -- owner 2026-12-09: lag on every letter. A keystroke only restarts the 0.3 s wait; the search runs once after the last one
        V.deb = S.Debounce(0.3, function() f:Search() end)
        eb:SetScript("OnTextChanged", function() V.deb.Poke() end)
        f.eb = eb
    end
    local function makeRow(p)
        local r = Th.Row(p, 22)
        r.sub:Hide(); r.name:SetWidth(LW - 110)
        r:SetScript("OnClick", function(self) if self.d then V.sel = self.d.id; f:Paint() end end)
        return r
    end
    local function render(r, i)
        local d = V.items[i]
        r.d = d
        if d.price == nil and d.last == nil then local lp = P.Last(d.id, V.index and V.index.ah); d.last = lp and lp.min or false end
        local n, ic, q = M.Info(d.id) -- drawn rows only (a screenful)
        r.icon:SetItem(ic, q)
        r.name:SetText(n or ("#" .. d.id))
        local c = q and Th.QualityColor(q) or Th.C.text
        r.name:SetTextColor(c[1], c[2], c[3])
        local pr = d.price or d.last
        r.val:SetText(pr and short(pr) or "|cff9AA0AD-|r")
        r.bg:SetShown(V.sel == d.id)
    end
    local list = Pn.NewList(f, "TorporSimStatsList", 10, 22, makeRow, render, 4, -28, LW - 22)
    list.sf:ClearAllPoints(); list.sf:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -28); list.sf:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 4); list.sf:SetWidth(LW - 22)
    list.sf:HookScript("OnSizeChanged", function() list.update() end)
    -- right: scrolling detail
    local sc = _G.CreateFrame("ScrollFrame", "TorporSimStatsScroll", f, "UIPanelScrollFrameTemplate")
    sc:SetPoint("TOPLEFT", f, "TOPLEFT", LW + 4, -2); sc:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -26, 4)
    local body = _G.CreateFrame("Frame", nil, sc)
    body:SetSize(500, 1000)
    sc:SetScrollChild(body)
    -- header
    local icon = Th.Icon(body, 32); icon:SetPoint("TOPLEFT", 4, -4)
    local title = Th.Heading(body, "", 15); title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, 0)
    local price = Th.Text(body, "", Th.C.text, true); price:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
    local search = Th.Button(body, L["Search AH"], 90, function() if V.sel then M.SearchAH(V.sel) end end, true, 20)
    search:SetPoint("TOPRIGHT", body, "TOPRIGHT", -4, -6)
    local facts = Th.Text(body, "", Th.C.muted); facts:SetPoint("TOPLEFT", icon, "BOTTOMLEFT", 0, -6); facts:SetPoint("RIGHT", body, "RIGHT", -4, 0); facts:SetWordWrap(true)
    -- the chart panel
    local cp = Th.Panel(body); cp:SetPoint("TOPLEFT", 0, -64); cp:SetPoint("RIGHT", body, "RIGHT", 0, 0); cp:SetHeight(220)
    local ch = Th.Heading(cp, L["Price, Hour by Hour"], 12); ch:SetPoint("TOPLEFT", 8, -6)
    local best = Th.Text(cp, "", Th.C.muted); best:SetPoint("TOPLEFT", ch, "BOTTOMLEFT", 0, -2)
    local rb, prev = {}, nil
    for i = #S.RANGES, 1, -1 do
        local r = S.RANGES[i]
        local b = Th.Button(cp, L[r[2]], 34, function() S.SetRange(r[1]); f:Paint() end, false, 18)
        if prev then b:SetPoint("RIGHT", prev, "LEFT", -2, 0) else b:SetPoint("TOPRIGHT", cp, "TOPRIGHT", -6, -6) end
        prev, rb[i] = b, b
    end
    local chart = priceChart(cp, 170); chart:SetPoint("BOTTOMLEFT", 6, 6); chart:SetPoint("BOTTOMRIGHT", -6, 6)
    -- cards
    local cards = {}
    local function card(key, heading)
        local c = Th.Panel(body); c:SetHeight(CARD_H)
        local hd = Th.Heading(c, L[heading], 12); hd:SetPoint("TOPLEFT", 8, -6)
        c.note = Th.Text(c, "", Th.C.muted); c.note:SetPoint("BOTTOMLEFT", 8, 6); c.note:SetPoint("RIGHT", c, "RIGHT", -8, 0); c.note:SetWordWrap(true)
        c.key = key; cards[#cards + 1] = c
        return c
    end
    -- vals: a right-aligned value column (gold) beside each label; the label ends 8 px before it (owner 2026-12-11: no overlap)
    local function lines(c, n, vals)
        c.t, c.v = {}, {}
        for i = 1, n do
            local t = Th.Text(c, "", Th.C.text); t:SetPoint("TOPLEFT", 8, -10 - 16 * i); t:SetWordWrap(false); c.t[i] = t
            if vals then
                local v = Th.Text(c, "", Th.C.text); v:SetPoint("TOPRIGHT", -8, -10 - 16 * i); v:SetJustifyH("RIGHT"); v:SetWordWrap(false); c.v[i] = v
                t:SetPoint("RIGHT", v, "LEFT", -8, 0)
            else t:SetPoint("RIGHT", c, "RIGHT", -8, 0) end
        end
    end
    local function body2(c, w) local g = w; g:SetPoint("TOPLEFT", 8, -26); g:SetPoint("BOTTOMRIGHT", -8, 22); return g end
    local cHeat = card("heat", "Cheapest Times This Week"); cHeat.g = body2(cHeat, heatmap(cHeat, 300, 100))
    local cList = card("list", "Your Listings"); cList.g = body2(cList, bars(cList, 300, 100))
    local cWeek = card("week", "Sales by Week"); cWeek.g = body2(cWeek, bars(cWeek, 300, 100))
    local c90 = card("d90", "Last 90 Days"); c90.g = body2(c90, bars(c90, 300, 100))
    local cScan = card("scan", "Listed at Each Scan"); cScan.g = body2(cScan, bars(cScan, 300, 100))
    local cWho = card("who", "Who Else Sells It"); lines(cWho, 6)
    local cSrc = card("src", "Price by Source"); lines(cSrc, 7, true)
    local cFast = card("fast", "How Fast Yours Sell"); lines(cFast, 4)
    local cMeth = card("meth", "Last 30 Days by Method"); lines(cMeth, 5)
    local cDem = card("dem", "Demand"); lines(cDem, 4)
    local function layout()
        local W = tonumber(sc:GetWidth()) or 500
        body:SetWidth(W)
        local cols = max(1, min(3, floor(W / 320)))
        local cw = (W - (cols - 1) * 8) / cols
        for i, c in ipairs(cards) do
            local col, row = (i - 1) % cols, floor((i - 1) / cols)
            c:ClearAllPoints(); c:SetWidth(cw); c:SetPoint("TOPLEFT", body, "TOPLEFT", col * (cw + 8), -292 - row * (CARD_H + 8))
        end
        body:SetHeight(292 + math.ceil(#cards / cols) * (CARD_H + 8))
    end
    sc:SetScript("OnSizeChanged", function() layout(); if V.sel then f:Paint() end end)

    function f:Paint()
        list.update(#V.items)
        local id, ah, t = V.sel, ahKey(), now()
        if not id then title:SetText(L["Pick an item on the left"]); price:SetText(""); facts:SetText(""); chart:Set(nil); return end
        local n, ic, q = M.Info(id)
        icon:SetItem(ic, q); title:SetText(n or ("#" .. id))
        local all = P.Range(id, ah)
        local last = all[#all]
        price:SetText(last and (coin(last.min) .. "  |cff9AA0AD" .. (M.AHShort and M.AHShort(ah) or tostring(ah)) .. ", " .. S.When(last) .. "|r") or L["No scan yet"])
        local perDay, qw, cw = S.SoldNumbers(id, t)
        local pe = S.ProfitEach(id, ah)
        local bits = {}
        if pe then bits[#bits + 1] = L["Profit each"] .. " " .. (M.Signed and M.Signed(pe) or coin(pe)) end
        bits[#bits + 1] = L["Sold a day"] .. " " .. string.format("%.1f", perDay)
        bits[#bits + 1] = L["You sold this week"] .. " " .. commas(qw) .. (cw > 0 and (" (" .. coin(cw) .. ")") or "")
        facts:SetText(table.concat(bits, "   |cff3A2E20|||r   "))
        -- chart
        local days = S.Range()
        for i, r in ipairs(S.RANGES) do local b = rb[i]; if b and b.SetBackdropBorderColor then local c = r[1] == days and Th.C.gold or Th.C.border; b:SetBackdropBorderColor(c[1], c[2], c[3], 1) end end
        chart:Set(S.Model(all, days, t))
        local grid, hrs, dys, bst = P.HourOfWeek(id, ah)
        best:SetText(L["Best times:"] .. " " .. (S.LearnText(hrs, dys) or S.BestText(bst) or "-"))
        cHeat.g:Set(grid)
        cHeat.note:SetText(L["Green = the cheapest times of day, gold = the dearest."])
        -- your listings
        local o = P.Listings(id)
        cList.g:Set({ { o.sold, GREEN, L["Sold"], string.format(L["Sold %d"], o.sold) },
            { o.expired, GOLD, L["Came back"], string.format(L["Came back (expired) %d"], o.expired) },
            { o.cancelled, MUTED, L["Taken down"], string.format(L["Taken down (cancelled) %d"], o.cancelled) } })
        cList.note:SetText(o.pct and string.format(L["%d%% sold, best sale %s each"], floor(o.pct * 100 + 0.5), o.best and coin(o.best) or "-") or L["No listings recorded yet (from now on)"])
        -- sales by week
        local wk, bw = P.Weeks(id, 8, t)
        local wv = {}
        for i, w in ipairs(wk) do wv[i] = { w.copper, GOLD, date("%d/%m", w.from), string.format(L["Week of %s: %s from %d sold"], date("%d %b", w.from), coin(w.copper), w.qty) } end
        cWeek.g:Set(wv)
        cWeek.note:SetText(bw and string.format(L["best week: %s from %d sold"], coin(bw.copper), bw.qty) or L["No sales in the last 8 weeks"])
        -- last 90 days
        local dd, sold = S.Days(P.Range(id, ah, t - 90 * DAY), 90, t), P.SoldDays(id, t - 90 * DAY)
        local dv = {}
        for i, x in ipairs(dd) do dv[i] = { x.min or 0, GOLD, nil, date("%a %d %b", x.day * DAY) .. ": " .. (x.min and coin(x.min) or L["no scan"]) .. (sold[x.day] and ("  |cff4CC26A" .. string.format(L["you sold %d"], sold[x.day]) .. "|r") or ""), sold[x.day] and true or nil } end
        c90.g:Set(dv)
        c90.note:SetText(L["Cheapest each day; green marks: days you sold"])
        -- listed at each scan (last 40 points)
        local sv = {}
        for i = max(1, #all - 39), #all do local p = all[i]; sv[#sv + 1] = { p.qty or 0, MUTED, nil, S.When(p) .. ": " .. string.format(L["listed %s"], commas(p.qty or 0)) } end
        cScan.g:Set(sv)
        cScan.note:SetText(last and string.format(L["listed now %s"], commas(last.qty or 0)) or "")
        -- who else sells it. ponytail: AH.lua reads no owner names (the browse scan Forever answers has none); a getAll row has them
        local st = ns.AH and pc(ns.AH.Latest, ah)
        local own = type(st) == "table" and type(st.owners) == "table" and st.owners[id]
        for i, t2 in ipairs(cWho.t) do t2:SetText(type(own) == "table" and own[i] and tostring(own[i]) or "") end
        cWho.note:SetText(own and "" or L["Fills in from your next full scan"])
        -- price by source
        local s14 = P.Stats(id, ah, 14 * DAY, t)
        local tsm = M.TSM and pc(M.TSM, id, ah)
        local vend = num(pc(function() return select(11, ((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo)(id)) end))
        local old, on = 0, 0
        for _, p in ipairs(all) do if p.imported then old, on = old + (p.avg or p.min) * (p.n or 1), on + (p.n or 1) end end
        local src = { { L["Your scans, now"], last and last.min }, { L["Your scans, 14-day avg"], s14 and s14.avg }, { L["Your old scans"], on > 0 and old / on or nil }, { L["TSM market"], tsm and tsm.market },
            { L["TSM historical"], tsm and tsm.historical }, { L["Vendor pays"], vend } }
        local G = ns.GuildPrices; local gl, gv = G and G.Source and pc(G.Source, id, ah, t) -- "Guild (Bo Stone, 12 min ago)"
        if gl then src[#src + 1] = { gl, gv } end
        for i, t2 in ipairs(cSrc.t) do local r = src[i]; t2:SetText(r and r[1] or ""); cSrc.v[i]:SetText(r and (r[2] and coin(r[2]) or "|cff9AA0AD-|r") or "") end
        cSrc.note:SetText("")
        -- how fast
        cFast.t[1]:SetText(o.ttl and string.format(L["About %s from posting to sold"], S.Duration(o.ttl)) or L["Not known yet"])
        cFast.t[2]:SetText(string.format(L["%d sold, %d came back, %d taken down"], o.sold, o.expired, o.cancelled))
        cFast.t[3]:SetText(""); cFast.t[4]:SetText("")
        cFast.note:SetText(L["Timed from when your auction first shows in your list"])
        -- by method (the Ledger's provenance when loaded)
        local LG = ns.Ledger
        local bm = LG and LG.ItemByMethod and pc(LG.ItemByMethod, id, t - 30 * DAY, t)
        local mm = { { "crafted", "Crafted" }, { "flipped", "Flipped" }, { "farmed", "Farmed" }, { "vendored", "Vendored" }, { "other", "Other" } }
        for i, t2 in ipairs(cMeth.t) do
            local k = mm[i]; local v = bm and bm[k[1]]
            t2:SetText(v and v.n > 0 and string.format("%s: %s (%d sold)", L[k[2]], coin(v["in"]), v.n) or "")
        end
        cMeth.note:SetText(bm and "" or L["Needs the Ledger's records (from now on)"])
        -- demand
        local dem, vel = P.Demand(id, ah)
        local dc = dem == "High" and "|cff4CC26A" or dem == "Some" and "|cffF0B938" or "|cff9AA0AD"
        cDem.t[1]:SetText(dc .. L[dem or "Not known yet"] .. "|r")
        cDem.t[2]:SetText(dem and string.format(L["About %.1f a day leave the auction house"], vel) or "")
        cDem.t[3]:SetText(""); cDem.t[4]:SetText("")
        cDem.note:SetText(L["From listed-qty drops between scans and your own sales"])
    end
    -- the search: over the index, the selection follows the hits (the header always shows a listed item)
    function f:Search()
        S.searchCount = S.searchCount + 1
        V.query = f.eb and f.eb:GetText() or V.query or ""
        if not V.index or V.index.ah ~= ahKey() then V.index = S.BuildIndex(ahKey()) end
        V.items = S.Search(V.index, V.query)
        local still = false
        for _, e in ipairs(V.items) do if e.id == V.sel then still = true; break end end
        if not still then V.sel = V.items[1] and V.items[1].id or nil end
        self:Paint()
    end
    S.searchCount = 0
    function f:Refresh() -- a new scan, or the page opened: the index again
        V.index = S.BuildIndex(ahKey())
        layout()
        self:Search()
    end
    -- open the page on one item (the Market detail's "Stats" link)
    function f:Show1(id)
        if f.eb then f.eb:SetText("") end
        V.query = ""; self:Refresh(); V.sel = num(id) or V.sel; self:Paint()
    end
    S.page = f
    return f
end

-- opens the Stats page on an item (the Market detail and the crafts table can call it)
function S.Open(id)
    local U = ns.UI
    if U and U.Open then pc(U.Open, "stats") end
    if S.page and id then S.page:Show1(id) end
end

local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("stats", L["Stats"], function(pane) pg = S.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end
-- names that load while a search is open: one search pass every 1.5 s at most
if _G.CreateFrame then
    local ev, due = _G.CreateFrame("Frame"), false
    for _, e in ipairs({ "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }) do pcall(ev.RegisterEvent, ev, e) end
    ev:SetScript("OnEvent", function()
        local pg = S.page
        if due or not (pg and pg.IsVisible and pg:IsVisible() and pg.eb and (pg.eb:GetText() or "") ~= "") then return end
        due = true
        local T = _G.C_Timer
        if T and T.After then pcall(T.After, 1.5, function() due = false; pcall(pg.Search, pg) end) else due = false end
    end)
end
if ns.On then ns.On("MARKET", function() if S.page and S.page.IsShown and S.page:IsShown() then pcall(S.page.Refresh, S.page) end end) end
