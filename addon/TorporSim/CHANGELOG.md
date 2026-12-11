# TorporSim changelog

## 4.19.0 (2026-12-11)
Update TorporSync to 0.3.0 together with this version. Anything that shares data with the guild is off until you say yes in the popup or in Settings. Saying no later stops it; for prices, farm loot, your trail, wanted items and your personal view it also deletes what you shared (run podiums and replays go with "Delete my data" on the site). Prices are kept per site login: with two WoW accounts on one computer, saying no deletes them only when the other account does not say yes.

**Market and auction house**
- Market pages: Sell (quick scan of bags and bank, what you'd earn, List / List Next), Stats (one item's long price history), Ledger (gold in and out, sales, buys, profit), Cheap upgrades, and a Browse view with category tiles.
- Price history kept forever: every scan for 14 days, a daily summary for 90 days, then one point a week, and one a month after a year (so your saved data stays small).
- Guild prices: if you share your scans, your guildmates' prices fill in where you haven't scanned, and the guild's price history comes back to you.
- Warnings before you sell below the vendor price.

**Crafting and gold**
- Crafts: My Crafts, All Recipes, Recipes to Learn, Shuffles and Disenchant, with realistic sell prices.
- Level Up for professions: the next skill point and the road to 300.
- Farm: the guild site's gold farms in game, with your own loot per mob, and guild-measured loot if you share yours.
- John's page: a to-do list, gold goals, and your bags and bank across characters.

**Guild orders**
- See the guild's open orders, say "I'll make it", and order from the guild straight from Crafts or the shopping list, with your price. Mark sent, mark done, cancel, and Cash on Delivery mail help.

**Gear and dungeons**
- Gear tab: paper doll planner, gear sets, item sets, reputation, characters and special quests.
- Dungeons and raids table with what you want from each.
- Loot rolls: John says Need, Greed, Disenchant or Pass, and tells you when a guildmate wants the item (if they share their wants).
- Raid podiums and fight replays of guild runs (only with "share my guild runs' podium").

**Other**
- Flight timer on flight paths.
- Map trail upload is opt-in ("Upload my trail" in Settings).
- Me page: your own bags, gold and plans on the guild site, visible only to you (opt-in).

**TorporSync 0.3.0**
- Uploads your map trail and its events (only with "Upload my trail"; unticking deletes them on the server), journey, runs and positions, and brings site updates (market, activity) into the game.
- Keeps 24 updates instead of 16.
- Carries guild orders both ways, your own shopping and sell lists, shared AH prices and ladders, farm loot, wanted items and run podiums (each only with its yes), and writes the guild price history for the addon.
- With an older TorporSim everything keeps working; the new parts stay quiet.
- A save file read while the game is still writing it no longer makes TorporSync upload your trail again.

## 4.18.0 (2026-12-08, guild download only)

**Your play**
- Records your own fight DPS; /tsim dps. The session panel compares it with the site's sim once you import a plan exported after a Simulate run (the plan now carries the sim DPS), and the guild site shows your real fights next to the sim result.
- Map replay: TorporSim records where you go (with deaths, boss kills, level-ups, your PvP kills and who killed you; a dungeon visit is one marker at its entrance), and the guild site replays it on the map. Uploading is opt-in: tick "Upload my trail" in Settings (off by default). Only you see it unless you share the positions; the events are never shared. Unticking deletes the uploaded trail from the server at TorporSync's next sync; trails uploaded by test builds are deleted too unless you tick the box. /tsim trail.
- Journey: your quests, levels and milestones in one history; imports your ForeverJournal history if you have it.
- Route pins: John can give you up to 30 numbered stops, drawn as a route with an arrow that moves on as you reach each one. /tsim route.

**Dungeons**
- Dungeon timer with par times, medals and splits; after a run a run card with MVP podium, records, trophies and fun awards.
- Loot browser (search, usable only, favourites, upgrade marker) and a "Before you go" check before a dungeon.

**Market, auction house and crafting**
- Price charts and trends, a market page, and an auction house dock: post, cancel scan, deals, shopping list and your ledger.
- Crafting: profit per craft, a craft queue and skill-up planning.

**Guild**
- Calls to arms, a group finder shared with the site, a guild activity feed and the level ladder.
- Guild positions on the world and dungeon maps (only if you allow sharing).
- /tsim bug shows the addon's recent errors, to paste when you report a problem.
- New art throughout: window, page icons, toasts, awards, markers and buttons.

## 4.17.0 (2026-12-07)
- John's answers show up in game sooner: with TorporSync 0.2.0 the addon checks for the answer more often (after 2, 4, 7, 11, 16, 23, 33, 50 and 75 seconds instead of 3, 12, 30 and 75). Update both, then restart WoW once. With an older TorporSync everything keeps working at the old pace.
- TorporSync 0.2.0 also fixes a loop that could use a whole CPU core while it ran.

## 4.16.2 (2026-12-07)
- Fixed for good: asking John could still hang the game's graphics now and then (DirectX 12). TorporSim no longer changes your screenshot settings at all; a question is sent with the same kind of screenshot as Print Screen.

## 4.16.1 (2026-12-07)
- Fixed: asking John could make the game's graphics hang or crash right after the question was sent (seen on DirectX 12). TorporSim no longer changes screenshot settings while sending a question; it sets them once when you log in and puts them back when you log out.
- Quest and item links work in `/john`: shift-click a quest or item into your question (for example `/john where should I go for [In Need of Relief]?`).

## 4.16.0 (2026-12-07)
- Ask John in the game: `/john <question>` (for example `/john where do Bloodscalp Ears drop?`). The answer comes back in the John window a few seconds later. Needs the free TorporSync program running and the Ask John page open on aggro.torpor.dk; see the guide on the site.
- Answers with places are marked for you: world map and minimap pins, the game's waypoint and an arrow with the distance. Click a coordinate in an answer to mark it (shift-click adds), or use Mark all / Clear marks.
- Guides from John (Start guide): next hour, dungeon pre-quests, attunements, with travel steps (boats, tram, flight masters) when the place is on another continent.
- New John window: bigger, resizable and movable, scrolls to each new answer, remembers your last questions (up arrow), text size option (`/john font small|normal|large`, `/john reset`).

## 4.15.0 (2026-12-07)
- One TorporSim window (`/tsim guild open`) with tabs: Dungeons & raids (bosses, loot, drop rates, quest-chain starts), Talents (our sims' best build first, then popular builds with point order), Levelling (next route steps for your level), Challenges (this week and month, with progress), Achievements (what's next for you) and Calendar (EU raid reset and guild events).
- Zone lore when you enter a new zone, quest-chain lines on quest tooltips, drop-rate lines on item tooltips (each can be turned off).
- The data comes in a separate addon, TorporSim_Guild, which guild members download from aggro.torpor.dk (log in and link a guild character). Without it these tabs stay empty and TorporSim works as before.
- Settings use the game's modern options panel; new font size setting and "reduce motion".

## 4.14.1 (2026-12-07)
- Shen'dralas is a contested zone (open to Alliance and Horde through the Valley of Bones), no longer listed as Horde: where-to-quest suggests it to Alliance players at levels 41-43.

## 4.14.0 (2026-12-07)
- Boss kills are now also kept as lifetime totals per dungeon/raid and boss (never trimmed), sent with the export as killTotals. The guild site's new Dungeon and Raid challenges (kill a named boss, every boss of a dungeon, bosses in The Barrow Deeps / Hyjal Summit / Onyxia's Lair) count from these, so sweats past 200 kills keep counting. The totals start from the kills already logged.

## 4.13.0 (2026-12-07)
- /tsim session: a small movable panel with this login's time, XP and XP/hour, time to level, rested %, quests, kills, gold, loot and deaths; personal records with a "New record!" line; /tsim session 30 sets a gentle play timer (nudge at 5 minutes left and at the end). The last session and a 60-session history go to the guild site.
- /tsim tips on|off: one-line hints for new players (default on below level 20): training, repair, full bags, hearthstone in a capital, full rested XP, zones too hard for you. At most one every 2 minutes, never in combat.
- /tsim help lists every command in groups (plain /tsim still opens the export, as before; /tsim export does the same). Unknown commands answer "Unknown command, type /tsim help".
- /tsim options: a settings panel (also under Interface Options when the client has it): session panel at login, tips on/off and beyond level 20, craft queue auto-show, calendar export, export reminder, and the default parent timer (15-120 min; /tsim session timer uses it). /tsim calendar on|off.
- After an update, three short "what's new" lines once; a gentle chat line at login when your last export is over 3 days old (once a day, never in combat).

## 4.12.0 (2026-12-07)
- The export carries the game's own calendar (holidays, battleground weekends, Darkmoon Faire, raid resets; never your personal or guild invites) so aggro.torpor.dk can show them.

## 4.11.0 (2026-12-07)
- The export also carries your in-game achievements and statistics (creatures killed, deaths, boss kills, quests completed...) when the client has them, so the guild achievements page counts them fresh.
- Craft queue: queue recipes on aggro.torpor.dk, import the string (/tsim queue), and a panel beside the trade skill window lists them with reagents and a Craft next button. Lines count down as you craft.

## 4.10.0 (2026-12-07)
- Attunements: WoW: Forever's own chains (City of Dalaran, Krol'dok Compound Key) with step guide and map pins; Molten Core, Blackwing Lair and Naxxramas are hidden (not on Forever). Better step texts for the UBRS seal and the Scholomance key.
- The export now carries your character progress (completed quests, quest log objectives, reputations, XP, hearthstone, gold, weapon skills) for aggro.torpor.dk.
- The export also carries the spells you know (highest rank of each).
- The export also carries what the trainer offers, from your last trainer visit.
- The export also carries your raid and dungeon lockouts, with the time each one resets.
- The addon now records boss kills and exports them (last 30 days).
- The addon now records green-or-better loot, with the boss it came from, and exports it (last 30 days).
- The addon now records how much XP you earn and how long you play in each zone, and exports it (last 30 days).
- The export also carries your resistances (fire, nature, frost, shadow, arcane).
- The export also carries every item in your bags and bank, with counts. Only you can see this part on the site.
- The recorded kills, loot and XP logs are trimmed to the last 30 days when you log in or out, so they stay small even if you never export.

## 4.9.0 (2026-12-07)
- New "Where next" page (first in the list), like "Where should I go next?" on aggro.torpor.dk: the dungeons that bring
  your plan the most, the best questing zones for your level right now (level range, the quest hub to start from, why;
  updates when you level up), and the BoEs and world drops still on your list.
- New look that matches aggro.torpor.dk: a dark window with gold Cinzel headings and crimson for what is active. The cramped
  row of tabs at the bottom is now a list of pages on the left, each with a live count (upgrades, items still to get, BiS
  progress, characters, attunements done, open orders). "Pages" in the title bar still lets you hide and reorder them. The
  window is larger by default and everything stretches when you resize it.
- No more boxes instead of arrows and dashes: every text uses characters the game font can draw.
- The header no longer says "imported ?" and the footer no longer says "Data from ?" when the plan has no date.
- Items from quests, vendors, crafting, reputation and world drops show where they come from ("Quest: Thicker Than Water
  (lvl 54)", "Vendor: ...", "Crafted: Leatherworking", "World drop (BoE)", "PvP: Warsong Gulch (Silverwing Sentinels)")
  instead of "zone 0 - npc 0". Horde-only vendors are left out.
- Drop list redesigned in three parts: dungeons and raids (with progress bars), quests and other sources, and BoEs and world
  drops (BoEs first, with the price from your last auction house scan). Clean rows with icon, name in quality colour, slot,
  gain and a tick when you own it; the rank is in the tooltip.
- Two-handed weapons: a two-hander's upgrade is measured against your main hand and off hand together, and an off-hand no
  longer claims to be an upgrade while you wield a two-hander. Two-handers get a small "2H" tag.
- Talents: your three talent trees are drawn with icons and points. With a recommended build (from the plan, or pasted) the
  talents you still need are marked and a line tells you the next talent to take. The raw talent strings moved to "Advanced".
- Characters: explains what it is for, has column headers, class colours, a Forget button and an "Export now" button. No
  stray "-" after names when the realm is unknown.
- Attunements: step texts no longer run into the coordinates. "Way" uses the game's own map pin and arrow (TomTom only if the
  pin is not available); picking several steps queues them, and the pin moves on as you reach each one.
- Gear Planner: longer item names, "Now" and "Upgrade" columns with an arrow between them.
- Orders: the intro text no longer hides under the "Paste orders" button.
- Import/Export: options grouped under small headings; the active tooltip choice is highlighted.

## 4.8.0 (2026-12-06)
- Pay COD for guild orders (`Orders.lua`): `/tsim order` pastes one or more `TSIM-ORDER1` strings from aggro.torpor.dk → Orders
  (kept per character, `TorporSimCharDB.orders`); a new Orders tab lists each order's lines, what is left, what was paid and who
  claimed what. At the mailbox a list beside the mail window checks every COD mail: sender has a claim on every attached item
  (name, name-realm or the first name of "First Surname", any case), every item is on the order and not more than is left, and
  COD ≤ count × the line's max per item (free lines: free only). Such mails get "Pay COD x g": one click opens the mail and the
  game's own COD popup, which you confirm (never confirmed by the addon, nothing in combat). Others show why ("over cap",
  "not in order", "more than ordered"). A payment counts on its line once the mail's COD is gone (not when bags were full).

## 4.7.0 (2026-12-06)
- OneForAll plugin (`Plugin.lua`, only when OneForAll 6.10+ is loaded; `## OptionalDeps: OneForAll`): a "Torpor Sim" page in
  OneForAll's "3rd party plugins" tab with your last export, buttons for `/tsim`, `/tsim all`, `/tsim guild`, `/tsim war`,
  `/tsim ah` (auction house open) and the TorporSim window, and a pointer to aggro.torpor.dk/guild → Import. A "Torpor Sim
  settings" page (minimap button, window scale, character sheet, bags, quest reward, export reminder, tooltip) writes the same
  `TorporSimDB` options as the Import/Export tab. An info bar element (tooltip: last export; click: the page). `/tsim ofa` opens
  the page. Uses OneForAll's public `OneForAll_API` (version 1) only, every call guarded; no OneForAll data is read or copied.
- Attunement guide and waypoints: click an attunement in the Attunements tab for its next three steps (what to do, zone and
  coordinates; "(approx.)" where the spot is a best guess). Click a step for a waypoint, Shift-click to pick several, "Way all"
  for the picked (or all shown) steps. The client's own waypoint (super-tracked; one, so the first step; not in combat) and,
  with TomTom loaded (`## OptionalDeps: TomTom`), a TomTom waypoint per step. `/tsim way` lists your attunements, `/tsim way ony`
  (mc, ubrs, bwl, scholo, strat, dm, naxx) sets the next step's waypoint. Alliance steps; texts and coordinates written by us.
  `/tsim probe` shows the waypoint APIs and any map id the client does not know.

## 4.6.0 (2026-12-06)
- `/tsim war`: the guild's world PvP lists from the Warlords Forever addon (bounties and claims, Kill On Sight, blacklist,
  members' kill counts, title ladder, war effort) as a `TSIM-WAR1` string for aggro.torpor.dk's PvP tab (officers import it).
  Reads `WarlordsForeverDB` only (under pcall, entries copied, nothing written back); says so when Warlords Forever is not loaded.
  A big book is split into parts under 256 KB: `/tsim war 2` shows part 2.
- `/tsim all` (alias `/tsim officer`): everything for aggro.torpor.dk in one `TSIM-ALL1` string instead of `/tsim`, `/tsim guild`,
  `/tsim war`, `/tsim ah` one by one: every character of the account (alts from their last logout: log in once on each), the last
  `/tsim raid`, a fresh guild roster, the whole Warlords Forever book, every saved AH scan with its 14-day history, and dungeon
  tracker runs (kills, loot feed). The copy box says what is inside; guild and Warlords parts count only from officers. Split
  into parts under 256 KB: `/tsim all 2` shows part 2.

## 4.5.0 (2026-12-06)
- Attunements tab (`/tsim attune`): Onyxia (Drakefire Amulet), Molten Core, UBRS (Seal of Ascension), Blackwing Lair, Scholomance
  (Skeleton Key), Stratholme (Key to the City), Dire Maul (Crescent Key) and Naxxramas, each with your step and the next quest.
  Read from completed quests (`C_QuestLog.IsQuestFlaggedCompleted`) and key items (bags, bank, keyring). Quest ids from
  OneForAll's QuestieDB Forever data (GPL-3). `TSIM-CHAR1` gains `attune: { <chain>: { done, step, of, next? } }` for the guild
  site's Raids page. `/tsim probe` shows the quest API, the attune export and quest ids the client has no title for.

## 4.4.0 (2026-12-06)
- Quest reward picker: when a quest offers a choice (quest giver and quest log), the best one gets a green border and a
  tooltip line. A plan item or gear upgrade (plan Pawn weights, class and armor rules) shows "TorporSim: best for you (+x%)";
  when none is an upgrade, the highest vendor price shows "TorporSim: best vendor value". The addon never selects a reward.
  Setting: "Mark best quest reward".
- Re-export nudge: one quiet chat line per session (never in combat) when your last `TSIM-CHAR1` export is over 7 days old,
  or you dinged or changed gear since: "Your TorporSim export is old — /tsim to refresh the guild site". The export saves
  its time, level and gear per character. Setting: "Old export reminder".
- End-of-run card in the dungeon tracker: when the last boss dies or you leave the instance alive, a card shows the clear
  time, bosses killed, the drops that were upgrades for you and who got them, and what on your list is still missing there.
  "Recap to chat" puts a one-line recap in the chat box; you press Enter. The last 10 cards are kept per character:
  `/tsim run` shows the newest, `/tsim run 2` the one before.

## 4.3.0 (2026-12-06)
- `/tsim guild`: the guild roster for aggro.torpor.dk as `TSIM-GUILD1` (same base64 + CRC envelope). Asks the server for a fresh
  roster, shows offline members for the read and puts the "show offline" setting back. Per member: first name, surname, rank index,
  class, level, `online` or an approximate `lastOnline`; plus the guild (name, region, realm type, realm name, faction) and the rank
  names. More than 1000 members are split into parts: `/tsim guild 2` shows part 2. Officers paste it in aggro.torpor.dk Import.
- Neutral auction house: a scan in Booty Bay, Gadgetzan, Everlook or Steamwheedle Port is kept as the `Neutral` AH, apart from your
  faction's (last scan and 14-day history per realm and faction). TSIM-AH1 `faction` is now `alliance`, `horde` or `neutral`.
  `/tsim ah` shows the most recent scan; the 15-minute full-scan cooldown counts across auction houses.

## 4.2.0 (2026-12-06)
- `/tsim ah`: full auction house scan (one getAll request: `C_AuctionHouse.ReplicateItems`, else `QueryAuctionItems` with
  getAll; one every 15 minutes). Read 500 rows per frame, never in combat. Per item: min and median unit buyout (median weighted
  by quantity) and total quantity, saved per realm and faction with a 14-day min/median history (one point per day).
  Also a "TorporSim scan" button on the auction house window.
- TSIM-AH1 export for aggro.torpor.dk (`POST /api/ah/scan`). Large scans are split into parts under the server's 256 KB cap:
  `/tsim ah 2` shows part 2.
- Professions: name, skill and known recipes (spell id, item id) are read when the trade skill or craft window opens and
  exported in TSIM-CHAR1 as `professions`.
- Forever names and realms: TSIM-CHAR1, TSIM-RAID1 and TSIM-AH1 send `name` (first name), `surname` (the part after the first
  space of the character name), `realm` as the realm type (`pve`, `pvp`, `rp-pve`, `rp-pvp`, `hardcore`, read from the realm name;
  the realm name itself when it names no type), `realmName` (raw) and `region` (`eu`, `us`, ...).
- `/tsim probe` also lists the auction house and trade skill APIs and what the name, realm, region and guild roster APIs return.

## 4.1.1
- No errors from secret combat values (UnitPower and others are secret in combat on Forever).

## 4.1.0
- Exact required levels for quest-reward items and encounter order for instances.

## 4.0.0
- Hide/reorder tabs per character, Gear Planner, BiS progress, dungeon tracker, characters tab.
