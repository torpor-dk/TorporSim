-- TorporSim: one place for client APIs that WoW Forever (retail-style 1.60 client) moved into C_* namespaces. Each reader takes the
-- C_* function when it exists, else the classic global, and returns the classic shape the callers already use. Every call pcall'd.
-- (/tsim dump of 2026-12-08: GetItemInfo, GetFactionInfo, GetNumFactions, GetContainer*, GetItemCount, GetNumQuestLogEntries,
-- GetQuestLogTitle, GetNumSkillLines, GetTradeSkill*, DoTradeSkill are all missing there.)
local _, ns = ...
ns = ns or _G.TorporSim or {}
local CP = {}
ns.Compat = CP

local function fn(ns_, name) local t = _G[ns_]; return (type(t) == "table" and type(t[name]) == "function" and t[name]) or nil end
local function pick(ns_, name, global) return fn(ns_, name) or (type(_G[global or name]) == "function" and _G[global or name]) or nil end
local function pc(f, ...) if not f then return nil end local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, table.maxn(r)) end end

---------------------------------------------------------------- items
-- all of GetItemInfo's returns (name, link, quality, ilvl, minLevel, type, subType, stack, equipLoc, icon, sellPrice, classID, ...)
function CP.ItemInfo(id) return pc(pick("C_Item", "GetItemInfo"), id) end
function CP.ItemCount(id, ...) return pc(pick("C_Item", "GetItemCount"), id, ...) end
function CP.ItemIcon(id) return pc(fn("C_Item", "GetItemIconByID") or _G.GetItemIcon, id) end
-- true / false: the client knows the item id (GetItemInfoInstant, no server query); nil: no such API on this client
function CP.ItemKnown(id) local f = pick("C_Item", "GetItemInfoInstant"); if f then return pc(f, id) ~= nil end end
function CP.RequestItem(id) return pc(fn("C_Item", "RequestLoadItemDataByID"), id) end

---------------------------------------------------------------- bags
function CP.BagSlots(bag) return pc(pick("C_Container", "GetContainerNumSlots"), bag) end
function CP.BagLink(bag, slot) return pc(pick("C_Container", "GetContainerItemLink"), bag, slot) end
-- -> stack count of a bag slot (C_Container returns a table, the classic call texture, count, ...)
function CP.BagCount(bag, slot)
    local f = fn("C_Container", "GetContainerItemInfo")
    if f then local t = pc(f, bag, slot); return type(t) == "table" and tonumber(t.stackCount) or nil end
    local _, n = pc(_G.GetContainerItemInfo, bag, slot)
    return tonumber(n)
end
local function bagIndex(k) local E = _G.Enum; local g = type(E) == "table" and E.BagIndex; return type(g) == "table" and tonumber(g[k]) or nil end
-- the carried bags: 0..NUM_BAG_SLOTS, plus the reagent bag where the client has one (Forever: Enum.BagIndex.ReagentBag = 5)
function ns.BagIDs()
    local t = {}
    for b = 0, tonumber(_G.NUM_BAG_SLOTS) or 4 do t[#t + 1] = b end
    local r = bagIndex("ReagentBag")
    if r and r > t[#t] then t[#t + 1] = r end
    return t
end
-- the bank: -1, the reagent bank (-3) where it exists, then the character bank tabs (Forever, like Syndicator: Enum.BagIndex.
-- CharacterBankTab_1..) or the legacy bank bags after the last carried bag. Never Enum.BagIndex.BankBag_N: classic's enum has wrong
-- values there. A carried bag is never bank.
function ns.BankBagIDs()
    local carried = ns.BagIDs()
    local last, t, mine = carried[#carried], {}, {}
    for _, b in ipairs(carried) do mine[b] = true end
    local function add(b) if b and not mine[b] then mine[b] = true; t[#t + 1] = b end end
    add(-1); add(bagIndex("Reagentbank"))
    if bagIndex("CharacterBankTab_1") then
        for i = 1, 20 do local b = bagIndex("CharacterBankTab_" .. i); if not b then break end add(b) end
    else
        for b = last + 1, last + (tonumber(_G.NUM_BANKBAGSLOTS) or 6) do add(b) end
    end
    return t
end
-- live lookup at click time: the first unlocked stack of id in the carried bags -> bag, slot (nil when none)
function ns.FindInBags(id)
    id = tonumber(id)
    local f = fn("C_Container", "GetContainerItemInfo")
    for _, b in ipairs(ns.BagIDs()) do
        for s = 1, tonumber((CP.BagSlots(b))) or 0 do
            local iid, locked
            if f then
                local d = pc(f, b, s)
                iid, locked = type(d) == "table" and tonumber(d.itemID), type(d) == "table" and d.isLocked
            else
                iid, locked = tonumber((pc(_G.GetContainerItemID, b, s))), select(3, pc(_G.GetContainerItemInfo, b, s))
            end
            if id and iid == id and not locked then return b, s end
        end
    end
end

---------------------------------------------------------------- reputation
function CP.NumFactions() return tonumber((pc(pick("C_Reputation", "GetNumFactions")))) end
-- classic GetFactionInfo shape: name, description, standingID, barMin, barMax, barValue, atWar, canToggle, isHeader, isCollapsed,
-- hasRep, isWatched, isChild, factionID
local function unpackFaction(d)
    if type(d) ~= "table" or not d.name then return nil end
    return d.name, d.description, d.reaction, d.currentReactionThreshold, d.nextReactionThreshold, d.currentStanding, d.atWarWith,
        d.canToggleAtWar, d.isHeader, d.isCollapsed, d.isHeaderWithRep, d.isWatched, d.isChild, d.factionID
end
function CP.FactionInfo(i)
    local f = fn("C_Reputation", "GetFactionDataByIndex")
    if f then return unpackFaction((pc(f, i))) end
    return pc(_G.GetFactionInfo, i)
end
function CP.FactionInfoByID(id)
    local f = fn("C_Reputation", "GetFactionDataByID")
    if f then return unpackFaction((pc(f, id))) end
    return pc(_G.GetFactionInfoByID, id)
end

---------------------------------------------------------------- quest log
function CP.NumQuestLogEntries() return tonumber((pc(pick("C_QuestLog", "GetNumQuestLogEntries")))) end
-- -> title, level, isHeader, questID (the parts of GetQuestLogTitle callers use)
function CP.QuestLogEntry(i)
    local f = fn("C_QuestLog", "GetInfo")
    if f then
        local q = pc(f, i)
        if type(q) ~= "table" then return nil end
        return q.title, q.level, q.isHeader and true or false, q.questID
    end
    local title, level, _, header, _, _, _, id = pc(_G.GetQuestLogTitle, i)
    return title, level, header and true or false, id
end
-- -> list of {text, have, need, done} for a quest (log index i, quest id)
function CP.QuestObjectives(i, id)
    local f = fn("C_QuestLog", "GetQuestObjectives")
    local out = {}
    if f and id then
        local l = pc(f, id)
        for _, o in ipairs(type(l) == "table" and l or {}) do
            if type(o) == "table" then
                out[#out + 1] = { text = tostring(o.text or ""), have = tonumber(o.numFulfilled) or (o.finished and 1 or 0),
                    need = tonumber(o.numRequired) or 1, done = o.finished and true or false }
            end
        end
        return out
    end
    for k = 1, 20 do
        local text, _, fin = pc(_G.GetQuestLogLeaderBoard, k, i)
        if type(text) ~= "string" then break end
        out[#out + 1] = { text = text, done = fin and true or false }
    end
    return out
end

---------------------------------------------------------------- professions
-- -> list of {name, rank, max, skillLine}: GetProfessions on retail-style clients, else the classic skill lines (non-headers)
function CP.Professions()
    local out = {}
    if type(_G.GetProfessions) == "function" then
        local r = { pcall(_G.GetProfessions) }
        if r[1] then
            for i = 2, 7 do
                if r[i] then
                    local name, _, rank, max, _, _, line = pc(_G.GetProfessionInfo, r[i])
                    if type(name) == "string" then out[#out + 1] = { name = name, rank = tonumber(rank), max = tonumber(max), skillLine = line } end
                end
            end
            return out
        end
    end
    for i = 1, math.min(tonumber((pc(_G.GetNumSkillLines))) or 0, 100) do
        local name, header, _, rank, _, _, max = pc(_G.GetSkillLineInfo, i)
        if type(name) == "string" and not header then out[#out + 1] = { name = name, rank = tonumber(rank), max = tonumber(max) } end
    end
    return out
end

-- the open trade skill window as classic rows: { prof, skill, max, rows = { {index, name, kind, itemId, made, spellId, recipeID,
-- reagents = {{name, need, have, id}}} } } or nil. index is what CP.Craft / CP.Select take (the recipe id on C_TradeSkillUI).
local DIFF = { [0] = "optimal", [1] = "medium", [2] = "easy", [3] = "trivial" }
function CP.TradeSkill()
    local C = _G.C_TradeSkillUI
    if type(C) == "table" and type(C.GetAllRecipeIDs) == "function" then
        if C.IsTradeSkillReady and not pc(C.IsTradeSkillReady) then return nil end
        local info = pc(C.GetBaseProfessionInfo)
        if type(info) ~= "table" then return nil end
        local prof = (tonumber(info.parentProfessionID) or 0) > 0 and info.parentProfessionName or info.professionName
        local out = { prof = prof, skill = tonumber(info.skillLevel), max = tonumber(info.maxSkillLevel), rows = {}, modern = true }
        local ids = pc(C.GetAllRecipeIDs)
        for _, id in ipairs(type(ids) == "table" and ids or {}) do
            local ri = pc(C.GetRecipeInfo, id)
            if type(ri) == "table" and ri.learned and not ri.isRecraft and not ri.isDummyRecipe then
                local sc = pc(C.GetRecipeSchematic, id, false)
                local row = { index = id, recipeID = id, spellId = id, name = ri.name, kind = DIFF[ri.relativeDifficulty] or "optimal", reagents = {},
                    itemId = type(sc) == "table" and tonumber(sc.outputItemID) or nil, made = type(sc) == "table" and tonumber(sc.quantityMin) or 1 }
                for _, slot in ipairs(type(sc) == "table" and type(sc.reagentSlotSchematics) == "table" and sc.reagentSlotSchematics or {}) do
                    local r = type(slot) == "table" and type(slot.reagents) == "table" and slot.reagents[1]
                    local rid = type(r) == "table" and tonumber(r.itemID)
                    if rid and (slot.required ~= false) then
                        row.reagents[#row.reagents + 1] = { id = rid, need = tonumber(slot.quantityRequired) or 1,
                            have = tonumber((CP.ItemCount(rid, true))) or 0, name = (CP.ItemInfo(rid)) or ("item:" .. rid) }
                    end
                end
                out.rows[#out.rows + 1] = row
            end
        end
        return out
    end
    local n = tonumber((pc(_G.GetNumTradeSkills)))
    if not n then return nil end
    local prof, skill, max = pc(_G.GetTradeSkillLine)
    local out = { prof = prof, skill = tonumber(skill), max = tonumber(max), rows = {} }
    for i = 1, math.min(n, 2000) do
        local name, kind = pc(_G.GetTradeSkillInfo, i)
        if type(name) == "string" and kind ~= "header" then
            local row = { index = i, name = name, kind = kind, reagents = {}, made = tonumber((pc(_G.GetTradeSkillNumMade, i))) or 1,
                itemId = tonumber(tostring(pc(_G.GetTradeSkillItemLink, i) or ""):match("item:(%d+)")),
                spellId = (function(l) l = tostring(l or ""); return tonumber(l:match("enchant:(%d+)") or l:match("spell:(%d+)")) end)(pc(_G.GetTradeSkillRecipeLink, i)) }
            for r = 1, tonumber((pc(_G.GetTradeSkillNumReagents, i))) or 0 do
                local rn, _, need, have = pc(_G.GetTradeSkillReagentInfo, i, r)
                row.reagents[#row.reagents + 1] = { name = rn, need = tonumber(need) or 1, have = tonumber(have) or 0,
                    id = tonumber(tostring(pc(_G.GetTradeSkillReagentItemLink, i, r) or ""):match("item:(%d+)")) }
            end
            out.rows[#out.rows + 1] = row
        end
    end
    return out
end
-- craft n of a row's index (a hardware click must be on the stack); true when the client took the call
function CP.Craft(index, n)
    local C = _G.C_TradeSkillUI
    if type(C) == "table" and type(C.CraftRecipe) == "function" then return (pcall(C.CraftRecipe, index, n or 1)) end
    if type(_G.DoTradeSkill) ~= "function" then return false end
    pcall(_G.SelectTradeSkill, index)
    return (pcall(_G.DoTradeSkill, index, n or 1))
end
function CP.Select(index)
    local C = _G.C_TradeSkillUI
    if type(C) == "table" and type(C.OpenRecipe) == "function" then return (pcall(C.OpenRecipe, index)) end
    pcall(_G.TradeSkillFrame_SetSelection, index)
    return (pcall(_G.SelectTradeSkill, index))
end
-- the profession window to dock beside: classic TradeSkillFrame or the retail-style ProfessionsFrame
function CP.TradeFrame() return _G.TradeSkillFrame or _G.ProfessionsFrame end

---------------------------------------------------------------- combat
function CP.Secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
-- the combat log row reader, or nil: Forever (Midnight-era client) has neither (dump 2026-12-08)
function CP.CombatLogReader() return fn("C_CombatLog", "GetCurrentEventInfo") or (type(_G.CombatLogGetCurrentEventInfo) == "function" and _G.CombatLogGetCurrentEventInfo) or nil end
local function enum(group, key, default) local E = _G.Enum; local g = type(E) == "table" and E[group]; return type(g) == "table" and tonumber(g[key]) or default end
local function plain(v) if CP.Secret(v) then return nil end return tonumber(v) end
-- the client's own damage meter (C_DamageMeter) for the player's current/last fight -> { dmg, dps, dur, spells = {{n, d}} } or nil.
-- ponytail: field names from the 12.x API (combatSources[].isLocalPlayer/totalAmount/amountPerSecond, combatSpells[].spellID/totalAmount);
-- /tsim dump combat records the real shape, adjust here if it differs. Secret values (in combat) give nil.
function CP.MeterFight()
    local M = _G.C_DamageMeter
    if type(M) ~= "table" or type(M.GetCombatSessionFromType) ~= "function" then return nil end
    if M.IsDamageMeterAvailable and not pc(M.IsDamageMeterAvailable) then return nil end
    local st, ty = enum("DamageMeterSessionType", "Current", 1), enum("DamageMeterType", "DamageDone", 0)
    local s = pc(M.GetCombatSessionFromType, st, ty)
    if type(s) ~= "table" then return nil end
    local guid = pc(_G.UnitGUID, "player")
    local me
    for _, src in ipairs(type(s.combatSources) == "table" and s.combatSources or {}) do
        if type(src) == "table" and (src.isLocalPlayer == true or (guid and src.sourceGUID == guid)) then me = src end
    end
    local dmg = me and plain(me.totalAmount)
    if not dmg or dmg <= 0 then return nil end
    local dur = plain((pc(M.GetSessionDurationSeconds, st))) or plain(s.durationSeconds)
    local out = { dmg = dmg, dps = plain(me.amountPerSecond) or (dur and dur > 0 and dmg / dur) or nil, dur = dur, spells = {} }
    local det = me.sourceGUID and pc(M.GetCombatSessionSourceFromType, st, ty, me.sourceGUID)
    for _, sp in ipairs(type(det) == "table" and type(det.combatSpells) == "table" and det.combatSpells or {}) do
        local id, d = plain(sp.spellID), plain(sp.totalAmount)
        if id and d then
            local name = pc(fn("C_Spell", "GetSpellName") or _G.GetSpellInfo, id)
            out.spells[#out.spells + 1] = { n = type(name) == "string" and name or ("spell " .. id), d = d, h = 0, c = 0, m = 0, g = 0 }
        end
    end
    return out
end

---------------------------------------------------------------- PvP and merchants (Journal.lua)
function CP.NumBattlegrounds() return tonumber((pc(_G.GetNumBattlegroundTypes))) end
-- classic GetBattlegroundInfo shape: name, canEnter, isHoliday, isRandom, battleGroundID, mapDescription, bgInstanceID, maxPlayers
function CP.BattlegroundInfo(i)
    local f = fn("C_PvP", "GetBattlegroundInfo")
    if f then
        local d = pc(f, i)
        if type(d) ~= "table" then return nil end
        return d.name, d.canEnter, d.isHoliday, d.isRandom, d.battleGroundID or d.bgID, d.mapDescription, d.bgInstanceID, d.maxPlayers
    end
    return pc(_G.GetBattlegroundInfo, i)
end
-- classic GetMerchantItemInfo shape: name, texture, price, quantity, numAvailable, isPurchasable, isUsable, extendedCost
function CP.MerchantItemInfo(i)
    local f = fn("C_MerchantFrame", "GetItemInfo")
    if f then
        local d = pc(f, i)
        if type(d) ~= "table" then return nil end
        return d.name, d.texture, d.price, d.stackCount, d.numAvailable, d.isPurchasable, d.isUsable, d.hasExtendedCost
    end
    return pc(_G.GetMerchantItemInfo, i)
end
-- PvP rank -> { r = 1..14 or 0, name?, prog? (0..1), points?, max?, level? } or nil. Classic: UnitPVPRank (5 = rank 1), GetPVPRankInfo,
-- GetPVPRankProgress. Forever has none of those (dump 2026-12-08); it has UnitHonor / UnitHonorMax / UnitHonorLevel, read as rank points.
function CP.PvPRank()
    local no = pc(_G.UnitPVPRank, "player")
    if type(no) == "number" then
        local name = no > 0 and pc(_G.GetPVPRankInfo, no) or nil
        return { r = no >= 5 and no - 4 or 0, name = type(name) == "string" and name or nil, prog = tonumber((pc(_G.GetPVPRankProgress))) }
    end
    local pts, mx = tonumber((pc(_G.UnitHonor, "player"))), tonumber((pc(_G.UnitHonorMax, "player")))
    if not (pts or mx) then return nil end
    return { r = 0, points = pts, max = mx, level = tonumber((pc(_G.UnitHonorLevel, "player"))) }
end
