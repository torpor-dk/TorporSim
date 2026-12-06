-- /tsim all (All.lua): one TSIM-ALL1 string with every character (this one fresh, alts from their logout cache), the last raid, a fresh
-- guild roster, the whole Warlords Forever book, every saved AH scan and its history, and tracker runs; split under the server cap;
-- read by aggro.torpor.dk's own decoder (aggro-guild parseAddon, run with node).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local said, realprint = {}, print
_G.print = function(s, ...) if type(s) == "string" and s:find("^TorporSim") then said[#said + 1] = s else realprint(s, ...) end end
local AT = 1796500000

local function setup(opts)
    opts = opts or {}
    Mock.reset({ name = "Maltahl Furyvein", globals = { GetRealmName = function() return "EU PvP" end, GetCurrentRegion = function() return 3 end } })
    for k in pairs(said) do said[k] = nil end
    local G = { timers = {}, asked = 0 }
    _G.time = function() return AT end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.CreateFrame = nil
    _G.C_Timer = { After = function(_, fn) G.timers[#G.timers + 1] = fn end }
    _G.IsInGuild = function() return not opts.noGuild end
    _G.GetGuildInfo = function() if not opts.noGuild then return "I Lost Aggro On My Wife", "Officer", 1 end end
    _G.GuildControlGetNumRanks = function() return 2 end
    _G.GuildControlGetRankName = function(i) return ({ "Guild Master", "Officer" })[i] end
    _G.GetNumGuildMembers = function() return 2 end
    _G.GetGuildRosterInfo = function(i) return ({ "Maltahl Furyvein", "Bob" })[i], "Officer", i - 1, 60, "", "", "", "", i == 1, 0, "SHAMAN" end
    _G.GetGuildRosterLastOnline = function() return 0, 0, 1, 0 end
    _G.GetGuildRosterShowOffline = function() return true end
    _G.SetGuildRosterShowOffline = function() end
    _G.C_GuildInfo = { GuildRoster = function() G.asked = G.asked + 1 end }
    _G.WarlordsForeverDB = { books = { ["Alliance:I Lost Aggro On My Wife"] = {
        kos = { ["p:opti ma"] = { kind = "player", name = "Opti Ma", by = "Xenn Wifebane", t = AT - 100 } },
        rw = { charge = { label = "Charge", text = "GO", t = AT } } } } }
    local items, hist = {}, {}
    for id = 1, opts.items or 3 do items[id] = { min = 10 + id, median = 20 + id, qty = 2 }; hist[id] = { { AT - 86400, 9, 19 }, { AT, 10 + id, 20 + id } } end
    _G.TorporSimDB = {
        chars = {
            ["Alt-EU PvP"] = { name = "Alt", realm = "EU PvP", class = "mage", level = 30, charJson = '{"name":"Alt","realm":"EU PvP","class":"mage","level":30}',
                runs = { { zone = 1, name = "Deadmines", secs = 900, dead = 6, total = 6 } } },
            ["Old-EU PvP"] = { name = "Old", realm = "EU PvP", class = "rogue", level = 12 }, -- never logged out since 4.6.0: no cache
        },
        ah = {
            ["EU PvP-Alliance"] = { realm = "EU PvP", faction = "Alliance", region = "eu", at = AT - 60, items = items, hist = hist },
            ["EU PvP-Neutral"] = { realm = "EU PvP", faction = "Neutral", region = "eu", at = AT - 30, items = { [4] = { min = 1, median = 2, qty = 1 } }, hist = {} },
        },
    }
    _G.TorporSimCharDB = { runs = { { zone = 2, name = "Stockades", secs = 600, dead = 3, total = 3 } },
        run = { zone = 2, t0 = AT - 600, kills = { [100] = 30 }, loot = { { id = 7, who = "Bob", up = true } } } }
    G.ns = Mock.load("Json", "Export", "Import", "Chars", "Raid", "AH", "Guild", "War", "All")
    G.ns.UI = { Show = function(s, title) G.shown, G.title = s, title end }
    return G
end
local function decode(G, s) return G.ns.JsonDecode(assert(G.ns.UnpackString(s or G.shown, { "TSIM-ALL1" }))) end
local function kinds(d) local t = {} for _, s in ipairs(d.sections) do t[#t + 1] = s.kind end return table.concat(t, ",") end

function T.test_everything_in_one_string_after_a_fresh_roster()
    local G = setup()
    G.ns.Raid.last = G.ns.Raid.Encode({ { name = "Bob", class = "warlock", level = 27, items = {} } }, AT, "Maltahl")
    G.ns.All.Command("")
    assert(G.asked == 1 and G.shown == nil, "waits for the roster")
    G.ns.Guild.OnEvent("GUILD_ROSTER_UPDATE")
    local d = decode(G)
    assert(d.v == 1 and d.part == 1 and d.parts == 1 and d.exportedAt == AT)
    assert(kinds(d) == "char,char,chars,raid,guild,war,ah,ahHistory,ah,tracker,tracker", kinds(d))
    local s = d.sections
    assert(s[1].data.name == "Maltahl" and s[1].data.surname == "Furyvein" and s[1].data.gear, "this character, fresh")
    assert(s[2].data.name == "Alt" and s[2].data.level == 30, "alt from its cache")
    assert(#s[3].data.chars == 3 and s[3].data.chars[1].charJson == nil, "overview without the cached exports")
    assert(s[4].data.members[1].name == "Bob")
    assert(#s[5].data.members == 2 and s[5].data.part == 1)
    local rw = false
    for _, e in ipairs(s[6].data.entries) do if e.c == "rw" then rw = true end end
    assert(rw and #s[6].data.entries == 2, "the whole guild book, raid warnings too")
    assert(s[7].data.faction == "alliance" and #s[7].data.items == 3 and s[9].data.faction == "neutral")
    assert(s[8].data.faction == "alliance" and #s[8].data.hist["2"] == 2 and s[8].data.hist["2"][2][2] == 12)
    local tr = { s[10].data.chars[1], s[11].data.chars[1] } -- one section per character
    assert(#s[10].data.chars == 1 and tr[1].char == "Alt-EU PvP" and tr[2].char == "Maltahl Furyvein-EU PvP" and tr[2].run.kills[1].npc == 100 and tr[2].run.kills[1].at == 30 and tr[2].run.loot[1].who == "Bob")
    assert(G.title:find("2 characters, raid, guild roster 2, Warlords lists, AH scans 4 items (2 auction houses), 2 dungeon runs", 1, true), G.title)
    assert(G.title:find("1 more characters: log in once on each alt", 1, true), G.title)
    assert(G.title:find("only from officers", 1, true) and G.title:find("Part 1 of 1", 1, true), G.title)
    assert(type(_G.TorporSimDB.chars["Maltahl Furyvein-EU PvP"].charJson) == "string", "this character's export cached for the others")
end

function T.test_not_in_a_guild_exports_at_once()
    local G = setup({ noGuild = true })
    G.ns.All.Command("")
    local d = decode(G)
    assert(not kinds(d):find("guild") and not kinds(d):find("war"), kinds(d))
end

function T.test_logout_caches_this_character_for_the_others()
    local G = setup()
    local e = G.ns.Chars.Cache()
    assert(e.charJson:find('"name":"Maltahl"', 1, true) and e.runs[1].name == "Stockades" and e.run.t0 == AT - 600)
end

function T.test_split_under_the_server_cap()
    local G = setup({ items = 30000 })
    G.ns.All.Command("")
    G.ns.Guild.OnEvent("GUILD_ROSTER_UPDATE")
    local list = G.ns.All.last
    assert(#list >= 3, #list)
    local seen = 0
    for i, str in ipairs(list) do
        assert(#str < 256 * 1024, #str)
        local d = decode(G, str)
        assert(d.part == i and d.parts == #list)
        for _, s in ipairs(d.sections) do if s.kind == "ah" and s.data.faction == "alliance" then seen = seen + #s.data.items end end
    end
    assert(seen == 30000, seen)
    assert(G.title:find("(next: /tsim all 2)", 1, true), G.title)
    assert(G.ns.All.Command("2") == list[2] and G.title:find("Part 2 of", 1, true))
end

---------------------------------------------------------------- the server's decoder
local server = os.getenv("AGGRO_GUILD") or (Mock.addon_dir .. "/../../../aggro-guild")
function T.test_server_decoder_reads_all()
    local dec = server .. "/server/providers/addon.js"
    if not io.open(dec) then print("skip: no aggro-guild decoder at " .. dec) return end
    local G = setup()
    G.ns.All.Command("")
    G.ns.Guild.OnEvent("GUILD_ROSTER_UPDATE")
    local dir = os.getenv("HOME") .. "/.cache/claude-tmp/addon-all"
    os.execute('mkdir -p "' .. dir .. '"')
    local f = dir .. "/strings.txt"
    local h = io.open(f, "w"); h:write(G.shown, "\n"); h:close()
    local js = 'const { pathToFileURL } = await import("node:url"); const fs = await import("node:fs");' ..
        'const m = await import(pathToFileURL(process.argv[1]).href);' ..
        'for (const s of fs.readFileSync(process.argv[2], "utf8").split("\\n").filter(Boolean)) { const p = m.parseAddon(s);' ..
        'console.log("OUT=" + p.kind + " " + p.sections.map((x) => x.kind + (m.KINDS.includes(x.kind) ? ":" + m.parsePayload(x.kind, x.data).kind : "")).join(",")); }'
    local p = io.popen("node --input-type=module -e '" .. js .. "' '" .. dec .. "' '" .. f .. "' 2>&1; echo EXIT=$?")
    local out = p:read("*a"); p:close(); os.remove(f)
    assert(out:find("EXIT=0", 1, true), out)
    assert(out:find("OUT=all char:char,char:char,chars,guild:guild,war:war,ah:ah,ahHistory,ah:ah,tracker,tracker", 1, true), out)
end

return T
