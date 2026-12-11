-- TorporSim: John's loot roll advice (owner 2026-12-09). Beside the default group loot roll frame (Overlay.lua's HookScript("OnShow");
-- additions only: no Blizzard function is replaced and no roll button is touched) John says Need, Need (off-spec), Greed, Disenchant
-- or Pass, with a short reason: your gain in the slot as a share of your gear value (the imported plan's sim weights, "sim"; else the
-- spec's default EP weights, "EP"), BiS / planned / plan rank, your off-spec gear sets, groupmates who want it (guild data), and what
-- the item is worth (vendor, AH after the cut, disenchant mats).
-- Auto rules (Settings, off by default): greed or disenchant on greens that are no upgrade; pass on items you cannot use. Never an
-- auto Need, never a BoP item (so no confirm popup is ever answered for you), never an item your plan lists or a groupmate wants.
-- RollOnLoot is not protected: calling it from START_LOOT_ROLL raises no blocked-action popup.
-- Your choices (and John's) go into the run's History entry (e.mine, personal data: only the "personal" consent uploads them, never
-- used for John's training): the History detail, the end-of-run card (Tracker rec.loot) and the summary line read them.
-- Ideas only, no code or art: AutoRoll (rules per rarity), PassLoot (ordered rules, BoP filter), CleanLoot (MIT; roll tracking),
-- Slash Loot (MIT; a gear check before Need), RollFrames / LootChoice (who rolled what, the winner).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local R = {}
ns.Rolls = R

R.KIND = { [0] = "pass", [1] = "need", [2] = "greed", [3] = "de" }
R.WORD = { need = "Need", offspec = "Need (off-spec)", greed = "Greed", de = "Disenchant", pass = "Pass", wait = "Thinking" }
R.COLOR = { need = { 0.2, 1, 0.2 }, offspec = { 0.3, 0.8, 1 }, greed = { 1, 0.82, 0 }, de = { 0.75, 0.45, 1 }, pass = { 0.6, 0.6, 0.6 }, wait = { 0.6, 0.6, 0.6 } }
local MINECAP = 40

local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function opt(k, d) local S = ns.Settings; local v = S and S.Get and S.Get(k); if v == nil then return d end return v end
local function coin(c) local M = ns.Market; return M and M.CoinShort and M.CoinShort(math.floor(c + 0.5)) or (math.floor(c) .. "c") end
local function same(a, b) if ns.SameName then return ns.SameName(a, b) end return a == b end -- Forever's "First Surname" (Export.lua)
local function unitName(u) if ns.UnitFullName then return ns.UnitFullName(u) end return (call(_G.UnitName, u)) end

---------------------------------------------------------------- facts
-- groupmates (party / raid, not you): their names
local function groupNames()
    local out, me = {}, unitName("player")
    local inRaid = call(_G.IsInRaid)
    for i = 1, inRaid and math.min(num(call(_G.GetNumGroupMembers)) or 0, 40) or 4 do
        local n = unitName((inRaid and "raid" or "party") .. i)
        if type(n) == "string" and not same(n, me) then out[#out + 1] = n end
    end
    return out
end
-- groupmates who want the item: TorporSync's TorporSim_Guild/Wants.lua (TorporSimWants = { at, items = { [id] = { {n = name, g = their
-- gain %} } } }, from aggro.torpor.dk GET /api/guild/wants: members who said yes to consent "wants") -> { {n, g} } in the file's order
function R.GroupWants(id)
    local GD = ns.GD
    if GD and GD.Data then call(GD.Data) end -- loads TorporSim_Guild (LoadOnDemand, never in combat), Wants.lua with it
    local d = _G.TorporSimWants
    local w = type(d) == "table" and type(d.items) == "table" and d.items[id]
    if type(w) ~= "table" then return {} end
    local here, out = groupNames(), {}
    for _, x in ipairs(w) do
        if type(x) == "table" and type(x.n) == "string" then
            for _, n in ipairs(here) do if same(x.n, n) then out[#out + 1] = { n = n, g = num(x.g) }; break end end
        end
    end
    return out
end

local function bisOf(id)
    local B = ns.BiS
    for _, l in ipairs(B and B.Lists and call(B.Lists) or {}) do
        for _, v in pairs(type(l.set) == "table" and l.set or {}) do if tonumber(v) == id then return l end end
    end
end
local function plannedOf(id, spec)
    local P, G = ns.Planner, ns.GearSets
    for _, v in pairs(P and P.Plan and P.Plan() or {}) do if v == id then return L["planned"] end end
    for _, set in ipairs(G and G.ForSpec and G.ForSpec(spec) or {}) do
        for _, v in pairs(type(set.items) == "table" and set.items or {}) do if v == id then return set.name end end
    end
end
-- the best gain over your off-spec gear sets (sets saved for another tree of your class): {spec, set, pct} | nil
local function offSpec(link, id, spec)
    local LV, G, P = ns.Level, ns.GearSets, ns.Planner
    if not (G and P and LV.SpecWeights) then return nil end
    local best
    for _, set in ipairs(G.All()) do
        local w = set.spec ~= spec and LV.SpecWeights(set.spec)
        local c = w and LV.LinkCand(link, w)
        if c and type(set.items) == "table" then
            local total = 0
            for inv, have in pairs(set.items) do
                local r = LV.DB()[have]
                if r then total = total + LV.Score(r.stats, inv == 18 and "ranged" or r.slot, w) end
            end
            for _, inv in ipairs(P.TargetsOf(id)) do
                local have = set.items[inv]
                local r = have and LV.DB()[have]
                if have ~= id and total > 0 then
                    local pct = (c.score - (r and LV.Score(r.stats, r.slot, w) or 0)) / total * 100
                    if not best or pct > best.pct then best = { spec = set.spec, set = set.name, pct = pct } end
                end
            end
        end
    end
    return best
end

-- the site's simulated gain over your worn gear (plan.up, % of dps/hps/tps; plan-sim vsWorn) | nil: not simulated, a random-suffix
-- link (the sim had the base item), or you wear something else now in its slots than the sim measured (plan.upWorn)
local function simUp(link, id, rec)
    local p = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.plan
    local v = type(p) == "table" and type(p.up) == "table" and num(p.up[id])
    if not v then return nil end
    -- the plan is account-wide: its sim is only yours when it is for your class and the spec you play now
    local LV = ns.Level
    local _, pcls = LV.ParsePawn(p.pawn)
    local spec = type(p.meta) == "table" and p.meta.spec
    local played = LV.PlayedSpec()
    if not pcls or pcls ~= LV.PlayerClass() or (spec and played and spec ~= played) then return nil end
    local sfx = tonumber(link:match("item:%-?%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d+)") or "0")
    if sfx and sfx ~= 0 then return nil end
    local was = {}
    for _, w in ipairs(type(p.upWorn) == "table" and p.upWorn or {}) do was[w] = true end
    for _, inv in ipairs(ns.Level.INV[rec.slot] or {}) do
        local now = ns.Planner and ns.Planner.Worn(inv)
        if now and not was[now] then return nil end
    end
    return v
end

-- what John weighs for one item. info = {quality, bop, canNeed, canGreed, canDE, reasonNeed} (GetLootRollItemInfo; nil = unknown)
function R.FactsOf(link, info)
    local id = idOf(link)
    if not id then return nil end
    info = info or {}
    local LV, PR = ns.Level, ns.PriceRule
    local f = { id = id, link = link, quality = num(info.quality), bop = info.bop and true or false, canNeed = info.canNeed,
        canGreed = info.canGreed, canDE = info.canDE and true or false }
    local spec = LV and LV.SpecName() or "?"
    local rec = LV and LV.DB()[id]
    f.usable = info.canNeed ~= false and not (LV and LV.CanEverUse(id) == false)
    if info.canNeed == false and info.reasonNeed then f.why = _G["LOOT_ROLL_INELIGIBLE_REASON" .. tostring(info.reasonNeed)] end
    if f.usable and rec and LV and rec.lvl > LV.PlayerLevel() + 5 then f.usable, f.lvl = false, rec.lvl end
    local P = ns.Planner
    if f.usable and not rec and P then -- gear John's item table does not know: no guess; not cached yet: wait for it
        if #P.TargetsOf(id) > 0 then f.unlisted = true
        elseif not (ns.Compat and ns.Compat.ItemInfo(id)) then f.wait = true; call(_G.C_Item and _G.C_Item.RequestLoadItemDataByID, id) end
    end
    if f.usable and rec and LV then
        local c, loading = LV.LinkCand(link)
        local unknown = LV.UnknownSlots()
        for _, inv in ipairs(LV.INV[rec.slot] or {}) do if unknown[inv] then loading = true end end
        if loading then f.wait = true
        elseif c then
            local g = LV.GainOf(c)
            for _, inv in ipairs(LV.INV[rec.slot] or {}) do if P and P.Worn(inv) == id then f.worn = true end end
            f.gain, f.pct = g, g and LV.GearPct(g)
            local _, label = LV.Weights()
            local up = label == L["plan weights"] and simUp(link, id, rec) -- the plan is this class's: its sim numbers apply
            if up then f.pct, f.sim = up, (_G.TorporSimDB.plan.meta or {}).metric or "dps" end
        end
        local l = bisOf(id)
        if l and l.spec and l.spec ~= "?" and l.spec ~= spec then f.offBis = l.name .. " " .. l.spec -- BiS for another spec of yours: an off-spec Need
        elseif l then f.bis = l.name end
        f.planned = plannedOf(id, spec)
        local w = ns.Wanted and call(ns.Wanted, id)
        f.rank = w and w.rank
        f.off = offSpec(link, id, spec)
    end
    f.vendor = PR and PR.VendorPrice(id) or nil
    local ah = not f.bop and PR and (call(PR.Suggest, id))
    f.ah = ah and PR.AHNet(ah) or nil
    local D = ns.Disenchant
    f.de = f.canDE and D and D.ItemValue and call(D.ItemValue, id, function(m) local p = call(PR and PR.Suggest, m); return p and PR.AHNet(p) end) or nil
    f.wants = R.GroupWants(id)
    return f
end
function R.Facts(rollID)
    local link = call(_G.GetLootRollItemLink, rollID)
    if not idOf(link) then return nil end
    local _, _, _, quality, bop, canNeed, canGreed, canDE, reasonNeed = call(_G.GetLootRollItemInfo, rollID)
    if quality == nil then bop = true end -- the info call failed: the bind type is unknown, so treat it as BoP (no auto rule)
    return R.FactsOf(link, { quality = quality, bop = bop, canNeed = canNeed, canGreed = canGreed, canDE = canDE, reasonNeed = reasonNeed })
end

---------------------------------------------------------------- John's verdict (pure)
local function wantText(wants, f)
    local x = wants[1]
    if not x then return nil end
    if f.pct and f.pct > 0 and x.g then return string.format(L["%s gains %+.1f%%, you %+.1f%%"], x.n, x.g, f.pct) end
    return x.g and string.format(L["%s wants it (%+.1f%%)"], x.n, x.g) or string.format(L["%s wants it"], x.n)
end
-- greed or disenchant by worth: -> verdict, reason, value (copper)
local function byValue(f, lead)
    local g = math.max(f.vendor or 0, f.ah or 0)
    local why
    if f.canDE and f.de and f.de > g then return "de", (lead and lead .. ", " or "") .. string.format(L["mats ~%s"], coin(f.de)), f.de end
    if f.canGreed == false or g <= 0 then return "pass", lead or L["nothing to gain"], 0 end
    if f.ah and f.vendor and f.ah > f.vendor then why = string.format(L["AH %s > vendor"], coin(f.ah))
    elseif f.ah and not f.vendor then why = string.format(L["AH %s"], coin(f.ah))
    else why = string.format(L["vendor %s"], coin(f.vendor)) end
    return "greed", (lead and lead .. ", " or "") .. why, g
end
-- f = R.FactsOf(...), thr = the Need threshold in % of gear value -> { verdict, reason, value }
function R.Decide(f, thr)
    thr = thr or 1
    local v, why, val
    local wants = f.wants or {}
    if not f.usable then
        local lead = f.lvl and string.format(L["needs level %d"], f.lvl) or f.why or L["not usable"]
        if f.bop then v, why, val = "pass", lead, 0 else v, why, val = byValue(f, lead) end
        if v == "pass" and wants[1] then why = why .. ", " .. wantText(wants, f) end
        return { verdict = v, reason = why, value = val }
    end
    if f.wait then return { verdict = "wait", reason = L["loading the item"], value = 0 } end
    local pct = f.pct and (f.sim and string.format(L["%+.1f%% %s (sim)"], f.pct, f.sim:upper()) or string.format(L["%+.1f%% gear value"], f.pct))
    if (f.pct and f.pct >= thr) or f.bis or f.planned then
        local r = {}
        if pct and f.pct > 0 then r[#r + 1] = pct end
        if f.bis then r[#r + 1] = string.format(L["BiS %s"], f.bis) end
        if f.planned then r[#r + 1] = f.planned end
        if f.rank and not f.bis then r[#r + 1] = string.format(L["#%d on your plan"], f.rank) end
        if wants[1] then r[#r + 1] = wantText(wants, f) end
        return { verdict = "need", reason = table.concat(r, ", "), value = 0 }
    end
    if f.offBis or (f.off and f.off.pct >= thr) then
        local r = f.offBis and string.format(L["BiS %s"], f.offBis) or string.format(L["%+.1f%% %s"], f.off.pct, f.off.spec)
        if wants[1] then r = r .. ", " .. wantText(wants, f) end
        return { verdict = "offspec", reason = r, value = 0 }
    end
    local lead = f.unlisted and L["not in John's item list"] or f.worn and L["you have it"] or (pct and f.pct > 0 and (pct .. ", " .. L["sidegrade"])) or L["no upgrade"]
    if wants[1] then lead = wantText(wants, f) .. ", " .. lead end
    v, why, val = byValue(f, lead)
    return { verdict = v, reason = why, value = val }
end
-- "John says need: +3.4% (sim), BiS Phase 1"
function R.Tip(a) return string.format(L["John says %s: %s"], L[R.WORD[a.verdict] or a.verdict]:lower(), a.reason or "") end

---------------------------------------------------------------- auto rules (off by default)
-- -> RollOnLoot kind (0 pass, 2 greed, 3 disenchant) | nil (leave it to you). Never 1 (Need), never a BoP item, never one your plan
-- lists, an upgrade, or one a groupmate wants.
function R.AutoKind(f, a, o)
    o = o or { greed = opt("rollAutoGreed", false), pass = opt("rollAutoPass", false) }
    if not (f and a) or f.bop or f.unlisted or f.offBis or f.bis or f.planned or f.rank or (f.wants and f.wants[1]) or (f.pct and f.pct > 0) then return nil end
    if a.verdict == "need" or a.verdict == "offspec" or a.verdict == "wait" then return nil end
    if o.greed and f.quality == 2 then
        if a.verdict == "de" and f.canDE then return 3 end
        if a.verdict == "greed" and f.canGreed ~= false then return 2 end
    end
    if o.pass and not f.usable and a.verdict == "pass" then return 0 end -- worth greeding (vendor, AH, mats): John's word stands
    return nil
end

---------------------------------------------------------------- open rolls, your choices, the run's record
R.open = {} -- rollID -> { f, a, done, auto }
local function thr() return num(opt("rollNeedPct", 1)) or 1 end
local function advise(o) o.a = R.Decide(o.f, thr()) end
function R.TryAuto(rollID)
    local o = R.open[rollID]
    if not o or o.done then return nil end
    local k = R.AutoKind(o.f, o.a)
    if k then o.auto = true; call(_G.RollOnLoot, rollID, k) end
    return k
end
function R.OnStart(rollID)
    local f = R.Facts(rollID)
    if not f then return end
    local o = { f = f }
    advise(o)
    R.open[rollID] = o
    R.TryAuto(rollID)
end
-- RollOnLoot ran (Blizzard's buttons or an auto rule): your choice into the live run's History entry
function R.OnRoll(rollID, kind)
    local o = R.open[rollID]
    if not o then
        local f = R.Facts(rollID)
        if not f then return end
        o = { f = f }; advise(o); R.open[rollID] = o
    end
    o.done = true
    local pick = R.KIND[num(kind) or -1] or "?"
    if o.rec then o.rec.pick = pick; return end -- a second pick (a BoP confirm you declined, then another button): the last one counts
    local H = ns.History
    local e = H and H.Live and H.Live()
    if not e then return end
    e.mine = type(e.mine) == "table" and e.mine or {}
    if #e.mine >= MINECAP then return end
    local _, _, worth = byValue(o.f)
    o.rec = { id = o.f.id, link = o.f.link, pick = pick, john = o.a.verdict, why = o.a.reason, value = worth or 0, auto = o.auto or nil }
    e.mine[#e.mine + 1] = o.rec
end

-- a History entry's roll summary: { won, passed, greedValue (copper), text }; nil without any roll of yours
function R.Summary(h)
    if type(h) ~= "table" or type(h.mine) ~= "table" or #h.mine == 0 then return nil end
    local me, won, ids = unitName("player"), 0, {}
    for _, r in ipairs(type(h.rolls) == "table" and h.rolls or {}) do
        if same(r.who, me) then won = won + 1; ids[r.id] = (ids[r.id] or 0) + 1 end
    end
    local passed, gv = 0, 0
    for _, m in ipairs(h.mine) do
        if m.pick == "pass" then passed = passed + 1
        elseif (m.pick == "greed" or m.pick == "de") and (ids[m.id] or 0) > 0 then gv = gv + (num(m.value) or 0); ids[m.id] = ids[m.id] - 1 end
    end
    local text = string.format(L["You won %d, passed %d"], won, passed) .. (gv > 0 and string.format(L[", greed value ~%s"], coin(gv)) or "")
    return { won = won, passed = passed, greedValue = gv, text = text }
end
-- the end-of-run card's line (Tracker.lua rec.loot) for the run that began at t0
function R.RunLoot(t0)
    local H = ns.History
    return H and H.Entries and R.Summary(H.Entries()[t0]) or nil
end
-- the end-of-run card's line through Awards.AddCardLine: "Loot: won 3, passed 5, greed ~4g" from rec.loot (Tracker.lua sets it)
function R.CardLine(rec)
    local l = type(rec) == "table" and rec.loot
    if type(l) ~= "table" or not num(l.won) then return nil end
    local gv = num(l.greedValue) or 0
    return string.format(L["Loot: won %d, passed %d"], l.won, num(l.passed) or 0) .. (gv > 0 and string.format(L[", greed ~%s"], coin(gv)) or ""), 1, 0.82, 0
end
if ns.Awards and ns.Awards.AddCardLine then ns.Awards.AddCardLine(R.CardLine) end
-- the personal export (consent "personal"): your last 10 runs with rolls, compact
function R.Export()
    local H = ns.History
    local h = H and H.Entries and H.Entries() or {}
    local ks = {}
    for t, e in pairs(h) do if type(e) == "table" and type(e.mine) == "table" and #e.mine > 0 then ks[#ks + 1] = t end end
    table.sort(ks, function(a, b) return a > b end)
    local out = {}
    for i = 1, math.min(#ks, 10) do
        local e, s = h[ks[i]], R.Summary(h[ks[i]])
        local l = {}
        for _, m in ipairs(e.mine) do l[#l + 1] = { i = m.id, p = m.pick, j = m.john, a = m.auto and 1 or nil } end
        out[#out + 1] = { t0 = ks[i], won = s.won, passed = s.passed, gv = s.greedValue, rolls = l }
    end
    return out
end

---------------------------------------------------------------- the items you want, for guildmates (consent "wants")
-- the export's wants block: { v, at, items = { {id, gain % | nil} } }: your Gear Planner's items, your current spec's gear sets and your
-- journal stars that you do not own yet, at most 60; consent withdrawn -> { off = T } (T = when, kept until it is given again); never asked: nil
function R.WantsBlock()
    local C = ns.Consent
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local db = _G.TorporSimDB
    db.comms = type(db.comms) == "table" and db.comms or {}
    if not (C and C.Get("wants")) then
        if not (C and C.Answered("wants")) then return nil end
        db.comms.wantsOffAt = num(db.comms.wantsOffAt) or num(call(_G.time)) or os.time()
        return { off = db.comms.wantsOffAt }
    end
    db.comms.wantsOffAt = nil
    local LV, own, seen, items = ns.Level, ns.OwnedItems and ns.OwnedItems() or {}, {}, {}
    local function add(id)
        id = num(id)
        if not id or seen[id] or own[id] or #items >= 60 then return end
        seen[id] = true
        local rec = LV and LV.DB()[id]
        local c = rec and LV.LinkCand("item:" .. id)
        local g = c and LV.GainOf(c)
        local up = rec and simUp("item:" .. id, id, rec)
        items[#items + 1] = { id, up or (g and LV.GearPct(g)) or nil }
    end
    for _, id in pairs(ns.Planner and ns.Planner.Plan() or {}) do add(id) end
    local spec = LV and LV.SpecName()
    for _, set in ipairs(ns.GearSets and ns.GearSets.ForSpec(spec) or {}) do for _, id in pairs(type(set.items) == "table" and set.items or {}) do add(id) end end
    for _, id in ipairs(ns.Journal and ns.Journal.FavIds and ns.Journal.FavIds() or {}) do add(id) end
    for _, x in ipairs(items) do if x[2] then x[2] = math.floor(x[2] * 10 + 0.5) / 10 end end
    return { v = 1, at = num(call(_G.time)) or os.time(), items = items }
end
-- the Settings box for consent "wants" (Settings.lua, under the other consent boxes) -> its height
function R.SettingsRow(parent, y)
    local C = ns.Consent
    if not C then return 0 end
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptGuildWants", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local t = cb.Text or _G.TorporSimOptGuildWantsText
    if t then t:SetText(L["Show guildmates the items I want (for their loot roll advice)"]) end
    cb:SetScript("OnClick", function(self) C.Set("wants", self:GetChecked() and true or false) end)
    cb:SetScript("OnShow", function(self) self:SetChecked(C.Get("wants")) end)
    cb:SetChecked(C.Get("wants"))
    return 28
end

---------------------------------------------------------------- the badge beside the roll frame
local badges = setmetatable({}, { __mode = "k" })
local function badge(frame)
    local b = badges[frame]
    if b then return b end
    local T = ns.Theme
    b = _G.CreateFrame("Frame", nil, frame)
    b:SetSize(210, 34); b:SetPoint("LEFT", frame, "RIGHT", 4, 0)
    b.pic = b:CreateTexture(nil, "ARTWORK"); b.pic:SetSize(28, 28); b.pic:SetPoint("LEFT", 0, 0)
    b.pic:SetTexture(ns.John and ns.John.PORTRAIT or "Interface\\AddOns\\TorporSim\\Media\\john_portrait.blp")
    b.say = b:CreateFontString(nil, "OVERLAY", "GameFontNormal"); b.say:SetPoint("TOPLEFT", b.pic, "TOPRIGHT", 4, 0); b.say:SetJustifyH("LEFT")
    b.why = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.why:SetPoint("TOPLEFT", b.say, "BOTTOMLEFT", 0, -1)
    b.why:SetWidth(176); b.why:SetJustifyH("LEFT"); if b.why.SetWordWrap then b.why:SetWordWrap(false) end
    if T and T.Fill then b.bg = T.Fill(b, { 0, 0, 0, 0.55 }, "BACKGROUND"); b.bg:SetAllPoints(b) end
    b:EnableMouse(true)
    b:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if not (G and self.a) then return end
        G:SetOwner(self, "ANCHOR_RIGHT")
        G:AddLine(R.Tip(self.a), 1, 1, 1, true)
        G:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    badges[frame] = b
    return b
end
-- Overlay.lua's OnShow hook: true when the badge is shown (Overlay then drops its own line)
function R.Paint(frame)
    if not frame or not _G.CreateFrame then return false end
    local id = frame.rollID
    if not opt("rollAdvice", true) or not id then if badges[frame] then badges[frame]:Hide() end return false end
    local o = R.open[id]
    if not o then
        local f = R.Facts(id)
        if not f then if badges[frame] then badges[frame]:Hide() end return false end
        o = { f = f }; advise(o); R.open[id] = o
    end
    local b, a = badge(frame), o.a
    local c = R.COLOR[a.verdict] or R.COLOR.pass
    b.a = a
    b.say:SetText(string.format(L["John says: %s"], L[R.WORD[a.verdict] or a.verdict]))
    b.say:SetTextColor(c[1], c[2], c[3])
    b.why:SetText(a.reason or "")
    b:Show()
    return true
end
local function repaint()
    for i = 1, 4 do local fr = _G["GroupLootFrame" .. i]; if fr and fr.IsShown and fr:IsShown() then R.Paint(fr) end end
end

---------------------------------------------------------------- events
function R.OnEvent(ev, a1)
    if ev == "START_LOOT_ROLL" then R.OnStart(num(a1))
    elseif ev == "CANCEL_LOOT_ROLL" then R.open[num(a1) or -1] = nil
    elseif ev == "GET_ITEM_INFO_RECEIVED" or ev == "ITEM_DATA_LOAD_RESULT" then -- a "Thinking" roll: the item (or what you wear) is here now
        if ns.Level and ns.Level.OnItemLoaded then ns.Level.OnItemLoaded(num(a1)) end -- whichever frame hears the event first
        local any = false
        for rollID, o in pairs(R.open) do
            if o.a and o.a.verdict == "wait" and not o.done then
                local f = R.Facts(rollID)
                if f then o.f = f; advise(o); R.TryAuto(rollID); any = true end
            end
        end
        if any then repaint() end
    end
end
if type(_G.hooksecurefunc) == "function" and type(_G.RollOnLoot) == "function" then
    _G.hooksecurefunc("RollOnLoot", function(rollID, kind) pcall(R.OnRoll, rollID, kind) end)
end
if type(_G.CreateFrame) == "function" then
    local f = _G.CreateFrame("Frame")
    if f and f.RegisterEvent then
        for _, e in ipairs({ "START_LOOT_ROLL", "CANCEL_LOOT_ROLL", "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, ev, a1) pcall(R.OnEvent, ev, a1) end)
    end
end

return R
