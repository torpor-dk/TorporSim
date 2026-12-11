-- FightReplay.lua: start/stop on encounter (and the boss-in-sight fallback), the ticker only in a fight, sampling cap and fight caps,
-- track encoding round trip, secret values read as no data, comms share (consent, held in combat, Comm's bucket) and merge, and the
-- per-tick cost of a 40-player raid.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local Mock = F.Mock
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local G -- the fake game: units, positions, health, instance, timers
local function setup(opts)
    opts = opts or {}
    local ns = F.setup()
    G = { inst = 36, n = opts.n or 5, raid = opts.raid, pos = {}, hp = {}, secret = {}, tickers = {}, after = {}, boss = 100 }
    local g = _G
    g.IsInInstance = function() return G.inst ~= nil, G.inst and "party" or "none" end
    g.GetInstanceInfo = function() if not G.inst then return "Elwynn", "none" end return "Deadmines", G.raid and "raid" or "party", 1, "Normal", 5, 0, false, G.inst end
    g.GetNumGroupMembers = function() return G.n end
    g.IsInRaid = function() return G.raid == true end
    g.UnitIsUnit = function(u) return u == "raid1" end -- raid1 is me
    g.UnitExists = function(u) if u == "boss1" then return G.boss ~= nil end return true end
    g.UnitName = function(u) if u == "player" or u == "raid1" then return "Me" end if u == "boss1" then return "Smite" end return "P" .. tostring(u):match("%d+") end
    g.UnitClass = function(u) return "Warrior", u == "player" and "SHAMAN" or "WARRIOR" end
    g.UnitIsInMyGuild = function(u) return u ~= "party4" end
    local function key(u) return u == "raid1" and "player" or u end
    g.UnitPosition = function(u)
        u = key(u)
        if G.secret[u] then return Mock.SECRET, Mock.SECRET, 0, Mock.SECRET end
        local p = G.pos[u]
        if not p then return nil end
        return p[1], p[2], 0, G.inst
    end
    g.UnitHealth = function(u) if u == "boss1" then return G.boss end return G.hp[key(u)] or 100 end
    g.UnitHealthMax = function() return 100 end
    g.UnitIsDeadOrGhost = function(u) return (G.hp[key(u)] or 100) == 0 and u ~= "boss1" end
    g.C_Timer = { NewTicker = function(dt, fn) local t = { dt = dt, fn = fn }; function t.Cancel() t.off = true end; G.tickers[#G.tickers + 1] = t; return t end,
        After = function(dt, fn) G.after[#G.after + 1] = fn end }
    local ns2 = Mock.load("Json", "Import", "Export", "Settings", "Codec", "Consent", "Comm", "Trail", "FightReplay")
    ns2.Comm.raw = ns.Comm.raw
    ns2.Comm.RefreshRoster()
    F.ns = ns2
    return ns2, ns2.FightReplay
end
local function live() local n = 0; for _, t in ipairs(G.tickers) do if not t.off then n = n + 1 end end return n end
local function list() return _G.TorporSimDB.chars["Me-Realm"].replays.list end

function T.test_start_stop_on_encounter_and_only_in_instances()
    local _, FR = setup()
    G.pos.player, G.pos.party1 = { 100, 200 }, { 110, 190 }
    FR.OnEvent("ENCOUNTER_START", 1001, "Mr. Smite", 1, 5)
    eq(live(), 1, "ticker runs in the fight"); eq(G.tickers[1].dt, 0.5, "2 Hz in a party")
    G.pos.player = { 101, 200 }; FR.Tick()
    G.hp.party1 = 0; FR.Tick()
    FR.OnEvent("ENCOUNTER_END", 1001, "Mr. Smite", 1, 5, 1)
    eq(live(), 0, "no ticker after the fight")
    local f = list()[1]
    eq(f.boss, "Mr. Smite"); eq(f.e, 1001); eq(f.ok, 1); eq(f.inst, 36); eq(f.n, "Deadmines"); eq(#f.u, 5)
    eq(f.u[1].me, 1); eq(f.u[1].n, "Me"); eq(f.u[5].g, nil, "party4 is not a guildmate"); eq(f.u[2].g, 1)
    eq(f.u[1].d, "100,200,20;1,0;", "me: start, moved a yard north, stood")
    eq(f.u[2].d, "110,190,20;;0,0,0", "party1 died on the third sample")
    eq(f.ev, "2,2", "death at sample 2 of unit 2")
    eq(f.av, "p=ok g=ok b=nil")
    eq(f.bh, "20;;")
    -- outside an instance nothing starts
    G.inst = nil
    FR.OnEvent("ENCOUNTER_START", 1, "X", 1, 5)
    eq(FR.Current(), nil)
end

function T.test_fallback_start_with_boss_in_sight_and_stop_out_of_combat()
    local _, FR = setup()
    G.pos.player = { 1, 1 }
    G.boss = nil
    FR.OnEvent("PLAYER_REGEN_DISABLED")
    eq(FR.Current(), nil, "trash: no boss in sight")
    G.boss = 80
    FR.OnEvent("PLAYER_REGEN_DISABLED")
    assert(FR.Current(), "boss1 is there")
    FR.OnEvent("ENCOUNTER_START", 7, "Smite") -- the encounter starting after the pull adopts the running fight
    eq(#G.tickers, 1); eq(FR.Current().f.e, 7)
    FR.OnEvent("PLAYER_REGEN_ENABLED")
    assert(FR.Current(), "an encounter ends at ENCOUNTER_END, not out of combat (you may be dead)")
    FR.OnEvent("ENCOUNTER_END", 7, "Smite", 1, 5, 0)
    eq(list()[1].ok, 0, "wipe")
    G.boss = 50; FR.OnEvent("PLAYER_REGEN_DISABLED"); FR.OnEvent("PLAYER_REGEN_ENABLED")
    eq(FR.Current(), nil); eq(#list(), 2)
end

function T.test_sampling_cap_and_fight_caps()
    local _, FR = setup()
    G.pos.player = { 1, 1 }
    FR.MAXDUR = 5
    FR.Start("Smite", 1)
    for _ = 1, 20 do FR.Tick() end
    eq(FR.Current(), nil, "cut at MAXDUR")
    eq(list()[1].d, 5)
    local n = select(4, FR.Decode(list()[1].u[1].d))
    eq(n, 10, "5 s at 2 Hz")
    FR.MAXDUR = 900
    -- per run and in all
    _G.TorporSim.Tracker = { Run = function() return { t0 = 42 } end }
    for i = 1, FR.PER_RUN + 3 do FR.Start("B" .. i, i, 1000 + i); FR.Tick(); FR.Stop(1) end
    local per = 0
    for _, f in ipairs(list()) do if f.r0 == 42 then per = per + 1 end end
    eq(per, FR.PER_RUN); eq(list()[#list()].boss, "B" .. (FR.PER_RUN + 3), "newest kept")
    _G.TorporSim.Tracker = nil
    for i = 1, FR.KEEP + 5 do FR.Start("C", i); FR.Tick(); FR.Stop(1) end
    eq(#list(), FR.KEEP)
    -- a track stops growing at MAXLEN (the rest decodes as no data)
    FR.MAXLEN = 30
    FR.Start("L", 1)
    local want = { 1 } -- sample 1: the place before the loop
    for i = 1, 40 do if i <= 10 then G.pos.player = { i * 3, 1 } end; want[#want + 1] = G.pos.player[1]; FR.Tick() end -- moving, then standing ("")
    FR.Stop(1)
    local d = list()[#list()].u[1].d
    assert(#d <= 30, d)
    local xs, _, _, m = FR.Decode(d)
    for i = 1, m do assert(xs[i] == want[i], "sample " .. i .. " decodes " .. tostring(xs[i]) .. ", was at " .. want[i]) end
    assert(m < 41, "the rest reads no data")
    FR.MAXLEN = 6000
end

function T.test_encoding_round_trip()
    local _, FR = setup()
    math.randomseed(7)
    for _ = 1, 50 do
        local enc, toks, want = FR.Encoder(), {}, {}
        local x, y, h = 0, 0, 20
        for i = 1, 200 do
            local r = math.random()
            local s
            if r < 0.1 then s = {} -- no data
            elseif r < 0.2 then h = math.random(0, 20); s = { h = h } -- health only
            else
                if math.random() < 0.5 then x, y = x + math.random(-3, 3), y + math.random(-3, 3) end
                if math.random() < 0.2 then h = math.random(0, 20) end
                s = { x = x, y = y, h = h }
            end
            want[i] = s
            toks[i] = enc(s.x, s.y, s.h)
        end
        local xs, ys, hs, n = FR.Decode(table.concat(toks, ";"))
        eq(n, 200)
        for i = 1, 200 do
            eq(xs[i], want[i].x, "x" .. i); eq(ys[i], want[i].y, "y" .. i); eq(hs[i], want[i].h, "h" .. i)
        end
    end
    -- resample: 2 Hz -> 1 Hz, and a start 1 s later
    local enc = FR.Encoder()
    local t = {}
    for i = 1, 6 do t[i] = enc(i, 0, 20) end
    local d = table.concat(t, ";")
    local xs = FR.Decode(FR.Resample(d, 2, 1, 0, 3))
    eq(xs[1], 1); eq(xs[2], 3); eq(xs[3], 5)
    xs = FR.Decode(FR.Resample(d, 2, 2, 1, 6))
    eq(xs[1], nil, "before they started"); eq(xs[2], nil); eq(xs[3], 1); eq(xs[6], 4)
end

function T.test_secret_values_read_as_no_data()
    local _, FR = setup()
    G.pos.player = { 5, 5 }
    G.secret.party1 = true
    G.hp.party2 = nil
    _G.UnitHealth = function(u) if u == "party2" then return Mock.SECRET end return 100 end
    FR.Start("Smite", 1)
    FR.Tick()
    local f = FR.Stop(1)
    eq(f.u[2].d, "!20;", "secret place: health only")
    eq(f.u[3].d, "-;", "secret health, no place")
    eq(f.av, "p=ok g=secret b=nil")
end

function T.test_comms_share_consent_combat_and_merge()
    local ns, FR = setup()
    G.pos.player = { 5, 5 }
    G.secret.party1, G.secret.party2, G.secret.party3, G.secret.party4 = true, true, true, true
    FR.Start("Smite", 1, F.NOW)
    for i = 1, 10 do G.pos.player = { 5 + i, 5 }; FR.Tick() end
    F.combat, F.instance = true, true
    FR.Stop(1)
    eq(#G.after, 1, "group places were hidden: a share is planned")
    G.after[1](); G.after = {}
    eq(#F.sent, 0, "no consent: nothing")
    ns.Consent.Set("podium", true)
    assert(FR.Share(list()[1]), "queued")
    ns.Comm.Pump(F.clock); eq(#F.sent, 0, "held in combat")
    F.combat = false
    ns.Comm.Pump(F.clock); eq(#F.sent, 1, "out of combat in the instance: F is instance-ok")
    assert(F.sent[1]:find("^1|F|"), F.sent[1])
    -- the bucket: a share that fills 20 frames leaves at most BURST at once, then RATE a second
    F.sent = {}
    local big = { t = F.NOW, d = 600, hz = 2, inst = 36, e = 1, u = { { me = 1, c = "SHAMAN", d = string.rep("12,-7,3;", 600) } } }
    assert(FR.Payload(big, FR.SHARE) and #FR.Payload(big, FR.SHARE) <= FR.SHARE + 40, "downsampled to fit")
    assert(FR.Share(big))
    ns.Comm.Pump(F.clock); assert(#F.sent <= ns.Comm.BURST, "burst " .. #F.sent)
    local n0 = #F.sent
    ns.Comm.Pump(F.clock + 1); assert(#F.sent - n0 <= ns.Comm.RATE + 0.001, "rate")
    -- a raid share stays at 5 frames
    local raid = { t = F.NOW, d = 600, hz = 1, inst = 36, e = 1, u = {} }
    for i = 1, 40 do raid.u[i] = { c = "MAGE", d = string.rep("1,1;", 600), me = i == 1 and 1 or nil } end
    local p = FR.Payload(raid, FR.SHARE_RAID)
    assert(p and math.ceil(#p / ns.Codec.BODY_MAX) <= 5, p and #p)
    -- a guildmate's track fills their unit (it had no place), aligned to my start
    local enc, t = FR.Encoder(), {}
    for i = 1, 6 do t[i] = enc(50 + i, 60, 20) end
    local body = string.format("1;%d;36;1;1;WARRIOR;%s", F.NOW + 2, table.concat(t, ";"))
    eq(FR.OnShare("P1-Realm", body), true)
    local u = list()[1].u[2]
    eq(u.s, "c"); eq(u.g, 1)
    local xs = FR.Decode(u.d)
    eq(xs[1], nil); eq(xs[5], 51, "2 s later at 2 Hz = sample 5")
    eq(FR.OnShare("P1-Realm", "1;x;bad"), false, "garbage dropped")
    local n0 = #list()[1].u
    eq(FR.OnShare("P4-Realm", body), false, "party4 is not a guildmate: never merged (its name would go up)")
    eq(list()[1].u[5].s, nil)
    eq(FR.OnShare("Stranger-Realm", body), false, "a guildmate who was not in my group: no new unit")
    eq(#list()[1].u, n0)
    eq(FR.OnShare("Zed-Realm", string.format("1;%d;99;1;1;MAGE;1,1", F.NOW)), false, "another instance")
end

function T.test_merge_refuses_an_ambiguous_first_name()
    local _, FR = setup()
    G.pos.player = { 5, 5 }
    G.secret.party1, G.secret.party2, G.secret.party3 = true, true, true
    FR.Start("Smite", 1, F.NOW); FR.Tick(); FR.Tick(); FR.Stop(1)
    local f = list()[1]
    f.u[3].n = "P1 Other" -- two guildmates whose first name is P1
    local body = string.format("1;%d;36;1;1;WARRIOR;1,1;2,2", F.NOW)
    eq(FR.OnShare("P1-Realm", body), false, "whose track it is cannot be told")
    eq(f.u[2].s, nil); eq(f.u[3].s, nil)
    eq(FR.Merge(nil, { inst = 36, t = F.NOW, e = 1, d = "1,1", hz = 2 }), false, "no sender")
end

function T.test_no_share_when_the_game_gave_group_places()
    local _, FR = setup()
    G.pos.player, G.pos.party1 = { 1, 1 }, { 2, 2 }
    FR.Start("Smite", 1); FR.Tick(); FR.Stop(1)
    eq(#G.after, 0)
end

function T.test_view_prepare_and_for_run()
    local _, FR = setup()
    G.pos.player, G.pos.party1 = { 0, 0 }, { 10, 20 }
    FR.Start("Smite", 1, 5000); FR.Tick(); G.hp.party1 = 0; FR.Tick(); FR.Stop(1)
    eq(#FR.ForRun({ start = 4900, when = 5100 }), 1); eq(#FR.ForRun({ start = 9000, when = 9100 }), 0)
    local P = FR.Prepare(list()[1])
    eq(#P.units, 5); eq(#P.deaths, 1); eq(P.deaths[1][2], 2)
    local x1, y1 = FR.Project(P, 10, 20, 100, 100) -- north-west corner: up and left
    local x2, y2 = FR.Project(P, 0, 0, 100, 100)
    assert(x1 < x2 and y1 < y2, string.format("%s %s %s %s", x1, y1, x2, y2))
end

function T.test_raid_40_tick_cost()
    local _, FR = setup({ n = 40, raid = true })
    for i = 1, 40 do G.pos["raid" .. i] = { i, i } end
    G.pos.player = { 0, 0 }
    FR.Start("Ragnaros", 672)
    eq(G.tickers[1].dt, 1, "1 Hz in a raid")
    local n = 800
    local t0 = os.clock()
    for k = 1, n do
        for i = 2, 40 do local p = G.pos["raid" .. i]; if k % 3 == 0 then p[1] = p[1] + 1 end end
        FR.Tick()
    end
    local us = (os.clock() - t0) / n * 1e6
    FR.Stop(1)
    io.write(string.format("fight replay: %.0f us per tick, 40 units (mock, luajit)", us) .. "\n")
    assert(us < 2000, us)
    local f = list()[1]
    local bytes = 0
    for _, u in ipairs(f.u) do bytes = bytes + #u.d end
    io.write(string.format("fight replay: %d samples x 40 units = %d bytes", n, bytes) .. "\n")
end

return F.wrap(T)
