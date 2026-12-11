-- PriceHistory: 14 days raw, older whole days rolled into daily summaries (nothing lost at the boundary), Range across both,
-- Stats, the hour-of-week heatmap, the demand rating, listing outcomes (chat + mail, deduped), migration of AH.lua's old history.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY, H = 86400, 3600
local NOW = 1765000000 - 1765000000 % DAY + 10 * H -- 10:00 UTC

local function setup(t)
    Mock.reset()
    _G.time = function() return t or NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    return Mock.load("Json", "AH", "PriceHistory")
end
local function it(m, q) return { min = m, median = m + 5, qty = q, mv = m + 2 } end

function T.test_encoding_round_trip()
    local ns = setup()
    local P = ns.PriceHistory
    for _, n in ipairs({ 0, 1, 35, 36, 188, 18781, 1765000000 }) do assert(P.D36(P.E36(n)) == n, n) end
    assert(P.E36(nil) == "" and P.D36("") == nil)
end

function T.test_rollup_keeps_every_point_once_at_the_boundary()
    local ns = setup()
    local P = ns.PriceHistory
    local st = ns.AH.Store("Alliance")
    st.hist = {} -- nothing to migrate
    -- 20 days, 3 scans a day at 01:00, 12:00, 23:00 UTC; price = day*10 + scan
    local t0 = NOW - 20 * DAY
    local d0 = math.floor(t0 / DAY)
    local total = 0
    for d = 0, 20 do
        for s, hr in ipairs({ 1, 12, 23 }) do
            local at = (d0 + d) * DAY + hr * H
            if at <= NOW then P.Record(st, { [7] = it(d * 10 + s, 100 + s) }, at); total = total + 1 end
        end
    end
    local rec = P.DB().ah["Realm-Alliance"][7]
    local raw, daily = P.ParseRaw(rec.r), P.ParseDaily(rec.d)
    local n = #raw
    for _, x in ipairs(daily) do n = n + x.n end
    assert(n == total, "every scan once: " .. n .. " of " .. total)
    local cutDay = math.floor((NOW - 14 * DAY) / DAY)
    for _, x in ipairs(daily) do assert(x.day < cutDay, "only whole days older than 14 d are daily") end
    for _, p in ipairs(raw) do assert(math.floor(p.at / DAY) >= cutDay, "raw: the last 14 days") end
    local first = daily[1] -- day 0: 1, 2, 3
    assert(first.day == d0 and first.min == 1 and first.max == 3 and first.close == 3 and first.qty == 103 and first.n == 3, P.E36(first.min))
    assert(math.abs(first.avg - 2) < 1, "avg of the mins (rounded in base 36)")
    -- same hour twice: the newer replaces
    P.Record(st, { [7] = it(999, 1) }, NOW + 60)
    P.Record(st, { [7] = it(998, 1) }, NOW + 120)
    raw = P.ParseRaw(rec.r)
    assert(raw[#raw].min == 998 and raw[#raw - 1].min ~= 999)
end

function T.test_range_spans_daily_and_raw_and_stats()
    local ns = setup()
    local P = ns.PriceHistory
    local st = ns.AH.Store("Alliance")
    for d = 30, 0, -1 do P.Record(st, { [5] = it(100 + d, 10) }, NOW - d * DAY) end
    local all = P.Range(5, "Alliance")
    assert(#all == 31, #all)
    for i = 2, #all do assert(all[i].at > all[i - 1].at, "oldest first") end
    assert(all[1].daily and not all[#all].daily, "daily then raw")
    local r60 = P.Range(5, "Alliance", NOW - 20 * DAY)
    assert(#r60 == 21, "from 20 days back: " .. #r60)
    local s = P.Stats(5, "Alliance", nil, NOW)
    assert(s.min == 100 and s.max == 130 and s.n == 31 and s.low.min == 100, s.min)
    assert(math.abs(s.avg - 115) < 0.01, s.avg)
    local s7 = P.Stats(5, "Alliance", 7 * DAY, NOW)
    assert(s7.max == 107 and s7.n == 8)
    assert(#P.Range(5, "Neutral") == 0 and P.Stats(5, "Neutral") == nil, "the other AH is separate")
end

function T.test_hour_of_week_buckets_and_learning()
    local ns = setup()
    local P = ns.PriceHistory
    local pts = {}
    -- local-time days: cheap at 03:00, dear at 21:00
    for d = 1, 6 do
        local base = os.time({ year = 2026, month = 11, day = 1 + d, hour = 0 })
        pts[#pts + 1] = { at = base + 3 * H, min = 80, qty = 1 }
        pts[#pts + 1] = { at = base + 12 * H, min = 100, qty = 1 }
        pts[#pts + 1] = { at = base + 21 * H, min = 120, qty = 1 }
    end
    local grid, hours, days, best = P.HourOfWeek(nil, nil, pts)
    assert(hours == 3 and days == 6 and P.Learning(hours, days), "3 of 8 hours: still learning")
    local wd = os.date("*t", pts[1].at).wday
    assert(math.abs(grid[wd][3].rel - 0.8) < 1e-9 and math.abs(grid[wd][21].rel - 1.2) < 1e-9 and grid[wd][3].n == 1)
    assert(best.hour == 3, "cheapest hour")
    assert(not P.Learning(8, 5))
end

function T.test_demand_rating()
    local ns = setup()
    local P = ns.PriceHistory
    local function pts(qs) local o = {} for i, q in ipairs(qs) do o[i] = { at = NOW - (#qs - i) * DAY, min = 1, qty = q } end return o end
    assert(P.Demand(1, nil, NOW, pts({ 100, 60, 100, 50 })) == "High", "90 sold of ~78 over 3 days")
    assert(P.Demand(1, nil, NOW, pts({ 100, 80, 100, 80, 100 })) == "Some")
    assert(P.Demand(1, nil, NOW, pts({ 100, 100, 101, 100, 100 })) == "Low")
    assert(P.Demand(1, nil, NOW, pts({ 100 })) == nil, "one scan: unknown")
    P.Outcome({ k = "sold", id = 1, q = 1, at = NOW - DAY })
    assert(P.Demand(1, nil, NOW, pts({ 100 })) == "Some", "own sale")
end

function T.test_listing_outcomes_chat_then_mail_counted_once()
    local ns = setup()
    local P = ns.PriceHistory
    _G.GetItemInfo = function(x) if x == "Linen Cloth" or x == 2589 then return "Linen Cloth", "|Hitem:2589:0|h" end end
    P.SeeOwned({ { auctionID = 11, itemKey = { itemID = 2589 }, quantity = 20, status = 0 } }, NOW - 5 * H)
    P.Chat("A buyer has been found for your auction of Linen Cloth.", NOW - 2 * H)
    P.Chat("Your auction of Linen Cloth has expired.", NOW - H)
    -- the mailbox: the invoice confirms the chat sale; the expired mail the chat expiry; a cancelled mail is new
    local mails = {
        { "Auction House", "Auction successful: Linen Cloth", 1900, 29.9, { "seller", "Linen Cloth", "Bob", 2000, 2000, 0, 0, 0, nil, 20 } },
        { "Auction House", "Auction expired: Linen Cloth", 0, 29.95, nil, { "Linen Cloth", 2589, "", 20 } },
        { "Auction House", "Auction cancelled: Linen Cloth", 0, 29.99, nil, { "Linen Cloth", 2589, "", 5 } },
        { "Bob", "hi", 100, 3, nil },
    }
    _G.GetInboxNumItems = function() return #mails end
    _G.GetInboxHeaderInfo = function(i) local m = mails[i]; return nil, nil, m[1], m[2], m[3], 0, m[4] end
    _G.GetInboxInvoiceInfo = function(i) local v = mails[i][5]; if v then return unpack(v) end end
    _G.GetInboxItem = function(i) local v = mails[i][6]; if v then return unpack(v) end end
    P.ReadMail(NOW)
    P.ReadMail(NOW + 30) -- the same inbox again: nothing new
    local o = P.Listings(2589)
    assert(o.sold == 1 and o.expired == 1 and o.cancelled == 1, o.sold .. o.expired .. o.cancelled)
    assert(o.best == 100 and o.qty == 20 and o.pct == 1 / 3, tostring(o.best) .. " " .. o.qty .. " " .. tostring(o.pct))
    assert(o.ttl == 3 * H, "posted 5 h ago, sold 2 h ago: " .. tostring(o.ttl))
    assert(#P.Sales() == 3)
    local weeks, best = P.Weeks(2589, 8, NOW)
    assert(#weeks == 8 and best and best.copper == 2000 and weeks[8].qty == 20)
end

function T.test_migration_of_the_old_history()
    local ns = setup()
    local P = ns.PriceHistory
    local st = ns.AH.Store("Neutral")
    st.items = {}
    st.hist[9] = {}
    for d = 29, 0, -1 do st.hist[9][#st.hist[9] + 1] = { NOW - d * DAY, 50 + d, 60, 7, 55 } end
    local pts = P.Range(9, "Neutral") -- reading migrates once
    assert(#pts == 30, #pts)
    local n = 0
    for _, p in ipairs(pts) do n = n + (p.n or 1) end
    assert(n == 30, "nothing lost")
    assert(pts[1].daily and pts[1].min == 79 and not pts[30].daily and pts[30].median == 60 and pts[30].mv == 55)
    assert(P.DB().mig["Realm-Neutral"])
    P.Record(st, { [9] = it(10, 1) }, NOW + DAY) -- no second copy
    assert(#P.Range(9, "Neutral") == 31 or #P.Range(9, "Neutral") == 30, "one more point, old ones not doubled")
    -- AH.Save records into the long history through its hook
    ns.AH.Save({ [12] = it(42, 3) }, NOW, "Alliance")
    assert(#P.Range(12, "Alliance") == 1 and P.Range(12, "Alliance")[1].min == 42)
end

function T.test_imported_scans_merge_once_ours_win_and_are_tagged()
    local ns = setup()
    local P = ns.PriceHistory
    local st = ns.AH.Store("Alliance")
    st.items = {}
    P.Record(st, { [5] = it(100, 10) }, NOW - 2 * H) -- ours, in the hour the import also has
    local e = P.E36
    local function raw(at, m) return e(at) .. "," .. e(m) .. ",," .. e(3) .. "," .. e(m) .. ";" end
    local oldDay = math.floor((NOW - 30 * DAY) / DAY)
    _G.TorporSimImported = { v = 1, at = 7, ah = { Alliance = { [5] = {
        r = raw(NOW - 2 * H + 60, 999) .. raw(NOW - 5 * H, 90),
        d = table.concat({ e(oldDay), e(50), e(60), e(70), e(65), e(9), e(4) }, ",") .. ";" } } } }
    assert(P.MergeImported(nil, NOW))
    assert(_G.TorporSimImported == nil, "freed after the merge")
    local pts = P.Range(5, "Alliance")
    assert(#pts == 3, #pts)
    assert(pts[1].daily and pts[1].imported and pts[1].min == 50 and pts[1].n == 4, "old day imported, tagged")
    assert(pts[2].imported and pts[2].min == 90, "an hour we lack: imported")
    assert(not pts[3].imported and pts[3].min == 100, "our point wins its hour")
    -- the same import again: nothing changes; a new import version merges again, still without doubles
    _G.TorporSimImported = { v = 1, at = 7, ah = { Alliance = { [5] = { r = raw(NOW - 9 * H, 1) } } } }
    assert(not P.MergeImported(nil, NOW) and #P.Range(5, "Alliance") == 3)
    _G.TorporSimImported = { v = 1, at = 8, ah = { Alliance = { [5] = { r = raw(NOW - 5 * H + 30, 91) .. raw(NOW - 9 * H, 1) } } } }
    assert(P.MergeImported(nil, NOW) and #P.Range(5, "Alliance") == 4)
    -- a later scan rolls imported raw points into a day that keeps the tag only when all its scans were imported
    local rec = P.DB().ah["Realm-Alliance"][5]
    P.Rollup(rec, NOW + 15 * DAY)
    for _, p in ipairs(P.Range(5, "Alliance")) do assert(p.daily) end
end

-- release review 4.19: the tail of r / d was read with an unanchored match, retried from every position (1.24 s in one frame for
-- ~7000 items x 14 days). Record and Last over 7000 items must stay well inside one scan's budget and read the same points.
function T.test_record_and_last_read_only_the_tail_of_long_strings()
    local ns = setup()
    local P = ns.PriceHistory
    local st = ns.AH.Store("Alliance")
    P.DB().ah["Realm-Alliance"] = {}
    local book = P.DB().ah["Realm-Alliance"]
    local seg = {}
    for i = 1, 300 do seg[i] = P.E36(NOW - 13 * DAY + i * H) .. ",ru,s0,1a,s2;" end -- 300 raw points, all inside 14 days
    local long = table.concat(seg)
    local items = {}
    for id = 1, 7000 do book[id] = { r = long }; items[id] = it(1000 + id, 5) end
    book[9001] = { d = "abc,1,2,3,4,5,6;abd,7,8,9,a,b,c,m;" } -- daily only: Last reads d's tail
    local c0 = os.clock()
    P.Record(st, items, NOW + 2 * H)
    local rec = os.clock() - c0
    c0 = os.clock()
    for id = 1, 7000 do local p = P.Last(id, "Alliance"); assert(p and p.min == 1000 + id and p.at == NOW + 2 * H, id) end
    local last = os.clock() - c0
    assert(rec < 0.25, "Record of 7000 items took " .. rec .. " s")
    assert(last < 0.1, "Last of 7000 items took " .. last .. " s")
    -- the same hour again replaces the last point, it does not append
    P.Record(st, { [1] = it(5, 5) }, NOW + 2 * H + 60)
    assert(#P.ParseRaw(book[1].r) == 301 and P.Last(1, "Alliance").min == 5)
    local d = P.Last(9001, "Alliance")
    assert(d.daily and d.day == P.D36("abd") and d.min == 7 and d.n == 12 and d.mixed, "daily tail")
    assert(P.Last(9002, "Alliance") == nil)
end

-- release review 4.19: daily points were kept forever (~64 MB a year per AH). Forever stays, thinned: daily for 90 days, then one
-- point a week, after a year one per 30 days; min/max kept, avg weighted by scans, every scan still counted once.
-- round 2: thinning an imported day into a week with our own day marks the week mixed (never shared as ours)
function T.test_thinned_week_of_imported_and_own_days_is_mixed()
    local ns = setup()
    local P = ns.PriceHistory
    local today = math.floor(NOW / DAY)
    local wk = math.floor((today - 200) / 7) * 7 -- a whole week well past 90 days
    local rec = { d = P.E36(wk) .. ",64,64,64,64,5,1,i;" .. P.E36(wk + 1) .. ",65,65,65,65,5,1;",
        r = P.E36((today - 20) * DAY + 10 * H) .. ",64,64,5,64;" }
    assert(P.Rollup(rec, NOW))
    local seen
    for _, x in ipairs(P.ParseDaily(rec.d)) do if x.day <= wk + 6 then seen = x end end
    assert(seen and seen.n == 2, "one point for the week")
    assert(not seen.imported and seen.mixed, "imported + own = mixed, not ours: " .. tostring(rec.d))
end

function T.test_rollup_thins_old_days_to_weeks_then_months()
    local ns = setup()
    local P = ns.PriceHistory
    local today = math.floor(NOW / DAY)
    local raw, sum, lo, hi = {}, 0, math.huge, 0
    for a = 729, 0, -1 do -- one scan a day for two years, at 10:00 UTC
        local m = 100 + (a * 7) % 50
        raw[#raw + 1] = P.E36((today - a) * DAY + 10 * H) .. "," .. P.E36(m) .. "," .. P.E36(m) .. ",5," .. P.E36(m) .. ";"
        if a >= 15 then sum, lo, hi = sum + m, math.min(lo, m), math.max(hi, m) end
    end
    local rec = { r = table.concat(raw) }
    assert(P.Rollup(rec, NOW))
    local function check(d)
        local n, s, mn, mx, by = 0, 0, math.huge, 0, { day = 0, week = 0, month = 0 }
        for i, x in ipairs(d) do
            assert(i == 1 or x.day > d[i - 1].day, "oldest first, one point per bucket")
            local age = today - x.day
            by[age <= 90 and "day" or age <= 365 and "week" or "month"] = by[age <= 90 and "day" or age <= 365 and "week" or "month"] + 1
            n, s, mn, mx = n + x.n, s + x.avg * x.n, math.min(mn, x.min), math.max(mx, x.max)
        end
        return n, s, mn, mx, by
    end
    local d = P.ParseDaily(rec.d)
    local n, s, mn, mx, by = check(d)
    assert(n == 715 and mn == lo and mx == hi, "every scan once, min/max kept: " .. n)
    assert(math.abs(s - sum) <= #d, "avg weighted by scans: " .. s .. " vs " .. sum)
    assert(by.day == 76, "daily for 90 days: " .. by.day)
    assert(by.week >= 39 and by.week <= 41, "weekly to a year: " .. by.week)
    assert(by.month >= 12 and by.month <= 14, "monthly after: " .. by.month)
    assert(#d < 135, #d)
    -- a day later: one more day rolls, the oldest daily point joins its week; still every scan once, deterministic
    rec.r = rec.r .. P.E36(NOW + DAY) .. ",64,64,5,64;"
    assert(P.Rollup(rec, NOW + DAY))
    local n2 = check(P.ParseDaily(rec.d))
    assert(n2 == 716, n2)
    -- a thinned own week covers its days: the guild master does not show through inside it
    local wk
    for _, x in ipairs(P.ParseDaily(rec.d)) do if today - x.day > 120 then wk = x end end
    P.DB().ah["Realm-Alliance"] = { [5] = rec }
    _G.TorporSimPriceMaster = { v = 1, ah = { Alliance = { [5] = P.E36(wk.day + 1) .. ",1,1,1,1,1,1;" } } }
    for _, p in ipairs(P.Range(5, "Alliance")) do assert(p.source ~= "guild", "guild day inside our week") end
    _G.TorporSimPriceMaster = nil
end

return T
