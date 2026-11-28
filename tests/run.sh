#!/bin/sh
# Runs the unit tests inside mpv, then proves that a failing test makes mpv exit non-zero.
# Usage: MPV=/path/to/mpv tests/run.sh [filter]
set -u
cd "$(dirname "$0")/.." || exit 2
MPV="${MPV:-mpv}"
FILTER="${1:-}"

run() {
    "$MPV" --no-config --idle=yes --vo=null --ao=null \
        --msg-level=all=warn,runner=info --script=tests/runner.lua "$@"
}

run --script-opts=runner-dir=tests/selftest >/dev/null 2>&1
code=$?
if [ "$code" -ne 1 ]; then
    echo "runner self-check failed: a failing test exited with $code, expected 1" >&2
    exit 2
fi

run "--script-opts=runner-dir=tests/unit,runner-filter=$FILTER"
