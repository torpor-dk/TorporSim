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

-- -> {name, skill, max, recipes = {{spellId, itemId}}} of the open window, or nil (no window, a linked one, no skill rank)
function P.Read(kind)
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
        local t = select(s.typeAt, pc(_G[s.info], i))
        if t ~= "header" and t ~= "subheader" then
            local r, it = pc(_G[s.recipe], i), pc(_G[s.item], i)
            local sp, item = spellOf(r) or spellOf(it), link(it, "item") or link(r, "item")
            if sp or item then recipes[#recipes + 1] = { spellId = sp, itemId = item } end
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
            seen[key(r)] = true; list[#list + 1] = { spellId = r.spellId, itemId = r.itemId }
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
    local n = Safe((pc(_G.GetNumSkillLines))) or 0
    if n <= 0 then return nil end
    local have = {}
    for i = 1, math.min(n, 100) do local name = pc(_G.GetSkillLineInfo, i); if type(name) == "string" then have[name] = true end end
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
    local KIND = { TRADE_SKILL_SHOW = "trade", TRADE_SKILL_UPDATE = "trade", CRAFT_SHOW = "craft", CRAFT_UPDATE = "craft" }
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
