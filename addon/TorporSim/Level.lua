-- TorporSim: gear upgrades at every level. Candidates come from the item table (Data.lua, filtered to the player's class when
-- first used) plus the items in your bags and in the bank cache; they are scored with the plan's Pawn weights or the spec's
-- default weights and compared with what you wear. Also: the bank cache, the "Upgrades" tab and the tooltip line for items
-- that are not in the plan.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local LV = {}
ns.Level = LV

local SOON = 5 -- "soon" = the next 1..5 levels

-- class rules: site/planner.js (wowsims-forever sim/core/character_constants.go, bulk/item_rules.go)
local A = { cloth = 0, leather = 1, mail = 2, plate = 3 }
local ARMOR_MAX = { warrior = 3, paladin = 3, hunter = 2, shaman = 2, rogue = 1, druid = 1, priest = 0, mage = 0, warlock = 0 }
local W = { -- weapon type -> 1 when the class can use the two-hand version
    warrior = { axe = 1, dagger = 0, fist = 0, mace = 1, offhand = 0, polearm = 1, shield = 0, staff = 1, sword = 1 },
    paladin = { axe = 1, mace = 1, offhand = 0, polearm = 1, shield = 0, sword = 1 },
    hunter = { axe = 1, dagger = 0, fist = 0, polearm = 1, staff = 1, sword = 1 },
    rogue = { axe = 0, dagger = 0, fist = 0, mace = 0, offhand = 0, sword = 0 },
    druid = { dagger = 0, fist = 0, mace = 1, offhand = 0, polearm = 1, staff = 1 },
    shaman = { axe = 1, dagger = 0, fist = 0, mace = 1, offhand = 0, shield = 0, staff = 1 },
    mage = { dagger = 0, offhand = 0, staff = 1, sword = 0 },
    priest = { dagger = 0, mace = 0, offhand = 0, staff = 1 },
    warlock = { dagger = 0, offhand = 0, staff = 1, sword = 0 },
}
local RANGED = { warrior = { bow = 1, crossbow = 1, gun = 1, thrown = 1 }, hunter = { bow = 1, crossbow = 1, gun = 1 },
    rogue = { bow = 1, crossbow = 1, gun = 1, thrown = 1 }, druid = { idol = 1 }, paladin = { libram = 1 }, shaman = { totem = 1 },
    priest = { wand = 1 }, mage = { wand = 1 }, warlock = { wand = 1 } }
local DW = { warrior = true, rogue = true, hunter = true }
local WEAPON = { mainHand = true, oneHand = true, twoHand = true, offHand = true }

-- item slot -> inventory slots; paper-doll order of the rows
local INV = { head = { 1 }, neck = { 2 }, shoulder = { 3 }, back = { 15 }, chest = { 5 }, wrist = { 9 }, hands = { 10 }, waist = { 6 },
    legs = { 7 }, feet = { 8 }, finger = { 11, 12 }, trinket = { 13, 14 }, mainHand = { 16 }, oneHand = { 16, 17 }, twoHand = { 16 },
    offHand = { 17 }, ranged = { 18 } }
local PAPERDOLL = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local EQUIPLOC = { INVTYPE_HEAD = "head", INVTYPE_NECK = "neck", INVTYPE_SHOULDER = "shoulder", INVTYPE_CLOAK = "back",
    INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands", INVTYPE_WAIST = "waist",
    INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet", INVTYPE_FINGER = "finger", INVTYPE_TRINKET = "trinket", INVTYPE_WEAPON = "oneHand",
    INVTYPE_2HWEAPON = "twoHand", INVTYPE_WEAPONMAINHAND = "mainHand", INVTYPE_WEAPONOFFHAND = "offHand", INVTYPE_SHIELD = "offHand",
    INVTYPE_HOLDABLE = "offHand", INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged", INVTYPE_THROWN = "ranged", INVTYPE_RELIC = "ranged" }
-- GetItemStats keys -> our keys (equipped/bag items with a random suffix, or not in the item table)
local STATMAP = { ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta",
    ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi", ITEM_MOD_ATTACK_POWER_SHORT = "ap",
    ITEM_MOD_RANGED_ATTACK_POWER_SHORT = "rap", ITEM_MOD_SPELL_POWER_SHORT = "sp", ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = "sp",
    ITEM_MOD_SPELL_HEALING_DONE_SHORT = "healing", ITEM_MOD_HIT_RATING_SHORT = "hit", ITEM_MOD_CRIT_RATING_SHORT = "crit",
    ITEM_MOD_MANA_REGENERATION_SHORT = "mp5", ITEM_MOD_POWER_REGEN0_SHORT = "mp5", ITEM_MOD_DAMAGE_PER_SECOND_SHORT = "dps",
    RESISTANCE0_NAME = "armor", ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "defense", ITEM_MOD_DODGE_RATING_SHORT = "dodge",
    ITEM_MOD_PARRY_RATING_SHORT = "parry", ITEM_MOD_BLOCK_RATING_SHORT = "block", ITEM_MOD_BLOCK_VALUE_SHORT = "blockValue" }
LV.INV, LV.PAPERDOLL, LV.EQUIPLOC = INV, PAPERDOLL, EQUIPLOC
local SLOTNAME = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [15] = "Back", [5] = "Chest", [9] = "Wrist", [10] = "Hands",
    [6] = "Waist", [7] = "Legs", [8] = "Feet", [11] = "Ring 1", [12] = "Ring 2", [13] = "Trinket 1", [14] = "Trinket 2",
    [16] = "Main Hand", [17] = "Off Hand", [18] = "Ranged" }

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a, b, c, d, e, g, h, i, j = pcall(f, ...)
    if ok then return NS(a), NS(b), NS(c), NS(d), NS(e), NS(g), NS(h), NS(i), NS(j) end
end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function suffixOf(link)
    local p = type(link) == "string" and link:match("item:([%-%d:]+)")
    if not p then return nil end
    local n = 0
    for f in (p .. ":"):gmatch("([^:]*):") do n = n + 1; if n == 7 then return (tonumber(f) or 0) ~= 0 end end
end
local function slotName(inv) return L[SLOTNAME[inv] or tostring(inv)] end
LV.SlotName = slotName

---------------------------------------------------------------- player
local levelOverride -- PLAYER_LEVEL_UP passes the new level before UnitLevel has it
function LV.PlayerClass() local _, c = pc(_G.UnitClass, "player"); return type(c) == "string" and c:lower() or "" end
function LV.PlayerLevel() return math.max(levelOverride or 0, tonumber((pc(_G.UnitLevel, "player"))) or 1) end

---------------------------------------------------------------- item table
-- armor rule: mail/plate come at level 40 (`level` nil = any level)
local function legal(rec, cls, level)
    if rec.classes ~= "" and not ("," .. rec.classes .. ","):find("," .. cls .. ",", 1, true) then return false end
    local a = A[rec.kind]
    if a then
        local max = ARMOR_MAX[cls] or 0
        if level and math.max(level, rec.lvl) < 40 and max >= 2 then max = max - 1 end
        return a <= max
    end
    if rec.slot == "ranged" then return rec.kind == "" or (RANGED[cls] or {})[rec.kind] ~= nil end
    if not WEAPON[rec.slot] then return true end
    local cap = W[cls] and W[cls][rec.kind]
    if cap == nil then return false end
    if rec.slot == "twoHand" and cap == 0 then return false end
    if rec.slot == "offHand" and rec.kind ~= "shield" and rec.kind ~= "offhand" and not DW[cls] then return false end
    return true
end
LV.Legal = legal

local function parseStats(s)
    local t = {}
    for k, v in s:gmatch("([%w]+)=([%-%d%.]+)") do t[k] = tonumber(v) end
    return t
end

local db, dbCls, known
-- id -> rec for the items class `cls` can ever wear (per-class filter at first use; the strings stay in ns.ItemData)
function LV.DB(cls)
    cls = cls or LV.PlayerClass()
    if db and dbCls == cls then return db end
    db, dbCls, known = {}, cls, {}
    for _, line in ipairs(ns.ItemData or {}) do
        local id, slot, est, lvl, kind, classes, stats, src, set = line:match("^(%d+);([^;]*);(~?)(%d+);([^;]*);([^;]*);([^;]*);([^;]*);?(%d*)$")
        if id then -- "~lvl": an estimate (ilvl - 5), the item has no real level requirement and no known quest
            local rec = { id = tonumber(id), slot = slot, lvl = tonumber(lvl), est = est == "~" or nil, kind = kind, classes = classes, src = src, set = tonumber(set) }
            known[rec.id] = true
            if INV[slot] and legal(rec, cls) then rec.stats = parseStats(stats); db[rec.id] = rec end
        end
    end
    return db
end
-- true/false when the item table knows the item, nil when it does not (export keeps unknown items)
function LV.CanEverUse(id)
    local d = LV.DB()
    if d[id] then return true end
    if known[id] then return false end
    return nil
end

---------------------------------------------------------------- weights
local UNPAWN = { HitRating = "hit", CritRating = "crit", Intellect = "int", Strength = "str", Agility = "agi", Stamina = "sta",
    Spirit = "spi", Ap = "ap", SpellDamage = "sp", NatureSpellDamage = "nature", FireSpellDamage = "fire", FrostSpellDamage = "frost",
    ShadowSpellDamage = "shadow", ArcaneSpellDamage = "arcane", HolySpellDamage = "holy", Mp5 = "mp5", MeleeDps = "dps",
    HasteRating = "haste", Armor = "armor", DefenseRating = "defense", DodgeRating = "dodge", ParryRating = "parry",
    BlockRating = "block", BlockValue = "blockValue", Healing = "healing", ExpertiseRating = "expertise", Rap = "rap", RangedDps = "rangedDps" }

-- '( Pawn: v1: "name": Class=Shaman, Strength=2, ... )' -> weights, class | nil
function LV.ParsePawn(s)
    local body = type(s) == "string" and s:match('^%s*%(%s*Pawn:%s*v1:%s*"[^"]*":%s*(.-)%s*%)%s*$')
    if not body then return nil end
    local w, n, cls = {}, 0, nil
    for k, v in body:gmatch("(%w+)%s*=%s*([^,%s]+)") do
        if k == "Class" then cls = v:lower()
        elseif UNPAWN[k] and tonumber(v) then w[UNPAWN[k]] = tonumber(v); n = n + 1 end
    end
    if n == 0 then return nil end
    return w, cls
end

-- site/app-input.js defaultWeights, plus weapon dps so weapons count while leveling (ponytail: rough, the sim's weights replace them)
local DEFAULTS = {
    melee = { ap = 1, str = 2, agi = 1, crit = 14, hit = 14, dps = 14, rangedDps = 0 },
    tank = { ap = 1, str = 2, agi = 1, crit = 14, hit = 14, sta = 0.5, dps = 14, rangedDps = 0 },
    hunter = { ap = 0.5, rap = 1, agi = 2, crit = 14, hit = 14, dps = 3, rangedDps = 14 },
    caster = { sp = 1, int = 0.3, crit = 14, hit = 14, spi = 0.1, mp5 = 0.5 },
    healer = { healing = 1, int = 0.3, spi = 0.2, mp5 = 1, crit = 6 },
}
-- role per talent tree, and the tree assumed with no talents spent
local ROLE = { warrior = { "melee", "melee", "tank" }, paladin = { "healer", "tank", "melee" }, hunter = { "hunter", "hunter", "hunter" },
    rogue = { "melee", "melee", "melee" }, priest = { "healer", "healer", "caster" }, shaman = { "caster", "melee", "healer" },
    mage = { "caster", "caster", "caster" }, warlock = { "caster", "caster", "caster" }, druid = { "caster", "melee", "healer" } }
local NOTALENT = { warrior = 1, paladin = 3, hunter = 1, rogue = 1, priest = 3, shaman = 2, mage = 1, warlock = 1, druid = 2 }

-- talent tree names per class (game facts), in tree order
local TREES = { warrior = { "Arms", "Fury", "Protection" }, paladin = { "Holy", "Protection", "Retribution" },
    hunter = { "Beast Mastery", "Marksmanship", "Survival" }, rogue = { "Assassination", "Combat", "Subtlety" },
    priest = { "Discipline", "Holy", "Shadow" }, shaman = { "Elemental", "Enhancement", "Restoration" },
    mage = { "Arcane", "Fire", "Frost" }, warlock = { "Affliction", "Demonology", "Destruction" }, druid = { "Balance", "Feral", "Restoration" } }
LV.Trees = TREES

-- points per tree of a talent string ("0530031-0530-05") -> {n1, n2, n3}
function LV.Points(talents)
    local pts, i = { 0, 0, 0 }, 0
    for part in ((talents or "") .. "-"):gmatch("([^-]*)-") do
        i = i + 1
        if i > 3 then break end
        for d in part:gmatch("%d") do pts[i] = pts[i] + tonumber(d) end
    end
    return pts
end

-- the tree with most points (the class's leveling tree with none spent)
function LV.Tree(cls, talents)
    cls = cls or LV.PlayerClass()
    local best, bestN = NOTALENT[cls] or 1, 0
    for i, n in ipairs(LV.Points(talents)) do if n > bestN then best, bestN = i, n end end
    return best
end

-- the spec you play by your talents ("Enhancement"; the Gear Planner's pick wins) | nil: no talent points yet
function LV.PlayedSpec()
    local cls = LV.PlayerClass()
    local t, pick = TREES[cls], LV.SpecPick()
    if not t then return nil end
    if pick then return t[pick] end
    local talents = ns.CollectTalents and ns.CollectTalents() or ""
    local n = 0
    for _, x in ipairs(LV.Points(talents)) do n = n + x end
    return n > 0 and t[LV.Tree(cls, talents)] or nil
end

function LV.Role(cls, talents)
    cls = cls or LV.PlayerClass()
    return (ROLE[cls] or ROLE.warrior)[LV.Tree(cls, talents)] or "melee"
end

-- "Enhancement": the imported plan's spec when the plan is for this class, else the tree with most points (cached with the weights)
-- the Gear Planner's spec choice (per character): 1..3 = that tree's default weights; nil = the plan's weights, else your talents
function LV.SpecPick()
    local c = _G.TorporSimCharDB
    local v = type(c) == "table" and tonumber(c.lvSpec)
    return v and v >= 1 and v <= 3 and v or nil
end
function LV.SetSpecPick(v)
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    _G.TorporSimCharDB.lvSpec = v
    LV.Invalidate()
end
local sCache
function LV.SpecName()
    if sCache and ns.frame then return sCache end
    local cls = LV.PlayerClass()
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    local _, pcls = LV.ParsePawn(p and p.pawn)
    local t, pick = TREES[cls], LV.SpecPick()
    if pick then sCache = t and t[pick] or "?"; return sCache end
    if p and p.meta and p.meta.spec and pcls == cls then sCache = p.meta.spec; return sCache end
    sCache = t and t[LV.Tree(cls, ns.CollectTalents and ns.CollectTalents() or "")] or "?"
    return sCache
end

local wCache
-- weights, label: the imported plan's Pawn weights (same class), else the spec's default weights
function LV.Weights()
    if wCache and ns.frame then return wCache[1], wCache[2] end
    local cls = LV.PlayerClass()
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    local w, pcls = LV.ParsePawn(p and p.pawn)
    local label
    local pick = LV.SpecPick()
    if w and not pick and (not pcls or pcls == cls or pcls == "") then label = L["plan weights"]
    else
        local role = pick and ((ROLE[cls] or ROLE.warrior)[pick] or "melee") or LV.Role(cls, ns.CollectTalents and ns.CollectTalents() or "")
        w, label = DEFAULTS[role], string.format(L["default %s weights"], L[role])
    end
    wCache = { w, label }
    return w, label
end

local function score(stats, slot, w)
    local t = 0
    for k, v in pairs(stats or {}) do
        if k == "dps" then
            local f = slot == "ranged" and w.rangedDps or nil
            t = t + v * (f or w.dps or 0)
        else t = t + v * (w[k] or 0) end
    end
    return t
end
LV.Score = score

---------------------------------------------------------------- equipped, bags, bank
-- stats of a link: the item table for plain items, GetItemStats for suffix items and items the table does not know.
-- -> stats, unknown: unknown = true when the client has not loaded the item yet (its data is requested; the load event
-- re-scores). Scoring the base item without its suffix (or {}) instead would make every cheap green look like an upgrade.
local pending = {} -- item id -> true: worn items waiting for their data
LV.pending = pending
local function statsOf(link, rec)
    if rec and not suffixOf(link) then return rec.stats end
    local gs = (_G.C_Item and _G.C_Item.GetItemStats) or _G.GetItemStats
    local t = gs and pc(gs, link)
    if type(t) ~= "table" or next(t) == nil then
        local id = idOf(link)
        if id then pending[id] = true; pc(_G.C_Item and _G.C_Item.RequestLoadItemDataByID, id) end
        return rec and rec.stats or {}, true
    end
    if type(t) == "table" then
        local out = {}
        for k, v in pairs(t) do if STATMAP[k] then out[STATMAP[k]] = (out[STATMAP[k]] or 0) + v end end
        if rec and rec.stats.dps and not out.dps then out.dps = rec.stats.dps end
        return out
    end
    return rec and rec.stats or {}
end

local eqCache
local function equipped()
    if eqCache and ns.frame then return eqCache end
    local d, w = LV.DB(), LV.Weights()
    local e = {}
    for _, inv in ipairs(PAPERDOLL) do
        local link = pc(_G.GetInventoryItemLink, "player", inv)
        local id = idOf(link)
        local rec = id and d[id]
        local st, unknown = nil, nil
        if id then st, unknown = statsOf(link, rec) end
        e[inv] = { id = id, slot = rec and rec.slot, score = id and score(st, inv == 18 and "ranged" or "", w) or 0, unknown = unknown }
    end
    eqCache = e
    return e
end

local function charKey() return (pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?") end

-- bank cache: TorporSimDB.bank["Name-Realm"] = {at = time(), items = {...}} (written while the bank is open)
function LV.ScanBank()
    if not ns.ScanContainers then return end
    local db = _G.TorporSimDB
    if type(db) ~= "table" then db = {}; _G.TorporSimDB = db end
    if type(db.bank) ~= "table" then db.bank = {} end
    db.bank[charKey()] = { at = pc(_G.time) or 0, items = ns.ScanContainers(ns.BankBagIDs(), "bank") }
end

local function itemInfo(id) return pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id) end

local ownCache
-- candidate recs for the items in your bags and the bank cache (source "In your bags"/"In your bank")
local function owned()
    if ownCache and ns.frame then return ownCache end
    local d, cls = LV.DB(), LV.PlayerClass()
    local list = ns.ScanContainers and ns.ScanContainers(ns.BagIDs(), "bag") or {}
    local bank = _G.TorporSimDB and type(_G.TorporSimDB.bank) == "table" and _G.TorporSimDB.bank[charKey()]
    for _, it in ipairs(bank and type(bank.items) == "table" and bank.items or {}) do list[#list + 1] = it end
    local out, seen = {}, {}
    for _, it in ipairs(list) do
        local rec = d[it.id]
        local link = it.random_suffix and ("item:" .. it.id .. ":" .. (it.enchant or 0) .. ":0:0:0:0:" .. it.random_suffix) or ("item:" .. it.id)
        local src = it.loc == "bank" and L["In your bank"] or L["In your bags"]
        local c
        if rec then
            c = { id = rec.id, slot = rec.slot, lvl = rec.lvl, est = rec.est, kind = rec.kind, classes = rec.classes, src = src, stats = statsOf(link, rec), loc = it.loc }
            local _, _, _, _, minLvl = itemInfo(it.id)
            if tonumber(minLvl) then c.lvl, c.est = tonumber(minLvl), nil end -- the real requirement, not the table's guess
        else -- not in the table (white items): slot and level from the client, class rules unknown
            local _, _, _, _, minLvl, _, _, _, loc = itemInfo(it.id)
            local slot = EQUIPLOC[loc or ""]
            if slot then c = { id = it.id, slot = slot, lvl = tonumber(minLvl) or 1, kind = "", classes = "", src = src, stats = statsOf(link, nil), loc = it.loc } end
        end
        if c and not seen[c.id] and (not rec or legal(c, cls)) then seen[c.id] = true; out[#out + 1] = c end
    end
    ownCache = out
    return out
end

local function invalidate() eqCache, ownCache, wCache, sCache = nil, nil, nil, nil end
-- a worn item's data arrived: score the gear again
function LV.OnItemLoaded(id)
    if not (id and pending[id]) then return false end
    pending[id] = nil
    invalidate()
    return true
end
-- inventory slots whose worn item is still loading (the Planner shows them as unknown, not as empty)
function LV.UnknownSlots()
    local out = {}
    for inv, e in pairs(equipped()) do if e.unknown then out[inv] = true end end
    return out
end

-- score of everything worn: the "Gear value" a gain is a percentage of
function LV.GearTotal()
    local t = 0
    for _, e in pairs(equipped()) do t = t + (e.score or 0) end
    return t
end
function LV.GearPct(g)
    local t = LV.GearTotal()
    return t > 0 and g / t * 100 or nil
end
LV.Invalidate = invalidate

---------------------------------------------------------------- candidates and gains
-- every candidate a level-`level` player of class `cls` can wear now (lvl <= level) or soon (lvl <= level + 5), with .score;
-- sorted by score, best first. Your own items replace the table's entry for the same id.
function LV.Candidates(level, cls, soon)
    cls = cls or LV.PlayerClass()
    level = level or LV.PlayerLevel()
    local d, w = LV.DB(cls), LV.Weights()
    local max = level + (soon and SOON or 0)
    local out, mine = {}, {}
    for _, c in ipairs(owned()) do mine[c.id] = c end
    local function add(rec)
        if rec.lvl <= max and legal(rec, cls, level) then
            local c = {}
            for k, v in pairs(rec) do c[k] = v end
            c.score = score(rec.stats, rec.slot, w)
            out[#out + 1] = c
        end
    end
    for id, rec in pairs(d) do if not mine[id] then add(rec) end end
    for _, rec in pairs(mine) do add(rec) end
    table.sort(out, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.id < b.id end)
    return out
end

-- inventory slots a candidate can replace, given what is worn (two-hander in the main hand: no off-hand candidates)
local function targets(c, e, cls)
    if c.slot == "oneHand" and not DW[cls] then return { 16 } end
    local t = {}
    for _, inv in ipairs(INV[c.slot] or {}) do
        if not (inv == 17 and e[16].slot == "twoHand") then t[#t + 1] = inv end
    end
    return t
end
-- score of what the candidate replaces in `inv` (a two-hander replaces both hands); nil while a worn item there is not loaded
local function baseFor(c, inv, e)
    if c.slot == "twoHand" then if e[16].unknown or e[17].unknown then return nil end return e[16].score + e[17].score end
    if e[inv].unknown then return nil end
    return e[inv].score
end

-- gain over what is worn: gain, pct (nil when nothing is worn), inv slot | nil when worn or not wearable there.
-- Rings/trinkets/dual-wield one-handers compare with the weaker of the two.
function LV.GainOf(c)
    local e, cls = equipped(), LV.PlayerClass()
    local best, bestInv, bestBase
    local tg = targets(c, e, cls)
    for _, inv in ipairs(tg) do if e[inv].id == c.id then return nil end end
    for _, inv in ipairs(tg) do
        local b = baseFor(c, inv, e)
        if b and (not bestBase or b < bestBase) then bestInv, bestBase = inv, b end
    end
    if not bestInv then return nil end
    best = c.score - bestBase
    return best, bestBase > 0 and (best / bestBase * 100) or nil, bestInv
end

-- one row per paper-doll slot: {slot, slotName, equippedId, best = candidate + {gain, pct}, soon = candidate + {gain, pct}}
-- best: highest gain at your level; soon: highest gain among items for the next 1..5 levels. Ring 2 / Trinket 2 skip the
-- item that row 1 already suggests.
function LV.Rows(level)
    level = level or LV.PlayerLevel()
    local e, cls = equipped(), LV.PlayerClass()
    local cands = LV.Candidates(level, cls, true)
    local rows, taken = {}, {}
    for _, inv in ipairs(PAPERDOLL) do
        local row = { slot = inv, slotName = slotName(inv), equippedId = e[inv].id, unknown = e[inv].unknown }
        for _, c in ipairs(cands) do
            local key = c.lvl <= level and "best" or "soon"
            if not row[key] and not taken[c.id] then
                local ok = false
                for _, t in ipairs(targets(c, e, cls)) do if t == inv then ok = true end end
                local worn = false
                for _, t in ipairs(INV[c.slot] or {}) do if e[t].id == c.id then worn = true end end
                local b = ok and not worn and baseFor(c, inv, e)
                if b then
                    local g = c.score - b
                    if g > 0.05 then
                        local r = {}
                        for k, v in pairs(c) do r[k] = v end
                        r.gain, r.pct = g, b > 0 and g / b * 100 or nil
                        row[key] = r
                    end
                end
            end
            if row.best and row.soon then break end
        end
        if row.best then taken[row.best.id] = true end
        if row.soon then taken[row.soon.id] = true end
        rows[#rows + 1] = row
    end
    return rows
end

local function gainText(g, pct)
    if pct then return string.format("+%.1f (+%d%%)", g, math.floor(pct + 0.5)) end
    return string.format("+%.1f", g)
end
LV.GainText = gainText

---------------------------------------------------------------- tooltip
local function tipMode() local ui = _G.TorporSimDB and _G.TorporSimDB.ui; return ui and ui.tip or "on" end

-- "TorporSim: Upgrade +12.3 (+8%) for Hands" (or "Upgrade at level 23: ...") and the source; nil unless it is an upgrade
-- you can wear now or within 5 levels. O(1): table lookup + cached equipped scores.
function LV.TooltipLines(id)
    if not id or tipMode() == "off" then return nil end
    local rec = LV.DB()[id]
    if not rec then return nil end
    local level, cls = LV.PlayerLevel(), LV.PlayerClass()
    if rec.lvl > level + SOON or not legal(rec, cls, level) then return nil end
    local c = { id = rec.id, slot = rec.slot, score = score(rec.stats, rec.slot, LV.Weights()) }
    local g, pct, inv = LV.GainOf(c)
    if not g or g <= 0.05 then return nil end
    local l1
    if rec.lvl > level then l1 = string.format(L["TorporSim: Upgrade at level %s: %s for %s"], (rec.est and "~" or "") .. rec.lvl, gainText(g, pct), slotName(inv))
    else l1 = string.format(L["TorporSim: Upgrade %s for %s"], gainText(g, pct), slotName(inv)) end
    local own = ns.OwnedItems and ns.OwnedItems()[id]
    local src = own and L["In your bags"] or (rec.src ~= "" and rec.src) or nil
    return l1, src and ("- " .. src) or nil, g
end

-- "TorporSim: Gear value +2.3% (Enhancement)" for any item the table knows and the class can wear (any level); nil when it
-- changes nothing, the tooltip option is off, or only upgrades are wanted and it is not one.
function LV.ValueLine(id)
    local mode = tipMode()
    if not id or mode == "off" then return nil end
    local rec = LV.DB()[id]
    if not rec or not legal(rec, LV.PlayerClass(), math.max(LV.PlayerLevel(), rec.lvl)) then return nil end
    local g = LV.GainOf({ id = rec.id, slot = rec.slot, score = score(rec.stats, rec.slot, LV.Weights()) })
    local pct = g and LV.GearPct(g)
    if not pct or math.abs(pct) < 0.05 or (mode == "upgrades" and pct <= 0) then return nil end
    return string.format(L["TorporSim: Gear value %+.1f%% (%s)"], pct, LV.SpecName()), pct
end

-- set id -> name, how many of its items you own (equipped, bags, bank cache)
function LV.SetInfo(setId)
    local s = setId and ns.ItemSets and ns.ItemSets[setId]
    if not s then return nil end
    local name, ids = s:match("^([^;]*);(.*)$")
    local own, n = ns.OwnedItems and ns.OwnedItems() or {}, 0
    for id in (ids or ""):gmatch("%d+") do if own[tonumber(id)] then n = n + 1 end end
    return name, n
end

-- the best `n` upgrades you can wear now in inventory slot `inv`, best first (Gear Planner, expanded slot)
function LV.SlotList(inv, level, n, cands)
    level = level or LV.PlayerLevel()
    local e, cls = equipped(), LV.PlayerClass()
    local out = {}
    for _, c in ipairs(cands or LV.Candidates(level, cls)) do
        local fits, worn = false, false
        for _, t in ipairs(targets(c, e, cls)) do if t == inv then fits = true end end
        for _, t in ipairs(INV[c.slot] or {}) do if e[t].id == c.id then worn = true end end
        local b = fits and not worn and baseFor(c, inv, e)
        if fits and not worn and not b then break end -- the worn item is not loaded yet: no gains to show
        if b then
            local g = c.score - b
            if g <= 0.05 then break end -- sorted by score: nothing further down beats the worn item
            local r = {}
            for k, v in pairs(c) do r[k] = v end
            r.gain, r.pct = g, b > 0 and g / b * 100 or nil
            out[#out + 1] = r
            if #out >= (n or 5) then break end
        end
    end
    return out
end

-- loot rolls (Rolls.lua): a candidate for an item link, scored with the link's own stats (random suffix) and weights `w` (nil: yours).
-- -> candidate | nil (the item table does not know it) ; nil, true while the client is still loading the link (wait, never score 0)
function LV.LinkCand(link, w)
    local id = idOf(link)
    local rec = id and LV.DB()[id]
    if not rec then return nil end
    local st, unknown = statsOf(link, rec)
    if unknown then return nil, true end
    return { id = id, slot = rec.slot, lvl = rec.lvl, kind = rec.kind, classes = rec.classes, stats = st, score = score(st, rec.slot, w or LV.Weights()) }
end
-- the default weights of talent tree `spec` ("Restoration") of your class, nil when it is not one of its trees (off-spec gear sets)
function LV.SpecWeights(spec)
    local cls = LV.PlayerClass()
    for i, name in ipairs(TREES[cls] or {}) do if name == spec then return DEFAULTS[(ROLE[cls] or ROLE.warrior)[i] or "melee"] end end
end

-- gain for bag highlight / loot border: >0 when the item is an upgrade you can wear now
function LV.UpgradeGain(id)
    local rec = id and LV.DB()[id]
    if not rec or rec.lvl > LV.PlayerLevel() or not legal(rec, LV.PlayerClass(), LV.PlayerLevel()) then return nil end
    local g = LV.GainOf({ id = rec.id, slot = rec.slot, score = score(rec.stats, rec.slot, LV.Weights()) })
    return g and g > 0.05 and g or nil
end

---------------------------------------------------------------- Gear Planner rows
local T = {}

-- flat list: a row per slot (best now; an expanded slot adds its top 5), then a "Soon" header and a row per slot with a soon item
function LV.Flat(rows, level, expanded)
    local flat, cands = {}, nil
    for _, r in ipairs(rows) do
        flat[#flat + 1] = { kind = "now", row = r }
        if expanded and expanded[tostring(r.slot)] then
            cands = cands or LV.Candidates(level, LV.PlayerClass()) -- once per refresh, shared by every expanded slot
            local list = LV.SlotList(r.slot, level, 5, cands)
            if #list == 0 then flat[#flat + 1] = { kind = "header", note = true, text = L["Nothing better at your level"] } end
            for _, c in ipairs(list) do flat[#flat + 1] = { kind = "cand", row = r, cand = c } end
        end
    end
    local soon = {}
    for _, r in ipairs(rows) do if r.soon then soon[#soon + 1] = { kind = "soon", row = r } end end
    if #soon > 0 then
        flat[#flat + 1] = { kind = "header", text = string.format(L["Soon (levels %d-%d)"], level + 1, level + SOON) }
        for _, s in ipairs(soon) do flat[#flat + 1] = s end
    end
    return flat
end

-- "+4.0 (+1.2% gear)": the gain and its share of your whole gear value
local function valueText(g, slotPct)
    local pct = LV.GearPct(g)
    if pct then return string.format("%+.1f (%+.1f%%)", g, pct) end
    return gainText(g, slotPct)
end

-- source, then markers: in the plan's set (star), set piece "Set: Name (2 owned)"
local function candSub(c)
    local s = (c.src and c.src ~= "") and c.src or L["Source unknown"]
    local name, n = LV.SetInfo(c.set)
    if name then s = s .. " · " .. string.format(L["Set: %s (%d owned)"], name, n) end
    return s
end

LV.ValueText, LV.CandSub = valueText, candSub -- the Gear Planner's rows (Planner.lua)

-- the Gear Planner page (Planner.lua draws it)
function LV.TabRefresh() T.count = nil; if ns.Planner and ns.Planner.Refresh then ns.Planner.Refresh() end end

-- upgrades you can wear at your level (page list count); cached until gear, bags or the plan change
function LV.Count()
    local level = LV.PlayerLevel()
    if not T.count or T.countLvl ~= level then
        local n = 0
        for _, r in ipairs(LV.Rows(level)) do if r.best then n = n + 1 end end
        T.count, T.countLvl = tostring(n), level
    end
    return T.count
end

---------------------------------------------------------------- events
if ns.On then
    local function drop() invalidate(); T.count = nil end
    ns.On("GEAR", drop); ns.On("OWNED", drop); ns.On("PLAN", drop)
end
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    local bankOpen, scanDue = false, false
    for _, e in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP",
        "CHARACTER_POINTS_CHANGED", "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", Guard("Level.OnEvent", function(_, ev, arg1)
        if ev == "BANKFRAME_OPENED" then bankOpen = true; LV.ScanBank(); invalidate()
        elseif ev == "BANKFRAME_CLOSED" then bankOpen = false
        elseif ev == "PLAYER_LEVEL_UP" then levelOverride = tonumber(NS(arg1)); invalidate()
            if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
        elseif ev == "CHARACTER_POINTS_CHANGED" then invalidate() -- talents pick the default weights
        elseif ev == "GET_ITEM_INFO_RECEIVED" or ev == "ITEM_DATA_LOAD_RESULT" then LV.OnItemLoaded(tonumber(NS(arg1)))
        elseif bankOpen then -- a burst of bag events scans the bank once
            local T = _G.C_Timer
            if not (T and T.After) then LV.ScanBank(); invalidate()
            elseif not scanDue then scanDue = true; T.After(0.5, function() scanDue = false; LV.ScanBank(); invalidate() end) end
        end
    end))
end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("level", L["Gear Planner"], function(pane) ns.Planner.Build(pane) end, LV.TabRefresh, LV.Count) end
