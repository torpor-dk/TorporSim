-- Chars.lua: display name without a dangling realm, spec label, stale export cell, the Characters tab (headers, Forget, count).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local texts
local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() local x = newFrame(); texts[#texts + 1] = x; return x end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end

function T.test_display_name_hides_empty_or_odd_realm()
    Mock.reset()
    local C = Mock.load("Chars").Chars
    eq(C.DisplayName({ name = "Maltahl", realm = "" }), "Maltahl", "empty realm")
    eq(C.DisplayName({ name = "Maltahl", realm = "?" }), "Maltahl", "? realm")
    eq(C.DisplayName({ name = "Maltahl", realm = "  " }), "Maltahl", "blank realm")
    eq(C.DisplayName({ name = "Maltahl", realm = "EU PvP" }), "Maltahl-EU PvP")
    eq(C.DisplayName({}, "Maltahl-"), "Maltahl", "from the key, trailing dash")
    eq(C.DisplayName({}, "Alt-?"), "Alt", "from the key, ? realm")
    eq(C.DisplayName({}, "Maltahl Furyvein-EU PvP"), "Maltahl Furyvein-EU PvP")
    eq(C.DisplayName({ name = "?" }, "?-?"), "unknown")
    local _, n, r = C.DisplayName({ name = "Alt", realm = "R" })
    eq(n, "Alt"); eq(r, "R")
    eq(C.SpecLabel("shaman-enhancement"), "Enhancement"); eq(C.SpecLabel("Enhancement"), "Enhancement")
    eq(C.SpecLabel("?"), ""); eq(C.SpecLabel(nil), "")
end

function T.test_export_cell_marks_stale()
    Mock.reset()
    local C = Mock.load("Chars").Chars
    local now = 1000000
    eq(C.ExportCell({}, now), "never")
    eq((C.ExportCell({ export = now - 120 }, now)), "2 min ago")
    local cell, why = C.ExportCell({ export = now - 9 * 86400 }, now)
    eq(why, "old"); assert(cell:find("^9 d ago %- over a week old"), cell)
    cell, why = C.ExportCell({ export = now - 60, level = 31, exportLevel = 30 }, now)
    eq(why, "level"); assert(cell:find("level up"), cell)
    -- another character's exportGear is not compared with the gear this character wears
    eq(select(2, C.ExportCell({ export = now - 60, exportGear = "1,2,3" }, now, false)), nil, "alt: no gear check")
    eq(select(2, C.ExportCell({ export = now - 60, exportGear = "1,2,3" }, now, true)), "gear", "me: gear changed")
end

function T.test_characters_page_list_and_detail()
    Mock.reset()
    texts = {}
    _G.time = function() return 1000000 end
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.TorporSimCharDB, _G.C_Timer = newFrame(), nil, {}, {}, nil, nil
    _G.GetMoney = function() return 1234567 end
    _G.UnitXP, _G.UnitXPMax, _G.GetXPExhaustion = function() return 300 end, function() return 1000 end, function() return 450 end
    _G.GetRealZoneText = function() return "Ironforge" end
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "ArmoryView")
    _G.TorporSimDB = { chars = { ["Alt-"] = { name = "Alt", realm = "", level = 70, class = "mage", spec = "mage-frost", ilvl = 30,
        export = 1000000 - 8 * 86400, seen = 1000000 - 3 * 86400, money = 50000, xp = 10, xpMax = 100, rested = 20, zone = "Darnassus" } } }
    assert(loadfile(Mock.addon_dir .. "/Chars.lua"))("TorporSim", ns)
    eq(ns.UI.CountOf("chars"), "1", "count before this character is saved")
    ns.UI.Open("chars")
    local all = {}
    for _, f in ipairs(texts) do all[#all + 1] = tostring(f.text) end
    local s = table.concat(all, "\n"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") -- money is in the coin colours
    for _, h in ipairs({ "Online now", "Ironforge", "45% rested", "123g 45s", "XP 300 / 1000", "Professions" }) do
        assert(s:find(h, 1, true), h .. " missing:\n" .. s)
    end
    eq(ns.UI.CountOf("chars"), "2", "this character added")
    -- cards: class, level, gold, rested chip, xp, online / last seen; the alt (level 70) first
    local mine = ns.Chars.Model({})
    eq(#mine.cards, 2); eq(mine.cards[1].name, "Alt"); eq(mine.cards[1].rested, 20); assert(mine.cards[1].seen:find("Last seen 3 d ago", 1, true))
    assert(mine.cards[2].mine and mine.cards[2].selected and mine.cards[2].seen == "Online now")
    local D = mine.detail
    eq(D.mine, true); eq(D.zone, "Ironforge"); eq(D.rested, 45); eq(D.xp, 300); eq(D.xpMax, 1000); eq(D.bank, nil)
    -- the alt's detail: level race class spec, item level, stale export
    local m = ns.Chars.Model({ sel = "Alt-" })
    D = m.detail
    eq(D.line, "Level 70 Mage · Frost"); eq(D.ilvl, 30); eq(D.money, 50000); eq(D.zone, "Darnassus"); eq(D.stale, "old")
    assert(D.seen:find("Last seen 3 d ago", 1, true)); eq(D.mine, false)
    ns.Chars.Forget("Alt-")
    eq(ns.UI.CountOf("chars"), "1")
    _G.CreateFrame, _G.UIParent, _G.time, _G.GetMoney, _G.UnitXP, _G.UnitXPMax, _G.GetXPExhaustion, _G.GetRealZoneText = nil, nil, nil, nil, nil, nil, nil, nil
end

-- the 3D model: a real size, a level above its parent's backdrop, SetUnit("player") on every show (the client draws only a shown unit)
function T.test_model_frame_size_level_and_set_unit_on_show()
    Mock.reset()
    texts = {}
    local made = {}
    _G.CreateFrame = function(kind) local f = newFrame(); f.kind = kind; made[#made + 1] = f
        f.SetSize = function(x, w, h) x.w, x.h = w, h end
        f.SetFrameLevel = function(x, l) x.level = l end
        f.units = 0
        f.SetUnit = function(x, u) x.unit = u; x.units = x.units + 1 end
        f.IsShown = function() return false end
        return f end
    local ns = Mock.load("ArmoryView")
    local parent = newFrame(); parent.GetFrameLevel = function() return 4 end
    local tried = 0
    local m = ns.ArmoryView.Model(parent, 96, 106, function() tried = tried + 1 end)
    eq(m.kind, "DressUpModel"); eq(m.w, 96); eq(m.h, 106); eq(m.level, 9, "above the backdrop")
    eq(m.units, 0, "not set while hidden")
    m.scripts.OnShow(m)
    eq(m.unit, "player"); eq(m.units, 1); eq(tried, 1, "TryOn after SetUnit")
    m.scripts.OnShow(m); eq(m.units, 2, "again on every show")
    _G.CreateFrame = nil
end

-- reputation folds per header
function T.test_rep_groups_collapse()
    Mock.reset()
    local C = Mock.load("Chars").Chars
    local e = { rep = { { "Stormwind", 6, 3000, 12000, "Alliance" }, { "Ironforge", 5, 1, 6000, "Alliance" }, { "Booty Bay", 4, 0, 3000, "Steamwheedle Cartel" } } }
    local g = C.RepGroups(e, { ["Steamwheedle Cartel"] = true })
    eq(#g, 2); eq(g[1].head, "Alliance"); eq(#g[1].rows, 2); eq(g[1].open, true); eq(g[2].open, false)
    eq(g[1].rows[1].cur, 3000)
end

-- snapshot: gold, xp, rested, professions (only real ones), worn gear, reputation with headers, bags with stack counts; bank while open
function T.test_snapshot_and_detail_rows()
    Mock.reset()
    _G.GetMoney = function() return 99 end
    _G.UnitXP, _G.UnitXPMax, _G.GetXPExhaustion = function() return 5 end, function() return 50 end, function() return nil end
    _G.GetNumSkillLines = function() return 4 end
    local skills = { { "Professions", true }, { "Tailoring", false, 120, 150 }, { "Swords", false, 200, 300 }, { "Cooking", false, 50, 75 } }
    _G.GetSkillLineInfo = function(i) local k = skills[i]; return k[1], k[2], nil, k[3], nil, nil, k[4] end
    local facs = { { "Alliance", true }, { "Stormwind", false, 6, 9000, 21000, 12000 }, { "Steamwheedle Cartel", true }, { "Booty Bay", false, 4, 0, 3000, 1500 } }
    _G.GetNumFactions = function() return #facs end
    _G.GetFactionInfo = function(i) local f = facs[i]; return f[1], nil, f[3] or 4, f[4], f[5], f[6], false, false, f[2], false, false end
    local links = {}
    for k = 1, 14 do links[k] = "item:" .. (k <= 13 and 100 + k or 101) end
    Mock.with_bags(links)
    _G.C_Container.GetContainerItemInfo = function(_, slot) return { stackCount = slot == 1 and 5 or 1 } end
    local ns = Mock.load("Panels", "ArmoryView", "Chars")
    local e = ns.Chars.Snap({})
    eq(e.money, 99); eq(e.xp, 5); eq(e.rested, 0)
    eq(#e.profs, 2, "Swords is not a profession"); eq(e.profs[1][1], "Tailoring"); eq(e.profs[2][1], "Cooking", "secondary after primary")
    eq(e.gear[1], 12345); eq(e.gear[16], 23456)
    eq(#e.rep, 2); eq(e.rep[1][1], "Stormwind"); eq(e.rep[1][5], "Alliance"); eq(e.rep[2][5], "Steamwheedle Cartel"); eq(e.rep[1][3], 3000)
    eq(#e.bags, 13, "item 101 stacks across two slots"); eq(e.bags[1][2], 6, "5 + 1")
    local D = ns.Chars.Detail(e, "x", true, 0)
    eq(D.profs[1].name, "Tailoring"); eq(D.profs[1].rank, 120); eq(D.profs[1].icon, "Interface\\Icons\\Trade_Tailoring")
    eq(D.gear[16], 23456); eq(#D.rep, 2); eq(D.rep[2].head, "Steamwheedle Cartel"); eq(#D.bags, 13)
    -- every paper-doll slot has a place in the mini doll
    local seen = {}
    for _, l in ipairs({ ns.Chars.DOLL_L, ns.Chars.DOLL_R, ns.Chars.DOLL_B }) do for _, inv in ipairs(l) do seen[inv] = true end end
    for _, inv in ipairs({ 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }) do assert(seen[inv], "slot " .. inv) end
    -- the bank: slot -1 and the bank bags, when opened
    _G.time = function() return 500 end
    _G.C_Container.GetContainerNumSlots = function(bag) return bag == -1 and 2 or 0 end
    _G.C_Container.GetContainerItemLink = function(bag, slot) return bag == -1 and ("item:" .. (900 + slot)) or nil end
    local b = ns.Chars.SnapBank()
    eq(#b.bank, 2); eq(b.bankAt, 500)
    _G.GetMoney, _G.UnitXP, _G.UnitXPMax, _G.GetXPExhaustion, _G.GetNumSkillLines, _G.GetSkillLineInfo, _G.GetNumFactions, _G.GetFactionInfo, _G.time = nil, nil, nil, nil, nil, nil, nil, nil, nil
end

-- the model between the gear columns: drag turns it, the wheel zooms; every slot has an empty-slot background
function T.test_doll_model_controls_and_empty_slot_backgrounds()
    Mock.reset()
    local ns = Mock.load("ArmoryView", "Chars")
    local m = setmetatable({ scripts = {} }, { __index = function(_, k)
        if k == "SetScript" then return function(x, n, f) x.scripts[n] = f end end
        if k == "SetFacing" then return function(x, r) x.facing = r end end
        if k == "SetPortraitZoom" then return function(x, z) x.z = z end end
        if k == "dragX" or k == "rot" or k == "zoom" then return nil end
        return function(x) return x end end })
    local cx = 100
    _G.GetCursorPosition = function() return cx end
    ns.ArmoryView.ModelControls(m)
    m.scripts.OnMouseDown(m); cx = 180; m.scripts.OnUpdate(m)
    eq(m.facing, 1, "80 px of drag = 1 radian")
    m.scripts.OnMouseUp(m); cx = 400; m.scripts.OnUpdate(m); eq(m.facing, 1, "no turn after release")
    m.scripts.OnMouseWheel(m, 1); m.scripts.OnMouseWheel(m, 1); assert(math.abs(m.z - 0.2) < 1e-9)
    for _ = 1, 20 do m.scripts.OnMouseWheel(m, 1) end; eq(m.z, 0.8, "zoom capped")
    local C = ns.Chars
    for _, l in ipairs({ C.DOLL_L, C.DOLL_R, C.DOLL_B }) do for _, inv in ipairs(l) do assert(C.EMPTY_SLOT[inv], "slot " .. inv) end end
    eq(C.EMPTY_SLOT[4], "Shirt"); eq(C.EMPTY_SLOT[19], "Tabard")
    assert(C.DOLL_SLOT >= 32 and C.DOLL_SLOT <= 36, "slot icons 32-36 px")
    assert(C.DOLL_W - 2 * (C.DOLL_SLOT + 6) >= 160, "room for the model between the columns")
    _G.GetCursorPosition = nil
end

return T
