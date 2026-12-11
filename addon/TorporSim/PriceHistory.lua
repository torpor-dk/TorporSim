-- TorporSim: long price history (owner 2026-12-09: "30, 60, 90 days and forever") and your own listing outcomes.
-- Per realm + auction house (key "Alliance" | "Horde" | "Neutral" = Blackwater) and item, in TorporSimDB.ph.ah["Realm-AH"][id]:
--   r = raw points, the last KEEP_DAYS (14) days, one per scan (a scan in the same hour replaces): "at,min,median,qty,mv;" base 36
--   d = daily summaries, kept forever but thinned (P.Rollup): daily for 90 days, then a week, after a year 30 days per point
--       (day = the bucket's first day seen): "day,min,avg,max,close,maxq,n;" base 36 (day = UTC day number; min/avg/max/close of the
--       scans' min buyout that day, maxq = most listed, n = scans). Whole UTC days only: a day is rolled when all of it is older
--       than 14 days, so one day is never half raw and half daily.
-- Strings, not tables: ~24 bytes per item-day in SavedVariables, a table point costs ~5x that.
-- AH.Save calls PH.Record once per scan. The old AH history (st.hist, 30 days) is copied in once per auction house (PH.Migrate).
-- Listing outcomes (TorporSimDB.ph.sales): sold / expired / cancelled, from the mail (invoices, "Auction expired/cancelled" mails)
-- and the system chat lines ("A buyer has been found for your auction of X."); a mail claims the chat line it confirms. Time to
-- sell: from the first sight of the auction in your owned list (OWNED_AUCTIONS_UPDATED). Chat and mail subjects: the client's
-- global strings when present, else English. ponytail: other locales without those globals record nothing from chat.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.PriceHistory = P

local floor, max, min = math.floor, math.max, math.min
local DAY, HOUR = 86400, 3600
P.KEEP_DAYS = 14
P.SALES_MAX = 5000      -- outcome records kept (newest)
P.POSTED_DAYS = 4       -- an owned auction not matched by an outcome in 4 days is dropped
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.time)) or os.time() end
local function date(fmt, t) return (_G.date or os.date)(fmt, t) end

---------------------------------------------------------------- encoding
local DIG = "0123456789abcdefghijklmnopqrstuvwxyz"
local function e36(n)
    n = num(n); if not n then return "" end
    n = floor(n + 0.5); if n <= 0 then return "0" end
    local s = ""
    while n > 0 do local r = n % 36; s = DIG:sub(r + 1, r + 1) .. s; n = floor(n / 36) end
    return s
end
local function d36(s) if s and s ~= "" then return tonumber(s, 36) end end
P.E36, P.D36 = e36, d36

-- an imported point (the owner's old scans from another addon's SavedVariables, tools/import-blackthornes-scans.mjs) ends ",i";
-- a guildmate's point (GuildPrices.lua, source "guild:<name>") ends ",g<name>" (name without , ; |)
local function tag(p) return p.imported and ",i;" or (p.guild and (",g" .. p.guild .. ";")) or ";" end
local function rawStr(p) return e36(p.at) .. "," .. e36(p.min) .. "," .. e36(p.median) .. "," .. e36(p.qty) .. "," .. e36(p.mv) .. tag(p) end
local function rawPt(seg)
    local a, b, c, d, e, i = seg:match("^([^,]*),([^,]*),([^,]*),([^,]*),([^,]*),?(.*)$")
    if a then
        local g = i:match("^g(.+)$")
        return { at = d36(a), min = d36(b), median = d36(c), qty = d36(d), mv = d36(e), imported = i == "i" or nil, guild = g, source = g and ("guild:" .. g) or nil }
    end
end
-- a day ends ",i" when all its scans were imported, ",m" when some were not ours (imported or a guildmate's): TorporSync shares only untagged days
local function dayStr(x) return e36(x.day) .. "," .. e36(x.min) .. "," .. e36(x.avg) .. "," .. e36(x.max) .. "," .. e36(x.close) .. "," .. e36(x.qty) .. "," .. e36(x.n) .. (x.imported and ",i;" or x.mixed and ",m;" or ";") end
local function dayPt(seg)
    local a, b, c, d, e, f, g, i = seg:match("^([^,]*),([^,]*),([^,]*),([^,]*),([^,]*),([^,]*),([^,]*),?([im]?)$")
    if a then
        local day = d36(a)
        return { day = day, at = day * DAY + DAY / 2, min = d36(b), avg = d36(c), max = d36(d), close = d36(e), qty = d36(f), n = d36(g) or 1, daily = true, imported = i == "i" or nil, mixed = i == "m" or nil }
    end
end
local function parse(s, f) local out = {}; for seg in (s or ""):gmatch("[^;]+") do local p = f(seg); if p and p.at then out[#out + 1] = p end end return out end
P.ParseRaw = function(s) return parse(s, rawPt) end
P.ParseDaily = function(s) return parse(s, dayPt) end
-- the last "...;" segment, scanning back from the end: an unanchored ("([^;]*);$") match retries from every position (O(n * seg))
local function tail(s)
    if not s or s:byte(-1) ~= 59 then return nil end
    local i = #s - 1
    while i > 0 and s:byte(i) ~= 59 do i = i - 1 end
    return s:sub(i + 1, -2)
end

---------------------------------------------------------------- store
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.ph) ~= "table" then d.ph = {} end
    local p = d.ph
    for _, k in ipairs({ "ah", "mig", "sales", "posted", "mail" }) do if type(p[k]) ~= "table" then p[k] = {} end end
    return p
end
P.DB = db
local function realm() return pc(_G.GetRealmName) or "?" end
-- the AH key: given, else the AH open now / the player's faction (AH.Latest), else the player's faction
local function ahKey(ah)
    if ah then return ah end
    local A = ns.AH
    local st = A and A.Latest and pc(A.Latest)
    return st and (st.ah or st.faction) or (A and A.Mine and pc(A.Mine)) or "?"
end
local function book(ah) local p, k = db(), realm() .. "-" .. ahKey(ah); if type(p.ah[k]) ~= "table" then p.ah[k] = {} end return p.ah[k], k end

P.THIN_WEEK, P.THIN_MONTH = 90, 365
-- -> the day's bucket: the day itself, "w"..week or "m"..30 days, and the last day the bucket covers
local function bucket(day, today)
    local age = today - day
    if age > P.THIN_MONTH then return "m" .. floor(day / 30), floor(day / 30) * 30 + 29 end
    if age > P.THIN_WEEK then return "w" .. floor(day / 7), floor(day / 7) * 7 + 6 end
    return day, day
end
-- b into a: min/max kept, avg weighted by scans, close and qty as one day
local function mergeDay(a, b)
    a.avg = (a.avg * a.n + b.avg * b.n) / (a.n + b.n)
    a.min, a.max, a.close, a.qty, a.n = min(a.min, b.min), max(a.max, b.max), b.close, max(a.qty or 0, b.qty or 0), a.n + b.n
    a.mixed = a.mixed or b.mixed or (not a.imported ~= not b.imported) or nil -- imported + own: not wholly ours, never shared as ours
    a.imported = a.imported and b.imported or nil
end
-- rolls every whole UTC day older than KEEP_DAYS from rec.r into rec.d. Nothing is dropped: each raw point lands in exactly one day.
function P.Rollup(rec, t)
    local cutDay = floor(((t or now()) - P.KEEP_DAYS * DAY) / DAY) -- days < cutDay are wholly older than the cut
    local first = rec.r and rec.r:match("^([^,;]*),")
    if not first or floor((d36(first) or 0) / DAY) >= cutDay then return false end
    local keep, days = {}, {}
    for _, p in ipairs(P.ParseRaw(rec.r)) do
        local day = floor(p.at / DAY)
        if day < cutDay then
            local x = days[#days]
            if not x or x.day ~= day then x = { day = day, sum = 0, n = 0, qty = 0, imported = true }; days[#days + 1] = x end
            x.imported = x.imported and p.imported or nil -- a day is "imported" only when all its scans are
            x.mixed = x.mixed or p.imported or p.guild or nil -- and not wholly ours when any is not
            local m = p.min or 0
            x.min, x.max = x.min and min(x.min, m) or m, x.max and max(x.max, m) or m
            x.sum, x.n, x.close, x.qty = x.sum + m, x.n + 1, m, max(x.qty, p.qty or 0)
        else keep[#keep + 1] = rawStr(p) end
    end
    local d = P.ParseDaily(rec.d)
    for _, x in ipairs(days) do x.avg = x.sum / x.n; d[#d + 1] = x end
    -- forever, thinned (release review 4.19): daily for THIN_WEEK days, then one point per week (day // 7), older than THIN_MONTH
    -- one per 30 days (day // 30). A bucket keeps its first day; a point that ages into the next tier joins the bucket of its day.
    local today, out = floor((t or now()) / DAY), {}
    local last
    for _, x in ipairs(d) do
        x.key = bucket(x.day, today)
        if last and last.key == x.key then mergeDay(last, x) -- same bucket (or the same day again: a clock step back)
        else last = x; out[#out + 1] = x end
    end
    for i, x in ipairs(out) do out[i] = dayStr(x) end
    rec.d = table.concat(out)
    rec.r = table.concat(keep)
    if rec.r == "" then rec.r = nil end
    return true
end

local function add(rec, p)
    local last = tail(rec.r)
    local lp = last and rawPt(last)
    if lp and floor(lp.at / HOUR) == floor(p.at / HOUR) then rec.r = rec.r:sub(1, #rec.r - #last - 1) .. rawStr(p)
    else rec.r = (rec.r or "") .. rawStr(p) end
end

-- copies the AH's old history (st.hist[id] = {{at, min, median, qty, mv}}) in once per auction house; older than 14 days -> daily
function P.Migrate(st, t)
    if type(st) ~= "table" then return false end
    local ah = st.ah or st.faction
    if not ah then return false end
    local p = db()
    local key = (st.realm or realm()) .. "-" .. ah
    if p.mig[key] then return false end
    p.mig[key] = true
    if type(p.ah[key]) ~= "table" then p.ah[key] = {} end
    local b = p.ah[key]
    for id, h in pairs(type(st.hist) == "table" and st.hist or {}) do
        id = num(id)
        if id and type(h) == "table" then
            local pts = {}
            for _, x in ipairs(h) do if type(x) == "table" and num(x[1]) then pts[#pts + 1] = { at = num(x[1]), min = num(x[2]), median = num(x[3]), qty = num(x[4]), mv = num(x[5]) } end end
            table.sort(pts, function(a, c) return a.at < c.at end)
            if #pts > 0 then
                local rec = b[id] or {}
                b[id] = rec
                for _, x in ipairs(pts) do add(rec, x) end
                P.Rollup(rec, t)
            end
        end
    end
    return true
end

-- one scan: items = {[id] = {min, median, qty, mv}} as AH.Save keeps them; st = the AH's scan list (realm, ah)
function P.Record(st, items, at)
    if type(st) ~= "table" or type(items) ~= "table" then return end
    at = num(at) or now()
    P.Migrate(st, at)
    P.MergeImported(nil, at)
    local b = book(st.ah or st.faction)
    for id, it in pairs(items) do
        id = num(id)
        if id and type(it) == "table" and num(it.min) then
            local rec = b[id] or {}
            b[id] = rec
            add(rec, { at = at, min = it.min, median = it.median, qty = it.qty, mv = it.mv })
            P.Rollup(rec, at)
        end
    end
end

-- TorporSimImported (Imported.lua, written by tools/import-blackthornes-scans.mjs; personal, never shipped) = {v, at, source,
-- ah = {[ahKey] = {[id] = {r, d}}}}: merged into this realm's books once per import (v + at). Ours wins: an imported raw point is
-- added only when we have none in that hour, an imported day only when we have no point that UTC day. Then the global is freed.
function P.MergeImported(imp, t)
    imp = imp or _G.TorporSimImported
    if type(imp) ~= "table" or type(imp.ah) ~= "table" then return false end
    local p = db()
    local tag = tostring(imp.v) .. ":" .. tostring(imp.at)
    if p.imported == tag then _G.TorporSimImported = nil; return false end
    t = t or now()
    local n = 0
    local all = type(_G.TorporSimDB.ah) == "table" and _G.TorporSimDB.ah or {}
    for _, st in pairs(all) do if type(st) == "table" and st.realm == realm() then P.Migrate(st, t) end end -- ours first, in time order
    for ah, items in pairs(imp.ah) do
        local b = book(ah)
        for id, x in pairs(type(items) == "table" and items or {}) do
            id = num(id)
            if id and type(x) == "table" then
                local r = b[id] or {}
                local hours, days = {}, {}
                local ours = P.ParseRaw(r.r)
                for _, q in ipairs(ours) do hours[floor(q.at / HOUR)] = true; days[floor(q.at / DAY)] = true end
                local od = P.ParseDaily(r.d)
                for _, q in ipairs(od) do days[q.day] = true end
                local raw = {}
                for _, q in ipairs(ours) do raw[#raw + 1] = q end
                for _, q in ipairs(P.ParseRaw(x.r)) do
                    if not hours[floor(q.at / HOUR)] then q.imported = true; raw[#raw + 1] = q; hours[floor(q.at / HOUR)] = true; n = n + 1 end
                end
                table.sort(raw, function(a, c) return a.at < c.at end)
                local dd = {}
                for _, q in ipairs(od) do dd[#dd + 1] = q end
                for _, q in ipairs(P.ParseDaily(x.d)) do if not days[q.day] then q.imported = true; dd[#dd + 1] = q; n = n + q.n end end
                table.sort(dd, function(a, c) return a.day < c.day end)
                local rs, ds = {}, {}
                for i, q in ipairs(raw) do rs[i] = rawStr(q) end
                for i, q in ipairs(dd) do ds[i] = dayStr(q) end
                r.r, r.d = #rs > 0 and table.concat(rs) or nil, #ds > 0 and table.concat(ds) or nil
                b[id] = (r.r or r.d) and r or nil
                if b[id] then P.Rollup(r, t) end
            end
        end
    end
    p.imported = tag
    _G.TorporSimImported = nil
    return true, n
end

-- a guildmate's scan (GuildPrices.lua): list = {{id, min, mv, qty}}, at = their scan time, who = their name. Per item and hour: our
-- own (or imported) point wins, a guild point is replaced only by a newer one; never overwrites with older data. -> points added
-- An id not in the book yet is taken only when the client knows the item, and at most GUILD_NEW_DAY such ids per sender per UTC
-- day and GUILD_NEW_MAX per AH book, ever (release review 4.19: a guildmate must not grow TorporSimDB without bound); the rest drop silently.
P.GUILD_NEW_DAY, P.GUILD_NEW_MAX = 500, 20000
function P.MergeGuild(ah, list, at, who, t)
    at, who = num(at), tostring(who or ""):gsub("[,;|]", "")
    if not at or who == "" or type(list) ~= "table" then return 0 end
    local b, bk = book(ah)
    local n, h = 0, floor(at / HOUR)
    local p, day = db(), floor((t or now()) / DAY)
    if type(p.gnew) ~= "table" or p.gnew.day ~= day or type(p.gnew.by) ~= "table" then p.gnew = { day = day, by = {} } end
    local by = p.gnew.by
    if type(p.gtotal) ~= "table" then p.gtotal = { [bk] = num(p.gtotal) } end -- per AH book (realm-faction): one filling up never stops another; an old single count stays with this book
    local gt = p.gtotal
    local C = ns.Compat
    for _, x in ipairs(list) do
        local id = num(x[1])
        if id and not b[id] then
            if (C and C.ItemKnown and C.ItemKnown(id) == false) or (num(gt[bk]) or 0) >= P.GUILD_NEW_MAX or (by[who] or 0) >= P.GUILD_NEW_DAY then id = nil
            else gt[bk], by[who] = (num(gt[bk]) or 0) + 1, (by[who] or 0) + 1 end
        end
        if id then
            local pt = { at = at, min = x[2], median = x[3], qty = x[4], mv = x[3], guild = who } -- no median on the wire: mv stands in
            local r = b[id] or {}
            local last = tail(r.r)
            local lp = last and rawPt(last)
            if not lp or floor(lp.at / HOUR) < h then r.r = (r.r or "") .. rawStr(pt); n = n + 1 -- the usual case: newer than all we have
            else
                local pts, hit = P.ParseRaw(r.r), nil
                for i, q in ipairs(pts) do if floor(q.at / HOUR) == h then hit = i end end
                local q = hit and pts[hit]
                if not q or (q.guild and q.at < at) then
                    if hit then pts[hit] = pt else pts[#pts + 1] = pt end
                    table.sort(pts, function(a, c) return a.at < c.at end)
                    local out = {}
                    for i, p in ipairs(pts) do out[i] = rawStr(p) end
                    r.r = table.concat(out); n = n + 1
                end
            end
            b[id] = r
            P.Rollup(r, t)
        end
    end
    return n
end

local function rec(id, ah)
    local A = ns.AH
    local st = A and A.Latest and pc(A.Latest, ah)
    if st then P.Migrate(st) end
    P.MergeImported()
    local b = book(ah or (st and (st.ah or st.faction)))
    return b[num(id) or 0]
end

---------------------------------------------------------------- read API
-- PH.Last(itemID, ah) -> the newest point, reading only the tail of the strings (list rows: no full parse)
function P.Last(id, ah)
    local b = book(ah)
    local r = b[num(id) or 0]
    if not r then return nil end
    local seg = tail(r.r)
    if seg then return rawPt(seg) end
    seg = tail(r.d)
    return seg and dayPt(seg) or nil
end
-- PH.Range(itemID, ah, fromTime) -> points oldest first. Daily (older than 14 days): {at = noon UTC, min, avg, max, close, qty =
-- most listed, n = scans, daily = true}; raw: {at, min, median, qty, mv}. Every point has at, min, qty. ah nil: the AH open now /
-- the player's; fromTime nil: everything.
-- Beneath our own points: the guild's master history (source "guild", daily; older per week or 30 days) where we have no point of our own.
function P.Range(id, ah, from)
    local r = rec(id, ah)
    from = num(from) or 0
    local out, have = {}, {}
    if r then
        local today = floor(now() / DAY)
        for _, p in ipairs(P.ParseDaily(r.d)) do -- a thinned point (a week, 30 days) covers its bucket
            for d = p.day, select(2, bucket(p.day, today)) do have[d] = true end
            if (p.day + 1) * DAY > from then out[#out + 1] = p end
        end
        for _, p in ipairs(P.ParseRaw(r.r)) do have[floor(p.at / DAY)] = true; if p.at >= from then out[#out + 1] = p end end
    end
    local n, ms, today = #out, P.Master(id, ah), floor(now() / DAY)
    for i, p in ipairs(ms) do -- older than 15 days a guild point covers up to the next one (it is a week or 30 days); newer ones are one day
        local stop = (p.day < today - 15 and ms[i + 1]) and ms[i + 1].day or p.day + 1
        local own = false
        for d = p.day, stop - 1 do if have[d] then own = true; break end end
        if not own and stop * DAY > from then out[#out + 1] = p end
    end
    if #out > n then table.sort(out, function(a, c) return a.at < c.at end) end
    return out
end

-- PH.Master(itemID, ah) -> the guild's master days of the item, oldest first, each {daily = true, source = "guild", n = scans}.
-- TorporSync writes them into TorporSim_Guild/PriceMaster.lua: TorporSimPriceMaster = { v, at, realm (the guild's realm type), ah =
-- { [AH key] = { [itemID] = daily string, the format of rec.d } }: the median per day across the members who share prices (aggro-guild
-- server/guild-prices.js). Another realm type's master is ignored.
function P.Master(id, ah)
    local m = _G.TorporSimPriceMaster
    if m == nil and ns.GD and ns.GD.Data then pc(ns.GD.Data); m = _G.TorporSimPriceMaster end -- the file loads with TorporSim_Guild (LoadOnDemand)
    local a = type(m) == "table" and type(m.ah) == "table" and m.ah[ahKey(ah)]
    local s = type(a) == "table" and a[num(id) or 0]
    if type(s) ~= "string" then return {} end
    local mine = ns.RealmType and ns.RealmType(realm())
    if mine and type(m.realm) == "string" and m.realm ~= "" and m.realm ~= mine then return {} end
    local out = P.ParseDaily(s)
    for _, p in ipairs(out) do p.source = "guild" end
    return out
end

-- PH.Stats(itemID, ah, window) -> {avg, min, max, n (scans), last (newest point), low (the cheapest point), first} | nil.
-- window: seconds back from now (nil = all). Prices are the scans' min buyout; daily points weigh by their scans.
function P.Stats(id, ah, window, t)
    local pts = P.Range(id, ah, window and ((t or now()) - window) or nil)
    if #pts == 0 then return nil end
    local s = { n = 0, sum = 0, first = pts[1], last = pts[#pts] }
    for _, p in ipairs(pts) do
        local lo, hi, avg, n = p.min, p.max or p.min, p.avg or p.min, p.n or 1
        if lo then
            if not s.min or lo < s.min then s.min, s.low = lo, p end
            if not s.max or hi > s.max then s.max = hi end
            s.sum, s.n = s.sum + avg * n, s.n + n
        end
    end
    if s.n == 0 then return nil end
    s.avg = s.sum / s.n
    return s
end

-- PH.HourOfWeek(itemID, ah) -> grid, hours, days, best. grid[wday 1 = Sunday .. 7][hour 0..23] = {rel, price, n}: rel = the
-- price against that day's mean (below 1 = cheaper than usual that day), local time, from the raw scans (14 days). hours /
-- days: distinct hours of the day / weekdays seen ("learning" until 8 hours and 5 days). best = {wday, hour} of the lowest rel.
P.LEARN_HOURS, P.LEARN_DAYS = 8, 5
function P.HourOfWeek(id, ah, pts)
    pts = pts or P.Range(id, ah, now() - P.KEEP_DAYS * DAY)
    local daySum, grid, hs, ds = {}, {}, {}, {}
    local rows = {}
    for _, p in ipairs(pts) do
        if not p.daily and p.min then
            local t = date("*t", p.at)
            local dk = t.year * 400 + t.yday
            daySum[dk] = daySum[dk] or { 0, 0 }
            daySum[dk][1], daySum[dk][2] = daySum[dk][1] + p.min, daySum[dk][2] + 1
            rows[#rows + 1] = { t.wday, t.hour, dk, p.min }
        end
    end
    for w = 1, 7 do grid[w] = {} end
    local nh, nd, best = 0, 0, nil
    for _, r in ipairs(rows) do
        local mean = daySum[r[3]][1] / daySum[r[3]][2]
        local c = grid[r[1]][r[2]] or { relSum = 0, priceSum = 0, n = 0 }
        grid[r[1]][r[2]] = c
        c.relSum, c.priceSum, c.n = c.relSum + (mean > 0 and r[4] / mean or 1), c.priceSum + r[4], c.n + 1
        if not hs[r[2]] then hs[r[2]] = true; nh = nh + 1 end
        if not ds[r[1]] then ds[r[1]] = true; nd = nd + 1 end
    end
    for w = 1, 7 do for h, c in pairs(grid[w]) do
        c.rel, c.price = c.relSum / c.n, c.priceSum / c.n
        if not best or c.rel < best.rel then best = { wday = w, hour = h, rel = c.rel } end
    end end
    return grid, nh, nd, best
end
function P.Learning(hours, days) return hours < P.LEARN_HOURS or days < P.LEARN_DAYS end

---------------------------------------------------------------- listing outcomes
-- record: {k = "sold" | "expired" | "cancelled", id, name, q (count), u (unit copper, sold only), at, src = "chat" | "mail",
-- ttl (seconds from posting to the outcome, when the posting was seen), c = "Name-Realm"}
local function char() local n, r = pc(_G.UnitFullName, "player"); return (n or pc(_G.UnitName, "player") or "?") .. "-" .. (r or realm()) end
local function sameItem(a, id, name) return (id and a.id == id) or (name and a.name == name) end
-- the oldest posting of the item is the one that ended (FIFO)
local function takePosted(p, id, name)
    local bk, b
    for k, x in pairs(p.posted) do
        if type(x) == "table" and sameItem(x, id, name) and (not b or x.at < b.at) then bk, b = k, x end
    end
    if bk then p.posted[bk] = nil end
    return b
end
function P.Outcome(r)
    if type(r) ~= "table" or not (r.k == "sold" or r.k == "expired" or r.k == "cancelled") then return nil end
    local p = db()
    r.id, r.q, r.u, r.at = num(r.id), num(r.q), num(r.u), num(r.at) or now()
    r.c = r.c or char()
    if r.src == "mail" then -- a mail confirms a chat line of the last 3 days: fill it in, no second record
        for i = #p.sales, 1, -1 do
            local x = p.sales[i]
            if x.src == "chat" and x.k == r.k and not x.claimed and sameItem(x, r.id, r.name) and r.at - x.at < 3 * DAY and x.at - r.at < 2 * HOUR then
                x.claimed, x.id, x.q, x.u = true, x.id or r.id, r.q or x.q, r.u or x.u
                x.name, x.money = x.name or r.name, r.money or x.money
                P.Provenance(x)
                return x
            end
        end
    end
    local post = takePosted(p, r.id, r.name)
    if post then
        r.id = r.id or post.id
        r.q = r.q or post.q
        r.ttl = max(0, r.at - post.at)
    end
    P.Provenance(r)
    p.sales[#p.sales + 1] = r
    while #p.sales > P.SALES_MAX do table.remove(p.sales, 1) end
    return r
end
-- a sale takes its units from the item's provenance (Ledger: looted / bought / crafted, FIFO) once its id and count are known
function P.Provenance(r)
    local G = ns.Ledger
    if r.k ~= "sold" or r.m or not (r.id and r.q) or not (G and G.Take) then return end
    local tk = G.Take(r.id, r.q)
    r.m, r.cost, r.prof = tk.m, tk.cost, tk.prof
end

-- owned auctions as GetOwnedAuctions lists them: {auctionID, itemKey = {itemID}, quantity, buyoutAmount | bidAmount, status}
-- (status 1 = sold). The first sight of an auction is its posting time.
function P.SeeOwned(list, t)
    t = t or now()
    local p = db()
    for _, a in ipairs(type(list) == "table" and list or {}) do
        local aid = type(a) == "table" and num(a.auctionID)
        if aid and not p.posted[aid] and (num(a.status) or 0) == 0 then
            local id = type(a.itemKey) == "table" and num(a.itemKey.itemID)
            local q = num(a.quantity) or 1
            local info = id and pc(_G.GetItemInfo, id)
            p.posted[aid] = { id = id, q = q, at = t, name = info }
        end
    end
    for k, x in pairs(p.posted) do if type(x) ~= "table" or t - (num(x.at) or 0) > P.POSTED_DAYS * DAY then p.posted[k] = nil end end
end

-- outcome records of one item (nil = all) since `from`
function P.Sales(id, from)
    local out = {}
    for _, x in ipairs(db().sales) do if (not id or x.id == id) and (x.at or 0) >= (from or 0) then out[#out + 1] = x end end
    return out
end

-- PH.Listings(itemID, from) -> {sold, expired, cancelled, pct (sold of all ended, nil with none), best (unit), ttl (avg s), qty}
function P.Listings(id, from)
    local o = { sold = 0, expired = 0, cancelled = 0, qty = 0 }
    local tn, ts = 0, 0
    for _, x in ipairs(P.Sales(id, from)) do
        o[x.k] = o[x.k] + 1
        if x.k == "sold" then
            o.qty = o.qty + (x.q or 1)
            if x.u and (not o.best or x.u > o.best) then o.best = x.u end
            if x.ttl then tn, ts = tn + 1, ts + x.ttl end
        end
    end
    local all = o.sold + o.expired + o.cancelled
    o.pct = all > 0 and o.sold / all or nil
    o.ttl = tn > 0 and ts / tn or nil
    return o
end

-- PH.Weeks(itemID, n, t) -> n weeks oldest first {from, qty, copper}, best (the week with the most copper)
function P.Weeks(id, n, t)
    n, t = n or 8, t or now()
    local w0 = floor(t / (7 * DAY)) - n + 1
    local out = {}
    for i = 1, n do out[i] = { from = (w0 + i - 1) * 7 * DAY, qty = 0, copper = 0 } end
    for _, x in ipairs(P.Sales(id, w0 * 7 * DAY)) do
        if x.k == "sold" then
            local w = out[floor(x.at / (7 * DAY)) - w0 + 1]
            if w then w.qty, w.copper = w.qty + (x.q or 1), w.copper + (x.u or 0) * (x.q or 1) end
        end
    end
    local best
    for _, w in ipairs(out) do if w.copper > 0 and (not best or w.copper > best.copper) then best = w end end
    return out, best
end

-- {[UTC day] = qty sold}
function P.SoldDays(id, from)
    local d = {}
    for _, x in ipairs(P.Sales(id, from)) do if x.k == "sold" then local k = floor(x.at / DAY); d[k] = (d[k] or 0) + (x.q or 1) end end
    return d
end

-- PH.Demand(itemID, ah) -> "High" | "Some" | "Low" | nil (no data), per-day velocity. Velocity: listed-qty drops between the
-- scans of the last 7 days per day, plus your own sales of the last 14 days per day; rated against the average listed.
-- ponytail: a drop also counts cancels and expiries; tune the 0.25 / 0.05 turnover marks if the rating feels off
function P.Demand(id, ah, t, pts)
    t = t or now()
    pts = pts or P.Range(id, ah, t - 7 * DAY)
    local drops, qsum, qn, prev = 0, 0, 0, nil
    for _, p in ipairs(pts) do
        if not p.daily and p.qty then
            if prev then drops = drops + max(0, prev.qty - p.qty) end
            qsum, qn, prev = qsum + p.qty, qn + 1, p
        end
    end
    local own = 0
    for _, x in ipairs(P.Sales(id, t - 14 * DAY)) do if x.k == "sold" then own = own + (x.q or 1) end end
    if qn < 2 and own == 0 then return nil, 0 end
    local span = qn >= 2 and max(1, (prev.at - pts[1].at) / DAY) or 7
    local vel = drops / span + own / 14
    local turn = vel / max(1, qn > 0 and qsum / qn or 1)
    if turn >= 0.25 or own / 14 >= 1 then return "High", vel end
    if turn >= 0.05 or own > 0 then return "Some", vel end
    return "Low", vel
end

---------------------------------------------------------------- the client: chat lines, mail, owned auctions
local function pat(fmt, fallback)
    fmt = type(fmt) == "string" and fmt or fallback
    return "^" .. fmt:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
end
function P.Chat(msg, t)
    if type(msg) ~= "string" then return end
    local name = msg:match(pat(_G.ERR_AUCTION_SOLD_S, "A buyer has been found for your auction of %s."))
    local k = name and "sold"
    if not name then name = msg:match(pat(_G.ERR_AUCTION_EXPIRED_S, "Your auction of %s has expired.")); k = name and "expired" end
    if not k then return end
    local _, link = pc(_G.GetItemInfo, name)
    local id = link and num(link:match("item:(%d+)"))
    return P.Outcome({ k = k, id = id, name = name, at = t, src = "chat" })
end

-- reads the inbox once (MAIL_INBOX_UPDATE): every AH mail is recorded once, keyed by its subject, money and expiry (10 min steps)
local function mailSeen(p, key, exp, t)
    local b = floor(exp / 600)
    for d = -1, 1 do if p.mail[key .. "@" .. (b + d)] then return true end end
    p.mail[key .. "@" .. b] = exp
    for k, e in pairs(p.mail) do if (num(e) or 0) < t then p.mail[k] = nil end end
    return false
end
P.MAIL_DAYS = 30 -- AH mails last 30 days: sent = expiry - 30 days
function P.ReadMail(t)
    t = t or now()
    local p = db()
    local n = num(pc(_G.GetInboxNumItems)) or 0
    local exP = pat(_G.AUCTION_EXPIRED_MAIL_SUBJECT, "Auction expired: %s")
    local caP = pat(_G.AUCTION_REMOVED_MAIL_SUBJECT, "Auction cancelled: %s")
    local out = {}
    for i = 1, n do
        local _, _, sender, subject, money, _, daysLeft = pc(_G.GetInboxHeaderInfo, i)
        if type(subject) == "string" and num(daysLeft) then
            local exp = t + daysLeft * DAY
            local sent = exp - P.MAIL_DAYS * DAY
            local kind, name, extra = nil, nil, {}
            local inv, iname, _, bid, buyout, _, _, _, _, count = pc(_G.GetInboxInvoiceInfo, i)
            if inv == "seller" then
                kind, name = "sold", iname
                local price = (num(bid) or 0) > 0 and num(bid) or num(buyout) or 0
                count = num(count) or 1
                extra.q, extra.u = count, floor(price / count + 0.5)
            elseif inv == "buyer" then
                kind, name = "bought", iname
                extra.q = num(count) or 1
                extra.paid = (num(bid) or 0) > 0 and num(bid) or num(buyout) or 0
            else
                name = subject:match(exP); kind = name and "expired"
                if not name then name = subject:match(caP); kind = name and "cancelled" end
            end
            if kind and not mailSeen(p, subject .. "|" .. tostring(money or 0), exp, t) then
                local _, iid, _, icount = pc(_G.GetInboxItem, i, 1)
                local id = num(iid)
                if not id and name then local _, link = pc(_G.GetItemInfo, name); id = link and num(link:match("item:(%d+)")) end
                local r = { k = kind, id = id, name = name, at = sent, src = "mail", q = extra.q or num(icount), u = extra.u, paid = extra.paid, money = num(money), sender = sender }
                if kind == "bought" then
                    out[#out + 1] = r
                    if ns.Ledger and ns.Ledger.Bought then pcall(ns.Ledger.Bought, r) end
                else out[#out + 1] = P.Outcome(r) end
            end
        end
    end
    return out
end

function P.OnEvent(e, a1)
    if e == "PLAYER_LOGIN" then P.MergeImported()
    elseif e == "CHAT_MSG_SYSTEM" then P.Chat(a1)
    elseif e == "MAIL_INBOX_UPDATE" then
        local out = P.ReadMail()
        if ns.Ledger and ns.Ledger.OnMailRecords then pcall(ns.Ledger.OnMailRecords, out) end
    elseif e == "OWNED_AUCTIONS_UPDATED" then
        local C = _G.C_AuctionHouse
        P.SeeOwned(C and pc(C.GetOwnedAuctions))
    end
end

if type(_G.CreateFrame) == "function" then
    local f = _G.CreateFrame("Frame")
    if f and f.RegisterEvent then
        for _, e in ipairs({ "CHAT_MSG_SYSTEM", "MAIL_INBOX_UPDATE", "OWNED_AUCTIONS_UPDATED", "PLAYER_LOGIN" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a1) pcall(P.OnEvent, e, a1) end)
    end
end
