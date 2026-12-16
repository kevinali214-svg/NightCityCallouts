# Night City Callouts - package
# Tests src\, then builds dist\NightCityCallouts-<version>.zip in the game's folder layout, so players can
# drop it into the game folder (or install it with Vortex). No config, no logs. Never uploads anything.

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root "src\mod"

& (Join-Path $PSScriptRoot "test.ps1") -Quiet
if ($LASTEXITCODE -ne 0) { Write-Host "Not packaged: tests failed." -ForegroundColor Red; exit 1 }

$core = Get-Content (Join-Path $src "modules\core.lua") -Raw
if ($core -notmatch 'version = "([^"]+)"') { Write-Host "No version in modules\core.lua" -ForegroundColor Red; exit 1 }
$version = $Matches[1]

$stage = Join-Path ([IO.Path]::GetTempPath()) ("NightCityCallouts-pkg-" + [guid]::NewGuid().ToString("N"))
$dest = Join-Path $stage "bin\x64\plugins\cyber_engine_tweaks\mods\NightCityCallouts"
New-Item -ItemType Directory -Force $dest | Out-Null
robocopy $src $dest /E /XF config.json *.log /NFL /NDL /NJH /NJS /NP | Out-Null
Copy-Item (Join-Path $root "README.md") $dest
Copy-Item (Join-Path $root "LICENSE") $dest

$dist = Join-Path $root "dist"
New-Item -ItemType Directory -Force $dist | Out-Null
$zip = Join-Path $dist "NightCityCallouts-$version.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path (Join-Path $stage "bin") -DestinationPath $zip
Remove-Item -Recurse -Force $stage
Write-Host "Built $zip" -ForegroundColor Green
