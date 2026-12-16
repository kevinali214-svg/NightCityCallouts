# Street Events - deploy
# Tests src\, then copies it into the game's CET mods folder. Keeps the player's config.json and logs.
# In game: CET overlay > "Reload All Mods" (or restart the game) to pick the new files up.
#   -SkipTests   deploy without running the tests (not recommended)
param([switch]$SkipTests)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root "src\mod"
$game = if ($env:CYBERPUNK_PATH) { $env:CYBERPUNK_PATH } else { "C:\Program Files (x86)\Steam\steamapps\common\Cyberpunk 2077" }
$mod = Join-Path $game "bin\x64\plugins\cyber_engine_tweaks\mods\StreetEvents"

if (-not $SkipTests) {
    & (Join-Path $PSScriptRoot "test.ps1") -Quiet
    if ($LASTEXITCODE -ne 0) { Write-Host "NOT deployed: tests failed." -ForegroundColor Red; exit 1 }
}

New-Item -ItemType Directory -Force $mod | Out-Null
robocopy $src $mod /MIR /XF config.json *.log /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { Write-Host "Copy failed (robocopy $LASTEXITCODE)" -ForegroundColor Red; exit 1 }
Write-Host "Deployed to $mod. In game: CET overlay > Reload All Mods." -ForegroundColor Green
exit 0
