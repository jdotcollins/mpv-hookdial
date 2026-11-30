# Measures the GPU cost of every shader under -Dir with tests/tools/cost.lua, in two scenarios that
# matter for a video wall: "down" (1080p video in a 640x360 tile, so the picture is shrunk) and "up"
# (360p video in a 1280x720 tile, so it is enlarged: prescalers and doublers run). Writes
# tests/tmp/cost/cost-<scenario>.tsv. Needs a GPU and a desktop session; opens a window per scenario.
# Usage: tests/tools/cost.ps1 -Dir tests/tmp/corpus [-Mpv C:\mpv\mpv.com] [-Vo gpu-next] [-Settle 3]
param(
    [Parameter(Mandatory = $true)][string]$Dir,
    [string]$Mpv = $(if ($env:MPV) { $env:MPV } else { "mpv.com" }),
    [string]$Vo = "gpu-next",
    [double]$Settle = 3.0,
    [string[]]$Scenario = @("down", "up")
)

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$dirFull = (Resolve-Path $Dir).Path -replace '\\', '/'
$out = Join-Path $root "tests/tmp/cost"
New-Item -ItemType Directory -Force $out | Out-Null
$scenarios = @{
    down = @{ Source = "1920x1080"; Window = "640x360" }
    up   = @{ Source = "640x360";   Window = "1280x720" }
}
foreach ($name in $Scenario) {
    $s = $scenarios[$name]
    Write-Output "== $name ($($s.Source) video in a $($s.Window) window, vo=$Vo)"
    & $Mpv --no-config "--vo=$Vo" --ao=null --hidpi-window-scale=no "--geometry=$($s.Window)" `
        --keep-open=yes --osd-level=0 --msg-level=all=warn,cost=info `
        "--script=$root/tests/tools/cost.lua" `
        "--script-opts=cost-dir=$dirFull,cost-out=$($out -replace '\\', '/'),cost-label=$name-$Vo,cost-settle=$Settle" `
        "av://lavfi:testsrc2=s=$($s.Source):r=30,format=yuv420p"
}
