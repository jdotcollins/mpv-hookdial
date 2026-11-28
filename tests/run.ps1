# Runs the unit tests inside mpv, then proves that a failing test makes mpv exit non-zero.
# Usage: tests/run.ps1 [-Mpv C:\mpv\mpv.com] [-Filter params] [-TimeoutSec 120]
# Exit codes: 0 all passed, 1 a test failed, 2 the runner or its setup failed.
param(
    [string]$Mpv = $(if ($env:MPV) { $env:MPV } else { "mpv.com" }),
    [string]$Filter = "",
    [int]$TimeoutSec = 120
)

$root = Split-Path -Parent $PSScriptRoot
if (-not (Get-Command $Mpv -ErrorAction SilentlyContinue)) {
    Write-Error "mpv not found: $Mpv (pass -Mpv or set MPV)"
    exit 2
}

function Invoke-Mpv([string[]]$extra, [bool]$quiet) {
    $mpvArgs = @("--no-config", "--idle=yes", "--vo=null", "--ao=null",
                 "--msg-level=all=warn,runner=info", "--script=tests/runner.lua") + $extra
    $start = @{ FilePath = $Mpv; ArgumentList = $mpvArgs; WorkingDirectory = $root;
                NoNewWindow = $true; PassThru = $true }
    if ($quiet) { $start.RedirectStandardOutput = [IO.Path]::GetTempFileName() }
    $p = Start-Process @start
    $null = $p.Handle  # without this, ExitCode stays empty for -NoNewWindow processes
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        $p.Kill()
        Write-Error "mpv did not exit within $TimeoutSec s (runner hung?)"
        return 2
    }
    $p.WaitForExit()
    return $p.ExitCode
}

$code = Invoke-Mpv @("--script-opts=runner-dir=tests/selftest") $true
if ($code -ne 1) {
    Write-Error "runner self-check failed: a failing test exited with $code, expected 1"
    exit 2
}

exit (Invoke-Mpv @("--script-opts=runner-dir=tests/unit,runner-filter=$Filter") $false)
