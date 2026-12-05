-- TorporSim fight tracker: mana per fight, last 20 kept in TorporSimDB.manaLog
TorporSim = TorporSim or {}
local Track = {}
TorporSim.Track = Track
local MAX, BIG, cur, acc = 20, 250, nil, 0 -- BIG: a single gain above this is a potion/rune, the engine adds those itself

function Track.Log()
  TorporSimDB = TorporSimDB or {}
  TorporSimDB.manaLog = TorporSimDB.manaLog or {}
  return TorporSimDB.manaLog
end

local function pw(f)
  if type(f) ~= "function" then return 0 end
  local ok, v = pcall(f, "player", 0)
  return ok and tonumber(v) or 0
end
local function now() local ok, v = pcall(GetTime); return ok and tonumber(v) or 0 end

local function sample()
  local p, max = pw(UnitPower), pw(UnitPowerMax)
  if p < cur.manaMin then cur.manaMin = p end
  local d = p - cur.last
  if d < 0 then cur.spent = cur.spent - d elseif d > BIG then cur.big = cur.big + 1 -- ponytail: a potion hidden by same-sample spending is counted as regen
  else cur.regen = cur.regen + d end
  cur.last = p
  if not cur.oomAt and max > 0 and p < max * 0.05 then cur.oomAt = now() - cur.t0 end
end

function Track.OnEvent(event)
  if event == "PLAYER_REGEN_DISABLED" then
    local p = pw(UnitPower)
    cur = {t0 = now(), manaStart = p, manaMin = p, last = p, spent = 0, regen = 0, big = 0}
    acc = 0
  elseif event == "PLAYER_REGEN_ENABLED" and cur then
    sample()
    local d = now() - cur.t0
    local log = Track.Log()
    log[#log + 1] = {duration = d, manaStart = cur.manaStart, manaMin = cur.manaMin, oomAt = cur.oomAt,
      spentPerSec = d > 0 and cur.spent / d or 0, regenPerSec = d > 0 and cur.regen / d or 0, bigGains = cur.big}
    while #log > MAX do table.remove(log, 1) end
    cur = nil
  end
end

function Track.OnUpdate(elapsed)
  if not cur then return end
  acc = acc + elapsed
  if acc >= 0.5 then acc = 0; sample() end
end

if CreateFrame then
  local f = CreateFrame("Frame")
  f:RegisterEvent("PLAYER_REGEN_DISABLED")
  f:RegisterEvent("PLAYER_REGEN_ENABLED")
  f:SetScript("OnEvent", function(_, ev) Track.OnEvent(ev) end)
  f:SetScript("OnUpdate", function(_, el) Track.OnUpdate(el) end)
end
