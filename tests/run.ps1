# Runs the unit tests inside mpv, then proves that a failing test makes mpv exit non-zero.
# Usage: tests/run.ps1 [-Mpv C:\mpv\mpv.com] [-Filter params]
param(
    [string]$Mpv = $(if ($env:MPV) { $env:MPV } else { "mpv.com" }),
    [string]$Filter = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $common = @("--no-config", "--idle=yes", "--vo=null", "--ao=null",
                "--msg-level=all=warn,runner=info", "--script=tests/runner.lua")

    & $Mpv @common "--script-opts=runner-dir=tests/selftest" | Out-Null
    if ($LASTEXITCODE -ne 1) {
        Write-Error "runner self-check failed: a failing test exited with $LASTEXITCODE, expected 1"
        exit 2
    }

    & $Mpv @common "--script-opts=runner-dir=tests/unit,runner-filter=$Filter"
    exit $LASTEXITCODE
}
finally {
    Pop-Location
}
