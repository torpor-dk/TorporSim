# TorporSim

A World of Warcraft **Forever** addon (Interface 16001) that works with the simulator at **https://wowsim.torpor.dk**.

## Features
- **Export your character** to the sim: `/tsim` gives a `TSIM-CHAR1:` string with gear, enchants, random suffixes, talents, level, stats, bags and bank. Paste it on wowsim.torpor.dk under Import → Addon.
- **Import the sim's plan**: after a sim, press "Export to addon" on the site, then `/tsim import` and paste the `TSIM-PLAN1:` string (stat weights, gear plan, wanted list).
- **Gear Planner**: best upgrade per slot with % gain for your spec, and where it drops (boss, quest, vendor, crafted, your bags or bank).
- **Upgrades at every level**, not just level 60, including "Upgrade at level N" for the next levels.
- **BiS list** with progress, **dungeon tracker** (bosses, upgrade drops, kill times, loot feed), **gear value tooltips**, **characters overview**, **talents vs recommended**.
- **Raid export**: `/tsim raid` inspects your group and makes one `TSIM-RAID1:` string for the site.

## Install
Download `TorporSim.zip` from the latest [release](../../releases) and extract the `TorporSim` folder into `World of Warcraft/_forever_/Interface/AddOns/`. Then `/reload`.

## Commands
`/tsim` export · `/tsim import` · `/tsim raid` · `/tsim upgrades` · `/tsim tracker` · `/tsim help`

## Development
Tests run outside the game with a WoW API mock: `cd addon && luajit tests/run.lua` (or `lua5.1 tests/run.lua`).
The string formats are documented in [docs/addon-strings.md](docs/addon-strings.md).

## License
GPL-3.0-or-later, see [LICENSE](LICENSE). Third-party notices (wowsims, MythicSim) are in [addon/TorporSim/NOTICE](addon/TorporSim/NOTICE). UX inspired by OneForAll by Smoergi.
