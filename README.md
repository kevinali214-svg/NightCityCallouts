# Street Events

Random encounters around you in Night City. While you roam, the street comes to you: a mugging around
the corner, two gangs shooting it out, a runner who needs a package taken across town. Each pays eddies
and street cred when you see it through. Everything an event spawns is cleaned up when it ends.

Version 0.1.0. A standalone Cyber Engine Tweaks mod, by the author of Night City Menu. It does not need
Night City Menu, and the two can be installed together.

## Requirements
- Cyberpunk 2077 2.x
- [Cyber Engine Tweaks](https://www.nexusmods.com/cyberpunk2077/mods/107) 1.38 or newer
- [Codeware](https://www.nexusmods.com/cyberpunk2077/mods/7780). It is needed to spawn the NPCs. Without
  it the mod loads but no events start.
- [RED4ext](https://www.nexusmods.com/cyberpunk2077/mods/2380), which Codeware needs.

## Install
1. Install the requirements above.
2. Extract the zip into your Cyberpunk 2077 game folder (the one with `bin` and `r6`), or install it with
   Vortex. The mod ends up in `bin\x64\plugins\cyber_engine_tweaks\mods\StreetEvents\`.
3. Start the game and load a save. Open the CET overlay (default `~`) to find the **Street Events** window.

To uninstall, delete the `StreetEvents` folder. Nothing is written to your saves: spawned NPCs are not
saved, and loading a save always starts clean.

## Events
| Event | What happens | Pays |
|---|---|---|
| **Robbery in progress** | 2-3 gangers from the local gangs corner a civilian. Come close and they turn on you, and the victim runs. Take every robber down. | 900 + 150 per robber, x1.5 if the victim lives. 150 street cred (+75 for a rescue). |
| **Gang fight** | Two local gangs shoot it out and leave you alone while they do. Once one side is wiped out, the winners come for you. Clear the street while you are within about 90 m. | 1,500 + 200 per kill you make. 250 street cred + 25 per kill. |
| **Courier job** | A runner near you has a package. Meet them, then deliver it 350-800 m away to the recipient at the marker. 3 times in 10 a gang is waiting at the drop. | 600 + 1.5 eddies per metre. 200 street cred. |

Events are marked on the map and minimap and announced in the HUD. One that is not finished in time
(3 minutes by default, plus travel time for courier jobs), or that you walk away from (300 m), fails
and its NPCs are removed.

**Districts decide who shows up.** Each district has its own gangs and event mix:

| District | Gangs |
|---|---|
| Watson | Maelstrom, Tyger Claws, Scavengers |
| Westbrook | Tyger Claws, Animals |
| City Center | Tyger Claws, Animals, Maelstrom |
| Heywood | Valentinos, 6th Street |
| Pacifica | Voodoo Boys, Animals, Scavengers |
| Santo Domingo | 6th Street, Valentinos, Scavengers |
| Badlands | Wraiths, 6th Street |
| Dogtown | Scavengers, Animals, Maelstrom |

**When events hold off:** no event starts during dialogue and quest scenes, while sitting or using
something, in a braindance, while the police are after you, while the game is paused, or (by default)
while you are in combat.

## Settings
These are in the CET overlay, in the **Street Events** window, and are saved to `config.json` in the
mod folder.
- **Street events enabled:** turns everything off. Running events are cleaned up.
- **One toggle per event type.**
- **Frequency:** 0.25x to 3x. At 1x an event starts roughly every 4-6 minutes.
- **Cooldown:** the quiet time after an event ends.
- **Max active events:** 1 to 3.
- **Time limit** and **spawn distance.**
- **Eddies payout** and **street cred payout** multipliers, from 0x to 5x.
- **HUD messages**, **map pins**, and **no new events in combat.**
- **Debug:** start any event now, cancel all events, and view a log.

The hotkey **Cancel active street events** can be bound in CET's Bindings tab.

## Known limits (v0.1)
- The robbery victim is scared off with the game's "terror" reaction plus a sprint order. Spawned
  civilians may not always react to it.
- The courier drop point is picked by distance and direction. Now and then it can land somewhere awkward
  (a rooftop, water). If you cannot reach the recipient, getting within about 12 m of the marker counts
  when no recipient could be placed.

## For developers
```
src/mod/init.lua            the file CET loads; events, hotkey
src/mod/modules/            core, config, world (all game calls), districts, director (scheduler), ui
src/mod/modules/events/     robbery.lua, gangfight.lua, courier.lua
tools/test.ps1              LuaJIT compile + mock CET run of every event, plus 5 chaos runs
tools/deploy.ps1            test, then copy into the game (keeps config.json)
tools/package.ps1           test, then build dist/StreetEvents-<version>.zip (never uploads)
```
Rules carried over from Night City Menu:
- Entities are kept by EntityID and looked up again every time.
- Every game call is protected.
- Nothing changes the world while the overlay draws: buttons defer to the next update.
- Everything spawned carries the `StreetEvents` tag and is deleted when the mod shuts down or a save loads.

To add an event, add a file to `modules/events/` with `Start`, `Update` and `Payout` (see the top of
`director.lua`). Then register it in `director.lua`, add a toggle to `config.lua` and `ui.lua`, and give
it a weight per district in `districts.lua`.

License: MIT.
