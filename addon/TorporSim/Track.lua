-- TorporSim fight tracker: mana per fight, last 20 kept in TorporSimDB.manaLog
-- UnitPower is a secret value in combat on some clients (compare/arith raises): reads go through ns.Safe. A fight whose power
-- turns out secret stops the OnUpdate sampler, is logged with secret=true and keeps only what is readable (duration, manaStart
-- from the last out-of-combat reading, manaEnd at PLAYER_REGEN_ENABLED).
TorporSim = TorporSim or {}
local ns = TorporSim
local Track = {}
ns.Track = Track
local MAX, BIG, cur, acc, ooc, frame = 20, 250, nil, 0, nil, nil -- BIG: a single gain above this is a potion/rune, the engine adds those itself

function Track.Log()
  TorporSimDB = TorporSimDB or {}
  TorporSimDB.manaLog = TorporSimDB.manaLog or {}
  return TorporSimDB.manaLog
end

-- player power as a plain number; nil when secret or the API is missing
local function pw(f)
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, "player", 0)
  return ok and ns.Safe(v) or nil
end
local function now() local ok, v = pcall(GetTime); return ok and ns.Safe(v) or 0 end

local function stop() if frame then frame:SetScript("OnUpdate", nil) end end
local function arm()
  if frame then frame:SetScript("OnUpdate", ns.Guard("Track.OnUpdate", function(_, el) Track.OnUpdate(el) end, stop)) end
end

local function sample()
  local p, max = pw(UnitPower), pw(UnitPowerMax)
  if not p then cur.secret = true; stop(); return end
  if p < cur.manaMin then cur.manaMin = p end
  local d = p - cur.last
  if d < 0 then cur.spent = cur.spent - d elseif d > BIG then cur.big = cur.big + 1 -- ponytail: a potion hidden by same-sample spending is counted as regen
  else cur.regen = cur.regen + d end
  cur.last = p
  if not cur.oomAt and max and max > 0 and p < max * 0.05 then cur.oomAt = now() - cur.t0 end
end

function Track.OnEvent(event)
  if event == "PLAYER_REGEN_DISABLED" then
    local p = pw(UnitPower)
    cur = {t0 = now(), manaStart = p or ooc, manaMin = p, last = p, spent = 0, regen = 0, big = 0, secret = not p or nil}
    acc = 0
    if p then arm() else stop() end
  elseif event == "PLAYER_REGEN_ENABLED" and cur then
    stop()
    if not cur.secret then sample() end
    local d = now() - cur.t0
    local log = Track.Log()
    if cur.secret then
      ooc = pw(UnitPower) or ooc
      log[#log + 1] = {duration = d, manaStart = cur.manaStart, manaEnd = ooc, secret = true}
    else
      log[#log + 1] = {duration = d, manaStart = cur.manaStart, manaMin = cur.manaMin, oomAt = cur.oomAt, manaEnd = cur.last,
        spentPerSec = d > 0 and cur.spent / d or 0, regenPerSec = d > 0 and cur.regen / d or 0, bigGains = cur.big}
      ooc = cur.last
    end
    while #log > MAX do table.remove(log, 1) end
    cur = nil
  elseif not cur and (event == "UNIT_POWER_UPDATE" or event == "PLAYER_ENTERING_WORLD") then
    ooc = pw(UnitPower) or ooc -- the last out-of-combat reading: manaStart of a fight whose power is secret
  end
end

function Track.OnUpdate(elapsed)
  if not cur or cur.secret then return end
  acc = acc + elapsed
  if acc >= 0.5 then acc = 0; sample() end
end

if CreateFrame then
  local f = CreateFrame("Frame")
  frame = f
  f:RegisterEvent("PLAYER_REGEN_DISABLED")
  f:RegisterEvent("PLAYER_REGEN_ENABLED")
  f:RegisterEvent("PLAYER_ENTERING_WORLD")
  pcall(f.RegisterUnitEvent, f, "UNIT_POWER_UPDATE", "player") -- unknown event names raise on some clients
  f:SetScript("OnEvent", ns.Guard("Track.OnEvent", function(_, ev) Track.OnEvent(ev) end))
end
