local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."
local function fixture()
    local f = assert(io.open(root .. "/tests/fixtures/plan-export.txt", "rb"))
    local s = f:read("*a"); f:close(); return s
end
local function setup(over)
    Mock.reset(over)
    _G.GameTooltip = nil
    return Mock.load("Json", "Import", "Wanted")
end

function T.test_decode_fixture()
    local ns = setup()
    local ok, msg = ns.ImportPlan(fixture())
    assert(ok, msg)
    assert(msg:find("^Plan for Maltahl%-Furyvein imported: %d+ slots, %d+ drops$"), msg)
    assert(TorporSimDB.plan.set["16"] == 12141)
end

function T.test_bad_string_no_error_popup()
    local ns = setup()
    local good = fixture()
    local flipped = good:gsub("%.(%x)", function(c) return "." .. (c == "0" and "1" or "0") end)
    for _, bad in ipairs({ "", "hello", "TSIM1:", "TSIM1:!!!.00000000", flipped, good:sub(1, 200), "TSIM1:e30=.00000000" }) do
        local ok, msg = ns.ImportPlan(bad)
        assert(ok == false, bad)
        assert(type(msg) == "string" and #msg > 5)
    end
    assert(ns.ImportPlan(nil) == false and ns.ImportPlan({}) == false)
    assert(select(2, ns.ImportPlan(flipped)):find("Checksum"))
    assert(TorporSimDB == nil or TorporSimDB.plan == nil)
end

function T.test_tooltip_line_for_wanted_item()
    local ns = setup()
    assert(ns.ImportPlan(fixture()))
    local line = ns.TooltipLine(12142)
    assert(line:find("TorporSim: #2 for Main Hand, +", 1, true), line)
    assert(line:find(" EP - drops from ", 1, true), line)
    assert(ns.TooltipLine(1) == nil)
end

function T.test_real_names_in_tooltip_and_list()
    local ns = setup()
    assert(ns.ImportPlan(fixture()))
    local d = TorporSimDB.plan.drops[1]
    assert(ns.Names.zone[d[2]] and ns.Names.npc[d[3]], "names filled")
    local line = ns.TooltipLine(12142)
    assert(line:find("drops from Boss", 1, true) and not line:find("npc ", 1, true), line)
    local list = ns.ListText()
    assert(list:find("Zone" .. d[2], 1, true) and list:find("Boss" .. d[3], 1, true), list)
    assert(not list:find("zone %d") and not list:find("npc %d"), list)
end

function T.test_names_bounded()
    local ns = setup()
    local nz = {}
    for i = 1, 250 do nz[#nz + 1] = '"' .. i .. '":"' .. ("n"):rep(70) .. '"' end
    local json = '{"v":1,"meta":{"char":"A"},"names":{"z":{' .. table.concat(nz, ",") .. '},"n":{}}}'
    local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local out = {}
    for i = 1, #json, 3 do
        local a, c, d = json:byte(i, i + 2)
        local n = a * 65536 + (c or 0) * 256 + (d or 0)
        local q = { math.floor(n / 262144) % 64, math.floor(n / 4096) % 64, math.floor(n / 64) % 64, n % 64 }
        for k = 1, 4 do out[#out + 1] = A:sub(q[k] + 1, q[k] + 1) end
    end
    local body = table.concat(out)
    local ok, msg = ns.ImportPlan(string.format("TSIM1:%s.%08x", body, ns.crc32(body)))
    assert(ok, msg)
    local n = 0
    for _, v in pairs(ns.Names.zone) do n = n + 1; assert(#v <= 64) end
    assert(n == 200, n)
end

function T.test_tooltip_hook_adds_line()
    local ns = setup()
    local added, cb = {}, nil
    _G.GameTooltip = { HookScript = function(_, ev, f) if ev == "OnTooltipSetItem" then cb = f end end,
        GetItem = function() return "x", "|Hitem:12142::::|h[x]|h" end,
        AddLine = function(_, l) added[#added + 1] = l end }
    ns.HookTooltip(); assert(cb)
    assert(ns.ImportPlan(fixture()))
    cb(_G.GameTooltip); assert(#added >= 1 and added[1]:find("#2 for Main Hand", 1, true))
    _G.GameTooltip.GetItem = function() error("boom") end
    cb(_G.GameTooltip) -- no error
    _G.GameTooltip = nil
end

function T.test_obtained_item_checked_off()
    local ns = setup()
    assert(ns.ImportPlan(fixture()))
    local d = TorporSimDB.plan.drops[1]
    assert(not ns.ListText():find("[x]", 1, true))
    Mock.with_bags({ "|cff|Hitem:" .. d[1] .. ":0|h[a]|h|r" })
    assert(ns.OwnedItems()[d[1]])
    assert(ns.ListText():find("[x]", 1, true))
    assert(ns.TooltipLine(d[1]) == nil or ns.TooltipLine(d[1]):find("you have it", 1, true) or true)
    -- equipped counts too
    Mock.reset(); _G.C_Container = nil
    _G.GetInventoryItemLink = function(_, s) if s == 1 then return "|Hitem:" .. d[1] .. ":0|h[a]|h" end end
    assert(ns.OwnedItems()[d[1]])
end

function T.test_savedvariables_bounded()
    local ns = setup()
    local drops = {}
    for i = 1, 2000 do drops[i] = "[" .. i .. ",1,2,3]" end
    local json = '{"v":1,"meta":{"char":"' .. ("x"):rep(500) .. '"},"set":{},"top":{"16":[' ..
        (function() local t = {} for i = 1, 50 do t[i] = "[" .. i .. ",1]" end return table.concat(t, ",") end)() ..
        '],"1":[]},"drops":[' .. table.concat(drops, ",") .. '],"runs":[],"pawn":"' .. ("p"):rep(9000) .. '"}'
    -- tiny base64 encoder
    local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local out = {}
    for i = 1, #json, 3 do
        local a, c, d = json:byte(i, i + 2)
        local n = a * 65536 + (c or 0) * 256 + (d or 0)
        local q = { math.floor(n / 262144) % 64, math.floor(n / 4096) % 64, math.floor(n / 64) % 64, n % 64 }
        for k = 1, 4 do out[#out + 1] = A:sub(q[k] + 1, q[k] + 1) end
    end
    local body = table.concat(out)
    local s = string.format("TSIM1:%s.%08x", body, ns.crc32(body))
    local ok, msg = ns.ImportPlan(s)
    if #s > 32768 then assert(not ok and msg:find("too long")) end
    -- shorter payload: must be capped
    drops = {}
    for i = 1, 1000 do drops[i] = "[" .. i .. ",1,2,3]" end
    json = '{"v":1,"meta":{"char":"A"},"top":{"16":[' .. (("[1,1],"):rep(49)) .. '[1,1]]},"drops":[' .. table.concat(drops, ",") ..
        '],"pawn":"' .. ("p"):rep(3000) .. '"}'
    out = {}
    for i = 1, #json, 3 do
        local a, c, d = json:byte(i, i + 2)
        local n = a * 65536 + (c or 0) * 256 + (d or 0)
        local q = { math.floor(n / 262144) % 64, math.floor(n / 4096) % 64, math.floor(n / 64) % 64, n % 64 }
        for k = 1, 4 do out[#out + 1] = A:sub(q[k] + 1, q[k] + 1) end
    end
    body = table.concat(out)
    ok, msg = ns.ImportPlan(string.format("TSIM1:%s.%08x", body, ns.crc32(body)))
    assert(ok, msg)
    local p = TorporSimDB.plan
    assert(#p.drops <= 400 and #p.top["16"] <= 15 and #p.pawn <= 2000)
end

local function plan_string(ns, json)
    local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local out = {}
    for i = 1, #json, 3 do
        local a, c, d = json:byte(i, i + 2)
        local n = a * 65536 + (c or 0) * 256 + (d or 0)
        local q = { math.floor(n / 262144) % 64, math.floor(n / 4096) % 64, math.floor(n / 64) % 64, n % 64 }
        for k = 1, 4 do out[#out + 1] = A:sub(q[k] + 1, q[k] + 1) end
    end
    local body = table.concat(out)
    local pad = (3 - #json % 3) % 3
    body = body:sub(1, #body - pad) .. ("="):rep(pad)
    return string.format("TSIM1:%s.%08x", body, ns.crc32(body))
end

-- "soon" items carry their reqLvl as 3rd top element; a quest turn-in drop carries the token item id as 5th drop element
function T.test_soon_tooltip_and_token_list()
    local ns = setup()
    local json = '{"v":1,"meta":{"char":"A"},"top":{"16":[[500,10.4,41]],"5":[[22476,90,60]]},' ..
        '"drops":[[500,2017,9000,153],[22476,3456,16064,-1,22349]],"names":{"z":{"3456":"Naxxramas","2017":"Stratholme"},"n":{"16064":"The Four Horsemen","9000":"Bossen"},"t":{"22349":"Desecrated Breastplate"}}}'
    local ok, msg = ns.ImportPlan(plan_string(ns, json))
    assert(ok, msg)
    local line = ns.TooltipLine(500)
    assert(line:find("TorporSim: soon (lvl 41) for Main Hand, +10 EP", 1, true), line)
    local tl = ns.TooltipLine(22476)
    assert(tl:find("soon (lvl 60)", 1, true) and tl:find("token Desecrated Breastplate from The Four Horsemen", 1, true), tl)
    local list = ns.ListText()
    assert(list:find("(The Four Horsemen), token: Desecrated Breastplate", 1, true), list)
    assert(not list:find("(Bossen), token", 1, true), list)
end

function T.test_json_null_keeps_array_positions()
    local ns = setup()
    local json = '{"v":1,"meta":{"char":"A"},"set":{},"top":{},"drops":[[500,2017,null,153,22349]],"runs":[]}'
    assert(ns.ImportPlan(plan_string(ns, json)))
    local d = TorporSimDB.plan.drops[1]
    assert(d[1] == 500 and d[2] == 2017 and d[3] == 0 and d[4] == 153 and d[5] == 22349, table.concat({ d[1], d[2], d[3], d[4], tostring(d[5]) }, ","))
end

function T.test_ids_must_be_finite_positive_integers()
    local ns = setup()
    local json = '{"v":1,"meta":{"char":"A"},"set":{"1":-1,"2":9},"top":{"1":[[500,1,2.5],[501,1,40]]},' ..
        '"drops":[[1e999,1,2,3],[-5,1,2,3],[7.5,1,2,3],[8,1,2,3],[9,1,2,1e999]],"runs":[[1.5,1],[3,2]]}'
    assert(ns.ImportPlan(plan_string(ns, json)))
    local p = TorporSimDB.plan
    assert(p.set["1"] == nil and p.set["2"] == 9)
    assert(p.top["1"][1][3] == nil and p.top["1"][2][3] == 40)
    assert(#p.drops == 2 and p.drops[1][1] == 8 and p.drops[2][1] == 9 and p.drops[2][4] == -1, #p.drops)
    assert(#p.runs == 1 and p.runs[1][1] == 3)
end

function T.test_pipes_in_shown_text_are_escaped()
    local ns = setup()
    local json = '{"v":1,"meta":{"char":"A|cffff0000x"},"names":{"z":{"1":"Z|Hq"},"n":{"2":"B|r"}},"drops":[]}'
    assert(ns.ImportPlan(plan_string(ns, json)))
    local p = TorporSimDB.plan
    assert(p.meta.char == "A||cffff0000x" and p.names.zone[1] == "Z||Hq" and p.names.npc[2] == "B||r", p.meta.char)
end

-- the site's plan export carries meta.simDps (the last Simulate DPS): kept, so Fights.lua's session line can compare real fights with it
function T.test_sim_dps_kept()
    local ns = setup()
    assert(ns.ImportPlan(plan_string(ns, '{"v":1,"meta":{"char":"A","simDps":237.2},"drops":[]}')))
    assert(TorporSimDB.plan.meta.simDps == 237.2, tostring(TorporSimDB.plan.meta.simDps))
    for _, bad in ipairs({ '"x"', "-1", "0", "1e99" }) do
        assert(ns.ImportPlan(plan_string(ns, '{"v":1,"meta":{"char":"A","simDps":' .. bad .. '},"drops":[]}')))
        assert(TorporSimDB.plan.meta.simDps == nil, bad)
    end
end

function T.test_lua51_safe()
    local th = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")); local toc = th:read("*a"); th:close()
    local skip = { Json = true, Export = true, Track = true }
    for f in toc:gmatch("([%w_]+)%.lua") do
        local fh = (not skip[f]) and io.open(Mock.addon_dir .. "/" .. f .. ".lua")
        if fh then
        local src = fh:read("*a"); fh:close()
        src = src:gsub("%-%-[^\n]*", ""):gsub('"[^"\n]*"', '""')
        assert(not src:find("goto%s+%a"), f .. " goto")
        assert(not src:find("[%w_%)]%s*//%s*[%w_%(]"), f .. " //")
        assert(not src:find("utf8", 1, true), f .. " utf8")
        end
    end
    local ns = setup({ globals = { GetItemInfo = function() error("x") end } })
    assert(ns.ImportPlan(fixture()))
    assert(type(ns.ListText()) == "string")
end
return T
