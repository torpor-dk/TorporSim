-- owner 2026-12-11 polish of 4.19: the run card's title fits and centres on the bracket plaque. luajit addon/tests/run.lua
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

-- Friz Quadrata is about 0.6 em per character on average: a wide stand-in for the client's measured width
local function friz(text, size) return #text * size * 0.6 end

function T.test_run_card_title_fits_the_plaque()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local TR = Mock.load("Tracker").Tracker
    local W = TR.PLAQUE_W
    assert(W and W > 100 and W <= 152, "the title box is the plaque's inner width, not wider: " .. tostring(W))
    assert(TR.TitleSize("Molten Core", W, friz) == 16, "a short name keeps the full size")
    for _, n in ipairs({ "The Barrow Deeps", "Blackrock Depths", "Scarlet Monastery Graveyard", "Upper Blackrock Spire" }) do
        local s = TR.TitleSize(n, W, friz)
        assert(s, n .. ": no single-line size")
        assert(s >= 9 and friz(n, s) <= W, n .. " at " .. s .. " is " .. friz(n, s) .. " px wide, plaque " .. W)
        assert(s == 16 or friz(n, s + 1) > W, n .. ": the largest size that fits")
    end
    assert(TR.TitleSize(string.rep("W", 60), W, friz) == nil, "too long for one line: nil, the caller wraps")
    -- the plaque's centre scales with the stretched art (1024x512): y 34 of 512
    assert(math.abs(TR.TitleY(300) + 300 * 34 / 512) < 0.01 and math.abs(TR.TitleY(392) + 392 * 34 / 512) < 0.01)
end

function T.test_run_card_scale_and_rich_lines()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Theme", "Tracker", "Awards")
    local TR = ns.Tracker
    assert(TR.CardScale(1920, 1080, 420) >= 1.3, "at least 1.3x")
    assert(TR.CardScale(2560, 1440, 420) > TR.CardScale(1920, 1080, 420), "grows with the screen")
    assert(TR.CardScale(1920, 1080, 1000) <= 1080 * 0.85 / 1000 + 1e-9, "never taller than the screen")
    local rec = { name = "Molten Core", secs = 41, dead = 1, total = 6, ups = {}, miss = {}, raid = true,
        podium = { dmg = { { name = "Ann", class = "MAGE", v = 20000 } } }, place = { dmg = { rank = 7, n = 20 } } }
    local by = {}
    for _, l in ipairs(TR.CardLines(rec)) do by[l[5]] = l end
    assert(by.head[1] == "Molten Core  0:41  1/6" and by.head[6]:find("|cff", 1, true), "plain head for the recap, rich for the card")
    assert(by.pod and by.pod[6][3][1].name == "Ann", "the podium rows carry their entries")
    assert(by.place[6]:find("#7", 1, true) and by.muted, "placement and muted lines")
    local name, v = TR.PodEntry(1, { name = "Ann", class = "MAGE", v = 20000 })
    assert(name:find("medal_gold", 1, true) and name:find("Ann", 1, true) and v:find("20K", 1, true), name .. v)
end

function T.test_kit_preview_role_items_icons_cost()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Orders")
    local O = ns.Orders
    ns.Panels.GetItem = function(id) return "Item " .. id, nil, 1000 + id end
    ns.Market = { Price = function(id) return id == 13511 and 30000 or id == 13444 and 1500 or nil end }
    local p = O.KitPreview("healer", "bis")
    assert(p and type(p.role) == "string" and p.role:find("[Hh]eal"), "the role it is for")
    assert(p.icon == 1000 + 13511, "the key item's icon (the flask)")
    assert(#p.items >= 3 and #p.items <= 5 and p.items[1].id == 13511 and p.items[1].qty == 1 and p.items[1].name == "Item 13511" and p.items[1].icon, "3-5 main items with icons and counts")
    assert(p.cost == 30000 + 5 * 1500 and p.unpriced == 4 and p.n == 6, "estimated cost of the priced lines: " .. tostring(p.cost))
    O.kitPick = true
    local row; for _, r in ipairs(O.GuildRows("all")) do if r.kit == "healer" then row = r end end
    assert(row and row.right:find("BIS ~[^ ]-%+"), "lines without a price: the estimate says so with a +: " .. tostring(row and row.right))
    O.kitPick = false
    ns.Market = nil
    assert(O.KitPreview("healer", "budget").cost == nil, "no prices: no cost")
    assert(O.KitPreview("nope", "bis") == nil and O.KitPreview("healer", "x") == nil)
    local tip = O.KitTip("healer", "bis")
    assert(tip:find("|T14511:", 1, true) and tip:find("1 x Item 13511", 1, true), tip)
    for _, k in ipairs(O.KIT_ORDER) do assert(O.KITS[k].role, k .. " has a role") end
end

-- Cheap upgrades' detail is Market's shared detail (M.Detail) split as the Market page splits (M.Layout): both auction houses side
-- by side when the pane is wide, one panel and the switch only when it is not (the 400 px fixed width always gave one)
function T.test_cheap_detail_split_like_the_market()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Panels", "AH", "Market", "Shop", "Browse")
    local B = ns.Browse
    local wide = B.CheapDetailW(1110, 700)
    assert(B.DetailLayout(wide, 640).mode == "two", "a 1300 px window: Alliance and Blackwater side by side, got " .. tostring(wide))
    assert(1110 - wide >= 300, "the list keeps 300 px")
    local small = B.CheapDetailW(650, 480)
    assert(small >= 280 and 650 - small >= 300, "the default window: list 300+, detail 280+: " .. small)
    -- review: the split must not cost the list John's column (it hid at 900-1011 px panes)
    for w = 875, 1400, 5 do
        local shown = B.CheapCols(w - B.CheapDetailW(w, 700) - 30)
        assert(shown[7] and shown[4] and shown[5], "John, Price and EP/g at a " .. w .. " px pane")
    end
end

-- the client's GetStringWidth stops at a set width (review 2026-12-11): fitTitle must measure unbounded, or nothing shrinks
function T.test_fit_title_measures_unbounded()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local TR = Mock.load("Tracker").Tracker
    local fs = { w = 0, size = 16, text = "" }
    function fs:SetFontObject() end
    function fs:GetFont() return "Fonts\\FRIZQT__.TTF", self.size, "" end
    function fs:SetFont(_, size) self.size = size end
    function fs:SetText(t) self.text = t end
    function fs:SetWidth(w) self.w = w end
    function fs:GetStringWidth() local n = #self.text * self.size * 0.6; return self.w > 0 and math.min(n, self.w) or n end
    function fs:SetWordWrap(on) self.wrap = on end
    function fs:SetTextColor() end
    function fs:ClearAllPoints() end
    function fs:SetPoint() end
    function fs:GetParent() return {} end
    TR.FitTitle(fs, "Scarlet Monastery Graveyard", 320)
    assert(fs.size < 16 and #fs.text * fs.size * 0.6 <= TR.PLAQUE_W and fs.w == TR.PLAQUE_W and not fs.wrap, "shrunk to fit: " .. fs.size)
end

return T
