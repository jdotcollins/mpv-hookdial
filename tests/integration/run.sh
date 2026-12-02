#!/bin/sh
# Runs the integration suite on a real renderer (needs a GPU and a desktop session), once per
# renderer, then checks that hookdial left no shader copies behind.
# Usage: MPV=/path/to/mpv TIMEOUT=120 tests/integration/run.sh [vo ...]   (default: gpu-next gpu)
# Without a `timeout` command (stock macOS) the suite's own 90 s watchdog is the only guard.
# Exit codes: 0 all passed, 1 a check failed, 2 the suite or its setup failed.
set -u
cd "$(dirname "$0")/../.." || exit 2
MPV="${MPV:-mpv}"
TIMEOUT="${TIMEOUT:-120}"
[ "$#" -eq 0 ] && set -- gpu-next gpu

if ! command -v "$MPV" >/dev/null 2>&1; then
    echo "mpv not found: $MPV (set MPV)" >&2
    exit 2
fi

# reload.temp_dir() order: TEMP, TMP, TMPDIR, /tmp
temp="${TEMP:-${TMP:-${TMPDIR:-/tmp}}}"
pidfile=tests/tmp/integration.pid
worst=0

for vo in "$@"; do
    echo "== vo=$vo"
    rm -f "$pidfile"
    set -- --no-config "--vo=$vo" --ao=null --geometry=320x240 \
        --msg-level=all=error,vo=fatal,suite=info,hookdial=warn \
        --script=hookdial --script=tests/integration/suite.lua \
        --script-opts=hookdial-shader_dir=tests/integration/shaders \
        "av://lavfi:color=c=0x808080:size=320x240:rate=30"
    if command -v timeout >/dev/null 2>&1; then
        timeout "$TIMEOUT" "$MPV" "$@"
    else
        "$MPV" "$@"
    fi
    code=$?
    case "$code" in
        0|1) ;;
        124) echo "FAIL mpv did not exit within $TIMEOUT s"; code=2 ;;
        *) code=2 ;; # watchdog (3), suite error, or mpv's own exit codes
    esac

    if [ -f "$pidfile" ]; then
        mpvpid=$(tr -d ' \r\n' < "$pidfile")
        left=$(find "$temp" -maxdepth 1 -type f -name "*.hd${mpvpid}x*" 2>/dev/null)
        if [ -n "$left" ]; then
            echo "FAIL shader copies left after exit: $left"
            [ "$code" -eq 0 ] && code=1
        else
            echo "PASS no shader copies left after exit"
        fi
    elif [ "$code" -eq 0 ]; then
        echo "FAIL the suite did not record mpv's pid"
        code=2
    fi
    [ "$code" -gt "$worst" ] && worst=$code
done

exit "$worst"
