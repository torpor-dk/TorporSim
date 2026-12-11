-- TorporSim: professions and known recipes, read when the trade skill or craft window opens (GetTradeSkill* / GetCraft*, every
-- call under pcall, never in combat), kept per character in TorporSimCharDB.professions and exported in TSIM-CHAR1 as
-- `professions: [{name, skill, recipes: [{spellId, itemId}]}]` (aggro.torpor.dk GET /api/crafters). Recipes merge across
-- opens, so a collapsed header or a filter never loses one; a lower skill than before (profession dropped and learned again)
-- starts the list over.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.Professions = P

local MAX_RECIPES, MAX_ROWS = 1000, 2000 -- server cap per profession; rows read per window
local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local Safe = ns.Safe or tonumber
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return NS(a), NS(b), NS(c) end end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function link(s, kind) return type(s) == "string" and tonumber(s:match("|H" .. kind .. ":(%d+)")) or nil end
local function spellOf(s) return link(s, "enchant") or link(s, "spell") end

local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.professions) ~= "table" then d.professions = {} end
    return d.professions
end

-- trade = GetTradeSkill* (most professions), craft = GetCraft* (enchanting on classic clients); typeAt: position of the row type
local SOURCES = {
    trade = { line = { "GetTradeSkillLine" }, num = "GetNumTradeSkills", info = "GetTradeSkillInfo", typeAt = 2,
        recipe = "GetTradeSkillRecipeLink", item = "GetTradeSkillItemLink" },
    craft = { line = { "GetCraftDisplaySkillLine", "GetCraftSkillLine" }, num = "GetNumCrafts", info = "GetCraftInfo", typeAt = 3,
        recipe = "GetCraftRecipeLink", item = "GetCraftItemLink" },
}

-- Forever's profession window (C_TradeSkillUI, retail style; owner 2026-12-08: the GetTradeSkill* calls read nothing there, so no recipe
-- was ever saved). Learned recipes only: recipe id = the recipe spell, the created item from the recipe link or the schematic.
-- -> the same shape as P.Read, false when the window is not ready (linked, guild, NPC, data changing), nil without the API
function P.ReadUI()
    local C = _G.C_TradeSkillUI
    if type(C) ~= "table" or type(C.GetAllRecipeIDs) ~= "function" or type(C.GetRecipeInfo) ~= "function" then return nil end
    if C.IsTradeSkillReady and not pc(C.IsTradeSkillReady) then return false end
    if pc(C.IsTradeSkillLinked) or pc(C.IsTradeSkillGuild) or pc(C.IsNPCCrafting) or pc(C.IsDataSourceChanging) then return false end
    local info = pc(C.GetBaseProfessionInfo)
    if type(info) ~= "table" then return false end
    local name = (Safe(info.parentProfessionID) or 0) > 0 and info.parentProfessionName or info.professionName
    local rank, max = Safe(info.skillLevel), Safe(info.maxSkillLevel)
    if type(name) ~= "string" or name == "" or not rank or rank <= 0 then return false end
    local ids = pc(C.GetAllRecipeIDs)
    local recipes = {}
    for i = 1, math.min(type(ids) == "table" and #ids or 0, MAX_ROWS) do
        local id = Safe(ids[i])
        local ri = id and pc(C.GetRecipeInfo, id)
        if type(ri) == "table" and ri.learned and not ri.isRecraft and not ri.isDummyRecipe then
            local item = link(pc(C.GetRecipeItemLink, id), "item")
            if not item then local sc = pc(C.GetRecipeSchematic, id, false); item = type(sc) == "table" and Safe(sc.outputItemID) or nil end
            recipes[#recipes + 1] = { spellId = id, itemId = item and item > 0 and item or nil, name = type(ri.name) == "string" and ri.name or nil }
        end
    end
    return { name = name, skill = rank, max = max, recipes = recipes }
end

-- -> {name, skill, max, recipes = {{spellId, itemId, name}}} of the open window, or nil (no window, a linked one, no skill rank)
function P.Read(kind)
    if kind == "trade" then local u = P.ReadUI(); if u ~= nil then return u or nil end end
    local s = SOURCES[kind]
    if not s or pc(_G.IsTradeSkillLinked) then return nil end
    local name, rank, max
    for _, f in ipairs(s.line) do
        name, rank, max = pc(_G[f], 1)
        if name then break end
    end
    rank, max = Safe(rank), Safe(max)
    if type(name) ~= "string" or name == "" or name == "UNKNOWN" or not rank or rank <= 0 then return nil end
    local recipes = {}
    local n = math.min(Safe((pc(_G[s.num]))) or 0, MAX_ROWS)
    for i = 1, n do
        local rname = pc(_G[s.info], i)
        local t = select(s.typeAt, pc(_G[s.info], i))
        if t ~= "header" and t ~= "subheader" then
            local r, it = pc(_G[s.recipe], i), pc(_G[s.item], i)
            local sp, item = spellOf(r) or spellOf(it), link(it, "item") or link(r, "item")
            if sp or item then recipes[#recipes + 1] = { spellId = sp, itemId = item, name = type(rname) == "string" and rname or nil } end
        end
    end
    return { name = name, skill = rank, max = max, recipes = recipes }
end

local function key(r) return r.spellId and ("s" .. r.spellId) or ("i" .. tostring(r.itemId)) end

function P.Save(p)
    if type(p) ~= "table" then return end
    local d = db()
    local old = d[p.name]
    local list, seen = {}, {}
    local function add(r)
        if type(r) == "table" and #list < MAX_RECIPES and (r.spellId or r.itemId) and not seen[key(r)] then
            seen[key(r)] = true; list[#list + 1] = { spellId = r.spellId, itemId = r.itemId, name = type(r.name) == "string" and r.name or nil }
        end
    end
    for _, r in ipairs(p.recipes) do add(r) end
    if type(old) == "table" and type(old.recipes) == "table" and (tonumber(old.skill) or 0) <= p.skill then
        for _, r in ipairs(old.recipes) do add(r) end
    end
    d[p.name] = { skill = p.skill, max = p.max, at = pc(_G.time), recipes = list }
    return d[p.name]
end

-- names of the character's current skill lines, or nil when the client cannot tell (then nothing is filtered)
local function current()
    local list = ns.Compat and ns.Compat.Professions() or {}
    if #list == 0 then return nil end
    local have = {}
    for _, p in ipairs(list) do have[p.name] = true end
    return have
end

-- the TSIM-CHAR1 `professions` list, sorted by name; nil when none is cached. A cached profession the character no longer
-- has (dropped) is left out.
function P.Export()
    local have, out = current(), {}
    for name, p in pairs(db()) do
        if type(p) == "table" and type(p.recipes) == "table" and (not have or have[name]) then
            local recipes = {}
            for _, r in ipairs(p.recipes) do if type(r) == "table" then recipes[#recipes + 1] = { spellId = r.spellId, itemId = r.itemId } end end
            out[#out + 1] = { name = name, skill = p.skill, recipes = recipes }
        end
    end
    if #out == 0 then return nil end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

function P.Scan(kind) if not inCombat() then return P.Save(P.Read(kind)) end end

if _G.CreateFrame then
    local f, due = _G.CreateFrame("Frame"), {}
    local KIND = { TRADE_SKILL_SHOW = "trade", TRADE_SKILL_UPDATE = "trade", CRAFT_SHOW = "craft", CRAFT_UPDATE = "craft",
        TRADE_SKILL_LIST_UPDATE = "trade", TRADE_SKILL_DATA_SOURCE_CHANGED = "trade" } -- the last two: Forever's C_TradeSkillUI window
    for e in pairs(KIND) do pcall(f.RegisterEvent, f, e) end -- an event the client does not know raises
    -- one read a second after the first show/update event (the list fills over a few events)
    f:SetScript("OnEvent", Guard("Professions.OnEvent", function(_, e)
        local kind, T = KIND[e], _G.C_Timer
        if not (T and T.After) then return P.Scan(kind) end
        if due[kind] then return end
        due[kind] = true
        T.After(1, function() due[kind] = nil; pcall(P.Scan, kind) end)
    end))
end
