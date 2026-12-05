-- TorporSim: /tsim raid. Inspects the raid/party members in range one at a time (NotifyInspect -> INSPECT_READY, throttled,
-- timeout per member), skips members out of range or offline, reports progress in chat and exports everyone as one
-- TSIM-RAID1 string (docs/addon-strings.md). Inspecting is not a protected action; nothing is sent to chat channels.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local R = {}
ns.Raid = R

local DELAY, TIMEOUT = 1.5, 4 -- seconds between inspects; seconds to wait for INSPECT_READY

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a, b, c, d = pcall(f, ...)
    if ok then return NS(a), NS(b), NS(c), NS(d) end
end
local function after(sec, fn)
    local T = _G.C_Timer
    if T and T.After then T.After(sec, fn) return true end
end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end

-- one member: {name, realm, class, level, race, talents, items = {{id, enchant, suffix, slot}}} (+ bags for yourself)
function R.Member(unit, inspect)
    local name, realm
    if unit == "player" then name, realm = pc(_G.UnitFullName, "player") end
    if not name then name, realm = pc(_G.UnitName, unit) end
    if not realm or realm == "" then realm = pc(_G.GetRealmName) end
    local _, cls = pc(_G.UnitClass, unit)
    local _, race = pc(_G.UnitRace, unit)
    if race == "Scourge" then race = "Undead" end
    local items = {}
    for _, it in ipairs(ns.CollectGear and ns.CollectGear(unit, true) or {}) do
        items[#items + 1] = { id = it.id, enchant = it.enchant, suffix = it.random_suffix, slot = it.slot }
    end
    local m = { name = name or "?", realm = realm or "", class = (cls or ""):lower(), level = tonumber((pc(_G.UnitLevel, unit))) or 0,
        race = race or "", items = items,
        talents = (inspect and ns.InspectTalents and ns.InspectTalents()) or (not inspect and ns.CollectTalents and ns.CollectTalents()) or "" }
    if unit == "player" and ns.CollectBags then
        m.bags = {}
        for _, it in ipairs(ns.CollectBags()) do
            m.bags[#m.bags + 1] = { id = it.id, enchant = it.enchant, suffix = it.random_suffix, count = it.count, loc = it.loc }
        end
    end
    return m
end

function R.Encode(members, at, by)
    local json = ns.Json.encode({ v = 1, at = at or pc(_G.time) or 0, by = by or "", members = members })
    return ns.PackString("TSIM-RAID1", json)
end

-- -> table | nil, error
function R.Decode(s)
    local json, err = ns.UnpackString(s, { "TSIM-RAID1" })
    if not json then return nil, err end
    local ok, t = pcall(ns.JsonDecode, json)
    if not ok or type(t) ~= "table" or t.v ~= 1 or type(t.members) ~= "table" then return nil, L["Not a TSIM-RAID1 string"] end
    return t
end

local function groupUnits()
    local n = tonumber((pc(_G.GetNumGroupMembers))) or 0
    local out = {}
    if pc(_G.IsInRaid) then for i = 1, n do out[#out + 1] = "raid" .. i end
    else for i = 1, math.max(0, n - 1) do out[#out + 1] = "party" .. i end end
    return out
end
-- 1 = inspect distance (28 yards)
local function inRange(u) return pc(_G.CheckInteractDistance, u, 1) and pc(_G.CanInspect, u) end

local run
function R.Running() return run end

function R.Finish()
    local r = run
    if not r then return end
    run = nil
    local me = (pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")
    R.last = R.Encode(r.members, nil, me)
    say("TorporSim raid: done, %d members exported (%d skipped)", #r.members, #r.skipped)
    local U = ns.UI
    if U and U.Show then U.Show(R.last, L["Raid export to wowsim.torpor.dk"]) end
end

function R.Next()
    local r = run
    if not r then return end
    local u = table.remove(r.queue, 1)
    if not u then return R.Finish() end
    local name = pc(_G.UnitName, u) or u
    if not inRange(u) then -- moved away since the start
        r.skipped[#r.skipped + 1] = name
        say("TorporSim raid: skipped %s (out of range)", name)
        return R.Next()
    end
    r.token = r.token + 1
    local tok = r.token
    r.pending = { unit = u, guid = pc(_G.UnitGUID, u), name = name }
    pc(_G.NotifyInspect, u)
    after(TIMEOUT, function()
        if run == r and r.token == tok and r.pending then
            r.skipped[#r.skipped + 1] = name; r.pending = nil
            say("TorporSim raid: skipped %s (no answer)", name)
            R.Next()
        end
    end)
end

function R.OnInspectReady(guid)
    local r = run
    if not r or not r.pending then return end
    if guid and r.pending.guid and guid ~= r.pending.guid then return end -- someone else's inspect
    local p = r.pending
    local m = R.Member(p.unit, true)
    -- items the client has not cached yet give an id but no link at INSPECT_READY: read again once, a second later
    local want = 0
    for _, slot in ipairs(ns.SLOT_ORDER or {}) do if pc(_G.GetInventoryItemID, p.unit, slot) then want = want + 1 end end
    r.token = r.token + 1
    if #m.items < want and not p.retried then
        p.retried = true
        local tok = r.token
        if after(1, function() if run == r and r.token == tok and r.pending == p then R.OnInspectReady(p.guid) end end) then return end
    end
    r.pending = nil
    r.members[#r.members + 1] = m
    local IF = _G.InspectFrame -- the player's own open inspect window keeps its data
    if not (IF and IF.IsShown and IF:IsShown()) then pc(_G.ClearInspectPlayer) end
    r.done = r.done + 1
    if #m.items < want then say("TorporSim raid: %d/%d %s (%d of %d items, the rest did not load)", r.done, r.total, p.name, #m.items, want)
    else say("TorporSim raid: %d/%d %s (%d items)", r.done, r.total, p.name, #m.items) end
    if not after(DELAY, R.Next) then R.Next() end
end

function R.Start()
    if run then return say("TorporSim raid: already running (%d/%d)", run.done, run.total) end
    local r = { queue = {}, skipped = {}, members = { R.Member("player", false) }, done = 0, token = 0 }
    for _, u in ipairs(groupUnits()) do
        local name = pc(_G.UnitName, u) or u
        if pc(_G.UnitIsUnit, u, "player") then -- yourself: already added
        elseif not pc(_G.UnitIsConnected, u) then r.skipped[#r.skipped + 1] = name; say("TorporSim raid: skipped %s (offline)", name)
        elseif not inRange(u) then r.skipped[#r.skipped + 1] = name; say("TorporSim raid: skipped %s (out of range)", name)
        else r.queue[#r.queue + 1] = u end
    end
    r.total = #r.queue
    run = r
    say("TorporSim raid: inspecting %d members in range, one every %.1f s", r.total, DELAY)
    R.Next()
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    f:RegisterEvent("INSPECT_READY")
    f:SetScript("OnEvent", Guard("Raid.OnEvent", function(_, _, guid) R.OnInspectReady(NS(guid)) end))
end
