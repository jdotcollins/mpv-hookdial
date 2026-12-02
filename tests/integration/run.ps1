# Runs the integration suite on a real renderer (needs a GPU and a desktop session), once per
# renderer, then checks that hookdial left no shader copies behind.
# Usage: tests/integration/run.ps1 [-Mpv C:\mpv\mpv.com] [-Vo gpu-next,gpu] [-TimeoutSec 120]
# Exit codes: 0 all passed, 1 a check failed, 2 the suite or its setup failed.
param(
    [string]$Mpv = $(if ($env:MPV) { $env:MPV } else { "mpv.com" }),
    [string[]]$Vo = @("gpu-next", "gpu"),
    [int]$TimeoutSec = 120
)

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not (Get-Command $Mpv -ErrorAction SilentlyContinue)) {
    Write-Error "mpv not found: $Mpv (pass -Mpv or set MPV)"
    exit 2
}

# reload.temp_dir() order: TEMP, TMP, TMPDIR, /tmp
$temp = @($env:TEMP, $env:TMP, $env:TMPDIR, "/tmp") | Where-Object { $_ } | Select-Object -First 1
$pidFile = Join-Path $root "tests/tmp/integration.pid"
$worst = 0

foreach ($v in $Vo) {
    Write-Output "== vo=$v"
    Remove-Item $pidFile -ErrorAction SilentlyContinue
    $mpvArgs = @("--no-config", "--vo=$v", "--ao=null", "--geometry=320x240",
                 "--msg-level=all=error,vo=fatal,suite=info,hookdial=warn",
                 "--script=hookdial", "--script=tests/integration/suite.lua",
                 "--script-opts=hookdial-shader_dir=tests/integration/shaders",
                 "av://lavfi:color=c=0x808080:size=320x240:rate=30")
    $p = Start-Process -FilePath $Mpv -ArgumentList $mpvArgs -WorkingDirectory $root `
                       -NoNewWindow -PassThru
    $null = $p.Handle  # without this, ExitCode stays empty for -NoNewWindow processes
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        # mpv.com is a small wrapper: killing it leaves mpv.exe running. The suite wrote the
        # pid of mpv.exe, so stop that one and wait for it before checking for copies.
        if (Test-Path $pidFile) {
            $mpvPid = [int](Get-Content $pidFile -Raw).Trim()
            Stop-Process -Id $mpvPid -Force -ErrorAction SilentlyContinue
            Wait-Process -Id $mpvPid -Timeout 10 -ErrorAction SilentlyContinue
        }
        $p.Kill()
        Write-Output "FAIL mpv did not exit within $TimeoutSec s"
        $code = 2
    } else {
        $p.WaitForExit()
        $code = $p.ExitCode
        if ($code -ne 0 -and $code -ne 1) { $code = 2 }  # watchdog (3), suite error, mpv's own
    }

    if (Test-Path $pidFile) {
        $mpvPid = (Get-Content $pidFile -Raw).Trim()
        $left = Get-ChildItem -Path $temp -File -Filter "*.hd${mpvPid}x*" -ErrorAction SilentlyContinue
        if ($left) {
            Write-Output "FAIL shader copies left after exit: $($left.Name -join ', ')"
            if ($code -eq 0) { $code = 1 }
        } else {
            Write-Output "PASS no shader copies left after exit"
        }
    } elseif ($code -eq 0) {
        Write-Output "FAIL the suite did not record mpv's pid"
        $code = 2
    }
    if ($code -gt $worst) { $worst = $code }
}

exit $worst
