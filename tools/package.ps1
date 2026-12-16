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
robocopy $src $dest /E /XF config.json config.broken.json *.log db.sqlite3 /NFL /NDL /NJH /NJS /NP | Out-Null
Copy-Item (Join-Path $root "README.md") $dest
Copy-Item (Join-Path $root "LICENSE") $dest

$dist = Join-Path $root "dist"
New-Item -ItemType Directory -Force $dist | Out-Null
$zip = Join-Path $dist "NightCityCallouts-$version.zip"
if (Test-Path $zip) { Remove-Item $zip }

# Built by hand: Windows PowerShell 5.1's Compress-Archive writes backslashes into entry names, which
# Vortex and 7-Zip do not read as folders. Entries here always use forward slashes.
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$stageFull = (Resolve-Path $stage).Path.TrimEnd('\') + '\'
$files = Get-ChildItem $stage -Recurse -File | Sort-Object FullName
$archive = [System.IO.Compression.ZipFile]::Open($zip, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($f in $files) {
        $name = $f.FullName.Substring($stageFull.Length).Replace('\', '/')
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $f.FullName, $name, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
} finally { $archive.Dispose() }
Remove-Item -Recurse -Force $stage

# Check what was written: every entry under the mod folder, forward slashes only, the files that matter present.
$prefix = "bin/x64/plugins/cyber_engine_tweaks/mods/NightCityCallouts/"
$read = [System.IO.Compression.ZipFile]::OpenRead($zip)
try { $entries = @($read.Entries | ForEach-Object { $_.FullName }) } finally { $read.Dispose() }
$bad = @($entries | Where-Object { $_.Contains('\') -or -not $_.StartsWith($prefix) })
$need = @("init.lua", "modules/core.lua", "modules/hud.lua", "README.md", "LICENSE")
$missing = @($need | Where-Object { $entries -notcontains ($prefix + $_) })
$stray = @($entries | Where-Object { $_ -match '(config\.json|\.log)$' })
if ($bad.Count -or $missing.Count -or $stray.Count -or $entries.Count -eq 0) {
    Write-Host "Zip check failed." -ForegroundColor Red
    $bad | ForEach-Object { Write-Host "  bad path: $_" }
    $missing | ForEach-Object { Write-Host "  missing: $_" }
    $stray | ForEach-Object { Write-Host "  should not ship: $_" }
    Remove-Item $zip
    exit 1
}
Write-Host "Built $zip ($($entries.Count) files, paths checked)" -ForegroundColor Green
