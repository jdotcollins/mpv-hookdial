# Runs tests/stress/stress.lua against hookdial in its own mpv, once per renderer, with an
# isolated --config-dir (your mpv.conf, presets and shader files are never touched: the
# shaders are copied in first). mpv runs at below-normal priority in a small window; its
# memory is sampled every 30 s. Results go to tests/tmp/stress/<vo>/: report.txt (from the
# script), memory.csv, and stdout.txt.
#
# Usage: tests/stress/run.ps1 [-Minutes 30] [-Vo gpu-next,gpu] [-Mpv C:\mpv\mpv.com]
#                             [-Shaders <folder of extra .glsl>] [-Seed <n>]
# -Shaders defaults to %APPDATA%\mpv\shaders when it exists; pass "" for none.
# Exit codes: 0 all passed, 1 a check failed, 2 setup failed or mpv exited unexpectedly.
param(
    [int]$Minutes = 30,
    [string[]]$Vo = @("gpu-next", "gpu"),
    [string]$Mpv = $(if ($env:MPV) { $env:MPV } else { "mpv.com" }),
    [string]$Shaders = $(Join-Path $env:APPDATA "mpv\shaders"),
    [string]$Seed = ""
)

# "powershell -File run.ps1 -Vo gpu-next,gpu" passes one string: split it here.
$Vo = @($Vo | ForEach-Object { $_ -split "," } | Where-Object { $_ })
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not (Get-Command $Mpv -ErrorAction SilentlyContinue)) {
    Write-Error "mpv not found: $Mpv (pass -Mpv or set MPV)"
    exit 2
}
$temp = @($env:TEMP, $env:TMP, $env:TMPDIR, "/tmp") | Where-Object { $_ } | Select-Object -First 1
$worst = 0

foreach ($v in $Vo) {
    $base = Join-Path $root "tests/tmp/stress/$v"
    $cfg = Join-Path $base "config"
    $shaderDir = Join-Path $cfg "shaders"
    if (Test-Path $base) { Remove-Item -Recurse -Force $base }
    New-Item -ItemType Directory -Force (Join-Path $cfg "script-opts"), $shaderDir | Out-Null
    Copy-Item (Join-Path $root "tests/integration/shaders/*.glsl") $shaderDir
    if ($Shaders -and (Test-Path $Shaders)) { Copy-Item (Join-Path $Shaders "*.glsl") $shaderDir }

    $opts = "stress-minutes=$Minutes,stress-dir=$($shaderDir -replace '\\','/'),stress-out=$($base -replace '\\','/')"
    if ($Seed) { $opts += ",stress-seed=$Seed" }
    # --config-dir alone (not --no-config, which leaves ~~ empty and so no presets file): the
    # folder holds no mpv.conf, so nothing of yours is loaded.
    $mpvArgs = @("--config-dir=$cfg", "--vo=$v", "--ao=null",
                 "--geometry=480x270", "--force-window=yes", "--keep-open=yes",
                 "--msg-level=all=warn,stress=info",
                 "--script=hookdial", "--script=tests/stress/stress.lua",
                 "--script-opts=$opts",
                 "av://lavfi:testsrc2=size=1280x720:rate=30")
    Write-Output "== vo=$v, $Minutes min, output in $base"
    $p = Start-Process -FilePath $Mpv -ArgumentList $mpvArgs -WorkingDirectory $root -NoNewWindow `
                       -PassThru -RedirectStandardOutput (Join-Path $base "stdout.txt") `
                       -RedirectStandardError (Join-Path $base "stderr.txt")
    $null = $p.Handle

    # Find mpv.exe (mpv.com is a wrapper) from the pid file, lower its priority, sample memory.
    $pidFile = Join-Path $base "mpv.pid"
    $csv = Join-Path $base "memory.csv"
    "seconds,working_set_mb,private_mb" | Set-Content $csv
    $mpvProc = $null
    $t0 = Get-Date
    $limit = $t0.AddMinutes($Minutes + 6)
    while (-not $p.HasExited -and (Get-Date) -lt $limit) {
        # The script writes the pid as it starts; without it after 30 s it failed to load and
        # mpv would idle until the time limit.
        if (-not (Test-Path $pidFile) -and ((Get-Date) - $t0).TotalSeconds -gt 30) {
            $limit = Get-Date
            break
        }
        if (-not $mpvProc -and (Test-Path $pidFile)) {
            $mpvProc = Get-Process -Id ([int](Get-Content $pidFile -Raw).Trim()) -ErrorAction SilentlyContinue
            if ($mpvProc) { try { $mpvProc.PriorityClass = "BelowNormal" } catch {} }
        }
        if ($mpvProc) {
            $mpvProc.Refresh()
            if (-not $mpvProc.HasExited) {
                $s = [int]((Get-Date) - $t0).TotalSeconds
                "$s,$([math]::Round($mpvProc.WorkingSet64 / 1MB, 1)),$([math]::Round($mpvProc.PrivateMemorySize64 / 1MB, 1))" |
                    Add-Content $csv
            }
        }
        $null = $p.WaitForExit(30000)
    }
    if (-not $p.HasExited) {
        if ($mpvProc) { Stop-Process -Id $mpvProc.Id -Force -ErrorAction SilentlyContinue }
        # mpv.com is a wrapper: stop the mpv.exe it started too (when there is no pid file).
        Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        $p.Kill()
        Write-Output "FAIL mpv did not exit in time"
        $code = 2
    } else {
        $p.WaitForExit()
        $code = $p.ExitCode
        if ($code -ne 0 -and $code -ne 1) { $code = 2 }
    }

    if (Test-Path (Join-Path $base "report.txt")) {
        Get-Content (Join-Path $base "report.txt") | Select-Object -First 12 | ForEach-Object { "  $_" }
    } else {
        Write-Output "FAIL no report (mpv crashed or the script did not start); see stderr.txt"
        $code = 2
    }
    $mem = Import-Csv $csv
    if ($mem.Count -ge 2) {
        $first = [double]$mem[1].private_mb; $last = [double]$mem[-1].private_mb
        $max = ($mem | ForEach-Object { [double]$_.private_mb } | Measure-Object -Maximum).Maximum
        Write-Output "  memory (private MB): after 30 s $first, at end $last, peak $max"
    }
    if ($mpvProc) {
        Start-Sleep -Milliseconds 500
        $left = Get-ChildItem -Path $temp -File -Filter "*.hd$($mpvProc.Id)x*" -ErrorAction SilentlyContinue
        if ($left) {
            Write-Output "FAIL shader copies left after exit: $($left.Count)"
            if ($code -eq 0) { $code = 1 }
        } else {
            Write-Output "  no shader copies left after exit"
        }
    }
    Write-Output "  exit code $code"
    if ($code -gt $worst) { $worst = $code }
}
exit $worst
