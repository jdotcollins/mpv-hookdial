# Measures the GPU cost of every shader under -Dir with tests/tools/cost.lua, in two scenarios that
# matter for a video wall: "down" (1080p video in a 640x360 tile, so the picture is shrunk) and "up"
# (360p video in a 1280x720 tile, so it is enlarged: prescalers and doublers run). Writes
# tests/tmp/cost/cost-<scenario>-<vo>.tsv. Needs a GPU and a desktop session; opens one window at a
# time. Exit codes: 0 every scenario finished, 1 a scenario failed, 2 bad arguments.
# Usage: tests/tools/cost.ps1 -Dir tests/tmp/corpus [-Mpv C:\mpv\mpv.com] [-Vo gpu-next] [-Settle 3]
param(
    [Parameter(Mandatory = $true)][string]$Dir,
    [string]$Mpv = $(if ($env:MPV) { $env:MPV } else { "mpv.com" }),
    [string]$Vo = "gpu-next",
    [double]$Settle = 3.0,
    [string[]]$Scenario = @("down", "up")
)

$scenarios = @{
    down = @{ Source = "1920x1080"; Window = "640x360" }
    up   = @{ Source = "640x360";   Window = "1280x720" }
}
foreach ($name in $Scenario) {
    if (-not $scenarios.ContainsKey($name)) {
        Write-Error "unknown scenario '$name' (expected: $($scenarios.Keys -join ', '))"
        exit 2
    }
}
if (-not (Get-Command $Mpv -ErrorAction SilentlyContinue)) {
    Write-Error "mpv not found: $Mpv (pass -Mpv or set MPV)"
    exit 2
}
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$dirFull = (Resolve-Path $Dir).Path -replace '\\', '/'
$out = (Join-Path $root "tests/tmp/cost") -replace '\\', '/'
New-Item -ItemType Directory -Force $out | Out-Null
if ("$dirFull$out" -match ',') {
    Write-Error "paths must not contain commas: mpv's --script-opts splits on them"
    exit 2
}
# --script-opts splits on commas, so the number must not use a decimal comma (de-DE, fr-FR...).
$settleText = $Settle.ToString([System.Globalization.CultureInfo]::InvariantCulture)
$worst = 0
foreach ($name in $Scenario) {
    $s = $scenarios[$name]
    Write-Output "== $name ($($s.Source) video in a $($s.Window) window, vo=$Vo)"
    $mpvArgs = @("--no-config", "--vo=$Vo", "--ao=null", "--hidpi-window-scale=no", "--geometry=$($s.Window)",
                 "--keep-open=yes", "--osd-level=0", "--msg-level=all=warn,cost=info",
                 "--script=$root/tests/tools/cost.lua",
                 "--script-opts=cost-dir=$dirFull,cost-out=$out,cost-label=$name-$Vo,cost-settle=$settleText",
                 "av://lavfi:testsrc2=s=$($s.Source):r=30,format=yuv420p")
    # Start-Process waits for mpv.exe too (a bare & returns at once for a GUI program), and each
    # argument is quoted because Windows PowerShell 5 joins ArgumentList with plain spaces.
    $p = Start-Process -FilePath $Mpv -ArgumentList ($mpvArgs | ForEach-Object { '"' + $_ + '"' }) `
                       -WorkingDirectory $root -NoNewWindow -PassThru
    $null = $p.Handle  # without this, ExitCode stays empty for -NoNewWindow processes
    $p.WaitForExit()
    if ($p.ExitCode -ne 0) {
        Write-Output "FAIL ${name}: mpv exited with $($p.ExitCode)"
        $worst = 1
    }
}
exit $worst
