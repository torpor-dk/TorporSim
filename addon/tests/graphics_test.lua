-- timer bar maths, trophy shelf layout, route pin kinds/anchor. Pure functions: no frames.
local here = ((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or ".") .. "/.."
local T = {}
local function load(...)
  local ns = {}
  _G.TorporSim = ns
  _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
  for _, f in ipairs({ ... }) do assert(loadfile(here .. "/TorporSim/" .. f .. ".lua"))("TorporSim", ns) end
  return ns
end
local function near(a, b) return math.abs(a - b) < 1e-6 end

function T.test_bar_fill_and_tint()
  local TR = load("Tracker").Tracker
  local f, c, tier = TR.BarFill(300, 1000)
  assert(near(f, 0.3) and tier == "gold" and near(c[1], 1) and math.abs(c[2] - 0xD5 / 255) < 0.01, tier)
  assert(select(3, TR.BarFill(700, 1000)) == "silver")
  assert(select(3, TR.BarFill(900, 1000)) == "bronze")
  local f2, c2, t2 = TR.BarFill(1500, 1000)
  assert(f2 == 1 and t2 == "over" and c2[1] == 1)
  assert(TR.BarFill(-5, 1000) == 0)
  assert(TR.BarFill(5, 0) == nil)
end

function T.test_bar_notch_x()
  local TR = load("Tracker").Tracker
  assert(near(TR.BarX(0, 512), 30) and near(TR.BarX(1, 512), 482))
  assert(near(TR.BarX(0.6, 512), 30 + 0.6 * 452))
  assert(near(TR.BarX(1, 256), 241))
end

function T.test_timer_lines_graphic_and_text_fallback()
  local TR = load("Tracker").Tracker
  local run = { zone = 36, t0 = 0, start = 100, deaths = {}, kills = {} }
  _G.time = function() return 700 end
  TR.SetPar({ [36] = { par = 1000, runs = 9 } })
  local text = TR.TimerLines(run)
  assert(#text == 2 and text[2][1]:find("medal_gold"))
  TR.graphic = true
  local g = TR.TimerLines(run)
  assert(#g == 4 and g[2].bar and g[2].bar.elapsed == 600 and g[2].bar.par == 1000 and not g[3].bar)
  TR.graphic = nil
  _G.time = nil
end

function T.test_shelf_rows_cols()
  local RC = load("Awards", "RunCard").RunCard
  assert(#RC.ShelfRows(0) == 0)
  local r = RC.ShelfRows(13)
  assert(#r == 3 and r[1][1] == 1 and r[1][2] == 6 and r[2][1] == 7 and r[3][1] == 13 and r[3][2] == 13)
  assert(#RC.ShelfRows(6) == 1 and #RC.ShelfRows(7) == 2)
  local row, col = RC.ShelfCell(7)
  assert(row == 2 and col == 1)
  row, col = RC.ShelfCell(12); assert(row == 2 and col == 6)
end

function T.test_shelf_items_icon_or_medal()
  local ns = load("Awards", "RunCard")
  _G.UnitName = function() return "Me" end; _G.GetRealmName = function() return "R" end
  local id = ns.Awards.CATALOGUE[1].id
  local e = ns.RunCard.Store and nil
  _G.TorporSimDB.chars = { ["Me-R"] = { trophies = { { id = "zzz_unknown", name = "Old", when = 86400, title = "Deadmines" }, { id = id, name = "N", when = 172800, title = "Wailing Caverns", stat = "5" } } } }
  local items = ns.RunCard.ShelfItems()
  assert(#items == 2 and items[1].tip[1] == "N" and items[1].tip[3] == "Wailing Caverns (5)" and items[1].tip[4])
  assert(items[2].icon:find("medal_bronze.tga") and items[2].tip[3] == "Deadmines")
  _G.UnitName, _G.GetRealmName = nil, nil
end

function T.test_pin_kind_mapping_and_anchor()
  local W = load("Way").Way
  for _, k in ipairs({ "pickup", "turnin", "objective", "travel", "boss", "entrance", "hearth", "train" }) do assert(W.PinKind(k) == k) end
  assert(W.PinKind("go") == "travel")
  assert(W.PinKind("weird") == "objective" and W.PinKind(nil) == "objective")
  assert(W.PinArt("hearth"):find("Media\\pin_hearth.tga", 1, true) and W.PinArt("train"):find("Media\\pin_train.tga", 1, true))
  assert(W.PinArt("go"):find("Media\\pin_travel.tga", 1, true) and W.PinArt("entrance"):find("Media\\map_dungeon.tga", 1, true))
  assert(W.PIN_ANCHOR == "BOTTOM")
  assert(W.PinSize(true) > W.PinSize(false))
  local st = W.RouteClean({ { n = 1, x = 10, y = 10, map = 1416, zone = "Alterac Mountains", kind = "go" } })
  assert(st[1].kind == "go")
end

function T.test_shelf_fills_row_with_ghosts_and_hints()
  local ns = load("Awards", "RunCard")
  _G.UnitName = function() return "Me" end; _G.GetRealmName = function() return "R" end
  _G.TorporSimDB.chars = { ["Me-R"] = { trophies = { { id = ns.Awards.CATALOGUE[1].id, name = "N", when = 1, title = "X" } } } }
  local s = ns.RunCard.Shelf()
  assert(#s % 6 == 0 and #s >= 6 and not s[1].empty)
  local hints = 0
  for i = 2, #s do assert(s[i].empty and s[i].icon:find("trophy_empty.tga", 1, true)); if s[i].tip[2] then hints = hints + 1 end end
  assert(hints == 2 and s[2].tip[1]:find("Next to earn", 1, true))
  _G.UnitName, _G.GetRealmName = nil, nil
end

return T
