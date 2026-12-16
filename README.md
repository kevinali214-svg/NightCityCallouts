# Night City Callouts

Random encounters around you in Night City. While you roam, the street comes to you: a mugging around
the corner, two gangs shooting it out, a runner who needs a package taken across town. Each pays eddies
and street cred when you see it through. Everything an event spawns is cleaned up when it ends.

Version 0.2.0. A standalone Cyber Engine Tweaks mod, by the author of Night City Menu. It does not need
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
   Vortex. The mod ends up in `bin\x64\plugins\cyber_engine_tweaks\mods\NightCityCallouts\`.
3. Start the game and load a save. Open the CET overlay (default `~`) to find the **Night City Callouts** window.

**Upgrading from Street Events 0.1.0:** the mod was renamed and now lives in `mods\NightCityCallouts\`
instead of `mods\StreetEvents\`. Delete the old `StreetEvents` folder so the two never load at once.
You can copy your `config.json` across first to keep your settings. A key bound to the cancel hotkey has to be bound again ("Cancel active callouts", in CET's Bindings tab).

To uninstall, delete the `NightCityCallouts` folder. Nothing is written to your saves: spawned NPCs are not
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

## In-world HUD
Callouts show up in the game's own HUD style, drawn by the game itself (so they stay up with the CET
overlay closed and scale with your resolution, 16:9 and ultrawide alike):
- **Callout banner** when one starts: the type, the district and the reward, with a short sound.
- **Tracker** on the right, under the quest tracker, while one runs: the objective with the distance
  (for example "DELIVER THE PACKAGE  420 M"), a segmented countdown bar that turns amber and then red as
  time runs out, and the reward. "+1 more" when several run at once.
- **Result toast:** the eddies and street cred earned, or why the callout failed.
- **Map pins** use the game's gig-style pins (client in distress, gang watch, courier).

The HUD hides itself whenever the game's HUD is hidden: menus, map, inventory, photo mode, scenes,
braindance and loading screens. It needs Codeware; without it (or if the game refuses the widgets) the
same information is shown in plain overlay windows, and live.log says why.

## Settings
These are in the CET overlay, in the **Night City Callouts** window, and are saved to `config.json` in the
mod folder. Every control has a tooltip, and each section has a **Reset** button for just that section.
While the window is open the HUD shows a preview, so you can tune it live.
- **Callouts enabled:** turns everything off. Running events are cleaned up.
- **In-world HUD:** on/off, banner, tracker, result toasts and sounds each on their own, **scale**
  (0.6x-1.6x) and an **X/Y offset** to move the panels.
- **One toggle per event type.**
- **Frequency:** 0.25x to 3x. At 1x an event starts roughly every 4-6 minutes.
- **Cooldown:** the quiet time after an event ends.
- **Max active events:** 1 to 3.
- **Time limit** and **spawn distance.**
- **Eddies payout** and **street cred payout** multipliers, from 0x to 5x.
- **Messages**, **map pins**, and **no new events in combat.**
- **Debug:** start any event now, cancel all events, and view a log.

The hotkey **Cancel active callouts** can be bound in CET's Bindings tab.

## Changes
- **0.2.0:**
  - In-world HUD in the game's style: callout banner, tracker under the quest tracker, result toasts.
  - Map pins in the game's gig style.
  - Settings window restyled (Night City Menu's look), with tooltips, per-section reset and a live
    HUD preview.
- **0.1.1:**
  - Renamed from Street Events.
  - Fixed a crash to desktop when several events started at once. NPCs are now spawned one at a time, and
    are only removed once the game has finished creating them.
  - The cooldown now also applies between two event starts.
  - Unticked settings no longer come back on after saving.
  - The Status line shows the current district before the first event.
  - The verbose log is on for this test build.
- **0.1.0:** first test build, as Street Events.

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
tools/package.ps1           test, then build dist/NightCityCallouts-<version>.zip (never uploads)
```
Rules carried over from Night City Menu:
- Entities are kept by EntityID and looked up again every time.
- Every game call is protected.
- Nothing changes the world while the overlay draws: buttons defer to the next update.
- Everything spawned carries the `NightCityCallouts` tag and is deleted when the mod shuts down or a save loads.

To add an event, add a file to `modules/events/` with `Start`, `Update` and `Payout` (see the top of
`director.lua`). Then register it in `director.lua`, add a toggle to `config.lua` and `ui.lua`, and give
it a weight per district in `districts.lua`.

License: MIT.
