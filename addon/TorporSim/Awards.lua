-- TorporSim: end-of-run awards (our own names) + the row of 3D group models on the run card. Needs a toc line after Tracker.lua.
-- Awards come from what the tracker saw: deaths ("X dies."), loot lines, upgrades, and (out of combat) the client's damage meter
-- (C_DamageMeter: damage, healing, damage taken, interrupts, dispels). Models: PlayerModel:SetUnit("partyN") while the unit is
-- visible and we are not in combat; otherwise a class icon. Everything client-side is under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local AW = {}
ns.Awards = AW

local NS = ns.NoSecret or function(v) return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return NS(a) end end

-- Award table: id, name, description, pose (emote animation id), kind, weight, score(m, c) -> 0..1 (0 = not eligible).
-- c = {n, tot = {dmg, heal, taken, deaths, loot, ups, int, disp}, rank = {[m] = 1..n}, max = {field = best value}}.
-- Shares are a member's part of the group total (1/n = average). One award per member; the best score*weight is given first.
local function sh(m, c, f) local t = c.tot[f] or 0; return t > 0 and (m[f] or 0) / t or 0 end
local function top(f, min) return function(m, c) local s = sh(m, c, f); return (c.max[f] or 0) > 0 and (m[f] or 0) == c.max[f] and s >= (min or 0) and s or 0 end end
local function many(f, n) return function(m) return (m[f] or 0) >= n and math.min(1, (m[f] or 0) / (n * 3)) or 0 end end
local function fair(c) return 1 / c.n end
local DEFS = {
    -- party / raid
    { "mvp", "MVP", "Carried the run on damage, healing and soaking together.", 74, "pve", 1.5, function(m, c) return c.rank[m] == 1 and c.n > 1 and 1 or 0 end },
    { "runnerup", "Silver Medal", "One step behind the MVP and still shining.", 80, "pve", 1.3, function(m, c) return c.rank[m] == 2 and 0.9 or 0 end },
    { "topdog", "Top Dog", "Biggest damage number on the board.", 74, "pve", 1.1, top("dmg") },
    { "wall", "The Wall", "Took the hits so the others did not have to.", 82, "pve", 1.1, top("taken") },
    { "mender", "Band-Aid Machine", "Kept everyone's health bar out of the red.", 68, "pve", 1.1, top("heal") },
    { "untouchable", "Untouchable", "Barely a scratch all run.", 69, "pve", 0.9, function(m, c) return (c.tot.taken or 0) > 0 and (m.deaths or 0) == 0 and (m.taken or 0) > 0 and (m.taken or 0) < c.tot.taken * fair(c) * 0.5 and 0.8 or 0 end },
    { "luck", "Lucky Hands", "The loot gods picked you.", 69, "pve", 1.1, function(m, c) return (c.max.ups or 0) > 0 and (m.ups or 0) == c.max.ups and 0.9 or 0 end },
    { "goblin", "Loot Goblin", "Pockets heavier than the damage meter.", 73, "pve", 0.9, top("loot") },
    { "pauper", "Empty Pockets", "Watched every drop go to someone else.", 77, "pve", 0.5, function(m, c) return (m.loot or 0) == 0 and (c.tot.loot or 0) >= 3 and 0.6 or 0 end },
    { "silencer", "Shush!", "Interrupted more than anyone else.", 84, "pve", 1, top("int") },
    { "cleanser", "Spring Cleaner", "Wiped away the nasty effects.", 67, "pve", 1, top("disp") },
    { "faller", "Floor Inspector", "Spent the most time checking the ground.", 6, "pve", 1, top("deaths") },
    { "standing", "Last One Standing", "Never died while others did.", 82, "pve", 0.7, function(m, c) return (m.deaths or 0) == 0 and (c.tot.deaths or 0) >= 2 and 0.7 or 0 end },
    { "glass", "Glass Cannon", "Huge damage, and the hits that came with it.", 74, "pve", 0.9, function(m, c) return c.rank[m] and sh(m, c, "dmg") > fair(c) * 1.2 and sh(m, c, "taken") > fair(c) * 1.2 and (m.deaths or 0) > 0 and 0.85 or 0 end },
    { "army", "One-Man Army", "More than half of all the damage.", 74, "pve", 1.2, function(m, c) return c.n > 2 and sh(m, c, "dmg") >= 0.5 and 0.95 or 0 end },
    { "medic", "Pocket Medic", "More than half of all the healing.", 68, "pve", 1.1, function(m, c) return c.n > 2 and sh(m, c, "heal") >= 0.5 and 0.9 or 0 end },
    { "allround", "Jack of All Trades", "A fair share of damage, healing and soaking.", 60, "pve", 0.6, function(m, c) local f = fair(c) * 0.7; return sh(m, c, "dmg") >= f and sh(m, c, "heal") >= f and sh(m, c, "taken") >= f and 0.6 or 0 end },
    { "ghost", "Ghost Runner", "Nobody ever saw you get hit.", 71, "pve", 0.6, function(m, c) return (m.deaths or 0) == 0 and (m.taken or 0) > 0 and sh(m, c, "taken") < fair(c) * 0.25 and 0.6 or 0 end },
    { "comeback", "Comeback Kid", "Died, got up, and still topped the damage.", 68, "pve", 0.9, function(m, c) return (m.deaths or 0) >= 1 and c.rank[m] == 1 and 0.8 or 0 end },
    { "cleanhands", "Clean Hands", "Big damage, zero deaths.", 113, "pve", 0.8, function(m, c) return (m.deaths or 0) == 0 and sh(m, c, "dmg") > fair(c) * 1.1 and 0.75 or 0 end },
    { "papercut", "Paper Cut", "Barely hit, still ended on the floor.", 77, "pve", 0.7, function(m, c) return (m.deaths or 0) > 0 and sh(m, c, "taken") < fair(c) * 0.6 and 0.7 or 0 end },
    { "tourist", "Scenic Tourist", "Enjoyed the view, left the damage to others.", 65, "pve", 0.4, function(m, c) return c.n > 2 and (c.tot.dmg or 0) > 0 and (m.dmg or 0) == c.min.dmg and 0.5 or 0 end },
    { "magnet", "Loot Magnet", "Two or more upgrades in one run.", 69, "pve", 1, many("ups", 2) },
    { "intwall", "Interrupt Wall", "Ten or more interrupts. Nothing gets cast on your watch.", 84, "pve", 0.9, many("int", 10) },
    { "dispelmachine", "Dispel Machine", "Ten or more dispels.", 67, "pve", 0.9, many("disp", 10) },
    { "twice", "Double Trouble", "Died twice or more.", 77, "pve", 0.7, many("deaths", 2) },
    { "hoarder", "Bag Filler", "Five or more drops in one run.", 73, "pve", 0.8, many("loot", 5) },
    { "tank2", "Damage Sponge", "A big share of everything that hit the group.", 82, "pve", 0.8, function(m, c) return sh(m, c, "taken") >= 0.4 and 0.65 or 0 end },
    { "second", "Second Wind", "A quiet run, then a heroic finish: top healing and no deaths.", 68, "pve", 0.7, function(m, c) return (m.deaths or 0) == 0 and (c.max.heal or 0) > 0 and (m.heal or 0) == c.max.heal and 0.7 or 0 end },
    { "showoff", "Show-Off", "Top damage with a loot upgrade on top.", 82, "pve", 0.8, function(m, c) return (m.ups or 0) > 0 and c.rank[m] == 1 and 0.75 or 0 end },
    { "shield2", "Shield Bearer", "Soaked the most without dying once.", 75, "pve", 0.9, function(m, c) return (m.deaths or 0) == 0 and (c.max.taken or 0) > 0 and (m.taken or 0) == c.max.taken and 0.85 or 0 end },
    { "rookie", "Fresh Meat", "The last one on the list, with the biggest smile.", 70, "pve", 0.2, function(m, c) return c.rank[m] == c.n and c.n > 2 and 0.3 or 0 end },
    { "caster", "Spell Slinger", "Healing and damage both above average.", 66, "pve", 0.5, function(m, c) return sh(m, c, "dmg") > fair(c) and sh(m, c, "heal") > fair(c) and 0.55 or 0 end },
    -- more party / raid
    { "bronze", "Bronze Medal", "Third on the board, and proud of it.", 80, "pve", 0.9, function(m, c) return c.n > 3 and c.rank[m] == 3 and 0.7 or 0 end },
    { "gentle", "Gentle Touch", "The least damage of the group. Everything stayed very calm.", 65, "pve", 0.4, function(m, c) return c.n > 2 and (c.tot.dmg or 0) > 0 and (m.dmg or 0) == c.min.dmg and c.min.dmg < (c.max.dmg or 0) and 0.45 or 0 end },
    { "nohealing", "Healing Optional", "Healed nothing while others needed it.", 71, "pve", 0.4, function(m, c) return (m.heal or 0) == 0 and (c.tot.heal or 0) > 0 and c.n > 2 and 0.4 or 0 end },
    { "glassjaw", "Glass Jaw", "Took the most hits and still fell over.", 77, "pve", 0.9, function(m, c) return (m.deaths or 0) > 0 and (c.max.taken or 0) > 0 and (m.taken or 0) == c.max.taken and 0.8 or 0 end },
    { "dodger", "Dodge Master", "Barely hit while dealing above-average damage.", 69, "pve", 0.7, function(m, c) return (m.taken or 0) == c.min.taken and sh(m, c, "dmg") > fair(c) and c.n > 2 and 0.65 or 0 end },
    { "nokick", "Missed the Memo", "Nobody interrupted a thing, and you were one of them.", 65, "pve", 0.4, function(m, c) return (m.int or 0) == 0 and (c.tot.int or 0) >= 5 and 0.35 or 0 end },
    { "nocleanse", "Cleansing Is Optional", "Never dispelled while others did.", 65, "pve", 0.4, function(m, c) return (m.disp or 0) == 0 and (c.tot.disp or 0) >= 5 and 0.35 or 0 end },
    { "hattrick", "Hat Trick", "Three deaths. Very consistent.", 77, "pve", 0.9, many("deaths", 3) },
    { "serial", "Serial Faller", "Five deaths or more. A graveyard regular.", 6, "pve", 1.1, many("deaths", 5) },
    { "pacifist", "Pacifist", "Under five percent of the damage.", 75, "pve", 0.45, function(m, c) return c.n > 2 and (c.tot.dmg or 0) > 0 and sh(m, c, "dmg") < 0.05 and 0.5 or 0 end },
    { "heavy", "Heavy Hitter", "Forty percent of the damage or more.", 74, "pve", 1, function(m, c) return c.n > 2 and sh(m, c, "dmg") >= 0.4 and 0.85 or 0 end },
    { "doubleduty", "Double Duty", "Healing and damage both at a fair share or better.", 66, "pve", 0.6, function(m, c) return sh(m, c, "heal") >= 0.25 and sh(m, c, "dmg") >= fair(c) and 0.6 or 0 end },
    { "triple", "Triple Threat", "Above average in damage, healing and soaking.", 82, "pve", 0.8, function(m, c) local f = fair(c); return sh(m, c, "dmg") > f and sh(m, c, "heal") > f and sh(m, c, "taken") > f and 0.85 or 0 end },
    { "jackpot", "Jackpot", "Three or more upgrades from one run.", 68, "pve", 1.2, many("ups", 3) },
    { "vendor", "Vendor Fodder", "Plenty of drops, none of them an upgrade.", 73, "pve", 0.5, function(m, c) return (m.loot or 0) >= 3 and (m.ups or 0) == 0 and 0.5 or 0 end },
    { "unlucky", "Rolled a One", "No upgrade for you while others got some.", 77, "pve", 0.4, function(m, c) return (m.ups or 0) == 0 and (c.tot.ups or 0) >= 2 and (m.loot or 0) == 0 and 0.4 or 0 end },
    { "uphog", "Upgrade Hog", "At least two upgrades and most of the group's.", 73, "pve", 1, function(m, c) return (m.ups or 0) >= 2 and sh(m, c, "ups") >= 0.6 and 0.85 or 0 end },
    { "lone", "Lone Wolf", "Ran it on your own.", 74, "pve", 1.5, function(m, c) return c.n == 1 and 1 or 0 end },
    { "overach", "Overachiever", "First in damage, healing and soaking at once.", 82, "pve", 1.4, function(m, c) return c.n > 1 and (m.dmg or 0) == c.max.dmg and (m.heal or 0) == c.max.heal and (m.taken or 0) == c.max.taken and (m.dmg or 0) > 0 and 1 or 0 end },
    { "underdog", "Underdog", "Last on the board and never died.", 80, "pve", 0.6, function(m, c) return c.n > 2 and c.rank[m] == c.n and (m.deaths or 0) == 0 and 0.55 or 0 end },
    { "spectator", "Spectator", "Mostly watched the others work.", 71, "pve", 0.4, function(m, c) local f = fair(c); return c.n > 2 and sh(m, c, "dmg") < f * 0.4 and (m.heal or 0) == 0 and sh(m, c, "taken") < f * 0.5 and 0.5 or 0 end },
    { "rod", "Lightning Rod", "Half of all the damage taken was yours.", 82, "pve", 1, function(m, c) return c.n > 2 and sh(m, c, "taken") >= 0.5 and 0.8 or 0 end },
    { "pincushion", "Pincushion", "Soaked the most and fell at least twice.", 77, "pve", 0.9, function(m, c) return (m.deaths or 0) >= 2 and (c.max.taken or 0) > 0 and (m.taken or 0) == c.max.taken and 0.85 or 0 end },
    { "phoenix", "Phoenix", "Fell twice or more and still dealt above-average damage.", 68, "pve", 0.9, function(m, c) return (m.deaths or 0) >= 2 and sh(m, c, "dmg") > fair(c) and 0.8 or 0 end },
    { "crew", "Cleanup Crew", "Five or more dispels.", 67, "pve", 0.7, many("disp", 5) },
    { "buzzkill", "Buzzkill", "Five or more interrupts.", 84, "pve", 0.7, many("int", 5) },
    { "oneslip", "One Slip", "A single death in an otherwise clean run.", 77, "pve", 0.6, function(m, c) return (m.deaths or 0) == 1 and (c.tot.deaths or 0) == 1 and c.n > 1 and 0.7 or 0 end },
    { "soloed", "Last Man Standing", "Alive at the end while everyone else was not.", 82, "pve", 1, function(m, c) return c.n > 2 and (m.deaths or 0) == 0 and (c.tot.deaths or 0) >= c.n - 1 and 0.9 or 0 end },
    { "carry", "Carry", "Top damage and top healing from the same person.", 74, "pve", 1.3, function(m, c) return c.n > 2 and (m.dmg or 0) == c.max.dmg and (m.heal or 0) == c.max.heal and (m.dmg or 0) > 0 and (m.heal or 0) > 0 and 1 or 0 end },
    { "tankhealer", "Battle Medic", "Healing and soaking both above a fair share.", 68, "pve", 0.6, function(m, c) return sh(m, c, "heal") > fair(c) and sh(m, c, "taken") > fair(c) and 0.6 or 0 end },
    -- more battlegrounds and arenas
    { "pvpmvp", "Battle MVP", "Best all-round number in the match.", 74, "pvp", 1.5, function(m, c) return c.rank[m] == 1 and c.n > 1 and 1 or 0 end },
    { "pvpsilver", "Silver Medal", "Second best in the match.", 80, "pvp", 1.3, function(m, c) return c.rank[m] == 2 and 0.9 or 0 end },
    { "pvpbronze", "Bronze Medal", "Third best in the match.", 80, "pvp", 0.9, function(m, c) return c.rank[m] == 3 and 0.7 or 0 end },
    { "pvpclean", "Clean Record", "Never died in the match.", 113, "pvp", 0.8, function(m, c) return (m.deaths or 0) == 0 and (c.tot.deaths or 0) >= 2 and 0.7 or 0 end },
    { "pvpghost", "Untouchable", "Barely hit all match.", 69, "pvp", 0.7, function(m, c) return (m.taken or 0) == c.min.taken and c.n > 2 and (m.deaths or 0) == 0 and 0.6 or 0 end },
    { "pvpheavy", "Heavy Hitter", "Forty percent of the damage or more.", 74, "pvp", 1, function(m, c) return c.n > 2 and sh(m, c, "dmg") >= 0.4 and 0.85 or 0 end },
    { "pvpmedic", "Healing Hands", "Half the healing or more.", 68, "pvp", 1, function(m, c) return c.n > 2 and sh(m, c, "heal") >= 0.5 and 0.9 or 0 end },
    { "pvpspare", "Spectator", "Mostly watched the others fight.", 71, "pvp", 0.4, function(m, c) return c.n > 2 and sh(m, c, "dmg") < fair(c) * 0.4 and 0.4 or 0 end },
    -- battlegrounds and arenas (the tracker has no battleground end hook yet: rec.kind = "pvp" is read when one is added)
    { "pvpdps", "Arena Terror", "Most damage in the match.", 74, "pvp", 1.1, top("dmg") },
    { "pvpheal", "Field Medic", "Most healing in the match.", 68, "pvp", 1.1, top("heal") },
    { "pvpwall", "Meat Shield", "Took the most punishment.", 82, "pvp", 1, top("taken") },
    { "pvpdead", "Respawn Regular", "Knows the graveyard by name.", 6, "pvp", 1, top("deaths") },
    { "pvpint", "Cast Breaker", "Cut off the most spells.", 84, "pvp", 1, top("int") },
    { "pvpdisp", "Debuff Eraser", "Cleared the most effects.", 67, "pvp", 1, top("disp") },
}
local FILLER = { { "steady", "Steady Hands", "Did the job, no drama.", 80 }, { "reliable", "Never Missed a Pull", "Always there when the boss was.", 113 },
    { "participation", "Participation Trophy", "Showed up, and that counts.", 65 }, { "vibes", "Vibes Curator", "Kept the mood right all run.", 69 },
    { "background", "Background Character", "Every story needs one.", 66 }, { "support", "Emotional Support", "Moral support, applied freely.", 67 },
    { "snacks", "Here For The Snacks", "Present and perfectly content.", 70 } }

local STATF = { mvp = "dmg", runnerup = "dmg", topdog = "dmg", army = "dmg", cleanhands = "dmg", glass = "dmg", comeback = "dmg", showoff = "dmg", pvpdps = "dmg", wall = "taken",
    tank2 = "taken", shield2 = "taken", pvpwall = "taken", mender = "heal", medic = "heal", second = "heal", pvpheal = "heal", silencer = "int", intwall = "int",
    pvpint = "int", cleanser = "disp", dispelmachine = "disp", pvpdisp = "disp", faller = "deaths", twice = "deaths", pvpdead = "deaths", papercut = "deaths",
    luck = "ups", magnet = "ups", goblin = "loot", hoarder = "loot", untouchable = "taken", ghost = "taken" }
local STATW = { dmg = "damage", taken = "damage taken", heal = "healing", int = "interrupts", disp = "dispels", deaths = "deaths", ups = "upgrades", loot = "items looted" }
local function short(v) v = v or 0; if v >= 1e6 then return string.format("%.1fM", v / 1e6) elseif v >= 1e4 then return string.format("%dK", math.floor(v / 1e3 + 0.5)) end return tostring(math.floor(v)) end
AW.Short = short
function AW.Stat(id, m)
    local f = STATF[id]
    if not f or (m[f] or 0) <= 0 and f ~= "deaths" then return nil end
    return short(m[f]) .. " " .. L[STATW[f]]
end

---------------------------------------------------------------- "afk" family: left the group / went offline / AFK >= 60 s (random funny title, seeded per run + name)
local AWAY_MIN = 60
local AFK_POOL = {}
AFK_POOL.left = {
    "Aggroed the Wife|Left the group; the wife pulled harder than any boss.",
    "Pulled by the Kid|A small hand grabbed the sleeve and the dungeon lost.",
    "Doorbell Boss|The doorbell rang and that was the end of the run for them.",
    "Pizza Has Spawned|A pizza appeared at the door. Priorities were set.",
    "Mum Says Dinner|Dinner is ready. No timer can argue with that.",
    "Baby Woke Up (Enrage Timer)|The baby enraged and left no time to say bye.",
    "Dog Needed a Walk|The dog raised the leash. Nobody out-damages that.",
    "Cat Took the Keyboard|The cat sat on the keys and walked them out of the group.",
    "Real-Life Loot Roll|Won a roll in real life and left to claim it.",
    "Bio Break Speedrun|Said brb. Never came back.",
    "Phone Call Interrupt|Mother is calling. Mother always wins.",
    "Pet Rock Emergency|Something at home needed them right now.",
    "Neighbour Knocked|A neighbour knocked and the party lost a member.",
    "Quit to Desktop (Boss Was Fine)|Walked out, boss alive, dignity unclear.",
    "Left on Read|Said nothing, left the group, took the loot dreams along.",
    "Teleported to the Kitchen|Hungry. Gone. Back whenever the fridge allows.",
    "Called to the Garden|The lawn would not mow itself.",
    "Bedtime Reached|The bedtime rules went above the dungeon rules.",
    "Pulled Into a Meeting|A different kind of raid called their name.",
    "Grandma Is on the Phone|Respect your elders. Leave your group.",
    "Homework Check|Homework check from a very serious tiny person.",
    "Laundry Wiped the Party|The washing machine beeped. Nobody could stop it.",
    "Took the Exit Portal|Found a door and used it. No refunds.",
    "Went to Check the Oven|Probably burning something. Probably not the boss.",
    "Group Chat Ghosted|Was here once. Now is only a memory.",
}
AFK_POOL.dc = {
    "Disconnected by Fate|The connection took a step back and never came forward.",
    "Took an Arrow to the Wi-Fi|The router never saw it coming.",
    "Router Raid Wipe|The router wiped faster than any raid.",
    "Unplugged by the Cat|The cat found the cable, the cable found a new purpose.",
    "Hamster Wheel Stopped|The internet hamster needs a break.",
    "Lag Spike Boss|A lag spike so big it counts as a boss.",
    "Fiber Cut by a Squirrel|A squirrel won the fight against the cable.",
    "Wi-Fi Went on Holiday|Without a postcard.",
    "Power Flickered|The lights blinked and so did the player.",
    "Offline in Style|Logged off. Mid-pull. Dramatic.",
    "Cable Tripped Over|Someone stepped on the cable. It was not the player.",
    "Modem Needs a Hug|Turn it off and on again, kindly.",
    "Kid Pulled the Plug|The little one found the red button.",
    "Storm Took the Signal|The sky had other plans.",
    "Streaming Took the Bandwidth|Someone started a film. The group paid for it.",
    "Lost in the Cloud|The data center took a nap.",
    "Ping Reached Infinity|Ping went past the measuring scale.",
    "Router Has Left the Chat|The box with the blinking lights gave up.",
    "Dial-Up Memories|For a moment, it was 1998 again.",
    "ISP Called It a Day|The provider is working on it. Always.",
    "Battery Pulled a Sickie|Laptop said no.",
    "Update Time (Not Now!)|The computer chose this exact minute to update.",
    "Tripped the Fuse|The kettle and the PC could not share.",
    "Satellite Looked Away|Up there something blinked.",
    "Frozen Solid|The screen stopped. So did the player.",
}
AFK_POOL.afk = {
    "Away From Keyboard, Present in Spirit|The character stayed. The player went to find a snack.",
    "Cat on Keyboard|The cat now plays the class, and not well.",
    "Statue of the Dungeon|Stands very still. Contributes decor.",
    "Went for Coffee|Coffee is important. Dungeons wait.",
    "Snack Quest Active|A side quest in the fridge pulled them away.",
    "Fell Asleep on the Couch|The couch had the higher level.",
    "Wife Aggro Pending|Something at home needs an answer. Brb, again.",
    "Kid Needs Help|A small voice asked for help. Gladly, but no healing.",
    "Bio Break Boss|Took a very long bio break.",
    "Meditating in the Corner|Present in the group. Absent from everything else.",
    "Phone Call (Long Version)|Said one minute. Meant twenty.",
    "Doorbell Duty|Answering a very important door.",
    "Zzz Buff Applied|Sleeping gives no damage bonus.",
    "Scrolling on the Phone|Just one more video. Again.",
    "Looking for the Remote|Lost the remote. Lost the run.",
    "Pizza in Progress|Two hands full. Zero on the keyboard.",
    "Taking the Dog Out|The dog does not understand cooldowns.",
    "Dinner Is Served|The dinner debuff was applied.",
    "Stuck in the Kitchen|Loot was in the oven. Not in the dungeon.",
    "Tea Break Reached|A British tradition. Group waited politely.",
    "Dozing Off|Eyelid debuff, level cap.",
    "Hide and Seek Champion|The group still seeks. Tough one.",
    "Watching the Game|Something other than the dungeon is on the screen.",
    "Distracted by a Butterfly|Pretty butterfly, big afk.",
    "Pet the Dog Instead|A very good boy needed attention.",
}
AW.AFK_POOL = AFK_POOL

-- same run + name -> same pick everywhere (card, history, site); djb2 hash, no math.random
function AW.AfkPick(kind, runId, name)
    local pool = AFK_POOL[kind]
    if not pool then return nil end
    local h = 5381
    for ch in (tostring(runId or 0) .. "|" .. tostring(name or "")):gmatch(".") do h = (h * 33 + ch:byte()) % 2147483647 end
    local t, d = pool[h % #pool + 1]:match("^(.-)|(.*)$")
    return t, d
end

-- roster units, raid-aware: raid1-40 in a raid (the player is one of them), else player + party1-4; second value = raid
function AW.Units()
    if pc(_G.IsInRaid) then
        local u = {}
        for i = 1, math.min(40, tonumber(pc(_G.GetNumGroupMembers)) or 0) do u[i] = "raid" .. i end
        return u, true
    end
    return { "player", "party1", "party2", "party3", "party4" }, false
end

-- event-driven watcher: r.away[name] = {class, kind data}. Call on GROUP_ROSTER_UPDATE, UNIT_CONNECTION, PLAYER_FLAGS_CHANGED and a 10 s poll.
function AW.Watch(r, t)
    if type(r) ~= "table" then return end
    t = t or pc(_G.time) or 0
    r.away = r.away or {}
    local here = {}
    for _, u in ipairs((AW.Units())) do
        local name = u ~= "player" and not pc(_G.UnitIsUnit, u, "player") and pc(_G.UnitExists, u) and pc(_G.UnitName, u)
        if type(name) == "string" then
            here[name] = true
            local a = r.away[name]
            if not a and (r.awayN or 0) < 60 then a = { secs = { dc = 0, afk = 0, left = 0 } }; r.away[name] = a; r.awayN = (r.awayN or 0) + 1 end -- 60 names max per run (raid churn)
            if a then
                if not a.class then local okc, _, class = pcall(_G.UnitClass, u); a.class = okc and NS(class) or nil end
                a.unit = u
                if a.goneAt then a.goneAt = nil end
                for k, flag in pairs({ dc = pc(_G.UnitIsConnected, u) == false, afk = pc(_G.UnitIsAFK, u) and true or false }) do
                    local key = k .. "At"
                    if flag and not a[key] then a[key] = t
                    elseif not flag and a[key] then a.secs[k] = a.secs[k] + (t - a[key]); a[key] = nil end
                end
            end
        end
    end
    if not next(here) then return end -- ponytail: nobody in the group = loading screen or the group disbanded; a lone last leaver is not marked
    for name, a in pairs(r.away) do
        if not here[name] then
            a.unit = nil
            a.goneAt = a.goneAt or t
            for _, k in ipairs({ "dc", "afk" }) do if a[k .. "At"] then a.secs[k] = a.secs[k] + (t - a[k .. "At"]); a[k .. "At"] = nil end end
        end
    end
end

-- name -> kind, seconds (left wins over dc over afk); nil when they were fine
local function awayKind(a, t)
    if a.goneAt then return "left", t - a.goneAt end
    local dc, afk = a.secs.dc + (a.dcAt and t - a.dcAt or 0), a.secs.afk + (a.afkAt and t - a.afkAt or 0)
    if dc >= AWAY_MIN then return "dc", dc end
    if afk >= AWAY_MIN then return "afk", afk end
end
AW.AwayKind = awayKind

-- plain catalogue for the site: {id, name, desc, kind, tier}
AW.CATALOGUE = {}
for _, d in ipairs(DEFS) do AW.CATALOGUE[#AW.CATALOGUE + 1] = { id = d[1], name = d[2], desc = d[3], kind = d[5], tier = d[6] >= 1.1 and "gold" or d[6] >= 0.8 and "silver" or "bronze" } end
for _, d in ipairs(FILLER) do AW.CATALOGUE[#AW.CATALOGUE + 1] = { id = d[1], name = d[2], desc = d[3], kind = "pve", tier = "bronze" } end

for _, k in ipairs({ "left", "dc", "afk" }) do AW.CATALOGUE[#AW.CATALOGUE + 1] = { id = "afk_" .. k, name = AFK_POOL[k][1]:match("^(.-)|"), desc = AFK_POOL[k][1]:match("|(.*)$"), kind = "pve", tier = "bronze" } end

function AW.Tier(id) for _, c in ipairs(AW.CATALOGUE) do if c.id == id then return c.tier end end end

-- rec -> awards {id, name, desc, who, class, unit, me, pose, score}; at most one per member
function AW.Compute(rec)
    local all = rec and rec.members or {}
    local ms, gone = {}, {}
    for _, m in ipairs(all) do if m.away then gone[#gone + 1] = m else ms[#ms + 1] = m end end -- away members never count in the ranking (never MVP)
    local kind = rec and rec.kind or "pve"
    local c = { n = #ms, tot = {}, max = {}, min = {}, rank = {} }
    local function afkAwards(out)
        for _, m in ipairs(gone) do
            local t, d = AW.AfkPick(m.away, rec.t0 or rec.when, m.name)
            out[#out + 1] = { id = "afk_" .. m.away, name = t, desc = d, who = m.name, class = m.class, unit = m.unit, guild = m.guild, pose = 0, score = 0, stat = m.secs and (math.floor(m.secs / 60) .. " min") or nil }
        end
        return out
    end
    if c.n == 0 then return afkAwards({}) end
    for _, f in ipairs({ "dmg", "heal", "taken", "deaths", "loot", "ups", "int", "disp" }) do
        local lo
        for _, m in ipairs(ms) do
            local v = m[f] or 0
            c.tot[f] = (c.tot[f] or 0) + v
            if v > (c.max[f] or 0) then c.max[f] = v end
            if not lo or v < lo then lo = v end
        end
        c.min[f] = lo or 0
    end
    local comp = {}
    for _, m in ipairs(ms) do comp[m] = sh(m, c, "dmg") + sh(m, c, "heal") * 0.8 + sh(m, c, "taken") * 0.4 - (m.deaths or 0) * 0.05 end
    local order = {}
    for i, m in ipairs(ms) do order[i] = m end
    table.sort(order, function(a, b) if comp[a] ~= comp[b] then return comp[a] > comp[b] end return (a.name or "") < (b.name or "") end)
    for i, m in ipairs(order) do c.rank[m] = i end
    local cand = {}
    for _, d in ipairs(DEFS) do
        if d[5] == kind then
            for _, m in ipairs(ms) do
                local ok, sc = pcall(d[7], m, c)
                if ok and type(sc) == "number" and sc > 0 then cand[#cand + 1] = { d = d, m = m, v = sc * d[6] } end
            end
        end
    end
    table.sort(cand, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.d[1] < b.d[1] end)
    local used, got, out = {}, {}, {}
    local function give(d, m, v)
        used[m] = true; got[d[1]] = true
        out[#out + 1] = { id = d[1], name = L[d[2]], desc = L[d[3]], who = m.name, class = m.class, role = m.role, unit = m.unit, me = m.me, guild = m.guild, pose = d[4], score = v, stat = AW.Stat(d[1], m) }
    end
    for _, x in ipairs(cand) do if not used[x.m] and not got[x.d[1]] then give(x.d, x.m, x.v) end end
    local k = 0
    for _, m in ipairs(order) do if not used[m] then k = k + 1; give(FILLER[(k - 1) % #FILLER + 1], m, 0) end end
    return afkAwards(out)
end

-- run banner text and the fastest gap between two boss kills (rec.kills = {seconds into the run, ...})
function AW.Banner(rec)
    local n = 0
    for _, m in ipairs(rec.members or {}) do n = n + (m.deaths or 0) end
    local t = {}
    for _, v in pairs(rec.kills or {}) do t[#t + 1] = v end
    table.sort(t)
    local fast
    for i = 2, #t do local d = t[i] - t[i - 1]; if not fast or d < fast then fast = d end end
    local cleared = (rec.dead or 0) > 0 and rec.dead == rec.total
    local b
    if n == 0 and cleared then b = L["FLAWLESS RUN: nobody died"]
    elseif n > 0 then b = string.format(L["%d deaths, all of them character building"], n)
    elseif cleared then b = L["Cleared"] end
    if cleared and (rec.secs or 0) > 0 and (rec.total or 0) > 0 and rec.secs / rec.total < 180 then b = (b and b .. " - " or "") .. L["speed run"] end
    return b, fast
end

-- "Top Dog: Bob, Lucky Hands: Ann" (shortened so a chat line fits)
function AW.Text(rec, room)
    local s = ""
    for _, a in ipairs(rec.awards or {}) do
        if a.score and a.score > 0 then
            local part = (s == "" and "" or ", ") .. a.name .. ": " .. (a.me and L["You"] or a.who or "?")
            if #s + #part > room then break end
            s = s .. part
        end
    end
    return s
end

-- the card shows a podium only when the top three awards are real (score > 0) and the best one is gold-tier
function AW.Ranked(list)
    local a, b, c = list[1], list[2], list[3]
    return a and b and c and (a.score or 0) > 0 and (b.score or 0) > 0 and (c.score or 0) > 0 and AW.Tier(a.id) == "gold" or false
end

-- members in display order. Ranked: silver MVP(gold) bronze in the middle, the others flank them; else the player in the middle
-- (1 -> {1}; 5 -> p2 p3 ME p4 p5). Awards arrive best first.
function AW.CenterOrder(list)
    if AW.Ranked(list) then
        local rest = {}
        for i = 4, #list do rest[#rest + 1] = list[i] end
        local out, mid = {}, math.floor(#rest / 2)
        for i = 1, mid do out[#out + 1] = rest[i] end
        out[#out + 1] = list[2]; out[#out + 1] = list[1]; out[#out + 1] = list[3]
        for i = mid + 1, #rest do out[#out + 1] = rest[i] end
        return out
    end
    local me, rest = nil, {}
    for _, m in ipairs(list) do if m.me and not me then me = m else rest[#rest + 1] = m end end
    if not me then return rest end
    local out, mid = {}, math.floor(#rest / 2)
    for i = 1, mid do out[#out + 1] = rest[i] end
    out[#out + 1] = me
    for i = mid + 1, #rest do out[#out + 1] = rest[i] end
    return out
end

-- podium_steps.tga (512x256) drawn 3w wide: its height and how far the gold / silver+bronze step tops and the floor sit above its bottom edge
function AW.Steps(w)
    local P = math.floor(w * 1.5)
    return { P = P, gold = math.floor(P * 176 / 256 + 0.5), side = math.floor(P * 149 / 256 + 0.5), floor = math.floor(P * 21 / 256) }
end

-- column width: 76 at normal scale (room for "Bronze Medal" on one line), narrower when the card is squeezed; x offset of each column's centre from the card centre
function AW.Layout(n, cardW)
    local w = math.max(34, math.min(76, math.floor((cardW - 16) / math.max(n, 1))))
    local xs = {}
    for i = 1, n do xs[i] = (i - (n + 1) / 2) * w end
    return xs, w
end

---------------------------------------------------------------- collect (called by the tracker when a run ends)
-- the client's damage meter (feature-detected: nil when it is missing, then only the tracker's own deaths/loot count).
-- sess = "Overall" (the run) or "Current" (the fight that just ended) -> { {name, class, v} } per field, as the meter lists them
local ATTR = { dmg = "DamageDone", heal = "HealingDone", taken = "DamageTaken", int = "Interrupts", disp = "Dispels" }
function AW.Meter(sess, fields)
    local C, E, T = _G.C_DamageMeter, _G.Enum and _G.Enum.DamageMeterType, _G.Enum and _G.Enum.DamageMeterSessionType
    local st = T and T[sess] or (sess == "Overall" and 1 or nil) -- 1: what the run card always passed for Overall without the enum
    if not (C and E and st and C.IsDamageMeterAvailable and C.GetCombatSessionFromType) then return nil end
    if not pc(C.IsDamageMeterAvailable) then return nil end
    local out = {}
    for _, field in ipairs(fields) do
        local l = {}
        local ok, s = pcall(C.GetCombatSessionFromType, st, E[ATTR[field]])
        for _, src in ipairs(ok and E[ATTR[field]] and type(s) == "table" and type(s.combatSources) == "table" and s.combatSources or {}) do
            local n = NS(src.name)
            if type(n) == "string" then l[#l + 1] = { name = n, class = NS(src.classFilename), v = tonumber(NS(src.totalAmount)) or 0 } end
            if #l >= 40 then break end
        end
        out[field] = l
    end
    return out
end
AW.CATS = { "dmg", "heal", "taken", "int", "disp" }
local function readMeter(by)
    for field, l in pairs(AW.Meter("Overall", AW.CATS) or {}) do
        for _, x in ipairs(l) do
            local m = by[x.name] or by[x.name:match("^[^-]+")]
            if m then m[field] = x.v end
        end
    end
end

-- in your guild: the client's own check, else the same guild name as yours
local function inGuild(unit)
    local v = pc(_G.UnitIsInMyGuild, unit)
    if v ~= nil then return v and true or false end
    local mine, theirs = pc(_G.GetGuildInfo, "player"), pc(_G.GetGuildInfo, unit)
    return type(mine) == "string" and mine == theirs
end

-- run (tracker state: deaths/loots per name, ups) -> members[], raid. Roster = you + party1-4, or raid1-40 in a raid (one pass, no models here).
function AW.Snapshot(r)
    local ms, by = {}, {}
    local function add(unit, me)
        if not pc(_G.UnitExists, unit) then return end
        local name = pc(_G.UnitName, unit)
        if type(name) ~= "string" or by[name] then return end
        local okc, _, class = pcall(_G.UnitClass, unit)
        class = okc and NS(class) or nil
        local rok, role = pcall(_G.UnitGroupRolesAssigned, unit)
        local m = { name = name, class = class, role = rok and type(role) == "string" and role ~= "NONE" and role or nil, unit = unit, me = me or nil, deaths = (r.deaths or {})[name] or 0, loot = (r.loots or {})[name] or 0, ups = 0,
            guild = (me and pc(_G.IsInGuild) or not me and inGuild(unit)) and true or nil }
        for _, u in ipairs(r.ups or {}) do if u.who == name or (me and u.who == L["You"]) then m.ups = m.ups + 1 end end
        ms[#ms + 1] = m; by[name] = m
    end
    add("player", true)
    local units, raid = AW.Units()
    for _, u in ipairs(units) do if u ~= "player" then add(u) end end
    if #ms > 0 and (r.deaths or {})[L["You"]] then ms[1].deaths = r.deaths[L["You"]] end
    pcall(readMeter, by)
    pcall(function() -- members who left / dropped / went AFK keep a column (no unit: looks cache or class icon)
        local t = pc(_G.time) or 0
        AW.Watch(r, t)
        for name, a in pairs(r.away or {}) do
            local kind, secs = awayKind(a, t)
            if kind then
                local m = by[name]
                if m then m.away, m.secs = kind, secs
                elseif #ms < 40 then ms[#ms + 1] = { name = name, class = a.class, away = kind, secs = secs, deaths = (r.deaths or {})[name] or 0 } end
            end
        end
    end)
    return ms, raid
end

-- a guild run: at least 3 guild members in a dungeon group, at least half of a raid (you count)
function AW.IsGuildRun(ms, raid)
    local n, g = 0, 0
    for _, m in ipairs(ms or {}) do n = n + 1; if m.guild then g = g + 1 end end
    if raid then return g >= 2 and g * 2 >= n end
    return g >= 3
end

-- members -> podium {field = top 3 {name, class, v, guild}} (fields with any value only), and your place {field = {rank, n}}
function AW.Podium(ms)
    local pod, me = {}, {}
    for _, f in ipairs(AW.CATS) do
        local l = {}
        for _, m in ipairs(ms or {}) do if not m.away and (tonumber(m[f]) or 0) > 0 then l[#l + 1] = m end end
        table.sort(l, function(a, b) if a[f] ~= b[f] then return a[f] > b[f] end return (a.name or "") < (b.name or "") end)
        for i, m in ipairs(l) do
            if i <= 3 then pod[f] = pod[f] or {}; pod[f][i] = { name = m.name, class = m.class, v = math.floor(m[f]), guild = m.guild } end
            if m.me then me[f] = { rank = i, n = #l } end
        end
    end
    return pod, me
end

-- "Your placement: #7 of 20 damage, #2 of 4 healing"; nil when you placed nowhere
function AW.PlaceText(me)
    local t = {}
    for _, f in ipairs(AW.CATS) do local p = me and me[f]; if p then t[#t + 1] = string.format("#%d of %d %s", p.rank, p.n, L[STATW[f]]) end end
    return #t > 0 and (L["Your placement"] .. ": " .. table.concat(t, ", ")) or nil
end

-- "1. Ann 1.2M  2. Bob 900K  3. Cy 40K"
function AW.TopText(l)
    local t = {}
    for i, x in ipairs(l or {}) do t[#t + 1] = string.format("%d. %s %s", i, x.name or "?", short(x.v)) end
    return table.concat(t, "  ")
end

-- the fight that just ended (boss kill) -> {boss, dmg = top 3, heal = top 3}; nil without a damage meter or numbers
function AW.BossPodium(boss)
    local mt = AW.Meter("Current", { "dmg", "heal" })
    if not mt then return nil end
    local p = { boss = boss }
    for _, f in ipairs({ "dmg", "heal" }) do
        table.sort(mt[f], function(a, b) return a.v > b.v end)
        for i = 1, math.min(3, #mt[f]) do if mt[f][i].v > 0 then p[f] = p[f] or {}; p[f][#p[f] + 1] = { name = mt[f][i].name, class = mt[f][i].class, v = math.floor(mt[f][i].v) } end end
    end
    return (p.dmg or p.heal) and p or nil
end

-- the run's numbers read again out of combat (the last boss usually dies in combat, when the meter's numbers are secret):
-- meter -> members, then podium, placement, awards and banner. false without a meter (the card keeps what it had)
function AW.Remeter(rec)
    if type(rec) ~= "table" or type(rec.members) ~= "table" or not AW.Meter("Overall", { "dmg" }) then return false end
    local by = {}
    for _, m in ipairs(rec.members) do if m.name then by[m.name] = m end end
    readMeter(by)
    rec.podium, rec.place = AW.Podium(rec.members)
    rec.awards = AW.Compute(rec)
    rec.banner = AW.Banner(rec)
    return true
end

-- extra card lines from other modules: fn(rec) -> text[, r, g, b] or nil (the loot-roll summary, rec.loot.text, is drawn by Tracker.CardLines)
local extra = {}
function AW.AddCardLine(fn) if type(fn) == "function" then extra[#extra + 1] = fn end end
function AW.CardExtra(rec)
    local out = {}
    for _, fn in ipairs(extra) do
        local ok, t, r, g, b = pcall(fn, rec)
        if ok and type(t) == "string" and t ~= "" then out[#out + 1] = { t, r or 0.9, g or 0.9, b or 0.9 } end
    end
    return out
end

---------------------------------------------------------------- award art (owner's icons; awards without art show none)
local ART = { untouchable = "untouchable", ghost = "untouchable", pvpghost = "untouchable", dodger = "untouchable",
    cleanser = "cleanser", dispelmachine = "cleanser", crew = "cleanser", pvpdisp = "cleanser",
    runnerup = "silver", pvpsilver = "silver",
    standing = "flawless", soloed = "flawless", pvpclean = "flawless", cleanhands = "flawless", oneslip = "flawless",
    second = "speed", comeback = "speed", phoenix = "speed",
    faller = "floor", twice = "floor", hattrick = "floor", serial = "floor", pvpdead = "floor", papercut = "floor", glassjaw = "floor",
    silencer = "interrupter", intwall = "interrupter", buzzkill = "interrupter", pvpint = "interrupter",
    afk_left = "afk_left", afk_dc = "afk_dc", afk_afk = "afk_afk",
    mender = "healer", medic = "healer", pvpmedic = "healer", pvpheal = "healer", tankhealer = "healer",
    mvp = "mvp", pvpmvp = "mvp", overach = "mvp", carry = "mvp", triple = "mvp",
    wall = "wall", tank2 = "wall", shield2 = "wall", pvpwall = "wall", rod = "wall", pincushion = "wall",
    goblin = "lootgoblin", hoarder = "lootgoblin", vendor = "lootgoblin",
    luck = "luck", magnet = "luck", jackpot = "luck", uphog = "luck", showoff = "luck",
    topdog = "topdog", heavy = "topdog", army = "topdog", pvpdps = "topdog", pvpheavy = "topdog", glass = "hotstart",
    spectator = "spectator", tourist = "spectator", pacifist = "spectator", pvpspare = "spectator", gentle = "spectator",
    participation = "fun", background = "fun", snacks = "fun", rookie = "fun",
    pvpbronze = "pvp", pvpdisp = "cleanser",
    afk_left = "afk_left", afk_dc = "afk_dc", afk_afk = "afk_afk" }
AW.ART = ART
function AW.Icon(id) local a = ART[id]; return a and ("Interface\\AddOns\\TorporSim\\Media\\award_" .. a .. ".tga") or nil end

---------------------------------------------------------------- card strip
local CLASS_FILE = "Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES"
local function inCombat() return _G.InCombatLockdown and _G.InCombatLockdown() end

-- a model fits only for a visible unit, out of combat; anything else (or any error) -> class icon
function AW.CanModel(m)
    if inCombat() then return false end
    if not m.unit or not pc(_G.UnitExists, m.unit) then return false end
    return m.me or pc(_G.UnitIsVisible, m.unit) and true or false
end

local function column(card, i)
    card.cols = card.cols or {}
    local c = card.cols[i]
    if c then return c end
    c = { }
    c.f = _G.CreateFrame("Frame", nil, card)
    c.icon = c.f:CreateTexture(nil, "ARTWORK")
    c.name = c.f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.award = c.f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    card.cols[i] = c
    return c
end

-- paint the row at `top` px under the card's top; returns the height used
function AW.Paint(card, rec, top)
    local list = rec and rec.awards or {}
    if ((rec and rec.raid) or #list > 10) and #list > 3 then list = { list[1], list[2], list[3] } end -- raids: models for the 3 winners only
    local ms = AW.CenterOrder(list)
    local width = (card.GetWidth and card:GetWidth()) or 300
    local xs, w = AW.Layout(#ms, width)
    for _, c in ipairs(card.cols or {}) do c.f:Hide(); if c.model then c.model:Hide(); pcall(c.model.ClearModel, c.model) end end
    if card.podium then card.podium:Hide() end
    if #ms == 0 or not _G.CreateFrame then return 0 end
    local H = math.floor(w * 1.5)
    local S, rank, mid = AW.Steps(w), {}, nil
    if AW.Ranked(list) then
        for i, a in ipairs(ms) do for r = 1, 3 do if a == list[r] then rank[i] = r end end end
        for i = 1, #ms do if rank[i] == 1 then mid = i end end
    end
    local textY = mid and (H + S.gold) or H -- name line: under the steps
    if mid then
        card.podium = card.podium or card:CreateTexture(nil, "ARTWORK")
        local p = card.podium
        p:SetTexture("Interface\\AddOns\\TorporSim\\Media\\podium_steps.tga"); p:SetSize(3 * w, S.P)
        p:ClearAllPoints(); p:SetPoint("TOP", card, "TOP", xs[mid], -(top + textY - S.P)); p:Show()
    end
    for i, a in ipairs(ms) do
        local c = column(card, i)
        local feet = H -- y of the feet under the row top: gold step top, silver/bronze lower, flankers on the floor
        if mid then feet = H + S.gold - (rank[i] == 1 and S.gold or rank[i] and S.side or S.floor) end
        c.feet = feet
        c.f:SetSize(w, textY + 30); c.f:ClearAllPoints(); c.f:SetPoint("TOP", card, "TOP", xs[i], -top); c.f:Show()
        local r, g, b = 0.85, 0.85, 0.85
        local col = a.class and _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[a.class]
        if col then r, g, b = col.r, col.g, col.b end
        c.name:SetText(((ns.Theme and ns.Theme.RoleTag) and ns.Theme.RoleTag(a.role, 12) or "") .. (a.who or "?")); c.name:SetTextColor(r, g, b); c.name:SetWidth(w); c.name:ClearAllPoints(); c.name:SetPoint("TOP", c.f, "TOP", 0, -textY)
        c.award:SetText(a.name); c.award:SetWidth(w); c.award:ClearAllPoints(); c.award:SetPoint("TOP", c.name, "BOTTOM", 0, -1)
        local art = AW.Icon(a.id)
        if art then
            if not c.aicon then c.aicon = c.f:CreateTexture(nil, "OVERLAY") end
            local s = math.max(20, math.min(36, math.floor(w * 0.35)))
            c.aicon:SetTexture(art); c.aicon:SetSize(s, s); c.aicon:ClearAllPoints(); c.aicon:SetPoint("BOTTOM", c.name, "TOP", 0, 2); c.aicon:Show()
        elseif c.aicon then c.aicon:Hide() end
        local ok = false
        if AW.CanModel(a) then
            ok = pcall(function()
                if not c.model then c.model = _G.CreateFrame("PlayerModel", nil, c.f) end
                local m = c.model
                m:SetAllPoints(c.f); m:SetSize(w, H); m:ClearAllPoints(); m:SetPoint("TOP", c.f, "TOP", 0, -(feet - H))
                m:ClearModel(); m:SetUnit(a.unit)
                pcall(m.SetPortraitZoom, m, 0); pcall(m.SetCamDistanceScale, m, 1.1)
                pcall(m.SetFacing, m, (mid and rank[i] == 1 or not mid and a.me) and 0 or (xs[i] < 0 and 0.4 or -0.4))
                if a.pose then m.pose = a.pose; pcall(m.SetScript, m, "OnModelLoaded", function(self) pcall(self.SetAnimation, self, self.pose) end) end
                m:Show()
            end)
            if not ok and c.model then pcall(c.model.Hide, c.model) end
        end
        c.icon:SetShown(not ok)
        if not ok then
            local sz = math.min(w, 40)
            c.icon:SetTexture(CLASS_FILE); c.icon:SetSize(sz, sz)
            c.icon:ClearAllPoints(); c.icon:SetPoint("TOP", c.f, "TOP", 0, -(mid and (feet - sz) or math.floor((H - 40) / 2)))
            local t = a.class and _G.CLASS_ICON_TCOORDS and _G.CLASS_ICON_TCOORDS[a.class]
            if t then c.icon:SetTexCoord(t[1], t[2], t[3], t[4]) else c.icon:SetTexCoord(0, 1, 0, 1) end
        end
        c.ok = ok
    end
    return textY + 30
end
