-- GuildPrices: wire round trip, delta selection, one-frame chunks, boundary rejects (non-member, future, wrong AH, other realm,
-- no consent), merge precedence in PriceHistory, the feed queue under Comm's throttle, and the catch-up picking the newest scanner.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local NOW = F.NOW

local function setup(opts)
    local ns = F.setup(opts)
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    for _, f in ipairs({ "AH", "PriceHistory", "GuildPrices" }) do assert(loadfile(F.Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    local G = ns.GuildPrices
    G.timers = {}
    G.after = function(s, fn) G.timers[#G.timers + 1] = { s, fn } end
    return ns, G
end
local function run(G) local t = G.timers; G.timers = {}; for _, x in ipairs(t) do x[2]() end end
local function recv(ns, from, body) ns.Comm.OnAddonMsg("TorporSim", assert(ns.Codec.Frames("M", "m" .. math.random(1000, 9999), body)[1]), "GUILD", from) end
local function sentBodies(ns) local o = {}; for _, f in ipairs(F.sent) do local p = ns.Codec.Parse(f); if p.kind == "M" then o[#o + 1] = p.body end end; return o end
local function items(n, base) local o = {}; for i = 1, n do o[i] = { min = (base or 1000) + i, mv = (base or 1000) + i + 7, qty = i } end; return o end

function T.test_encode_decode_round_trip()
    local ns, G = setup()
    local list = { { 2589, 120, 133, 20 }, { 14047, 1000000, 1200000, 1 }, { 1, 1, 0, 999 } }
    local fr = G.Encode("Neutral", NOW - 60, list)
    eq(#fr, 1)
    local m = assert(G.Decode(fr[1].body, NOW))
    eq(m.t, "p"); eq(m.ah, "Neutral"); eq(m.at, NOW - 60); eq(#m.list, 3)
    for i, x in ipairs(list) do for j = 1, 4 do eq(m.list[i][j], x[j], "item " .. i .. " field " .. j) end end
    local h = assert(G.Decode("hA" .. ns.PriceHistory.E36(NOW) .. ";N0", NOW)); eq(h.newest.Alliance, NOW); eq(h.newest.Neutral, 0)
    local o = assert(G.Decode("oA" .. ns.PriceHistory.E36(NOW) .. ";Me-Realm", NOW)); eq(o.name, "Me-Realm"); eq(o.ah, "Alliance")
    for _, bad in ipairs({ "", "x", "pA1:", "pQ" .. ns.PriceHistory.E36(NOW) .. ":1,1,1,1", "pA" .. ns.PriceHistory.E36(NOW) .. ":1,1,1",
        "pA" .. ns.PriceHistory.E36(NOW) .. ":0,1,1,1", "pA" .. ns.PriceHistory.E36(NOW) .. ":1,0,1,1", "pA" .. ns.PriceHistory.E36(NOW) .. ":1,1,1,0",
        "pA" .. ns.PriceHistory.E36(NOW) .. ":zzzzz,1,1,1", "oA1;a|b", "h!" }) do
        assert(not G.Decode(bad, NOW), "must drop: " .. bad)
    end
end

function T.test_delta_selection_threshold_order_cap()
    local _, G = setup()
    local known = { [1] = { 1000, 1000 }, [2] = { 1000, 1000 }, [3] = { 1000, 1000 } }
    local d = G.Delta(known, { [1] = { min = 1015, mv = 1010 }, [2] = { min = 1030, mv = 1000 }, [3] = { min = 1000, mv = 1500 }, [4] = { min = 50 } })
    eq(#d, 3, "1.5% stays home")
    eq(d[1][1], 4, "new first"); eq(d[2][1], 3, "50% next"); eq(d[3][1], 2)
    eq(d[1][3], 50, "mv falls back to min")
    eq(#G.Delta(nil, items(50), 10), 10, "capped")
end

function T.test_chunks_fit_one_frame_each()
    local ns, G = setup()
    local list = G.Delta(nil, items(2000, 900000000), G.TOP_N)
    local fr = G.Encode("Alliance", NOW, list)
    local seen = 0
    for _, f in ipairs(fr) do
        assert(#f.body <= ns.Codec.BODY_MAX, #f.body)
        local frames = assert(ns.Codec.Frames("M", "abcdefgh", f.body)); eq(#frames, 1)
        assert(#frames[1] <= ns.Codec.MAX_FRAME)
        seen = seen + #assert(G.Decode(f.body, NOW)).list
    end
    eq(seen, 2000)
    assert(#fr < 260, "frames: " .. #fr)
end

function T.test_receive_rejects_non_member_future_old_wrong_ah_realm_and_no_consent()
    local ns, G = setup({ members = { "Me-Realm", "Alice-Realm", "Bob-Realm", "Eve-Elsewhere" } })
    local P = ns.PriceHistory
    local function body(ah, at) return G.Encode(ah or "Alliance", at or NOW - 60, { { 2589, 120, 130, 5 } })[1].body end
    recv(ns, "Alice-Realm", body()); eq(P.Last(2589, "Alliance"), nil, "no consent: dropped")
    ns.Consent.Set("prices", true)
    recv(ns, "Stranger-Realm", body()); eq(P.Last(2589, "Alliance"), nil, "not in guild")
    recv(ns, "Alice-Realm", body(nil, NOW + 3600)); eq(G.dropped.future, 1, "future")
    recv(ns, "Alice-Realm", body(nil, NOW - 25 * 3600)); eq(G.dropped.old, 1, "old")
    recv(ns, "Alice-Realm", body("Horde")); eq(G.dropped.ah, 1, "ah")
    recv(ns, "Eve-Elsewhere", body()); eq(G.dropped.realm, 1, "other realm")
    eq(P.Last(2589, "Alliance"), nil)
    recv(ns, "Alice-Realm", body())
    local p = assert(P.Last(2589, "Alliance"))
    eq(p.min, 120); eq(p.mv, 130); eq(p.guild, "Alice"); eq(p.source, "guild:Alice")
    recv(ns, "Bob-Realm", body("Neutral")); eq(P.Last(2589, "Neutral").guild, "Bob")
    assert(G.HeaderText(NOW):find("2 online sharing", 1, true), G.HeaderText(NOW))
    eq(G.DetailText(2589, "Alliance", NOW + 12 * 60), "Price from Alice, 13 min ago")
end

function T.test_merge_precedence_own_wins_newer_guild_wins_older_never()
    local ns, G = setup()
    local P = ns.PriceHistory
    local H = 3600
    local hour = NOW - NOW % H
    P.Record({ realm = "Realm", ah = "Alliance" }, { [7] = { min = 500, median = 500, qty = 1, mv = 510 } }, hour + 100)
    eq(P.MergeGuild("Alliance", { { 7, 1, 1, 1 } }, hour + 200, "Bo"), 0, "own point in that hour wins")
    eq(P.Last(7, "Alliance").min, 500)
    eq(P.MergeGuild("Alliance", { { 7, 600, 610, 2 } }, hour - 2 * H, "Bo"), 1, "an empty older hour fills in")
    local r = P.Range(7, "Alliance"); eq(#r, 2); eq(r[1].guild, "Bo"); eq(r[2].guild, nil, "ours stays newest")
    eq(P.MergeGuild("Alliance", { { 7, 650, 650, 2 } }, hour - 2 * H + 60, "Cy"), 1, "a newer guild point replaces in its hour")
    eq(P.MergeGuild("Alliance", { { 7, 1, 1, 2 } }, hour - 2 * H + 30, "Dee"), 0, "never older over newer")
    r = P.Range(7, "Alliance"); eq(#r, 2); eq(r[1].min, 650); eq(r[1].guild, "Cy")
    eq(P.MergeGuild("Alliance", { { 7, 700, 700, 2 } }, hour + H + 10, "Bo"), 1, "a newer hour appends")
    eq(P.Last(7, "Alliance").guild, "Bo")
    P.Record({ realm = "Realm", ah = "Alliance" }, { [7] = { min = 480, median = 480, qty = 1, mv = 490 } }, hour + H + 20)
    eq(P.Last(7, "Alliance").guild, nil, "my scan in the same hour replaces the guild point")
    local lbl, v = G.Source(7, "Alliance", hour + H + 30); assert(lbl:find("Guild (Cy", 1, true), lbl); eq(v, 650)
end

-- release review 4.19: a guildmate could push any id 1..1,000,000 into TorporSimDB. A guild point is kept only for an id already in
-- the book or known to the client; new guild-only ids are capped per sender per day and in total; the rest drop silently.
function T.test_guild_points_only_for_known_items_and_new_ids_capped()
    local ns = setup()
    assert(loadfile(F.Mock.addon_dir .. "/Compat.lua"))("TorporSim", ns)
    local P = ns.PriceHistory
    local DAY = 86400
    local book = function() return P.DB().ah["Realm-Alliance"] or {} end
    local function pts(from, n) local o = {}; for i = from, from + n - 1 do o[#o + 1] = { i, 100, 100, 1 } end; return o end
    _G.C_Item = { GetItemInfoInstant = function(id) if id < 900000 then return id end end }
    P.Record({ realm = "Realm", ah = "Alliance" }, { [950000] = { min = 5, median = 5, qty = 1, mv = 5 } }, NOW - 3600)
    eq(P.MergeGuild("Alliance", { { 999999, 1, 1, 1 }, { 950000, 7, 7, 1 } }, NOW, "Bo", NOW), 1, "unknown id dropped, own id kept")
    eq(book()[999999], nil, "nothing stored for an id the client does not know")
    eq(P.MergeGuild("Alliance", pts(1, 600), NOW, "Bo", NOW), P.GUILD_NEW_DAY, "new ids per sender per day")
    eq(P.MergeGuild("Alliance", pts(1, 1), NOW + 3600, "Bo", NOW), 1, "an id already in the book is not new")
    eq(P.MergeGuild("Alliance", pts(700, 1), NOW, "Bo", NOW), 0, "Bo is over for today")
    eq(P.MergeGuild("Alliance", pts(700, 1), NOW, "Cy", NOW), 1, "Cy is not")
    eq(P.MergeGuild("Alliance", pts(701, 1), NOW + DAY, "Bo", NOW + DAY), 1, "a new day")
    local n = 0
    for s = 1, 45 do n = n + P.MergeGuild("Alliance", pts(1000 + s * 1000, 500), NOW + DAY, "S" .. s, NOW + DAY) end
    local total = 0
    for id in pairs(book()) do if id ~= 950000 then total = total + 1 end end
    eq(total, P.GUILD_NEW_MAX, "new guild-only ids in total")
    eq(P.MergeGuild("Alliance", pts(800, 1), NOW + 2 * DAY, "Dee", NOW + 2 * DAY), 0, "over the total cap, any day")
    assert(P.MergeGuild("Horde", pts(800, 1), NOW + 2 * DAY, "Dee", NOW + 2 * DAY) == 1, "the cap is per AH book: Horde still takes new ids")
    local rn = _G.GetRealmName; _G.GetRealmName = function() return "OtherRealm" end
    assert(P.MergeGuild("Alliance", pts(801, 1), NOW + 2 * DAY, "Dee", NOW + 2 * DAY) == 1, "per realm too: Alliance on another realm takes new ids")
    _G.GetRealmName = rn
    -- an old single count (a build before the per-book cap) stays with the current book
    P.DB().gtotal = P.GUILD_NEW_MAX
    eq(P.MergeGuild("Horde", pts(802, 1), NOW + 2 * DAY, "Dee", NOW + 2 * DAY), 0, "migrated count: the current book stays full")
    _G.C_Item = nil
end

function T.test_feed_queue_under_comm_throttle_and_combat()
    local ns, G = setup()
    eq(G.Share("Alliance", items(500), NOW), 0, "no consent: nothing")
    ns.Consent.Set("prices", true)
    local n = G.Share("Alliance", items(500), NOW)
    eq(n, 500)
    eq(ns.Comm.QueueSize(), G.FEED, "Comm holds only FEED of ours")
    assert(#G.out > 0)
    F.combat = true
    eq(ns.Comm.Pump(1000), 0, "nothing in combat")
    F.combat = false
    eq(ns.Comm.Pump(1000), ns.Comm.BURST, "a burst, then the bucket")
    eq(ns.Comm.Pump(1001), ns.Comm.RATE, "RATE a second")
    G.Feed()
    eq(ns.Comm.QueueSize(), G.FEED)
    local handed = 0; for _ in pairs(G.known.Alliance) do handed = handed + 1 end
    assert(handed > 0 and handed < 500, handed)
    eq(G.Share("Alliance", items(500), NOW + 10), 500 - handed, "unchanged and already handed over: not again")
    local waiting = 0; for _, m in ipairs(G.out) do waiting = waiting + #m.list end
    eq(waiting, 500 - handed, "the stale rest is replaced, not added to")
end

function T.test_scan_hook_shares_and_marks_the_done_line()
    local ns, G = setup()
    ns.Consent.Set("prices", true)
    local A = ns.AH
    local st = A.Store("Alliance")
    eq(G.OnScan(st, { [2589] = { min = 100, mv = 110, qty = 3 } }, NOW), 1)
    ns.Comm.Pump(1000)
    local b = sentBodies(ns); eq(#b, 1); assert(b[1]:find("^pA"), b[1])
end

function T.test_catch_up_pulls_from_the_newest_scanner()
    local ns, G = setup()
    ns.Consent.Set("prices", true)
    local E = ns.PriceHistory.E36
    G.Hello(NOW); ns.Comm.Pump(1000)
    local h = sentBodies(ns)[1]; eq(h, "hA0;N0")
    F.sent = {}
    recv(ns, "Alice-Realm", "oA" .. E(NOW - 3000) .. ";Me-Realm")
    recv(ns, "Bob-Realm", "oA" .. E(NOW - 100) .. ";Me-Realm")
    recv(ns, "Cy-Realm", "oA" .. E(NOW - 2000) .. ";Me-Realm")
    recv(ns, "Dee-Realm", "oA" .. E(NOW - 10) .. ";Alice-Realm") -- not for me
    eq(#G.timers, 1, "one pull timer")
    run(G); ns.Comm.Pump(1010)
    eq(sentBodies(ns)[1], "rA" .. E(NOW - 100) .. ";Bob-Realm", "the newest offer wins")
    eq(G.Pick({ { from = "a", at = 5 }, { from = "b", at = 9 }, { from = "c", at = 9 } }).from, "b")
end

function T.test_catch_up_offer_and_serve_side()
    local ns, G = setup()
    ns.Consent.Set("prices", true)
    local E = ns.PriceHistory.E36
    local st = ns.AH.Store("Alliance"); st.at = NOW - 120; st.items = { [2589] = { min = 100, mv = 110, qty = 3 }, [2590] = { min = 5, mv = 6, qty = 1 } }
    recv(ns, "Alice-Realm", "hA" .. E(NOW - 7200) .. ";N0")
    eq(#G.timers, 1, "an offer waits a moment")
    recv(ns, "Bob-Realm", "oA" .. E(NOW - 60) .. ";Alice-Realm") -- Bob's is newer: mine stays home
    run(G); ns.Comm.Pump(1000); eq(#sentBodies(ns), 0, "suppressed by a newer offer")
    recv(ns, "Cy-Realm", "hA" .. E(NOW - 7200) .. ";N0")
    run(G); ns.Comm.Pump(1001)
    eq(sentBodies(ns)[1], "oA" .. E(NOW - 120) .. ";Cy-Realm")
    F.sent = {}
    recv(ns, "Cy-Realm", "rA" .. E(NOW - 120) .. ";Me-Realm")
    ns.Comm.Pump(1010)
    local b = sentBodies(ns); eq(#b, 1)
    eq(#assert(G.Decode(b[1], NOW)).list, 2, "the whole scan, no delta")
    recv(ns, "Dee-Realm", "rA" .. E(NOW - 120) .. ";Me-Realm"); ns.Comm.Pump(1020); eq(#sentBodies(ns), 1, "one serve per 5 min")
    _G.IsInInstance = function() return true end
    recv(ns, "Dee-Realm", "hA" .. E(NOW - 7200) .. ";N0"); eq(#G.timers, 0, "no catch-up in an instance")
end

-- release review 2026-12-09: the "prices" consent and its Settings label say the prices are kept on the guild server, and for how long
function T.test_consent_text_says_what_the_server_keeps()
    local ns = setup()
    local txt = ns.Consent.TEXT.prices
    for _, w in ipairs({ "guild server", "400 days", "14 days", "hourly", "daily", "price ladder", "newer scan replaces", "at most 14 days", "deletes" }) do
        assert(txt:find(w, 1, true), "consent text lacks: " .. w)
    end
    local label
    _G.CreateFrame = function() return { Text = { SetText = function(_, s) label = s end }, SetPoint = function() end, SetScript = function() end, SetChecked = function() end } end
    ns.GuildPrices.SettingsRow({}, 0)
    assert(label and label:find("kept on the guild server", 1, true), tostring(label))
end

-- review round 1: a Yes given under the old prices text (guildmates only) is asked again under the new one; until then TorporSync
-- sends no ladders (it reads comms.ver.prices)
function T.test_old_prices_yes_is_asked_again_under_the_new_text()
    local ns = setup()
    local C, shown = ns.Consent, nil
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function(_, txt) shown = txt; return {} end
    _G.TorporSimDB = _G.TorporSimDB or {}
    _G.TorporSimDB.comms = { consent = { prices = true }, asked = { prices = 1 } }
    assert(not C.Current("prices"), "old yes: not current")
    assert(C.Reask() == "prices" and shown == C.TEXT.prices, "asked again with the new text")
    _G.StaticPopupDialogs.TORPORSIM_CONSENT.OnAccept()
    assert(C.Current("prices") and _G.TorporSimDB.comms.ver.prices == C.VERSION.prices)
    shown = nil
    assert(C.Reask() == nil and shown == nil, "once answered, never again")
    -- review round 2: a popup lost to /reload before the answer is asked again at the next login; busy: retried in a minute
    _G.TorporSimDB.comms = { consent = { prices = true }, asked = { prices = 1 } }
    C.reaskShown = nil; assert(C.Reask() == "prices")
    assert(C.Reask() == nil, "not twice in one session")
    C.reaskShown = nil -- a new login
    local timers = {}
    _G.C_Timer = { After = function(sec, fn) timers[#timers + 1] = { sec, fn } end }
    _G.InCombatLockdown = function() return true end
    assert(C.Reask() == nil and #timers == 1 and timers[1][1] == 60, "busy: retried")
    _G.InCombatLockdown = function() return false end
    timers[1][2](); assert(C.reaskShown == "prices", "asked on the retry")
    C.Set("prices", false); C.Set("prices", true)
    assert(C.Current("prices"), "a yes from Settings is under the current text")
end

-- review round 3: one consent popup at a time; a question asked while another shows waits (never overrides it, which would answer
-- the shown one No without a click), and each answer goes to its own question
function T.test_a_second_consent_question_never_overrides_the_shown_one()
    local ns = setup()
    local C, visible, shown = ns.Consent, false, {}
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Visible = function(w) return w == "TORPORSIM_CONSENT" and visible end
    _G.StaticPopup_Show = function(_, txt) shown[#shown + 1] = txt; visible = true; return {} end
    _G.TorporSimDB = _G.TorporSimDB or {}
    _G.TorporSimDB.comms = { consent = { prices = true }, asked = { prices = 1 } }
    assert(C.Ask("activity"), "activity shown")
    local d = _G.StaticPopupDialogs.TORPORSIM_CONSENT
    assert(d.noCancelOnReuse, "a reuse never cancels")
    assert(C.Reask() == nil and #shown == 1, "prices waits while activity shows")
    assert(_G.TorporSimDB.comms.consent.prices == true and _G.TorporSimDB.comms.consent.activity == nil, "nothing answered by itself")
    assert(d.skipGamepadAutoFocus, "no gamepad focus: a stray pad press never answers")
    d.OnCancel(d, nil, "override") -- the logout countdown: no answer, asked again later
    assert(_G.TorporSimDB.comms.consent.activity == nil and not _G.TorporSimDB.comms.asked.activity, "override is no No, and not asked")
    visible = false; assert(C.Ask("activity") and #shown == 2, "asked again"); shown[2] = nil
    d.OnCancel(d, nil, "clicked"); visible = false
    assert(_G.TorporSimDB.comms.consent.activity == false and _G.TorporSimDB.comms.consent.prices == true, "the No goes to activity only")
    assert(C.Reask() == "prices" and #shown == 2)
    _G.StaticPopupDialogs.TORPORSIM_CONSENT.OnAccept()
    assert(C.Current("prices") and _G.TorporSimDB.comms.consent.activity == false)
end

-- extra review: StaticPopup_Show shows nothing (ghost, cinematic, all frames busy) and calls OnCancel(nil, data) itself: no answer, not
-- marked asked, so the caller retries; the prices re-ask stays an old Yes (no uploads) instead of turning into a current one
function T.test_a_popup_that_shows_nothing_answers_nothing()
    local ns = setup()
    local C = ns.Consent
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function(w) _G.StaticPopupDialogs[w].OnCancel(nil, nil) end -- returns no frame
    _G.TorporSimDB = _G.TorporSimDB or {}
    _G.TorporSimDB.comms = { consent = { prices = true }, asked = { prices = 1 } }
    assert(not C.Ask("activity") and _G.TorporSimDB.comms.consent.activity == nil and not _G.TorporSimDB.comms.asked.activity, "activity untouched")
    local timers = {}
    _G.C_Timer = { After = function(sec, fn) timers[#timers + 1] = { sec, fn } end }
    assert(C.Reask() == nil and #timers == 1, "retried")
    assert(_G.TorporSimDB.comms.consent.prices == true and not C.Current("prices"), "still an old Yes: TorporSync sends nothing")
end

-- extra review 2: FirstRun's net question, nothing shown (ghost): not marked asked, retried in a minute, shown on the retry
function T.test_first_run_retries_until_the_question_is_shown()
    local ns = setup()
    local C, frame = ns.Consent, nil
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function() return frame end
    _G.TorporSimDB = { comms = {} }
    local timers = {}
    _G.C_Timer = { After = function(sec, fn) timers[#timers + 1] = { sec, fn } end }
    C.FirstRun()
    assert(#timers == 1 and timers[1][1] == 60 and not _G.TorporSimDB.comms.asked.net, "one retry, not asked")
    frame = {}
    timers[1][2]()
    assert(_G.TorporSimDB.comms.asked.net and #timers == 1, "shown on the retry, no more timers")
end

-- extra review 3: Forever's pad UI hands focus to the popup when the panel the player was in closes (FrameHidden ignores
-- skipGamepadAutoFocus); A or B in the first C.PAD_GRACE seconds of pad focus answers nothing; a mouse click answers at once
function T.test_a_pad_press_right_after_the_popup_takes_focus_answers_nothing()
    local ns = setup()
    local C, t = ns.Consent, 100
    _G.GetTime = function() return t end
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function() return {} end
    _G.TorporSimDB = { comms = {} }
    assert(C.Ask("activity"))
    local d, pad = _G.StaticPopupDialogs.TORPORSIM_CONSENT, { gamepadFocused = true }
    assert(d.OnAccept(pad) == true, "focused this frame: kept open")
    d.OnUpdate(pad); t = t + 1.5 -- the bag closed, the popup took focus; the player presses A (jump) or B (back)
    assert(d.OnAccept(pad) == true and d.OnCancel(pad, nil, "clicked") == true, "kept open")
    assert(_G.TorporSimDB.comms.consent.activity == nil, "a stray A or B answers nothing")
    pad.gamepadFocused = false; d.OnUpdate(pad); pad.gamepadFocused = true; d.OnUpdate(pad); t = t + 1
    assert(d.OnCancel(pad, nil, "clicked") == true, "focus taken again: the grace starts over")
    t = t + C.PAD_GRACE
    assert(not d.OnCancel(pad, nil, "clicked") and _G.TorporSimDB.comms.consent.activity == false, "a press after the grace answers")
    _G.TorporSimDB.comms = {}; assert(C.Ask("activity"))
    _G.StaticPopupDialogs.TORPORSIM_CONSENT.OnAccept({}) -- the mouse: no pad focus
    assert(_G.TorporSimDB.comms.consent.activity == true, "a click answers at once")
end

return F.wrap(T)
