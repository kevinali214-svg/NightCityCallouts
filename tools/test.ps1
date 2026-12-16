# Night City Callouts - test
# 1. compiles every Lua file in src\ with LuaJIT (the engine CET uses)
# 2. stages src\mod in a temp folder and runs it in a mock CET (tools\mockcet.lua): every event played
#    to the end, timeout, pause, cancel, scheduler, config; then 5 chaos runs where game calls fail at random.
# Exit code 0 = pass.
param([switch]$Quiet)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root "src"
$luajit = Join-Path $env:LOCALAPPDATA "Programs\LuaJIT\bin\luajit.exe"
if (-not (Test-Path $luajit)) { Write-Host "LuaJIT not found at $luajit (winget install DEVCOM.LuaJIT)" -ForegroundColor Red; exit 2 }

$bad = 0
Get-ChildItem $src -Recurse -Filter *.lua | ForEach-Object {
    $out = & $luajit -e "local f,e=loadfile([[$($_.FullName)]]) if not f then print(e) os.exit(1) end"
    if ($LASTEXITCODE -ne 0) { Write-Host "COMPILE FAIL $out" -ForegroundColor Red; $bad++ }
}
if ($bad -gt 0) { exit 1 }
if (-not $Quiet) { Write-Host "Compile: all files OK" -ForegroundColor Green }

$mock = Join-Path $PSScriptRoot "mockcet.lua"
$failed = 0
$runs = @("") + (1..5 | ForEach-Object { "$_" })
foreach ($seed in $runs) {
    $stage = Join-Path ([IO.Path]::GetTempPath()) ("NightCityCallouts-test-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory $stage | Out-Null
    Copy-Item (Join-Path $src "mod\*") $stage -Recurse
    Push-Location $stage
    try {
        if ($seed) { $out = & $luajit $mock $stage $seed 2>&1 } else { $out = & $luajit $mock $stage 2>&1 }
        $code = $LASTEXITCODE
    } finally { Pop-Location }
    Remove-Item -Recurse -Force $stage
    if ($code -ne 0) { $failed++; $out | ForEach-Object { Write-Host $_ -ForegroundColor Red } }
    elseif (-not $Quiet) { $out | Select-Object -Last 1 | ForEach-Object { Write-Host $_ -ForegroundColor Green } }
}
if ($failed -gt 0) { Write-Host "$failed test run(s) failed" -ForegroundColor Red; exit 1 }
if (-not $Quiet) { Write-Host "All tests passed" -ForegroundColor Green }
exit 0
