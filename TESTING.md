# Night City Callouts v0.2 - what to check in game

The mock tests (`tools\test.ps1`) cover the logic: scheduling, every event through to payout, timeouts,
pause, cancel, clean-up and random API failures. They cannot show what the game does with the calls.
These checks need a person in the game.

Before you start:
1. Run `powershell -ExecutionPolicy Bypass -File tools\deploy.ps1`.
2. Start the game and load a save in the open city.
3. Open the CET overlay. You should see the **Night City Callouts 0.2.0** window, and the CET console should
   show no red errors.
4. Keep `bin\x64\plugins\cyber_engine_tweaks\mods\NightCityCallouts\live.log` open. It is readable while the
   game runs.

Use **Debug > Start ...** for each event, so you do not wait for the timer.

## Things only the game can confirm (calls we could not see working yet)
1. **Street cred is paid.** Finish any event. The street cred bar should rise by the amount in the HUD
   message (`AddExperience` is inferred). If it doesn't, live.log has "Giving street cred failed".
2. **Map pins show.** An event should place a marker on the minimap and the map:
   - robbery: exclamation mark
   - gang fight: gang icon
   - courier: courier icon
   
   Also check:
   - The marker goes away when the event ends.
   - The courier marker moves to the drop point after pickup.
   - live.log has no "Map pin failed".
3. **In-world HUD (new in 0.2).** Close the CET overlay for these; the HUD must not need it.
   - live.log says "HUD: ... widgets added to the game's HUD layer", not "using the overlay fallback".
   - Starting an event shows a banner near the top centre: red label "NEW CALLOUT // <district>", the
     event in large letters, the reward in cyan. It slides in, stays about 4 s and fades out, with a sound.
   - The tracker sits on the right, under the game's quest tracker, without covering it. Check at
     3440 x 1440. If it overlaps, note the Offset Y that fixes it.
   - The objective line shows a distance that counts down as you walk to the event.
   - The countdown bar drains smoothly, turns amber under a quarter of the time and red near the end.
   - Finishing shows "CALLOUT COMPLETE" with the eddies and street cred. Failing shows "CALLOUT FAILED"
     and the reason in amber.
   - The text uses the game's own font (Rajdhani, like the quest tracker), not CET's.
   - The HUD disappears in the map, the inventory, the pause menu, photo mode and a dialogue scene, and
     comes back afterwards.
   - With the overlay open, the settings window shows a preview tracker and banner. Moving **Scale** and
     **Offset X/Y** moves them live. Each section's **Reset** only resets that section.
   - Turning **Show the HUD** off: the results come back as the game's yellow warning line instead.
   - Reload All Mods with an event running leaves no stray panel on screen.
4. **Robbery:**
   - The robbers stand around the civilian and do not shoot them before you arrive.
   - Within about 25 m they attack you.
   - The victim runs (Terror stim and sprint, not seen in game yet).
   - Killing all robbers pays out.
   - The victim surviving gives the "victim saved" bonus.
5. **Gang fight:**
   - The two crews actually shoot each other and leave you alone at first.
   - When one side is gone, the winners attack you.
   - Clearing them pays out.
   - Watch whether the crews stand idle. If they do, the attitude calls between spawned NPCs need
     another approach.
6. **Courier:**
   - Walk up to the runner. "Package picked up" appears and a marker is placed 350-800 m away.
   - Near the marker a recipient appears (sometimes with 2 hostile gangers). Reaching them pays out.
   - Note any drop point you cannot reach (rooftop, water).
7. **District detection:** the window's Status line should name your district, for example Watson in
   Kabuki or Heywood in the Glen. If it always says "Night City", district lookup failed and every
   district gets the mixed gang list.
8. **Spawn placement:** NPCs should stand on the ground, not inside walls or floating. They should
   appear out of your direct view, roughly 45 m away.

## Clean-up and safety
9. Let an event time out (set **Time limit** to 60 s). The HUD should say "out of time", and the NPCs
   and pin should vanish.
10. Run more than 300 m from a robbery. It should fail with "you left the area".
11. Start an event, then load a save. Nothing from the event may remain, and the window shows no active
    event.
12. Start an event, then use CET's **Reload All Mods**. The spawned NPCs should be removed.
13. Untick **Callouts enabled** during an event. It should be cleaned up at once.
14. Open the pause menu or the map for a minute during an event. Its remaining time must not drop.
15. Change the settings, quit, and restart. The settings should be kept (`config.json` in the mod
    folder).

## Scheduling (normal play)
16. Leave the debug buttons alone and play for 15 minutes at frequency 1x. Roughly 2-3 events should
    start on their own.
17. No event should start:
    - during a dialogue or quest scene
    - while sitting
    - with police heat
    - in combat (default)

    The window's Status line shows "On hold: <reason>" at those times.
