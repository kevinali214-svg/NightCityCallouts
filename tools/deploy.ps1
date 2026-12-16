# Night City Callouts - deploy
# Tests src\, then copies it into the game's CET mods folder. Keeps the player's config.json and logs.
# In game: CET overlay > "Reload All Mods" (or restart the game) to pick the new files up.
#   -SkipTests   deploy without running the tests (not recommended)
#
# Up to 0.1.0 the mod was "Street Events" in mods\StreetEvents. That folder is retired here, before
# anything is deployed: its config.json is carried over (only if the new folder has none) and its
# live.log kept as live-0.1.0.log; then the folder is removed, so the two never load at once.
param([switch]$SkipTests)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root "src\mod"
$game = if ($env:CYBERPUNK_PATH) { $env:CYBERPUNK_PATH } else { "C:\Program Files (x86)\Steam\steamapps\common\Cyberpunk 2077" }
$mods = Join-Path $game "bin\x64\plugins\cyber_engine_tweaks\mods"
$mod = Join-Path $mods "NightCityCallouts"
$old = Join-Path $mods "StreetEvents"

if (-not $SkipTests) {
    & (Join-Path $PSScriptRoot "test.ps1") -Quiet
    if ($LASTEXITCODE -ne 0) { Write-Host "NOT deployed: tests failed." -ForegroundColor Red; exit 1 }
}

New-Item -ItemType Directory -Force $mod | Out-Null

if (Test-Path $old) {
    $oldConfig = Join-Path $old "config.json"
    $newConfig = Join-Path $mod "config.json"
    if ((Test-Path $oldConfig) -and -not (Test-Path $newConfig)) {
        try {
            $cfg = Get-Content $oldConfig -Raw | ConvertFrom-Json
            if ($null -eq $cfg) { throw "empty file" }
            # 0.1.0 was switched off in game to stop its crash; the fixed build starts switched on.
            $cfg | Add-Member -NotePropertyName enabled -NotePropertyValue $true -Force
            [IO.File]::WriteAllText($newConfig, ($cfg | ConvertTo-Json -Compress))
            Write-Host "Carried settings over from mods\StreetEvents (events switched back on)." -ForegroundColor Green
        } catch {
            # Keep the file as it is: the mod saves an unreadable one as config.broken.json and uses defaults.
            Copy-Item $oldConfig $newConfig -Force
            Write-Host "mods\StreetEvents\config.json could not be read ($_); copied as is." -ForegroundColor Yellow
        }
    }
    # The 0.1.0 crash trail.
    $oldLog = Join-Path $old "live.log"
    $keptLog = Join-Path $mod "live-0.1.0.log"
    if ((Test-Path $oldLog) -and -not (Test-Path $keptLog)) { Copy-Item $oldLog $keptLog -ErrorAction SilentlyContinue }

    # CET loads every folder with an init.lua: that file goes first, so the old mod cannot load again
    # even if CET still holds its log file open and the folder itself cannot be removed yet.
    Remove-Item (Join-Path $old "init.lua") -Force -ErrorAction SilentlyContinue
    if (Test-Path (Join-Path $old "init.lua")) {
        Write-Host "NOT deployed: could not remove mods\StreetEvents\init.lua, so both mods would load. Close the game and run deploy again." -ForegroundColor Red
        exit 1
    }
    try {
        Remove-Item $old -Recurse -Force -ErrorAction Stop
        Write-Host "Removed the old mods\StreetEvents folder." -ForegroundColor Green
    } catch {
        Write-Host "Old mods\StreetEvents disabled (init.lua removed); the rest is in use by the game and can be deleted after quitting." -ForegroundColor Yellow
    }
}

robocopy $src $mod /MIR /XF config.json config.broken.json *.log db.sqlite3 /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { Write-Host "Copy failed (robocopy $LASTEXITCODE)" -ForegroundColor Red; exit 1 }

Write-Host "Deployed to $mod. In game: CET overlay > Reload All Mods." -ForegroundColor Green
exit 0
