-- Every string the addon can show must be drawable by the default game fonts: ASCII or Latin-1 (U+0080..U+00FF). "→", "–",
-- "—", "…" render as boxes in-game (owner screenshots 2026-12-07). Also the Theme text helpers (Plain, Fit, Wrap).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function theme() Mock.reset(); return Mock.load("Theme").Theme end

-- code of a line without its trailing "--" comment (a "--" inside a string literal is kept)
local function code(line)
    local i, q = 1, nil
    while i <= #line do
        local c = line:sub(i, i)
        if q then
            if c == "\\" then i = i + 1 elseif c == q then q = nil end
        elseif c == '"' or c == "'" then q = c
        elseif line:sub(i, i + 1) == "--" then return line:sub(1, i - 1) end
        i = i + 1
    end
    return line
end

function T.test_no_string_outside_latin1_in_addon_code()
    local Th = theme()
    local p = io.popen('ls "' .. Mock.addon_dir .. '"/*.lua')
    local bad = {}
    for file in p:lines() do
        local n = 0
        for line in io.lines(file) do
            n = n + 1
            for lit in code(line):gmatch('"([^"]*)"') do
                if not Th.IsLatin1(lit) then bad[#bad + 1] = file:match("[^/]+$") .. ":" .. n .. ": " .. lit:sub(1, 40) end
            end
        end
    end
    p:close()
    assert(#bad == 0, table.concat(bad, "\n"))
end

function T.test_plain_maps_punctuation_and_keeps_latin1()
    local Th = theme()
    assert(Th.Plain("a \226\134\146 b") == "a > b")
    assert(Th.Plain("Dungeon \226\128\147 Boss \226\128\148 x\226\128\166") == "Dungeon - Boss - x...")
    assert(Th.Plain("Mok\226\128\153var") == "Mok'var")
    assert(Th.Plain("Caf\195\169 \194\183 \195\166") == "Caf\195\169 \194\183 \195\166") -- é · æ stay
    assert(Th.Plain("x\228\184\173y") == "xy") -- CJK dropped
    assert(Th.IsLatin1("Caf\195\169") and not Th.IsLatin1("a\226\134\146b"))
    for _, s in ipairs({ "a\226\134\146b", "\240\159\152\128 hi", "Mok\226\128\153var" }) do assert(Th.IsLatin1(Th.Plain(s)), s) end
end

function T.test_fit_and_wrap()
    local Th = theme()
    assert(Th.Fit("Corrupted Riverglades Pendant", 40) == "Corrupted Riverglades Pendant")
    assert(Th.Fit("Corrupted Riverglades Pendant", 15) == "Corrupted Ri...", Th.Fit("Corrupted Riverglades Pendant", 15))
    assert(Th.Fit("Caf\195\169s", 4) == "C...")
    local lines = Th.Wrap("Kill black dragonkin in Burning Steppes, then return to Helendis Riverhorn", 20)
    for _, l in ipairs(lines) do assert(#l <= 20, l) end
    assert(table.concat(lines, " ") == "Kill black dragonkin in Burning Steppes, then return to Helendis Riverhorn")
    assert(#Th.Wrap("", 10) == 0)
end

function T.test_imported_names_are_drawable()
    Mock.reset()
    local ns = Mock.load("Json", "Export", "Import")
    local json = '{"v":1,"meta":{"char":"Maltahl","spec":"enh"},"set":{},"top":{},"drops":[[5,1,2,-1]],"runs":[],'
        .. '"names":{"z":{"1":"Dungeon \226\128\147 Wing"},"n":{"2":"Mok\226\128\153var"}}}'
    local ok, err = ns.ImportPlan(ns.PackString("TSIM-PLAN1", json))
    assert(ok, err)
    assert(TorporSimDB.plan.names.zone[1] == "Dungeon - Wing" and TorporSimDB.plan.names.npc[2] == "Mok'var")
end

return T
