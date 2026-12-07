-- TorporSim: /tsim tips. Gentle one-line hints for first timers (default on below level 20): spells to train, repair, full bags, hearth in
-- a capital, full rested XP, a zone far above your level (only from ns.Zones). At most one per 2 minutes, never in combat; each kind shows
-- once per character per level (inn tips once per capital). Stored in TorporSimCharDB.tips.shown (bounded). Every client call under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local T = {}
ns.Tips = T

local GAP, MAXSHOWN, DEFAULT_MAX = 120, 150, 19
local CAPITALS = { ["Stormwind City"] = 1, ["Ironforge"] = 1, ["Darnassus"] = 1, ["Orgrimmar"] = 1, ["Thunder Bluff"] = 1, ["Undercity"] = 1,
    ["Silvermoon City"] = 1, ["The Exodar"] = 1 }
local lastAt = -GAP

local function now() return (_G.time or os.time)() end
local function call(name, ...)
    local f = _G[name]
    if type(f) ~= "function" then return nil end
    local ok, a, b = pcall(f, ...)
    if ok then return a, b end
end
local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.tips) ~= "table" then d.tips = { shown = {}, n = 0 } end
    if type(d.tips.shown) ~= "table" then d.tips.shown = {}; d.tips.n = 0 end
    return d.tips
end

function T.Enabled()
    local cfg = ns.Settings
    local on, beyond = true, false
    if cfg then on, beyond = cfg.Get("tips"), cfg.Get("tipsBeyond20") end
    if not on then return false end
    return beyond or (tonumber(call("UnitLevel", "player")) or 99) <= DEFAULT_MAX
end

local function once(key)
    local d = db()
    if d.shown[key] then return false end
    if (d.n or 0) >= MAXSHOWN then d.shown, d.n = {}, 0 end -- bounded: forget old tips rather than grow
    d.shown[key], d.n = true, (d.n or 0) + 1
    return true
end

local function durability()
    local worst
    for slot = 1, 19 do
        local cur, max = call("GetInventoryItemDurability", slot)
        if tonumber(cur) and tonumber(max) and max > 0 then
            local p = cur / max
            if not worst or p < worst then worst = p end
        end
    end
    return worst
end
local function freeSlots()
    local free, total = 0, 0
    local C = _G.C_Container
    for bag = 0, tonumber(_G.NUM_BAG_SLOTS) or 4 do
        local f, n
        if C and type(C.GetContainerNumFreeSlots) == "function" then
            local ok, a = pcall(C.GetContainerNumFreeSlots, bag); f = ok and a or nil
            local ok2, b = pcall(C.GetContainerNumSlots, bag); n = ok2 and b or nil
        else f, n = call("GetContainerNumFreeSlots", bag), call("GetContainerNumSlots", bag) end
        if tonumber(f) and tonumber(n) then free, total = free + f, total + n end
    end
    return total > 0 and free or nil
end
local function zoneRange(name)
    for _, z in ipairs(type(ns.Zones) == "table" and ns.Zones or {}) do if z.name == name and z.min then return z.min end end
end

-- returns the first tip not yet shown, or nil
local function pick(level)
    if level > 1 and level % 2 == 0 and level < 60 and once("train:" .. level) then
        return "You can train new spells at your class trainer - visit one in a town when you pass by."
    end
    local dur = durability()
    if dur and dur < 0.25 and once("repair:" .. level) then return "Your gear is badly worn. Visit a vendor with a repair icon to fix it." end
    local free = freeSlots()
    if free and free <= 2 and once("bags:" .. level) then return "Your bags are almost full. Sell grey items to a vendor, or craft or buy a bigger bag." end
    local zone = call("GetZoneText")
    if type(zone) == "string" and CAPITALS[zone] then
        local bind = call("GetBindLocation")
        if bind ~= zone and bind ~= call("GetSubZoneText") and once("inn:" .. zone) then
            return "Tip: talk to an innkeeper and set your hearthstone here, so you can always port back to " .. zone .. "."
        end
    end
    local rest, max = tonumber(call("GetXPExhaustion")), tonumber(call("UnitXPMax", "player"))
    if rest and max and max > 0 and rest >= max * 1.5 and once("rested:" .. level) then
        return "Your rested XP is full - quests and kills give double XP now, good time to play."
    end
    local zmin = zoneRange(type(zone) == "string" and zone or "")
    if zmin and zmin >= level + 8 and once("zone:" .. zone .. ":" .. level) then
        return zone .. " is meant for level " .. zmin .. "+ - it may be dangerous. Consider an easier zone."
    end
end

function T.Check()
    if not T.Enabled() then return end
    local t = now()
    if t - lastAt < GAP then return end
    local c = call("InCombatLockdown")
    if c or call("UnitAffectingCombat", "player") then return end
    local level = tonumber(call("UnitLevel", "player"))
    if not level then return end
    local msg = pick(level)
    if msg then lastAt = t; pcall(print, "|cff4CC26ATorporSim tip:|r " .. msg) end
end

function T.Reset() lastAt = -GAP end

function T.Command(arg)
    arg = (arg or ""):lower()
    local cfg = ns.Settings
    if (arg == "on" or arg == "off") and cfg then
        cfg.Set("tips", arg == "on")
        if arg == "on" then cfg.Set("tipsBeyond20", true) end -- an explicit "on" means on at any level
    end
    pcall(print, "|cffF0B938TorporSim:|r tips are " .. (T.Enabled() and "on" or "off") .. " (/tsim tips on|off)")
end

if _G.CreateFrame then
    pcall(function()
        local f, acc = _G.CreateFrame("Frame"), 0
        f:SetScript("OnUpdate", function(_, dt) acc = acc + (tonumber(dt) or 0); if acc >= 10 then acc = 0; pcall(T.Check) end end)
        T.frame = f
    end)
end
