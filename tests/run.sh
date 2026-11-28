#!/bin/sh
# Runs the unit tests inside mpv, then proves that a failing test makes mpv exit non-zero.
# Usage: MPV=/path/to/mpv TIMEOUT=120 tests/run.sh [filter]
# Exit codes: 0 all passed, 1 a test failed, 2 the runner or its setup failed.
set -u
cd "$(dirname "$0")/.." || exit 2
MPV="${MPV:-mpv}"
TIMEOUT="${TIMEOUT:-120}"
FILTER="${1:-}"

if ! command -v "$MPV" >/dev/null 2>&1; then
    echo "mpv not found: $MPV (set MPV)" >&2
    exit 2
fi

run() {
    if command -v timeout >/dev/null 2>&1; then
        timeout "$TIMEOUT" "$MPV" --no-config --idle=yes --vo=null --ao=null \
            --msg-level=all=warn,runner=info --script=tests/runner.lua "$@"
    else
        "$MPV" --no-config --idle=yes --vo=null --ao=null \
            --msg-level=all=warn,runner=info --script=tests/runner.lua "$@"
    fi
    code=$?
    if [ "$code" -eq 124 ]; then
        echo "mpv did not exit within $TIMEOUT s (runner hung?)" >&2
        return 2
    fi
    return "$code"
}

run --script-opts=runner-dir=tests/selftest >/dev/null 2>&1
code=$?
if [ "$code" -ne 1 ]; then
    echo "runner self-check failed: a failing test exited with $code, expected 1" >&2
    exit 2
fi

run "--script-opts=runner-dir=tests/unit,runner-filter=$FILTER"
