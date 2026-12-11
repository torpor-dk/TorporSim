-- Minimal WoW Forever API mock for luajit tests.
-- M.reset(over) installs a fresh Shaman character in _G; `over` fields replace the defaults.
-- M.load(files...) loads addon files into a fresh TorporSim namespace and returns it.
local M = {}
-- PUC lua5.1 has no `bit`: minimal unsigned shim (bxor/band/rshift on 32-bit values) so the suite also runs there.
if not _G.bit and not pcall(require, "bit") then
    local function op(f) return function(a, b)
        local r, p = 0, 1
        a, b = a % 4294967296, b % 4294967296
        for _ = 1, 32 do
            if f(a % 2, b % 2) then r = r + p end
            a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
        end
        return r
    end end
    _G.bit = { bxor = op(function(x, y) return x ~= y end), band = op(function(x, y) return x == 1 and y == 1 end),
        rshift = function(a, n) return math.floor((a % 4294967296) / 2 ^ n) end }
end
local dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or "."
M.addon_dir = dir .. "/../TorporSim"
-- the aggro-guild checkout whose decoder the cross-checks run, in the order of tools/build-guild-addon.mjs: $AGGRO_DIR (or the older $AGGRO_GUILD),
-- the sibling of this repo, the owner's home checkout (a worktree has no sibling); the sibling path when none has the decoder (the test then skips)
function M.aggro_dir()
    local list = { os.getenv("AGGRO_DIR") or "", os.getenv("AGGRO_GUILD") or "", M.addon_dir .. "/../../../aggro-guild", (os.getenv("HOME") or "") .. "/Documents/ZED/ai-projects/aggro-guild" }
    for _, d in ipairs(list) do
        local h = io.open(d .. "/server/providers/addon.js")
        if h then h:close(); return d end
    end
    return list[3]
end

-- Positions (rowIdx, colIdx) per talent, from docs/shaman-tree.json (Elemental, Enhancement, Restoration).
local TREE = {
    { {0,1},{0,2},{1,0},{1,1},{1,2},{1,3},{2,0},{2,1},{3,0},{3,1},{3,3},{4,0},{4,1},{4,2},{5,2},{6,1} },
    { {0,0},{0,1},{0,2},{1,0},{1,1},{1,2},{2,0},{2,2},{2,3},{3,0},{3,1},{3,2},{3,3},{4,0},{4,1},{4,2},{5,2},{6,1} },
    { {0,1},{0,2},{1,0},{1,1},{1,2},{1,3},{2,0},{2,1},{2,2},{3,0},{3,1},{3,2},{4,1},{4,2},{5,2},{6,1} },
}
local STARTS = { 1020, 5020, 9080 }

-- "0530031-053030310051212251-05" -> trait nodes for the C_Traits mock
local function trait_api(talents)
    local nodes, id = {}, 0
    local tabs = {}
    for part in (talents .. "-"):gmatch("([^-]*)-") do tabs[#tabs + 1] = part end
    for t = 1, 3 do
        for i, rc in ipairs(TREE[t]) do
            id = id + 1
            local rank = tonumber((tabs[t] or ""):sub(i, i)) or 0
            nodes[id] = { ID = id, isVisible = true, posX = STARTS[t] + rc[2] * 600, posY = 2130 + rc[1] * 600,
                activeRank = rank, ranksPurchased = rank, maxRanks = 5, entryIDs = { id } }
        end
    end
    return {
        GetConfigInfo = function() return { treeIDs = { 1 } } end,
        GetTreeNodes = function() local l = {} for k in pairs(nodes) do l[#l + 1] = k end table.sort(l) return l end,
        GetNodeInfo = function(_, nodeID) return nodes[nodeID] end,
        GetEntryInfo = function(_, e) return { definitionID = e } end,
        GetDefinitionInfo = function(d) return { spellID = 1000 + d } end,
        GetTreeCurrencyInfo = function() return { { spent = 0 } } end,
    }
end

local GEAR = {
    [1] = "|cff1eff00|Hitem:12345:0:0:0:0:0:0:0:60|h[Helm]|h|r",
    [16] = "|cff0070dd|Hitem:23456:2564:0:0:0:0:-12:0:60|h[Axe]|h|r",
}

-- Secret value sentinel (Midnight-style): compare/arith/concat raise, issecretvalue() is true. UnitPower/UnitPowerMax return it
-- while M.combat is set.
local function boom(what) return function() error("attempt to " .. what .. " a secret number value (mock)", 2) end end
M.SECRET = setmetatable({}, { __lt = boom("compare"), __le = boom("compare"), __add = boom("perform arithmetic on"),
    __sub = boom("perform arithmetic on"), __mul = boom("perform arithmetic on"), __div = boom("perform arithmetic on"),
    __unm = boom("perform arithmetic on"), __concat = boom("concatenate"), __eq = boom("compare"), __tostring = boom("convert") })
M.combat = false

function M.reset(over)
    over = over or {}
    local g = _G
    M.combat = false
    g.issecretvalue = function(v) return rawequal(v, M.SECRET) end
    g.TorporSimDB, g.FuryveinJackpotDB, g.TorporSim = nil, nil, nil
    g.UnitFullName = function() return over.name or "Torpor", over.realm or "Realm" end
    g.UnitName = function() return over.name or "Torpor" end
    g.GetRealmName = function() return "Realm" end
    g.UnitClass = function() return "Shaman", "SHAMAN" end
    g.UnitRace = function() return "Dwarf", "Dwarf", 3 end
    g.UnitLevel = function() return 60 end
    g.GetInventoryItemLink = function(_, slot) return GEAR[slot] end
    local stats = { 299, 120, 250, 285, 80 } -- str agi sta int spi
    g.UnitStat = function(_, i) return stats[i], stats[i], 0, 0 end
    g.UnitAttackPower = function() return 1000, 285, 0 end
    g.GetSpellBonusDamage = function(school) return school == 4 and 443 or 100 end
    g.GetHitModifier = function() return 3 end
    g.GetSpellHitModifier = function() return 1 end
    g.GetCritChance = function() return 22.5 end
    g.GetSpellCritChance = function() return 8.25 end
    g.UnitPower = function() if M.combat then return M.SECRET end return 3000 end
    g.UnitPowerMax = function() if M.combat then return M.SECRET end return 5515 end
    g.UnitDamage = function() return 300, 420, 0, 0, 0, 1, 1 end
    g.UnitAttackSpeed = function() return 3.6, 0 end
    g.C_ClassTalents = { GetActiveConfigID = function() return 1 end }
    g.C_Traits = trait_api(over.talents or "0530031-053030310051212251-05")
    local auras = over.auras or {} -- spellIds of the buffs on the player
    g.UnitBuff = function(_, i) local id = auras[i]; if id then return "Buff" .. id, "icon", 1, nil, 0, 0, "player", false, false, id end end
    g.GetWeaponEnchantInfo = nil
    if over.weaponEnchant then local w = over.weaponEnchant; g.GetWeaponEnchantInfo = function() return w[1], 1000, 1, w[2], false end end
    g.GetBuildInfo = function() return "1.60.1", "69913", "x", 16001 end
    g.GetLocale = function() return "enUS" end
    g.C_Container = nil; g.GetContainerNumSlots = nil; g.GetContainerItemLink = nil
    g.IsEquippableItem = function() return true end
    g.NUM_BAG_SLOTS = 4
    for k, v in pairs(over.globals or {}) do g[k] = v end
end

function M.with_bags(links)
    _G.C_Container = {
        GetContainerNumSlots = function(bag) return bag == 0 and #links or 0 end,
        GetContainerItemLink = function(bag, slot) return links[slot] end,
    }
end

function M.load(...)
    local ns = {}
    local files = { ... }
    if files[1] ~= "Theme" then table.insert(files, 1, "Theme") end -- every UI file uses ns.Theme (TOC: loaded right after Json)
    local hasCompat = false
    for _, f in ipairs(files) do if f == "Compat" then hasCompat = true end end
    if not hasCompat then table.insert(files, 1, "Compat") end -- ns.Compat: C_* first, classic globals second (TOC: first file)
    local hasRep = false
    for _, f in ipairs(files) do if f == "Rep" then hasRep = true end end
    if not hasRep then table.insert(files, 2, "Rep") end -- ns.Rep: reputation helpers Journal/Chars/Armory share (TOC: before Journal)
    for _, f in ipairs(files) do
        local chunk = assert(loadfile(M.addon_dir .. "/" .. f .. ".lua"))
        chunk("TorporSim", ns)
    end
    _G.TorporSim = ns
    return ns
end

return M
