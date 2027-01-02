# topG-giga-burst-timer-400

An Elder Scrolls Online addon for PvP groups: keep your buffs up, and make all burst damage land in the same moment.

**Your own play**
- **Buff warnings:** a big icon with the key to press before a buff runs out.
- **Burst timing:** your skill buttons flash yellow (get ready) and green (press now).
- **Combo planner:** one window for skills and timings. It shows your two skill bars as they are in the game, with a skill tree and a search box to pick from; a click puts a skill on your real bar. For each skill you choose whether it is part of the burst combo, gets a buff warning, or both. The press order is a row you can drag; until you do, the addon picks the best order. Every character gets its own setup.
- **Area frames:** a green frame on the ground around the area of the skills you choose. A rectangle is drawn in front of you and a circle around you, exactly as large as the game says; for a skill you aim with the crosshair the circle is an estimate of where it lands. A frame stays as long as the skill lasts (the addon follows your own running effect of it) or for a fixed time, and one switch gives every area skill a frame. Only your own skills can get one: the game does not tell an addon where the areas of other players are.

**Your group**
- **Group burst:** the leader calls it with the call key, everyone sees ATTENTION - GROUP BURST, and everyone's own skills are timed to land together. The call waits for the longest combo in the group and always runs to its end, also when the leader presses nothing.
- **Two bursts:** every setup has a second burst line-up, for example a short and a long burst. In the planner the buttons "Burst 1" and "Burst 2" switch between them; burst 2 can start as a copy of burst 1 and then gets its own skills, order and times, for the leader and for every crew member. Burst 2 has its own call key. Whoever has no second line-up runs burst 1. The leader chooses the big text and its color that the group gets for each of the two, and each burst has its own time to get ready after the call.
- **Aim beam:** a tall beam stands on the ground where the burst leader looks, and the whole group sees it there: it shows where the burst goes. The leader sets when it shows during a called burst, whether it follows their view, its width, height and color. It can also appear when the leader's Dark Convergence set triggers, and a key switches it at any time (tap: on or off; hold: aim, let go: put it down). At its foot lies a ring whose radius the leader sets (or switches off): a member who stands inside it sees the beam and the ring in green, so they know they are in the target. The place is exact on flat ground and an estimate on a slope; the ring lies at the height of whoever stands nearest to it, because the game does not tell an addon how high the ground is. What puts the beam up is the leader's choice: burst 1, burst 2, skills picked from the bars, the sets Dark Convergence and Rush of Agony, and the key; for each of them it stands where the leader looks, on the leader (moving along), or exactly in the middle of the area of the leader's skill. Its look is the leader's too: seen through hills and walls or cut off by the ground exactly at the floor, opacity, pulse and a bright middle.
- **Stack ring:** the burst leader switches on a ring on the ground around themselves that the whole group sees: it shows how close everyone has to stay. For each player it is green inside and gold outside; the leader sets the radius and can choose both colors for everyone.
- **Leader beam:** a tall beam on the burst leader's position, built like the one of RdK Group Tool, and a small arrow above their head that shows through walls. It shows wherever the group has a burst leader, through hills and walls unless you switch that off, and `/topg test` puts it over your own head for a moment. The arrow can be switched off, and the size of beam and arrow can be set.
- **Crew plans:** in the planner the leader plans every member's bars and timings, also ahead of time for players who are not in the group, and shares them with one button. A member types `/topg bars` to set up the planned bars: owned skills are slotted at once, and for the rest the game's free respec opens.
- **Group presets:** the burst leader sets up the addon for the members, so nobody has to configure it themselves. A page of its own (`/topg presets`) holds presets of all the addon's settings: make one from scratch or from your own settings, copy it, and choose one for the whole group or a different one per player, also for a player who has not joined yet. One button sends them, a member who joins later gets theirs by itself, and the page shows who has applied it. A member's own settings are kept and come back with `/topg mine`; the switch "The leader may set up my addon" turns it off. A preset holds the settings, not the skills and timings: those are the crew plans.
- **Group frames:** a slim row for each member that takes the place of the game's own group frames: the name and the health as a red bar that flashes below 30%, and under it two fine lines for stamina and magicka. The size can be set, and the game's own frames can be kept. With the slim frames switched off the addon does not touch the game's group frames at all, so the group frames of another addon work as usual.
- **Group ultimates:** a small list with everyone's ultimate and how full it is.
- **Combo bars:** a bar for every burst combo that is running. Bars of the same length land together, and a late member is marked with the difference.
- **Group crowd control:** who is stunned, feared or otherwise out of control and who is immune, each with a bar that runs down. Immunity from a potion of immovability counts: a brewed one puts no visible buff on its drinker, so each member's own addon notices it and tells the group.
- **Group potions:** one row for each member with a green flask, the name and the seconds until their next potion. Right after a potion the flask is empty and fills up again; full with "ready" means the next potion can be drunk. Each member's own addon tells when they drink.
- **Synergy cooldowns:** a player can take the same synergy only once every 20 seconds. One row for you and for each member with the icons of the synergies that are on cooldown and the seconds left. The icon is the one of the skill that gives the synergy (the talons, the orb, the nova ...), and once you have taken a synergy it is the icon the game itself showed for it. Each member's own addon tells which synergy they took.
- **Skill bars:** a bar for every skill that hits some seconds after it is pressed (Incinerate, Soul of Flame and every other delayed skill of a player's burst combo), for you and each member. It appears with the press and runs out at the moment of the hit, without any burst call or running combo, so everyone can place their own skills in between. Bars of the same length hit together. A switch for the list and one each for Incinerate, Soul of Flame and the other skills. RdK Group Tool has such a list for Detonation, Shalk and Soul of Flame; here each player's own addon tells the press and the time left.
- **Group builds:** everyone's SuperStar build in SuperStar's own window (needs the addon SuperStar).

**The enemies**
- **Block warning:** a big BLOCK when an enemy pulls you or someone next to you (Rush of Agony, Dark Convergence, chains, Silver Leash and more) or charges you. A member who is pulled tells the group.
- **Negate warning:** IN NEGATE for as long as you stand in a Negate, OUT OF NEGATE when you have left it.
- **Pull sets:** a list that shows when each enemy's Rush of Agony (8 seconds) or Dark Convergence (25 seconds) can pull again.
- **Markers:** one of the game's target markers over an enemy who wears a pull set, set the first time your crosshair touches them.
- **Kill target:** an enemy Sorcerer who goes through you with Streak is named, told to the group and marked the first time a crosshair touches them.
- **Stun list:** the enemies your group has stunned, feared or knocked down, each with the time until they can be stunned again, and on top how many of them can be stunned right now. An estimate from your own group's crowd control: the game shows no addon an enemy's immunity or position.

**Look and checks**
- **Size and colors:** every list, big text and beam has its own size slider and its own colors, in one section of the settings. Three colors (good, attention, warning) change everything at once; a part with a color of its own keeps it. One button sets it all back to the standard.
- **Check:** `/topg check` lists in the chat what the game reports, to find out why a warning or a bar did not come. `/topg dump` saves every effect on you and your group for a bug report.
- **Solo:** the lists normally only show in a group. `/topg solo`, a key or a switch in the settings shows them while you are alone too, with your own row.
- **Light on the game:** the addon tells the game only what has changed and reads the group once for all lists, so it costs little also with every list open in a full group.
- **Updates:** the addon tells you in the chat when a group member has a newer version, and `/topg update` opens the download page. It cannot update itself: the game lets no addon reach the internet. `update-addon.bat` does it for you outside the game.

Works with any class and any skills. The default setup is a Dragonknight combo.

[Watch the showcase video](docs/showcase.mp4) (concept animation, not game footage) | [One-page guide (PDF)](docs/guide.pdf)

## Install

1. From the [latest release](../../releases/latest), download `topG-giga-burst-timer-400-with-libraries.zip`. It holds the addon and the three libraries LibAddonMenu-2.0, LibGroupBroadcast and LibDebugLogger. (`topG-giga-burst-timer-400.zip` is the addon alone.)
2. Unzip it into `Documents\Elder Scrolls Online\live\AddOns`.
3. Install [SuperStar](https://www.esoui.com/downloads/info3648-SuperStar-SeasonalUpdate.html), best with Minion, which adds SuperStar's own libraries. SuperStar is not in the zip because its licence does not allow passing it on.
4. Restart ESO. Type `/topg plan` to set up your skills and `/topg` for the settings.

The addon needs all four: LibAddonMenu-2.0, LibGroupBroadcast, LibDebugLogger and SuperStar. If one is missing, the game does not load the addon and names the missing one under Add-Ons.

## Update

An addon cannot update itself from inside the game. Two ways to get the newest version:

- Download `update-addon.bat` from the [latest release](../../releases/latest), close the game (or log out to the character list) and double-click it. It compares your version with the newest release, downloads it and replaces the addon folder. Your settings are kept. The libraries and SuperStar are not touched; keep them up to date with Minion.
- Or download the zip again and unzip it over the old folder.

In the game, `/topg update` opens the download page, and the chat tells you when a group member has a newer version than you.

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
| `/topg call 2` | Call burst 2, the second line-up (same as the second call key) |
| `/topg aim` | Burst leader: the aim beam where you look on or off |
| `/topg grouptest` | See a group burst on your own |
| `/topg crew load` / `share` | Leader: load skills / send the plans |
| `/topg crew add @name` | Leader: start a plan for a player who is not in the group |
| `/topg crew off` | Go back to your own setup |
| `/topg bars` | Member: set up the skill bars your leader planned |
| `/topg presets` | Leader: presets of the addon's settings for the members |
| `/topg mine` | Member: go back to your own settings after the leader set up your addon |
| `/topg check` | List in the chat what the game reports and what the group tells |
| `/topg dump` | Save every effect on you and your group members (for a bug report) |
| `/topg update` | Open the download page of the newest version |
| `/topg solo` | Show or hide the lists while you are alone |
| `/topg stack` | Burst leader: the stack ring on or off |

## Status

Buff warnings and burst timing have run in the live game. The combo planner and the group features are tested in simulation, with three simulated clients and the real LibGroupBroadcast, and every game function is checked against the official API list. Bug reports are welcome.

Everything added since 2.7.0 (planned bars, the skill tree and search for your own character, the potion list, crowd control, the enemy warnings, markers, colors) and since (group frames, area frames, stack ring, kill target, synergy cooldowns, two bursts, aim beam, group presets) is tested in simulation; of these only the potion cooldown, the area frames and the aim beam have been seen in the live game so far. The block warning and the Negate warning find their triggers the way the addon Block Pooky does, the synergy cooldowns the way the addon Cooldowns does, and the aim beam finds the place under the crosshair the way the addon RallyPointer does. Version 2.32.0 changes nothing you see: it only makes the addon do less work, which is measured in simulation and not yet in the live game. Sizes and colors per part, the switch for the leader arrow and the skill bars (2.33.0) are tested in simulation only; the times of the skill bars for Incinerate (5.6 s) and Soul of Flame (4.45 s) are measured in the live game.

Versions can be mixed in one group: burst calls work with 2.2.0 and newer. The leader hand-over needs 2.4.0, the group lists 2.5.0, group builds and bar positions in crew plans 2.6.0, planned bars 2.7.0, crowd control and the Rush of Agony warning from the group 2.10.0, the Dark Convergence warning from the group 2.11.0, a brewed immovability potion and the stun list 2.12.0, the potion cooldown 2.13.0, the notice about a newer version 2.14.0, stamina and magicka in the group frames 2.15.0, the kill target and the stack ring 2.19.0, the synergy cooldowns 2.20.0, the second burst, the leader's call text and the aim beam 2.23.0, the radius of its ring and green inside it 2.24.0, the leader's colors for the stack ring and the look of the aim beam 2.26.0, the group presets 2.31.0 (an older member just does not take them and is shown as "no answer"), the skill bars 2.33.0. On a call for burst 2 an older version runs the one burst it has, and it still lands together. The potion list reads the group directly and needs nothing from the members.

The LibGroupBroadcast protocol IDs 495 to 511 are not reserved yet, so another addon could in theory use the same ones.

## Disclaimer

This Add-on is not created by, affiliated with or sponsored by ZeniMax Media Inc. or its affiliates. The Elder Scrolls® and related logos are registered trademarks or trademarks of ZeniMax Media Inc. in the United States and/or other countries. All rights reserved.
