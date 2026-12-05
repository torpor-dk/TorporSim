# TorporSim addon v4: gear side

Status: 2026-12-05. Builds on `docs/addon-ui-v2.md` (window, Sim plan / Drop list tabs, overlay) and `docs/addon-strings.md`
(strings, Data.lua). Licence: GPL-3.0-or-later (`addon/TorporSim/LICENSE`, `NOTICE`).

UX inspired by OneForAll by Smoergi. OneForAll is GPL-3.0-or-later; TorporSim took ideas only, no code, data, art or text.
Patterns taken (each written our own way):

| OneForAll pattern | TorporSim |
|---|---|
| Tabs shown/hidden and reordered per character, settings tab fixed at the end | `UI.SetTabVisible`, `UI.MoveTab`, `UI.ResetTabs`; "Tabs" button; `TorporSimCharDB.tabs/tabOrder`; Import/Export always shown, last |
| Window opens on the character's last tab | `TorporSimCharDB.lastTab` (a hidden one falls back to the first shown tab) |
| Tabs built the first time they open; a failed build is retried | `select()` in UI.lua (pcall, `built`) |
| Window scale saved account-wide | `/tsim scale 0.6..1.4`, Ctrl + mouse wheel; `TorporSimDB.ui.scale`; size from the corner grip `ui.size` |
| Pages locked in combat | the window, a tab not built yet and the tracker are made after `PLAYER_REGEN_ENABLED` |
| Gear value = item stats x spec weights, % of the whole worn gear | `Level.GearPct`, tooltip "Gear value +x% (spec)" |
| Small run tracker: bosses, next boss highlighted, killed ones grey with kill time, clock from the run start | `Tracker.lua` |
| Lean events: outside instances only zone events, inside a few boss/loot events, a 1 s clock only while shown | `Tracker.lua` |
| Characters overview kept when each character logs in; one debounced save | `Chars.lua` (3 s debounce, `PLAYER_LOGOUT`) |

## Tabs (default order)

1. **Gear Planner** (`level`, `/tsim upgrades`): per slot the worn item vs the best upgrade you can wear now, gain as
   `+score (+x% gear value)` with the plan's Pawn weights or the spec's default weights, source (`Zone – Boss`, `Quest:`,
   `Vendor:`, `Crafted:`, "In your bags", "In your bank"), level-aware (Level.lua), a star on items of the plan's BiS set,
   a bag icon on items you own, `Set: Name (n owned)` on set pieces. Click a slot: its top 5. "Soon" section: the next 5 levels.
2. **BiS** (`/tsim bis`): every imported spec's `set` ("Sim BiS") and the plan's named `bis` lists (phases, pre-BiS). The
   button cycles spec/list; check marks for owned items (worn or in bags/bank); "Progress x/16".
3. **Sim plan** (`gear`): the plan's per-slot top lists (v2 "Gear" tab).
4. **Drop list** (`liste`).
5. **Characters** (`/tsim chars`): every character that ran the addon: level, class, spec, average item level, last export.
   Right-click forgets a character (not the one logged in).
6. **Talents** (`/tsim talents`): your points per tree and spec vs the recommended build (the plan's `talents`, or a string
   you paste), the talents that differ (names from `GetTalentInfo` when the client has them), your string to copy.
7. **Import/Export** (always shown).

## Dungeon / raid tracker

Entering a party/raid instance (`GetInstanceInfo`: map id via `Panels.MapIds`, else the instance name, so the Forever
dungeons match) opens a small movable window (`/tsim tracker` toggles, right-click closes it for this run):

- header: instance, run clock (stops when the last boss dies), bosses killed `n/m`;
- loot feed first (the last 5 real loot lines: `LOOT_ITEM*` strings only, roll lines ignored; upgrades for you in green);
- one row per boss (`ns.Instances` plus the plan's drops of that zone); the next unkilled boss marked `>`; only under it up to
  3 drops that are upgrades for you (`+x%` gear value) or on the plan's wanted list (`#rank`), owned items left out; later
  bosses show a count ("3 upgrades"); never more than 22 lines;
- killed bosses grey with their kill time (`ENCOUNTER_END` success, `BOSS_KILL`, or the client's "dies" / "You have slain" /
  "is slain by" chat lines);
- outside an instance the window says "No active run" and the last run's summary.

The run lives in `TorporSimCharDB.run` (survives /reload; re-entering the same instance within an hour resumes it).

## Tooltip lines

Plan item: `TorporSim: #N for <slot>, +EP` + source. Other items: `TorporSim: Upgrade +x (+y%) for <slot>` + source.
Then, for any item: `TorporSim: BiS for <spec> (<list>)` and `TorporSim: Gear value +x.x% (<spec>)`. The Tooltip option
(On / Only upgrades / Off) applies to all of them.

## SavedVariables

- `TorporSimDB` (account): `ui` (+ `scale`, `size`, `lvExpanded`, `trackerPos`), `plan`, `plans[spec]`, `bank`, `chars`.
- `TorporSimCharDB` (per character): `tabs`, `tabOrder`, `lastTab`, `run`, `talentRec`.

## Tests

`luajit addon/tests/run.lua` and `lua5.1 addon/tests/run.lua`; v4 cases in `addon/tests/v4_test.lua` (tab hide/reorder
persistence, tracker boss list and kills, gear value / BiS tooltip lines, BiS progress, talents, characters, combat defer,
review round 3 fixes).
