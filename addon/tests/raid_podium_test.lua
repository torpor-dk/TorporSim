-- raid podium: raid roster, top 3 + your placement, boss-kill toast, raid run record, guild-run detection, upload fields. luajit addon/tests/raid_podium_test.lua
local here = ((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or ".") .. "/.."
local T = {}
local STUBS = { "IsInRaid", "GetNumGroupMembers", "UnitExists", "UnitName", "UnitClass", "UnitIsUnit", "UnitIsInMyGuild", "IsInGuild", "C_DamageMeter", "Enum",
  "GetRealmName", "GetInstanceInfo", "time", "InCombatLockdown", "CreateFrame", "UIParent", "C_Timer", "TorporSimCharDB", "UnitIsDeadOrGhost" }
local CLASSES = { "WARRIOR", "PRIEST", "MAGE", "ROGUE", "HUNTER", "DRUID", "SHAMAN", "WARLOCK", "PALADIN" }

-- 20 in the raid; raid7 is you ("Me"), dps = (21 - i) * 1000 so you are #7; heal only on raid2 / raid9 / raid7; the first 12 are guildies
local function raid(n, guildies)
  local u = {}
  for i = 1, n do u["raid" .. i] = { name = i == 7 and "Me" or ("R" .. i), class = CLASSES[(i - 1) % #CLASSES + 1], dmg = (21 - i) * 1000, heal = (i == 2 and 5000 or i == 9 and 3000 or i == 7 and 100 or 0), guild = i <= guildies } end
  _G.IsInRaid = function() return true end
  _G.GetNumGroupMembers = function() return n end
  local function of(x) return x == "player" and u.raid7 or u[x] end
  _G.UnitExists = function(x) return of(x) ~= nil end
  _G.UnitName = function(x) return of(x) and of(x).name end
  _G.UnitClass = function(x) return of(x).class, of(x).class end
  _G.UnitIsUnit = function(a, b) return of(a) == of(b) end
  _G.UnitIsInMyGuild = function(x) return of(x) and of(x).guild end
  _G.IsInGuild = function() return true end
  _G.GetRealmName = function() return "Realm" end
  _G.Enum = { DamageMeterType = { DamageDone = 0, HealingDone = 1, DamageTaken = 2, Interrupts = 3, Dispels = 4 }, DamageMeterSessionType = { Overall = 0, Current = 1 } }
  local calls = 0
  _G.C_DamageMeter = { IsDamageMeterAvailable = function() return true end, GetCombatSessionFromType = function(sess, attr)
    calls = calls + 1
    local src = {}
    for i = 1, n do
      local m = u["raid" .. i]
      local v = attr == 0 and m.dmg or attr == 1 and m.heal or 0
      if sess == 1 then v = math.floor(v / 10) end -- the boss fight: a tenth of the run
      if _G.InCombatLockdown and _G.InCombatLockdown() then v = nil end -- secret in combat: NoSecret reads nothing
      src[#src + 1] = { name = m.name, classFilename = m.class, totalAmount = v }
    end
    return { combatSources = src }
  end }
  return u, function() return calls end
end
local function clear() for _, k in ipairs(STUBS) do _G[k] = nil end end

local function load(extra)
  local ns = {}
  _G.TorporSim = ns
  _G.TorporSimDB = {}
  for _, f in ipairs({ "Compat", "Awards", "RunCard", "Consent" }) do assert(loadfile(here .. "/TorporSim/" .. f .. ".lua"))("TorporSim", ns) end
  for _, f in ipairs(extra or {}) do assert(loadfile(here .. "/TorporSim/" .. f .. ".lua"))("TorporSim", ns) end
  return ns
end

function T.test_raid_roster_top3_and_your_placement()
  local ns = load()
  local AW = ns.Awards
  raid(20, 12)
  local units, isRaid = AW.Units()
  assert(isRaid and #units == 20)
  local ms, r = AW.Snapshot({ deaths = {}, loots = {} })
  assert(r == true and #ms == 20, #ms)
  assert(ms[1].me and ms[1].name == "Me", "you first, once (raid7 is not added twice)")
  local pod, me = AW.Podium(ms)
  assert(#pod.dmg == 3 and pod.dmg[1].name == "R1" and pod.dmg[1].v == 20000 and pod.dmg[3].name == "R3", pod.dmg[1].name)
  assert(me.dmg.rank == 7 and me.dmg.n == 20, me.dmg.rank)
  assert(#pod.heal == 3 and pod.heal[1].name == "R2" and me.heal.rank == 3 and me.heal.n == 3)
  assert(pod.taken == nil, "no numbers: no podium line")
  assert(AW.PlaceText(me):find("#7 of 20 damage", 1, true), AW.PlaceText(me))
  assert(AW.IsGuildRun(ms, true), "12 of 20 guildies")
  clear()
end

function T.test_guild_run_rules()
  local AW = load().Awards
  local function ms(n, g) local l = {} for i = 1, n do l[i] = { name = "x" .. i, guild = i <= g or nil } end return l end
  assert(AW.IsGuildRun(ms(5, 3), false) and not AW.IsGuildRun(ms(5, 2), false))
  assert(AW.IsGuildRun(ms(20, 10), true) and not AW.IsGuildRun(ms(20, 9), true) and not AW.IsGuildRun(ms(1, 1), true))
end

function T.test_paint_raid_three_models_only()
  local ns = load()
  raid(20, 12)
  local made = {}
  local function frame()
    return setmetatable({}, { __index = function(t, k)
      if not k:match("^[A-Z]") then return nil end
      if k == "CreateTexture" or k == "CreateFontString" then return function() return frame() end end
      if k == "GetWidth" then return function() return 600 end end
      return function() end
    end })
  end
  _G.UnitIsVisible = function() return true end
  _G.InCombatLockdown = function() return false end
  _G.CreateFrame = function(kind) local f = frame(); if kind == "PlayerModel" then made[#made + 1] = f end return f end
  local ms = ns.Awards.Snapshot({ deaths = {}, loots = {} })
  local rec = { members = ms, raid = true, dead = 1, total = 1 }
  rec.awards = ns.Awards.Compute(rec)
  assert(#rec.awards == 20)
  local card = frame()
  ns.Awards.Paint(card, rec, 10)
  assert(#made == 3 and #card.cols == 3, #made)
  _G.UnitIsVisible = nil
  clear()
end

function T.test_boss_toast_and_raid_run_record()
  local ns = load()
  _G.TorporSimCharDB = {}
  assert(loadfile(here .. "/TorporSim/Tracker.lua"))("TorporSim", ns)
  local TR = ns.Tracker
  local _, calls = raid(20, 12)
  local clock = 1000
  _G.time = function() return clock end
  ns.Instances = { [409] = { "Molten Core", { { 1, "Lucifron", {} }, { 2, "Ragnaros", {} } } } }
  _G.GetInstanceInfo = function() return "Molten Core", "raid", 0, "", 40, 0, false, 409 end
  local combat = false
  _G.InCombatLockdown = function() return combat end
  local r = TR.Enter()
  assert(r and r.zone == 409)
  TR.OnEvent("ENCOUNTER_END", 1, "Ragnaros", 0, 20, 0) -- a wipe
  -- Lucifron dies in combat: nothing is read until combat ends
  combat = true; clock = 1300
  local before = calls()
  TR.OnEvent("ENCOUNTER_END", 1, "Lucifron", 0, 20, 1)
  assert(calls() == before and r.podFor == "Lucifron", "no meter reads in combat")
  combat = false
  TR.OnEvent("PLAYER_REGEN_ENABLED")
  local p = r.bossPods and r.bossPods[1]
  assert(p and p.boss == "Lucifron" and #p.dmg == 3 and p.dmg[1].name == "R1" and p.dmg[1].v == 2000 and p.heal[1].name == "R2", "boss podium")
  local lines = TR.ToastLines(p)
  assert(lines[1] == "Lucifron" and lines[2]:find("1. R1 2000", 1, true) and lines[3]:find("Healing", 1, true), lines[2])
  -- last boss dies in combat: the card is made at once (numbers secret), then filled in out of combat
  clock = 2800; combat = true
  TR.OnEvent("ENCOUNTER_END", 2, "Ragnaros", 0, 20, 1)
  local rec = TorporSimCharDB.runs[1]
  assert(rec.raid and next(rec.podium) == nil, "in combat: no numbers yet")
  local tr = TorporSimDB.chars["Me-Realm"].trophies
  tr[#tr + 1] = { id = "imported", when = rec.when, src = "podium" } -- an imported trophy of the same second stays
  combat = false
  TR.OnEvent("PLAYER_REGEN_ENABLED")
  rec = TorporSimCharDB.runs[1]
  local want, mine, kept = 0, 0, false
  for _, sl in ipairs(ns.RunCard.Entry(rec).slots) do if sl.me and sl.stat then want = want + 1 end end
  for _, t in ipairs(tr) do if t.when == rec.when then if t.src then kept = true else mine = mine + 1 end end end
  assert(mine == want and kept, "one trophy per run after the re-read: " .. want .. " " .. mine)
  assert(rec.raid and rec.size == 20 and rec.guild and rec.dead == 2 and rec.wipes == 1 and rec.secs == 1800, tostring(rec.size))
  assert(rec.podium.dmg[1].name == "R1" and rec.place.dmg.rank == 7)
  assert(#rec.bossPods == 2 and rec.bossPods[2].boss == "Ragnaros")
  local lines2, txt = TR.CardLines(rec), {}
  for _, l in ipairs(lines2) do txt[#txt + 1] = l[1] end
  txt = table.concat(txt, "\n")
  assert(txt:find("Damage: 1. R1", 1, true) and txt:find("#7 of 20 damage", 1, true), txt)
  local e = TorporSimDB.chars["Me-Realm"].runs[1]
  assert(e.raid and e.size == 20 and e.guild and e.wipes == 1 and e.bosses == 2 and e.dur == 1800 and #e.slots == 20)
  assert(e.podium.dmg[1].guild == true and #e.bossPods == 2 and e.bossPods[1].dmg[1].guild == true)
  for _, s in ipairs(e.slots) do assert(type(s.guild) == "boolean") end
  local hist = ns.RunCard.RunLines(1)[1]
  assert(hist:find("[Raid 20] Molten Core", 1, true) and hist:find("1 wipes", 1, true) and hist:find("guild run", 1, true), hist)
  clear(); ns.Instances = nil
end

function T.test_no_meter_falls_back_and_loot_hook()
  local ns = load()
  raid(5, 5)
  _G.C_DamageMeter = nil
  assert(ns.Awards.BossPodium("X") == nil and ns.Awards.Meter("Overall", { "dmg" }) == nil)
  local ms = ns.Awards.Snapshot({ deaths = { R1 = 2 }, loots = {} })
  assert(#ms == 5 and next((ns.Awards.Podium(ms))) == nil)
  ns.Awards.AddCardLine(function(rec) return rec.rolls and ("John: won " .. rec.rolls) end)
  ns.Awards.AddCardLine(function() error("boom") end)
  local x = ns.Awards.CardExtra({ loot = { text = "you won 3" }, rolls = 3 })
  assert(#x == 1 and x[1][1] == "John: won 3", "rec.loot.text is drawn by Tracker.CardLines, not twice")
  assert(ns.Consent.TEXT.podium:find("only their class", 1, true))
  clear()
end

function T.test_raid_churn_capped_at_40()
  local ns = load()
  local u = raid(40, 40)
  local r = { deaths = {}, loots = {} }
  _G.time = function() return 100 end
  ns.Awards.Watch(r, 100)
  for i = 1, 40 do u["raid" .. i].name = "New" .. i end -- the whole raid swaps out (raid7 too, then back)
  u.raid7.name = "Me"
  ns.Awards.Watch(r, 200)
  local ms = ns.Awards.Snapshot(r)
  local away = 0
  for _, m in ipairs(ms) do if m.away then away = away + 1 end end
  assert(#ms == 40 and away == 0, #ms .. " " .. away)
  local n = 0
  for _ in pairs(r.away) do n = n + 1 end
  assert(n <= 60, n)
  clear()
end

return T
