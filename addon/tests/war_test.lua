-- /tsim war (War.lua): TSIM-WAR1 from a mock WarlordsForeverDB, which is never changed; messages without the addon or a guild;
-- chunking under the server cap; the string read by aggro.torpor.dk's own decoder and PvP parser (aggro-guild, run with node).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local said, realprint = {}, print
_G.print = function(s, ...) if type(s) == "string" and s:find("^TorporSim") then said[#said + 1] = s else realprint(s, ...) end end
local function heard(sub) for _, s in ipairs(said) do if s:find(sub, 1, true) then return true end end return false end
local AT = 1796500000

local function mockDB()
    return {
        settings = { debug = false },
        kosSeen = { ["p:opti ma"] = AT - 60 },
        books = {
            personal = {},
            ["Alliance:I Lost Aggro On My Wife"] = {
                kos = { ["p:opti ma"] = { id = "p:opti ma", kind = "player", name = "Opti Ma", level = 56, class = "ROGUE", guild = "UWE FOREVER",
                    reason = "Ganking", by = "Xenn Wifebane", t = AT - 100, extra = { nested = true } } },
                bounty = { ["p:opti ma"] = { id = "p:opti ma", kind = "player", name = "Opti Ma", reward = "10s per kill", recurring = true, by = "Xenn Wifebane", t = AT - 90 } },
                bl = { ["p:mamtrak red"] = { del = true, by = "Maltahl Furyvein", t = AT - 80 } },
                pvp = { ["top yffer"] = { w = 74, h = 10438, by = "Top Yffer", t = AT } },
                rw = { charge = { label = "Charge", text = "GO", t = AT } }, -- raid warnings: not exported
            },
        },
    }
end
-- a deep copy, to prove the export leaves the DB as it was
local function copy(v) if type(v) ~= "table" then return v end local o = {} for k, x in pairs(v) do o[k] = copy(x) end return o end
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function setup(opts)
    opts = opts or {}
    Mock.reset({ globals = { GetRealmName = function() return "EU PvP" end, GetCurrentRegion = function() return 3 end } })
    for k in pairs(said) do said[k] = nil end
    _G.time = function() return AT end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetGuildInfo = function() if not opts.noGuild then return "I Lost Aggro On My Wife", "Officer", 1 end end
    _G.WarlordsForeverDB = opts.db
    local G = { ns = Mock.load("Json", "Export", "Import", "War") }
    G.ns.UI = { Show = function(s, title) G.shown, G.title = s, title end }
    return G
end
local function decode(G, s) return G.ns.JsonDecode(assert(G.ns.UnpackString(s or G.shown, { "TSIM-WAR1" }))) end

function T.test_export_reads_book_and_leaves_db_alone()
    local db = mockDB()
    local before = copy(db)
    local G = setup({ db = db })
    G.ns.War.Command("")
    assert(same(db, before), "WarlordsForeverDB unchanged")
    local d = decode(G)
    assert(d.v == 1 and d.exportedAt == AT and d.part == 1 and d.parts == 1)
    assert(d.guild.name == "I Lost Aggro On My Wife" and d.guild.realm == "pvp" and d.guild.region == "eu" and d.guild.faction == "alliance", G.ns.Json.encode(d.guild))
    local by = {}
    for _, r in ipairs(d.entries) do by[r.c .. "|" .. r.k] = r.e end
    assert(#d.entries == 5, #d.entries) -- kos, bounty, bl tombstone, pvp, seen; no rw
    local k = by["kos|p:opti ma"]
    assert(k.name == "Opti Ma" and k.level == 56 and k.class == "ROGUE" and k.t == AT - 100 and k.extra == nil, "scalars only")
    assert(by["bounty|p:opti ma"].recurring == true and by["bl|p:mamtrak red"].del == true and by["pvp|top yffer"].h == 10438)
    assert(by["seen|p:opti ma"].t == AT - 60)
    assert(G.title:find("part 1 of 1", 1, true) and heard("5 entries"))
end

function T.test_without_warlords_forever_or_guild()
    local G = setup({})
    G.ns.War.Command("")
    assert(heard("Warlords Forever is not installed") and G.shown == nil)
    G = setup({ db = mockDB(), noGuild = true })
    G.ns.War.Command("")
    assert(heard("not in a guild") and G.shown == nil)
    local db = mockDB(); db.books["Alliance:I Lost Aggro On My Wife"] = nil
    G = setup({ db = db })
    G.ns.War.Command("")
    assert(heard("no guild lists for Alliance:I Lost Aggro On My Wife") and G.shown == nil)
    G = setup({ db = { books = "broken" } }) -- odd shapes never raise
    G.ns.War.Command("")
    assert(heard("no guild lists") and G.shown == nil)
end

function T.test_big_book_is_chunked_under_server_cap()
    local db = mockDB()
    local kos = db.books["Alliance:I Lost Aggro On My Wife"].kos
    for i = 1, 4500 do
        local id = "p:enemy" .. i
        kos[id] = { id = id, kind = "player", name = "Enemy" .. i, level = 60, class = "MAGE", guild = string.rep("G", 40), reason = string.rep("r", 60), by = "Xenn Wifebane", t = AT }
    end
    local G = setup({ db = db })
    G.ns.War.Command("")
    local list, seen = G.ns.War.last, 0
    assert(#list >= 3, #list)
    for i, s in ipairs(list) do
        assert(#s < 256 * 1024, #s)
        local d = decode(G, s)
        assert(#d.entries <= 2000 and d.part == i and d.parts == #list and d.guild.realm == "pvp")
        seen = seen + #d.entries
    end
    assert(seen == 4505, seen)
    assert(G.ns.War.Command("2") == list[2] and G.title:find("part 2 of " .. #list, 1, true), "/tsim war 2 shows part 2")
end

---------------------------------------------------------------- the server's decoder and PvP parser
local server = Mock.aggro_dir()
function T.test_aggro_dir_takes_the_old_AGGRO_GUILD_too()
    local dir, real = os.getenv("HOME") .. "/.cache/claude-tmp/addon-war/aggro", os.getenv
    os.execute('mkdir -p "' .. dir .. '/server/providers"')
    local h = io.open(dir .. "/server/providers/addon.js", "w"); h:write("//"); h:close()
    os.getenv = function(k) if k == "AGGRO_GUILD" then return dir elseif k == "AGGRO_DIR" then return nil end return real(k) end
    local ok, got = pcall(Mock.aggro_dir)
    os.getenv = real
    os.remove(dir .. "/server/providers/addon.js")
    assert(ok and got == dir, tostring(got))
end
function T.test_server_reads_war()
    local dec, pvp = server .. "/server/providers/addon.js", server .. "/server/pvp.js"
    if not io.open(pvp) then print("skip: no aggro-guild pvp.js at " .. pvp) return end
    local G = setup({ db = mockDB() })
    G.ns.War.Command("")
    local dir = os.getenv("HOME") .. "/.cache/claude-tmp/addon-war"
    os.execute('mkdir -p "' .. dir .. '"')
    local f = dir .. "/strings.txt"
    local h = io.open(f, "w"); h:write(G.shown, "\n"); h:close()
    local js = 'const { pathToFileURL } = await import("node:url"); const fs = await import("node:fs");' ..
        'const a = await import(pathToFileURL(process.argv[1]).href), p = await import(pathToFileURL(process.argv[2]).href);' ..
        'const d = a.parseAddon(fs.readFileSync(process.argv[3], "utf8").trim());' ..
        'const w = p.parseWar(d.war, { guildSlug: "i-lost-aggro-on-my-wife", realm: "pvp", region: "eu" });' ..
        'console.log("OUT=" + d.kind + " " + w.rows.length + " " + w.rows.map((r) => r[0]).sort().join(","));'
    local pp = io.popen("node --input-type=module -e '" .. js .. "' '" .. dec .. "' '" .. pvp .. "' '" .. f .. "' 2>&1; echo EXIT=$?")
    local out = pp:read("*a"); pp:close(); os.remove(f)
    assert(out:find("EXIT=0", 1, true), out)
    assert(out:find("OUT=war 5 bl,bounty,kos,pvp,seen", 1, true), out)
end

return T
