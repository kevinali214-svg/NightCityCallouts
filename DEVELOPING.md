# Night City Callouts - for developers

Not shipped in the release zip (only README.md and LICENSE are).

## Layout
```
src/mod/init.lua            the file CET loads; events, hotkey
src/mod/modules/            core, config, world (all game calls), districts, director (scheduler),
                            hud (in-world ink HUD), ui + theme + widgets (settings window)
src/mod/modules/events/     robbery.lua, gangfight.lua, courier.lua
tools/test.ps1              LuaJIT compile + mock CET run of every event, plus 5 chaos runs
tools/deploy.ps1            test, then copy into the game (keeps config.json)
tools/package.ps1           test, then build dist/NightCityCallouts-<version>.zip and check its paths
                            (never uploads)
```
Rules carried over from Night City Menu:
- Entities are kept by EntityID and looked up again every time.
- Every game call is protected.
- Nothing changes the world while the overlay draws: buttons defer to the next update.
- Everything spawned carries the `NightCityCallouts` tag and is deleted when the mod shuts down or a save loads.

To add an event, add a file to `modules/events/` with `Start`, `Update` and `Payout` (see the top of
`director.lua`). Then register it in `director.lua`, add a toggle to `config.lua` and `ui.lua`, and give
it a weight per district in `districts.lua`.

