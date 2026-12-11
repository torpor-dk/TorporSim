-- awards, run card strip, run storage, Podium import. Standalone: luajit addon/tests/awards_test.lua
local here = ((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or ".") .. "/.."
local T = {}
local function load()
  local ns = {}
  _G.TorporSim = ns
  _G.TorporSimDB = {}
  for _, f in ipairs({ "Compat", "Awards", "RunCard" }) do assert(loadfile(here .. "/TorporSim/" .. f .. ".lua"))("TorporSim", ns) end
  return ns
end
local function members()
  return {
    { name = "Me", class = "SHAMAN", unit = "player", me = true, dmg = 2e6, heal = 60000, taken = 290000, deaths = 0, loot = 2, ups = 1, int = 3, disp = 20 },
    { name = "Ann", class = "PRIEST", unit = "party1", dmg = 5e5, heal = 1e6, taken = 1e5, deaths = 0, loot = 7, ups = 0 },
    { name = "Bob", class = "WARRIOR", unit = "party2", dmg = 4e5, heal = 0, taken = 5e5, deaths = 3, loot = 0, ups = 0 },
    { name = "Cy", class = "HUNTER", unit = "party3", dmg = 9e5, heal = 0, taken = 4e3, deaths = 0, loot = 1, ups = 2 },
    { name = "Di", class = "DRUID", unit = "party4", dmg = 1e5, heal = 2e5, taken = 1e5, deaths = 1, loot = 0, ups = 0 },
  }
end

function T.test_one_award_per_member_and_catalogue()
  local ns = load()
  local rec = { members = members(), dead = 5, total = 5, secs = 600 }
  local a = ns.Awards.Compute(rec)
  assert(#a == 5, #a)
  local who = {}
  for _, x in ipairs(a) do assert(not who[x.who]); who[x.who] = x.id; assert(x.id:match("^[a-z0-9_]+$")) end
  assert(who.Me == "mvp" or who.Me == "topdog" or who.Me == "runnerup", who.Me)
  assert(({ faller = 1, wall = 1, twice = 1, rod = 1, hattrick = 1, glassjaw = 1, pincushion = 1 })[who.Bob], who.Bob)
  assert(#ns.Awards.CATALOGUE >= 80, #ns.Awards.CATALOGUE)
  local seen = {}
  for _, c in ipairs(ns.Awards.CATALOGUE) do assert(not seen[c.id], c.id); seen[c.id] = true end
  for _, c in ipairs(ns.Awards.CATALOGUE) do assert(c.id and c.name and c.desc and c.kind) end
end

function T.test_banner_and_text()
  local ns = load()
  local ms = members(); for _, m in ipairs(ms) do m.deaths = 0 end
  local rec = { members = ms, dead = 5, total = 5, secs = 600, kills = { a = 100, b = 130, c = 400 } }
  local b, fast = ns.Awards.Banner(rec)
  assert(b:find("FLAWLESS") and fast == 30, b)
  rec.awards = ns.Awards.Compute(rec)
  assert(#ns.Awards.Text(rec, 60) <= 60)
  assert(ns.Awards.Text(rec, 400):find("You"))
end

function T.test_center_order_and_layout()
  local ns = load()
  local o = ns.Awards.CenterOrder({ { name = "a" }, { name = "b" }, { name = "m", me = true }, { name = "c" }, { name = "d" } })
  assert(o[3].name == "m" and #o == 5)
  local xs, w = ns.Awards.Layout(5, 300)
  assert(w == 56 and xs[3] == 0 and xs[1] == -2 * w)
  local _, w2 = ns.Awards.Layout(5, 160) -- small UI: columns shrink, never below 34
  assert(w2 == 34)
end

function T.test_podium_order_and_steps()
  local ns = load()
  local A = ns.Awards
  local g = A.CATALOGUE[1]
  for _, c in ipairs(A.CATALOGUE) do if c.tier == "gold" then g = c; break end end
  local function aw(n, id, sc, me) return { name = n, id = id, score = sc, me = me } end
  local list = { aw("mvp", g.id, 5), aw("sil", "steady", 4), aw("bro", "steady", 3), aw("x", "steady", 1, true), aw("y", "steady", 1), aw("z", "steady", 1) }
  assert(A.Ranked(list))
  local o = A.CenterOrder(list)
  assert(#o == 6 and o[2].name == "sil" and o[3].name == "mvp" and o[4].name == "bro" and o[1].name == "x")
  list[3].score = 0 -- not ranked: back to "me" in the middle
  assert(not A.Ranked(list) and A.CenterOrder(list)[3].me)
  for _, w in ipairs({ 34, 56 }) do
    local S = A.Steps(w)
    assert(S.gold > S.side and S.side > S.floor and S.P > S.gold)
  end
end

local function frame()
  local f = { shown = false }
  return setmetatable(f, { __index = function(t, k)
    if not k:match("^[A-Z]") then return nil end
    if k == "CreateTexture" or k == "CreateFontString" then return function() return frame() end end
    if k == "SetShown" then return function(s, v) s.shown = v end end
    if k == "Show" then return function(s) s.shown = true end end
    if k == "Hide" then return function(s) s.shown = false end end
    if k == "GetWidth" then return function() return 300 end end
    return function() end
  end })
end

function T.test_paint_models_and_fallbacks()
  local ns = load()
  local made, combat, boom = {}, false, false
  _G.InCombatLockdown = function() return combat end
  _G.UnitExists = function() return true end
  _G.UnitIsVisible = function() return true end
  _G.CreateFrame = function(kind)
    local f = frame(); f.kind = kind
    if kind == "PlayerModel" then made[#made + 1] = f; f.SetUnit = function() if boom then error("no model") end f.unit = true end end
    return f
  end
  local rec = { members = members(), dead = 1, total = 1 }
  rec.awards = ns.Awards.Compute(rec)
  local card = frame()
  assert(ns.Awards.Paint(card, rec, 20) > 0)
  assert(#made == 5)
  for _, c in ipairs(card.cols) do assert(c.ok) end
  combat = true; made = {}
  card = frame(); ns.Awards.Paint(card, rec, 20)
  assert(#made == 0) for _, c in ipairs(card.cols) do assert(not c.ok and c.icon.shown) end
  combat, boom = false, true
  card = frame(); ns.Awards.Paint(card, rec, 20)
  for _, c in ipairs(card.cols) do assert(not c.ok) end
  assert(ns.Awards.Paint(frame(), { awards = {} }, 0) == 0)
  _G.CreateFrame, _G.InCombatLockdown, _G.UnitExists, _G.UnitIsVisible = nil
end

function T.test_store_trophies_and_cap()
  local ns = load()
  _G.UnitName = function() return "Me" end
  _G.GetRealmName = function() return "Realm" end
  local rec = { members = members(), dead = 5, total = 5, secs = 600, name = "Deadmines", zone = 7, inst = 36, when = 1000 }
  rec.awards = ns.Awards.Compute(rec)
  local e = ns.RunCard.Store(rec)
  ns.RunCard.Store(rec) -- same id replaces
  local c = TorporSimDB.chars["Me-Realm"]
  assert(#c.runs == 1 and c.runs[1].id == "36-1000" and c.runs[1].src == "ts" and #c.runs[1].slots == 5)
  for _, sl in ipairs(c.runs[1].slots) do assert(sl.award.tier) end
  assert(#c.trophies >= 1 and c.trophies[1].title == "Deadmines")
  for i = 1, 210 do rec.when = 2000 + i; ns.RunCard.Store(rec) end
  assert(#c.runs == 200)
  assert(#ns.RunCard.RunLines(5) == 5)
  _G.UnitName, _G.GetRealmName = nil
end

function T.test_podium_import_once()
  local ns = load()
  _G.UnitName = function() return "Me" end
  _G.GetRealmName = function() return "Realm" end
  local P = { trophies = { { id = "hotstart", name = "Hot Start", inst = "3039:0", place = "Krol'dok", when = 5, stat = "x" } },
    history = { { title = "Krol'dok Stronghold", inst = "3039:0", when = 5, sub = "over time  ·  5 bosses down  ·  46:30  ·  0 deaths", banner = "FLAWLESS RUN  ·  nobody died",
      slots = { { name = "Me", class = "SHAMAN", me = true, stat = "s", award = { id = "Hot Start", name = "Hot Start" } } } } } }
  assert(ns.RunCard.ImportPodium(P) == 2)
  local r = TorporSimDB.chars["Me-Realm"].runs[1]
  assert(r.src == "podium" and r.dur == 2790 and r.bosses == 5 and r.deaths == 0 and r.flawless and r.inst == 3039 and r.slots[1].award.id == "hotstart")
  assert(ns.RunCard.ImportPodium(P) == 0)
  _G.UnitName, _G.GetRealmName = nil
end

function T.test_chars_cache_keeps_history_and_all_reads_cards()
  local ns = load()
  _G.UnitName = function() return "Me" end
  _G.GetRealmName = function() return "Realm" end
  assert(loadfile(here .. "/TorporSim/Chars.lua"))("TorporSim", ns)
  TorporSimDB.chars = { ["Me-Realm"] = { runs = { { id = "x-1", slots = {} } } } }
  TorporSimCharDB = { runs = { { zone = 1 } }, run = nil }
  ns.Chars.Cache()
  local e = TorporSimDB.chars["Me-Realm"]
  assert(e.runs[1].id == "x-1" and e.cards[1].zone == 1)
  TorporSimCharDB, _G.UnitName, _G.GetRealmName = nil
end

function T.test_dungeon_page_sections_and_settings_default()
  local ns = load()
  _G.UnitName = function() return "Me" end
  _G.GetRealmName = function() return "Realm" end
  ns.RunCard.Store({ members = members(), dead = 1, total = 1, secs = 60, name = "Deadmines", zone = 7, when = 5, awards = ns.Awards.Compute({ members = members() }) })
  local s = ns.RunCard.Sections()
  assert(s[1].key == "trophies" and s[2].key == "runs" and #s[2].rows == 1)
  assert(ns.RunCard.Enabled() == true)
  _G.UnitName, _G.GetRealmName = nil
end

local function tracker()
  local ns = load()
  _G.TorporSimCharDB = {}
  assert(loadfile(here .. "/TorporSim/Tracker.lua"))("TorporSim", ns)
  return ns, ns.Tracker
end

function T.test_timer_tier_bar_and_splits()
  local ns, TR = tracker()
  assert(TR.Tier(590, 1000) == "gold" and TR.Tier(700, 1000) == "silver" and TR.Tier(1000, 1000) == "bronze" and TR.Tier(1001, 1000) == nil and TR.Tier(5, nil) == nil)
  local b = TR.BarState(700, 1000)
  assert(b.segments[1].left == -100 and b.segments[2].left == 100 and b.segments[3].left == 300 and not b.over)
  assert(b.segments[1].frac == 0 and b.segments[2].frac == 0.5 and b.segments[3].frac == 1)
  assert(TR.BarState(1100, 1000).over == 100 and TR.BarState(5, 0) == nil)
  assert(TR.SplitText("Boss", 520, { splits = { Boss = 547 } }) == "[8:40] Boss (-0:27)")
  assert(TR.SplitText("Boss", 520, nil) == "[8:40] Boss")
end

function T.test_timer_lines_par_provisional_and_toggle()
  local ns, TR = tracker()
  local run = { zone = 36, t0 = 0, start = 100, deaths = { Bob = 2 }, kills = {} }
  _G.time = function() return 700 end
  TR.SetPar({ [36] = { par = 1000, runs = 2 } })
  local l = TR.TimerLines(run)
  assert(l[1][1]:find("2 deaths") and l[1][1]:find("10:00") and l[1][1]:find("16:40") and l[1][1]:find("provisional"), l[1][1])
  assert(#l == 2)
  ns.Settings = { Get = function(k) return k ~= "timer" end }
  assert(#TR.TimerLines(run) == 0)
  _G.time = nil
end

function T.test_afk_pools_seed_never_mvp()
  local ns = load()
  local AW = ns.Awards
  for _, k in ipairs({ "left", "dc", "afk" }) do
    local p, seen = AW.AFK_POOL[k], {}
    assert(#p >= 25)
    for _, e in ipairs(p) do assert(e:match("^.+|.+$"), e); assert(not seen[e]); seen[e] = true end
  end
  local a1, d1 = AW.AfkPick("left", 1234, "Bob")
  local a2, d2 = AW.AfkPick("left", 1234, "Bob")
  assert(a1 == a2 and d1 == d2 and a1 and d1)
  local diff = false
  for i = 1, 20 do if AW.AfkPick("dc", i, "Bob") ~= AW.AfkPick("dc", 1, "Bob") then diff = true end end
  assert(diff)
  assert(AW.ART.afk_left == "afk_left" and AW.ART.afk_dc == "afk_dc" and AW.ART.afk_afk == "afk_afk")
  assert(AW.Tier("afk_dc") == "bronze")
  local ms = members()
  ms[2].away, ms[2].secs = "left", 300 -- Ann would be MVP-ish (heal) but left
  ms[3].away, ms[3].secs = "afk", 90
  local out = AW.Compute({ members = ms, t0 = 55, dead = 5, total = 5, secs = 600 })
  assert(#out == 5)
  local by = {}
  for _, x in ipairs(out) do by[x.who] = x end
  assert(by.Ann.id == "afk_left" and by.Bob.id == "afk_afk")
  assert(by.Ann.name == (AW.AfkPick("left", 55, "Ann")))
  for _, x in ipairs(out) do if x.who ~= "Ann" and x.who ~= "Bob" then assert(not x.id:match("^afk")) end end
  assert(by.Ann.class == "PRIEST")
end

function T.test_afk_detection_with_stubbed_events()
  local ns = load()
  local AW = ns.Awards
  local clock, units = 1000, {}
  local function set(u, v) units[u] = v end
  set("party1", { name = "Ann", class = "PRIEST", on = true, afk = false })
  set("party2", { name = "Bob", class = "WARRIOR", on = true, afk = false })
  set("party3", { name = "Cy", class = "HUNTER", on = true, afk = false })
  set("party4", { name = "Di", class = "DRUID", on = true, afk = false })
  _G.time = function() return clock end
  _G.UnitExists = function(u) return units[u] ~= nil end
  _G.UnitName = function(u) return units[u].name end
  _G.UnitClass = function(u) return units[u].class, units[u].class end
  _G.UnitIsConnected = function(u) return units[u].on end
  _G.UnitIsAFK = function(u) return units[u].afk end
  local r = { t0 = 1000, deaths = {} }
  AW.Watch(r, clock)
  clock = 1010; units.party1 = nil              -- Ann leaves the group
  AW.Watch(r, clock)
  units.party2.on = false; AW.Watch(r, clock)   -- Bob offline for 100 s
  clock = 1110; AW.Watch(r, clock)
  units.party3.afk = true; AW.Watch(r, clock)   -- Cy afk 30 s only, then back
  clock = 1140; units.party3.afk = false; AW.Watch(r, clock)
  units.party4.afk = true; AW.Watch(r, clock)   -- Di afk 80 s, still afk at the end
  clock = 1220
  local k = function(n) return AW.AwayKind(r.away[n], clock) end
  AW.Watch(r, clock)
  assert(k("Ann") == "left")
  assert(k("Bob") == "dc")
  assert(k("Cy") == nil)
  local kd, secs = k("Di"); assert(kd == "afk" and secs == 80, tostring(secs))
  assert(r.away.Ann.class == "PRIEST")
  -- Snapshot adds the one who left (no unit) and flags the others
  units.party1 = nil
  local ms = AW.Snapshot(r)
  local by = {}
  for _, m in ipairs(ms) do by[m.name] = m end
  assert(by.Ann and by.Ann.away == "left" and by.Ann.unit == nil and by.Ann.class == "PRIEST")
  assert(by.Bob.away == "dc" and by.Di.away == "afk" and by.Cy.away == nil)
  for _, f in ipairs({ "time", "UnitExists", "UnitName", "UnitClass", "UnitIsConnected", "UnitIsAFK" }) do _G[f] = nil end
end

return T
