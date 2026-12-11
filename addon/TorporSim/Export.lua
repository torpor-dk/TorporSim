-- TorporSim: character export for wowsim.torpor.dk
--
-- The item link parsing, slot order, Scourge -> Undead fix and the talent readers are adapted from
-- MythicSim's Forever.lua (MythicSim, MIT licence), which follows the WoWSims Exporter
-- (c) 2022 General Wrex, MIT licence.
-- Copyright (c) 2026 Sage Stainsby (MythicSim)
-- MIT permission notice: Permission is hereby granted, free of
-- charge, to any person obtaining a copy of this software and associated documentation files, to
-- deal in the software without restriction, including without limitation the rights to use, copy,
-- modify, merge, publish, distribute, sublicense, and/or sell copies, subject to the above
-- copyright notice and this permission notice being included in all copies or substantial portions.
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.
--
-- BuildExport(opts) -> JSON string (UI wraps it as "TSIM-CHAR1:", docs/addon-strings.md). `bags` always lists the equippable
-- bag items plus the bank items cached when the bank was last open; opts {items={link,...}} adds those items.
-- Every reader runs under pcall: a missing API loses only its field.
local _, ns = ...
ns = ns or {}
_G.TorporSim = ns

local MAX_LOG = 20

local function try(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a, b, c, d, e = pcall(f, ...) -- 5 values: GetTalentInfo returns the rank 5th
    if ok then return ns.NoSecret(a), ns.NoSecret(b), ns.NoSecret(c), ns.NoSecret(d), ns.NoSecret(e) end -- secret values read as absent
    return nil
end

-- Runs a reader; on error returns the fallback.
local function safe(reader, fallback)
    local ok, v = pcall(reader)
    if ok and v ~= nil then return v end
    return fallback
end

local SLOT_ORDER = {
    INVSLOT_HEAD or 1, INVSLOT_NECK or 2, INVSLOT_SHOULDER or 3, INVSLOT_BACK or 15, INVSLOT_CHEST or 5,
    INVSLOT_WRIST or 9, INVSLOT_HAND or 10, INVSLOT_WAIST or 6, INVSLOT_LEGS or 7, INVSLOT_FEET or 8,
    INVSLOT_FINGER1 or 11, INVSLOT_FINGER2 or 12, INVSLOT_TRINKET1 or 13, INVSLOT_TRINKET2 or 14,
    INVSLOT_MAINHAND or 16, INVSLOT_OFFHAND or 17, INVSLOT_RANGED or 18,
}

local function parse_item_link(link)
    local payload = type(link) == "string" and link:match("item:([%-%d:]+)")
    if not payload then return nil end
    local fields = {}
    for field in (payload .. ":"):gmatch("([^:]*):") do fields[#fields + 1] = tonumber(field) or 0 end
    if not fields[1] or fields[1] <= 0 then return nil end
    local item = { id = fields[1] }
    if (fields[2] or 0) ~= 0 then item.enchant = fields[2] end
    if (fields[7] or 0) ~= 0 then item.random_suffix = fields[7] end
    return item
end

ns.ParseItemLink = parse_item_link

-- Forever characters have a first name and a surname ("Maltahl Furyvein": surname Furyvein, not a realm), and realms are types
-- per region (PvE, PvP, RP-PvE, RP-PvP, Hardcore). /tsim probe shows what each name API returns on the client.
-- "First Surname" -> "First", "Surname" (split on the first space; surname nil when there is none)
function ns.SplitName(full)
    if type(full) ~= "string" then return nil end
    full = full:gsub("^ +", ""):gsub(" +$", "")
    local i = full:find(" ", 1, true)
    if i then return full:sub(1, i - 1), (full:sub(i + 1):gsub("^ +", "")) end
    if full ~= "" then return full end
end

-- realm name -> "pve" | "pvp" | "rp-pve" | "rp-pvp" | "hardcore"; nil when the name names no type
local REALM_TYPES = { { "hardcore", "hardcore" }, { "rppvp", "rp-pvp" }, { "roleplaypvp", "rp-pvp" }, { "rppve", "rp-pve" },
    { "roleplay", "rp-pve" }, { "pvp", "pvp" }, { "pve", "pve" } }
function ns.RealmType(name)
    local s = type(name) == "string" and name:lower():gsub("[^a-z]", "") or ""
    for _, t in ipairs(REALM_TYPES) do if s:find(t[1], 1, true) then return t[2] end end
end

-- One name form for comparing characters: "First Surname". Forever's UnitName(unit) returns first name, surname (Syndicator reads it
-- the same way); senders and the roster say "First Surname" or "First Surname-PvP" (the ruleset, Forever's realm). A "-<realm>" tail
-- (a ruleset or this realm's name) is dropped; any other "-X" after a lone first name is the surname (first names have no "-").
local function realmish(s)
    if ns.RealmType(s) then return true end
    for _, f in ipairs({ _G.GetRealmName, _G.GetNormalizedRealmName }) do
        local ok, r = pcall(f or error)
        if ok and type(r) == "string" and r ~= "" and r:lower():gsub("[%s%-']", "") == s:lower():gsub("[%s%-']", "") then return true end
    end
end
function ns.FullName(n, surname)
    if type(n) ~= "string" then return nil end
    n = n:gsub("^%s+", ""):gsub("%s+$", "")
    local rp = n:match("^(.-)%-[Rr][Pp]%-[Pp][Vv][EePp]$")
    if rp and rp ~= "" then n = rp end
    local head, tail = n:match("^(.-)%-([^%- ]+)$")
    if tail and head ~= "" then
        if realmish(tail) then n = head
        elseif not head:find(" ", 1, true) then n = head .. " " .. tail end
    end
    if type(surname) == "string" and surname ~= "" and not n:find(" ", 1, true) then n = n .. " " .. surname end
    return n ~= "" and n or nil
end
-- UnitName(unit) -> "First Surname" (or "First")
function ns.UnitFullName(unit)
    local ok, n, s = pcall(_G.UnitName or error, unit)
    return ok and ns.FullName(n, s) or nil
end
function ns.NameKey(n) local f = ns.FullName(n); return f and f:lower() or nil end
-- same character: equal keys, or one side has no surname and the first names match
function ns.SameName(a, b)
    a, b = ns.NameKey(a), ns.NameKey(b)
    if not a or not b then return false end
    if a == b then return true end
    local fa, fb = a:match("^%S+"), b:match("^%S+")
    return fa == fb and (fa == a or fb == b)
end
function ns.IsMe(n) return ns.SameName(n, ns.UnitFullName("player")) end

local REGIONS = { "us", "kr", "eu", "tw", "cn" } -- GetCurrentRegion() ids
function ns.Region()
    local n = try(GetCurrentRegionName)
    if type(n) == "string" and n ~= "" then return n:lower() end
    return REGIONS[ns.Safe((try(GetCurrentRegion))) or 0]
end

-- -> {name (first), surname, realm (type slug, else the realm name as before), realmName (raw), region}
function ns.Identity(unit)
    unit = unit or "player"
    local full, urealm = try(UnitName, unit)
    if not full and unit == "player" then full = try(UnitFullName, "player") end
    local first, surname = ns.SplitName(full)
    local realmName = (type(urealm) == "string" and urealm ~= "" and urealm) or try(GetRealmName)
    if not realmName and unit == "player" then realmName = select(2, try(UnitFullName, "player")) end
    realmName = type(realmName) == "string" and realmName or ""
    return { name = first or "", surname = surname, realm = ns.RealmType(realmName) or realmName, realmName = realmName, region = ns.Region() }
end
ns.SLOT_ORDER = SLOT_ORDER

-- withSlot: add the inventory slot id (raid export)
local function collect_gear(unit, withSlot)
    local items = {}
    for _, slot in ipairs(SLOT_ORDER) do
        local item = parse_item_link(try(GetInventoryItemLink, unit or "player", slot))
        if item then
            if withSlot then item.slot = slot end
            items[#items + 1] = item
        end
    end
    return items
end
ns.CollectGear = collect_gear

-- Equippable items in the containers `bags` (ns.BagIDs() or ns.BankBagIDs()): {id, enchant, random_suffix, count, loc}, one entry per
-- id+enchant+suffix. Items the class can never wear are left out (ns.Level.CanEverUse, when the item table knows the item).
function ns.ScanContainers(bags, loc, list)
    local items = list or {}
    local C = _G.C_Container
    local slots = (C and C.GetContainerNumSlots) or _G.GetContainerNumSlots
    local link_for = (C and C.GetContainerItemLink) or _G.GetContainerItemLink
    local equip = (_G.C_Item and _G.C_Item.IsEquippableItem) or _G.IsEquippableItem
    if not slots or not link_for or not equip then return items end
    local seen = {}
    for _, it in ipairs(items) do seen[it.id .. ":" .. (it.enchant or 0) .. ":" .. (it.random_suffix or 0) .. ":" .. it.loc] = it end
    for _, bag in ipairs(bags) do
        for slot = 1, (try(slots, bag) or 0) do
            local link = try(link_for, bag, slot)
            local item = link and try(equip, link) and parse_item_link(link)
            local L = ns.Level
            if item and not (L and L.CanEverUse and L.CanEverUse(item.id) == false) then
                local key = item.id .. ":" .. (item.enchant or 0) .. ":" .. (item.random_suffix or 0) .. ":" .. loc
                if seen[key] then seen[key].count = seen[key].count + 1
                else
                    item.count, item.loc = 1, loc
                    seen[key] = item; items[#items + 1] = item
                end
            end
        end
    end
    return items
end

local function collect_bags()
    local items = ns.ScanContainers(ns.BagIDs(), "bag")
    local db = type(TorporSimDB) == "table" and TorporSimDB.bank
    local me = (try(UnitName, "player") or "?") .. "-" .. (try(GetRealmName) or "?")
    local bank = type(db) == "table" and type(db[me]) == "table" and db[me].items
    for _, it in ipairs(type(bank) == "table" and bank or {}) do
        if type(it) == "table" and tonumber(it.id) then
            items[#items + 1] = { id = it.id, enchant = it.enchant, random_suffix = it.random_suffix, count = it.count or 1, loc = "bank" }
        end
    end
    return items
end
ns.CollectBags = collect_bags

-- Talents: trait nodes -> positional string, rows then columns, trees joined by "-"; trailing zeros trimmed.
local TAB_STARTS, TAB_BOUNDS, FIRST_ROW, SQUARE = { 1020, 5020, 9080 }, { 3920, 7950 }, 2130, 600

local function trait_square(x, y)
    local tab = 3
    if x < TAB_BOUNDS[1] then tab = 1 elseif x < TAB_BOUNDS[2] then tab = 2 end
    local col = math.floor((x - TAB_STARTS[tab]) / SQUARE + 0.5)
    local row = math.floor((y - FIRST_ROW) / SQUARE + 0.5)
    if col < 0 or col > 3 or row < 0 or row > 10 then return nil end
    return tab, row, col
end

local function talents_from_traits()
    if not (C_Traits and C_ClassTalents) then return nil end
    local configID = try(C_ClassTalents.GetActiveConfigID)
    local config = configID and try(C_Traits.GetConfigInfo, configID)
    if not config or not config.treeIDs then return nil end
    local by_square, count = {}, 0
    for _, treeID in ipairs(config.treeIDs) do
        for _, nodeID in ipairs(try(C_Traits.GetTreeNodes, treeID) or {}) do
            local info = try(C_Traits.GetNodeInfo, configID, nodeID)
            if info and info.ID and info.ID ~= 0 and info.posX and info.posY and info.isVisible and (info.maxRanks or 0) > 0 then
                local tab, row, col = trait_square(info.posX, info.posY)
                if tab then
                    local key = tab .. ":" .. row .. ":" .. col
                    local seen = by_square[key]
                    if not seen or info.ID > seen.id then
                        if not seen then count = count + 1 end
                        by_square[key] = { id = info.ID, tab = tab, row = row, col = col,
                            rank = math.min(info.activeRank or info.ranksPurchased or 0, info.maxRanks or 0, 9) }
                    end
                end
            end
        end
    end
    if count == 0 then return nil end
    local tabs = { {}, {}, {} }
    for _, n in pairs(by_square) do tabs[n.tab][#tabs[n.tab] + 1] = n end
    local parts = {}
    for i, tab in ipairs(tabs) do
        table.sort(tab, function(a, b) if a.row ~= b.row then return a.row < b.row end return a.col < b.col end)
        local d = {}
        for j, n in ipairs(tab) do d[j] = tostring(n.rank) end
        parts[i] = table.concat(d):gsub("0+$", "")
    end
    return table.concat(parts, "-")
end

-- inspect: read the inspected unit's talents (after NotifyInspect + INSPECT_READY)
local function talents_from_legacy(inspect)
    if not (GetNumTalentTabs and GetNumTalents and GetTalentInfo) then return nil end
    local parts, count = {}, 0
    for tab = 1, (try(GetNumTalentTabs, inspect) or 0) do
        local list = {}
        for i = 1, (try(GetNumTalents, tab, inspect) or 0) do
            local name, _, tier, column, rank = try(GetTalentInfo, tab, i, inspect)
            if name and tier and column then list[#list + 1] = { tier = tier, column = column, rank = rank or 0 } end
        end
        table.sort(list, function(a, b) if a.tier ~= b.tier then return a.tier < b.tier end return a.column < b.column end)
        local d = {}
        for j, t in ipairs(list) do d[j] = tostring(t.rank) end
        parts[tab] = table.concat(d):gsub("0+$", "")
        count = count + #list
    end
    if count == 0 then return nil end
    return table.concat(parts, "-")
end

local function collect_talents()
    return safe(talents_from_traits, nil) or safe(talents_from_legacy, nil) or ""
end
ns.CollectTalents = collect_talents
function ns.InspectTalents() return safe(function() return talents_from_legacy(true) end, nil) or "" end

-- Character sheet: flat numbers, each reader on its own so one missing API loses one field.
local function num(f, ...) return ns.Safe((try(f, ...))) or 0 end

local function collect_sheet()
    local s = {}
    local names = { "str", "agi", "sta", "int", "spi" }
    for i, n in ipairs(names) do s[n] = num(UnitStat, "player", i) end
    s.sta = nil
    local base, pos, neg = try(UnitAttackPower, "player")
    s.ap = (ns.Safe(base) or 0) + (ns.Safe(pos) or 0) + (ns.Safe(neg) or 0)
    s.sp = math.max(num(GetSpellBonusDamage, 3), num(GetSpellBonusDamage, 4)) -- fire, nature
    s.meleeHit = num(GetHitModifier)
    s.spellHit = num(GetSpellHitModifier)
    s.meleeCrit = num(GetCritChance)
    s.spellCrit = num(GetSpellCritChance, 4)
    s.mana = num(UnitPowerMax, "player", 0)
    local lo, hi = try(UnitDamage, "player")
    s.mh = { min = ns.Safe(lo) or 0, max = ns.Safe(hi) or 0, speed = num(UnitAttackSpeed, "player") }
    -- hunters, healers, casters of one school (docs/addon-strings.md): each field on its own reader, absent when the API is
    local rb, rp, rn = try(UnitRangedAttackPower, "player")
    if rb then s.rap = (ns.Safe(rb) or 0) + (ns.Safe(rp) or 0) + (ns.Safe(rn) or 0) end
    local rspeed, rlo, rhi = try(UnitRangedDamage, "player")
    if ns.Safe(rspeed) then s.ranged = { min = ns.Safe(rlo) or 0, max = ns.Safe(rhi) or 0, speed = ns.Safe(rspeed) } end
    if type(GetRangedCritChance) == "function" then s.rangedCrit = num(GetRangedCritChance) end
    if type(GetSpellBonusHealing) == "function" then s.healing = num(GetSpellBonusHealing) end
    if type(GetSpellBonusDamage) == "function" then
        s.spellDamage = {}
        for i, school in ipairs({ "holy", "fire", "nature", "frost", "shadow", "arcane" }) do s.spellDamage[school] = num(GetSpellBonusDamage, i + 1) end
    end
    s.mp5 = ns.GearMp5()
    return s
end

-- mp5 from the worn gear (GetItemStats), else the client's in-combat regen x 5; nil when neither API exists
local MP5_KEYS = { ITEM_MOD_POWER_REGEN0_SHORT = true, ITEM_MOD_MANA_REGENERATION_SHORT = true }
function ns.GearMp5()
    local gs = (_G.C_Item and _G.C_Item.GetItemStats) or _G.GetItemStats
    if type(gs) == "function" then
        local total = 0
        for _, slot in ipairs(SLOT_ORDER) do
            local link = try(GetInventoryItemLink, "player", slot)
            local t = link and try(gs, link)
            for k, v in pairs(type(t) == "table" and t or {}) do local n = MP5_KEYS[k] and ns.Safe(v); if n then total = total + n end end
        end
        return total
    end
    local _, casting = try(GetManaRegen)
    if tonumber(casting) then return math.floor(casting * 5 * 10 + 0.5) / 10 end
end

-- activeAuras: spellIds of the player's current buffs (UnitBuff 10th return). The sheet already contains them, so the
-- site must not add them again. Bounded to 40 slots; each call under pcall.
local function collect_auras()
    local ids = {}
    if type(UnitBuff) ~= "function" then return ids end
    for i = 1, 40 do
        local ok, name, _, _, _, _, _, _, _, _, spellId = pcall(UnitBuff, "player", i)
        if not ok or not name then break end
        local sid = ns.Safe(spellId); if sid then ids[#ids + 1] = sid end
    end
    return ids
end

-- weaponEnchant: the temporary enchant on the main hand when exporting (a stone/oil; the client may name a shaman imbue
-- here instead); UnitDamage/spell power already include it. GetWeaponEnchantInfo returns hasMainHandEnchant, expiration,
-- charges, mainHandEnchantID, one enchant per hand. The site knows the catalog stone/oil ids and the shaman imbue ids;
-- any other or a missing id only gets a note. nil when the API is missing.
local function collect_weapon_enchant()
    if type(GetWeaponEnchantInfo) ~= "function" then return nil end
    local ok, has, _, _, id = pcall(GetWeaponEnchantInfo)
    if not ok then return nil end
    local out = { hasMainHandEnchant = ns.NoSecret(has) and true or false }
    id = ns.Safe(id)
    if id and id > 0 then out.mainHandEnchantID = id end
    return out
end

-- torpor: measured mana log and Furyvein Jackpot numbers, both optional.
local function collect_manalog()
    local src = type(TorporSimDB) == "table" and TorporSimDB.manaLog
    local out = {}
    if type(src) ~= "table" then return out end
    for i = math.max(1, #src - MAX_LOG + 1), #src do
        local e = src[i]
        if type(e) == "table" then
            out[#out + 1] = { duration = e.duration, manaStart = e.manaStart, manaMin = e.manaMin, oomAt = e.oomAt,
                spentPerSec = e.spentPerSec, regenPerSec = e.regenPerSec, bigGains = e.bigGains }
        end
    end
    return out
end

local function collect_furyvein()
    local db = _G.FuryveinJackpotDB
    if type(db) ~= "table" then return nil end
    local fv, icd, procs = {}, {}, {}
    for _, kind in ipairs({ "weapon", "totem" }) do
        local e = type(db.icd) == "table" and db.icd[kind]
        if type(e) == "table" and (e.p25 or e.p50) then icd[kind] = { p25 = e.p25, p50 = e.p50 } end
    end
    if next(icd) then fv.icd = icd end
    for k, e in pairs(type(db.stats) == "table" and db.stats or {}) do
        if type(e) == "table" and type(e.count) == "number" then procs[k] = e.count end
    end
    if next(procs) then fv.procs = procs end
    return next(fv) and fv or nil
end

function ns.BuildExport(opts)
    opts = opts or {}
    local who = ns.Identity("player")
    local classToken = select(2, try(UnitClass, "player")) -- may be nil
    local _, raceToken = try(UnitRace, "player")
    if raceToken == "Scourge" then raceToken = "Undead" end
    local _, build, _, interface = try(GetBuildInfo)
    local data = {
        exporter = "TorporSim",
        interface = tonumber(interface),
        locale = try(GetLocale),
        name = who.name, surname = who.surname, realm = who.realm, realmName = who.realmName, region = who.region,
        race = raceToken or "",
        class = (classToken or ""):lower(),
        level = tonumber(try(UnitLevel, "player")) or 0,
        talents = collect_talents(),
        gear = { items = safe(collect_gear, {}) },
        sheet = safe(collect_sheet, {}),
        activeAuras = safe(collect_auras, {}),
        weaponEnchant = safe(collect_weapon_enchant, nil),
        torpor = { manaLog = safe(collect_manalog, {}), furyvein = safe(collect_furyvein, nil) },
        professions = safe(function() return ns.Professions and ns.Professions.Export() end, nil), -- Professions.lua
        attune = safe(function() return ns.Attune and ns.Attune.Export() end, nil), -- Attune.lua
        progress = safe(function() return ns.Progress and ns.Progress.Export() end, nil), -- Progress.lua
        feedback = safe(function() return ns.Feedback and ns.Feedback.Export() end, nil), -- Relay.lua (/tsim feedback)
    }
    local list = safe(collect_bags, {})
    for _, link in ipairs(opts.items or {}) do
        local item = parse_item_link(link)
        if item then item.count, item.loc = 1, "link"; list[#list + 1] = item end
    end
    data.bags = list
    -- Personal.lua, consent "personal": off -> {off = T} (the site forgets what it had up to T; false without Personal.lua);
    -- on but failed -> absent (the site keeps the last one)
    if ns.Consent and ns.Consent.Get("personal") then data.personal = ns.Personal and safe(ns.Personal.Export, nil)
    else data.personal = ns.Personal and safe(ns.Personal.Off, false) or false end
    -- Rolls.lua, consent "wants": the items you want with your gain (guildmates' loot advice); withdrawn -> {off = T}; never asked -> none
    if ns.Rolls and ns.Rolls.WantsBlock then data.wants = safe(ns.Rolls.WantsBlock, nil) end
    return ns.Json.encode(data)
end
