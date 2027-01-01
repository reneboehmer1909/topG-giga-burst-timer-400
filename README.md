# topG-giga-burst-timer-400

An Elder Scrolls Online addon for PvP groups: keep your buffs up, and make all burst damage land in the same moment.

- **Buff warnings:** a big icon with the key to press before a buff runs out.
- **Burst timing:** your skill buttons flash yellow (get ready) and green (press now).
- **Leader beacon:** a red arrow above the burst leader, visible through walls.
- **Group burst:** the leader calls it, and everyone's own skills are timed to land together.
- **Crew plans:** the leader plans every member's setup in the settings and shares it with one button.
- **Group ultimates:** a small list with everyone's ultimate and how full it is.
- **Combo bars:** a bar for every burst combo that is running. Bars of the same length land together, and a late member is marked with the difference.

Works with any class and any skills. The default setup is a Dragonknight combo.

[Watch the showcase video](docs/showcase.mp4) (concept animation, not game footage) | [One-page guide (PDF)](docs/guide.pdf)

## Install

1. Download the zip from the [latest release](../../releases/latest).
2. Unzip it into `Documents\Elder Scrolls Online\live\AddOns`.
3. Install [LibAddonMenu-2.0](https://www.esoui.com/downloads/info7-LibAddonMenu.html), LibGroupBroadcast and LibDebugLogger. The group features need the last two.
4. Restart ESO and type `/topg` to open the settings.

## Commands

| Command | What it does |
| --- | --- |
| `/topg` | Open the settings |
| `/topg status` | Check your setup and group sync |
| `/topg test` | Preview everything |
| `/topg move` | Drag the windows, then click Done |
| `/topg reset` | Clear measured hit times |
| `/topg lead` | Become the burst leader |
| `/topg crown` | Give the lead back to the group leader |
| `/topg call` | Call a group burst with a countdown |
| `/topg grouptest` | See a group burst on your own |
| `/topg crew load` / `share` | Leader: load skills / send the plans |
| `/topg crew off` | Go back to your own setup |

## Status

Buff warnings and burst timing have run in the live game. Group sync, crew plans, the group lists and the settings menu are tested in simulation only. The leader hand-over needs 2.4.0 on every member and the group lists need 2.5.0; older versions still receive burst calls. Bug reports are welcome.

The LibGroupBroadcast protocol IDs 497, 498 and 499 are not reserved yet, so another addon could in theory use the same ones.

## Disclaimer

This Add-on is not created by, affiliated with or sponsored by ZeniMax Media Inc. or its affiliates. The Elder Scrolls® and related logos are registered trademarks or trademarks of ZeniMax Media Inc. in the United States and/or other countries. All rights reserved.
