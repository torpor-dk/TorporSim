-- standalone: luajit addon/tests/track_test.lua
local here = ((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or ".") .. "/.."
local now, power, powermax = 0, 5000, 5000
function GetTime() return now end
function UnitPower() return power end
function UnitPowerMax() return powermax end
local frames = {}
local function newFrame()
  local f = {text = "", shown = false, scripts = {}}
  return setmetatable(f, {__index = function(t, k)
    if k == "SetText" then return function(s, x) s.text = x end end
    if k == "GetText" then return function(s) return s.text end end
    if k == "Show" then return function(s) s.shown = true end end
    if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
    if k == "GetCenter" then return function() return 100, 100 end end
    if k == "GetWidth" then return function() return 140 end end
    return function(s) return s end
  end})
end
function CreateFrame() local f = newFrame(); frames[#frames + 1] = f; return f end
UIParent, Minimap = newFrame(), newFrame()
function GetCursorPosition() return 0, 0 end
SlashCmdList = {}
-- fake T11 producer; real one when SUPERLITE_REAL=1 (loaded from addon/TorporSim)
TorporSim = {}
loadfile(here .. "/TorporSim/Json.lua")("TorporSim", TorporSim) -- Safe/Guard live here
loadfile(here .. "/TorporSim/Theme.lua")("TorporSim", TorporSim)
if os.getenv("SUPERLITE_REAL") == "1" then
  loadfile(here .. "/TorporSim/Export.lua")("TorporSim", TorporSim)
else
  last = nil
  function TorporSim.BuildExport(o) last = o; return "EXPORT" end
end
dofile(here .. "/TorporSim/Track.lua")
dofile(here .. "/TorporSim/UI.lua")
local T = TorporSim.Track
TorporSimDB = nil -- other test files leave theirs behind
local function fight(dur, from, oomAt)
  TorporSimDB = TorporSimDB or {}
  power = from; T.OnEvent("PLAYER_REGEN_DISABLED")
  for t = 0.5, dur, 0.5 do
    now = now + 0.5
    power = (oomAt and t >= oomAt) and 0 or from - math.floor(from * t / (dur * 2))
    T.OnUpdate(0.5)
  end
  T.OnEvent("PLAYER_REGEN_ENABLED")
end
local function eq(a, b, m) if a ~= b then error((m or "") .. " got " .. tostring(a) .. " want " .. tostring(b), 2) end end

fight(120, 5000, 100)
local e = T.Log()[1]
eq(e.duration, 120, "duration"); eq(e.manaStart, 5000, "start"); eq(e.oomAt, 100, "oomAt"); eq(e.manaMin, 0, "min")
assert(e.spentPerSec > 0)

TorporSimDB.manaLog = nil
for i = 1, 25 do fight(2, 5000 + i) end
eq(#T.Log(), 20, "capped_20"); eq(T.Log()[20].manaStart, 5025, "newest kept")
eq(T.Log()[1].oomAt, nil, "no oom")

-- furyvein absent: probe and export must not error
assert(FuryveinJackpotDB == nil)
local S = SlashCmdList.TORPORSIM
assert(S, "slash registered"); eq(SLASH_TORPORSIM1, "/tsim")
S("probe"); assert(TorporSim.UI.edit.text:find("FuryveinJackpotDB"), "probe lists furyvein")

if not os.getenv("SUPERLITE_REAL") then
  S("export"); eq(last.bags, nil); eq(TorporSim.UI.edit.text, "EXPORT")
  S("bags"); eq(last.bags, true)
  S("|cff0070dd|Hitem:19019::::::::60|h[Thunderfury]|h|r"); assert(last.items[1]:find("Hitem:19019"))
end
-- potion/rune gains (single gain > 250) are not regen: counted in bigGains, left out of regenPerSec
TorporSimDB.manaLog = nil
power = 2000; T.OnEvent("PLAYER_REGEN_DISABLED")
now = now + 0.5; power = 2010; T.OnUpdate(0.5) -- +10 regen
now = now + 0.5; power = 3210; T.OnUpdate(0.5) -- +1200 potion
now = now + 9; T.OnEvent("PLAYER_REGEN_ENABLED")
e = T.Log()[1]
eq(e.bigGains, 1, "bigGains"); eq(e.regenPerSec, 1, "regen without potion") -- 10 / 10 s
print("ok")
