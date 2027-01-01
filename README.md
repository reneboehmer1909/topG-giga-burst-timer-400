# topG-giga-burst-timer-400

An Elder Scrolls Online addon for PvP groups: keep your buffs up, and make all burst damage land in the same moment.

- **Buff warnings:** a big icon with the key to press before a buff runs out.
- **Burst timing:** your skill buttons flash yellow (get ready) and green (press now).
- **Leader beacon:** a red arrow above the burst leader, visible through walls.
- **Group burst:** the leader calls it with the call key, everyone sees ATTENTION - GROUP BURST, and everyone's own skills are timed to land together. The call waits for the longest combo in the group.
- **Combo planner:** one window for skills and timings. It shows your two skill bars as they are in the game, with a skill tree to pick from; a click puts a skill on your real bar. For each skill you choose whether it is part of the burst combo, gets a buff warning, or both. The press order is a row you can drag; until you do, the addon picks the best order. Every character gets its own setup.
- **Crew plans:** in the same window the leader plans every member's bars and timings, also ahead of time for players who are not in the group, and shares them with one button. A member types `/topg bars` to set up the planned bars: owned skills are slotted at once, and for the rest the game's free respec opens.
- **Group builds:** everyone's SuperStar build in SuperStar's own window (needs the addon SuperStar).
- **Group ultimates:** a small list with everyone's ultimate and how full it is.
- **Combo bars:** a bar for every burst combo that is running. Bars of the same length land together, and a late member is marked with the difference. A called burst always runs to its end, also when the leader presses nothing.
- **Group crowd control:** for the leader, a list of who is stunned, feared or otherwise out of control and who is immune, each with a bar that runs down.
- **Group immovable potions:** for the leader, every member's potion of immovability: time left and how much of the fight it was up.
- **Rush of Agony:** a big BLOCK when an enemy's set pulls you or someone next to you, and a list that shows when each enemy's set can pull again (8 seconds).
- **Colors:** the three colors of everything on screen can be chosen.

Works with any class and any skills. The default setup is a Dragonknight combo.

[Watch the showcase video](docs/showcase.mp4) (concept animation, not game footage) | [One-page guide (PDF)](docs/guide.pdf)

## Install

1. From the [latest release](../../releases/latest), download `topG-giga-burst-timer-400-with-libraries.zip`. It holds the addon and the three libraries LibAddonMenu-2.0, LibGroupBroadcast and LibDebugLogger. (`topG-giga-burst-timer-400.zip` is the addon alone.)
2. Unzip it into `Documents\Elder Scrolls Online\live\AddOns`.
3. Install [SuperStar](https://www.esoui.com/downloads/info3648-SuperStar-SeasonalUpdate.html), best with Minion, which adds SuperStar's own libraries. SuperStar is not in the zip because its licence does not allow passing it on.
4. Restart ESO. Type `/topg plan` to set up your skills and `/topg` for the settings.

The addon needs all four: LibAddonMenu-2.0, LibGroupBroadcast, LibDebugLogger and SuperStar. If one is missing, the game does not load the addon and names the missing one under Add-Ons.

## Commands

| Command | What it does |
| --- | --- |
| `/topg` | Open the settings |
| `/topg plan` | Open the combo planner: your skills and timings, and the crew's |
| `/topg builds` | Show everyone's SuperStar build |
| `/topg status` | Check your setup and group sync |
| `/topg test` | Preview everything |
| `/topg move` | Drag the windows, then click Done |
| `/topg reset` | Clear measured hit times |
| `/topg lead` | Become the burst leader |
| `/topg crown` | Give the lead back to the group leader |
| `/topg call` | Call a group burst (same as the call key) |
| `/topg grouptest` | See a group burst on your own |
| `/topg crew load` / `share` | Leader: load skills / send the plans |
| `/topg crew add @name` | Leader: start a plan for a player who is not in the group |
| `/topg crew off` | Go back to your own setup |
| `/topg bars` | Member: set up the skill bars your leader planned |

## Status

Buff warnings and burst timing have run in the live game. The combo planner and the group features are tested in simulation, with three simulated clients and the real LibGroupBroadcast, and every game function is checked against the official API list. Bug reports are welcome.

Everything added since 2.7.0 (planned bars, the skill tree for your own character, the potion list, crowd control, Rush of Agony, colors) is tested in simulation only and has not run in the live game yet. The Rush of Agony detection works the way the addon Block Pooky does it.

Versions can be mixed in one group: burst calls work with 2.2.0 and newer. The leader hand-over needs 2.4.0, the group lists 2.5.0, group builds and bar positions in crew plans 2.6.0, planned bars 2.7.0, crowd control and the Rush of Agony warning from the group 2.10.0. The potion list reads the group directly and needs nothing from the members.

The LibGroupBroadcast protocol IDs 497 to 502 are not reserved yet, so another addon could in theory use the same ones.

## Disclaimer

This Add-on is not created by, affiliated with or sponsored by ZeniMax Media Inc. or its affiliates. The Elder Scrolls® and related logos are registered trademarks or trademarks of ZeniMax Media Inc. in the United States and/or other countries. All rights reserved.
