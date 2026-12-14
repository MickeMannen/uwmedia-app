#!/bin/bash
# The release speed check on this desktop: the platform check run
# unattended with each timed run done three times, then its times held to
# this machine's baseline (tool/platform_check/perf_gate.dart).
#
# Usage: tool/perf_check.sh [--update]
#   --update  record this run's times as the machine's baseline instead
#
# On a Mac, PERF_ENGINE=native times the runner's media engine in ffmpeg's
# place (docs/design/macos-remove-ffmpeg.md step 8), held to a baseline of its own in
# tool/platform_check/perf_baselines/engine/.
#
# A phone: run the platform check on it (CONTRIBUTING.md, "Platform check")
# with --dart-define=PERF_REPEATS=3, then
# dart run tool/platform_check/perf_gate.dart <its report>.
#
# On another machine (owner, 2026-12-14: the release's times are taken on
# a Mac that runs little else, as the owner's own was too busy to time
# on): with PERF_HOST, the SSH name of that machine, in the environment
# or in tool/local.env (git-ignored), the check sends this tree's tracked
# files there, runs there and brings the report back, and with --update
# the baseline too. PERF_DIR is the folder there, from its home
# (development/uwmedia_app); it is this check's own copy and is emptied
# at each run but for its build folders. PERF_LOCAL=1 times on this
# machine all the same. The other machine needs Flutter, in ~/flutter/bin
# or where PERF_FLUTTER says (a login shell over SSH does not read the
# PATH an interactive one has), and, on a Mac, its user logged in at the
# screen.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -z "${PERF_HOST:-}" ] && [ -f tool/local.env ]; then
    while IFS='=' read -r name value; do
        case "$name" in
            PERF_HOST | PERF_DIR | PERF_FLUTTER)
                if [ -z "${!name:-}" ]; then
                    value="${value%\"}"
                    export "$name=${value#\"}"
                fi
                ;;
        esac
    done <tool/local.env
fi
if [ -n "${PERF_HOST:-}" ] && [ "${PERF_LOCAL:-0}" != 1 ]; then
    host=$PERF_HOST
    dir=${PERF_DIR:-development/uwmedia_app}
    mark=.uwmedia_perf_copy
    echo "The speed check runs on $host, in ~/$dir."
    # The folder is this check's own: made here, or one it marked before.
    # Anything else is left alone.
    # shellcheck disable=SC2029
    ssh "$host" "set -e; mkdir -p '$dir'; cd '$dir'
        if [ ! -e $mark ] && [ -n \"\$(find . -mindepth 1 -maxdepth 1 ! -name build | head -1)\" ]; then
            echo 'The folder holds something that is not a copy of this check: nothing is sent.' >&2
            exit 3
        fi
        find . -mindepth 1 -maxdepth 1 ! -name build ! -name .dart_tool -exec rm -rf {} +
        touch $mark"
    # The tree as it stands here, tracked files only (no private media, no
    # local.env).
    git ls-files -z | COPYFILE_DISABLE=1 tar --null -T - -cf - 2>/dev/null |
        ssh "$host" "tar -xf - -C '$dir'"
    marker=$(date +%Y%m%d-%H%M%S)
    status=0
    # shellcheck disable=SC2029
    ssh "$host" "zsh -lc 'export PATH=\"${PERF_FLUTTER:-\$HOME/flutter/bin}:\$PATH\"; cd \"$dir\" && PERF_LOCAL=1 PERF_ENGINE=${PERF_ENGINE:-} \
        PERF_IGNORE_LOAD=${PERF_IGNORE_LOAD:-0} tool/perf_check.sh $*'" || status=$?
    mkdir -p build/platform_check
    rsync -a --include='*.json' --include='*.txt' --exclude='*' \
        "$host:$dir/build/platform_check/" "build/platform_check/$host/" || true
    echo "Reports of $host: build/platform_check/$host/ (run of $marker)"
    for arg in "$@"; do
        if [ "$arg" = --update ] && [ "$status" = 0 ]; then
            rsync -a "$host:$dir/tool/platform_check/perf_baselines/" \
                tool/platform_check/perf_baselines/
            echo "The baseline recorded on $host is in tool/platform_check/perf_baselines/."
        fi
    done
    exit "$status"
fi

case "$(uname -s)" in
    Darwin) device=macos ;;
    Linux) device=linux ;;
    MINGW*|MSYS*|CYGWIN*) device=windows ;;
    *) echo "Unknown desktop: $(uname -s)"; exit 2 ;;
esac

# Times only mean something on a quiet machine: an IDE indexing or another
# test run makes the overlay runs two to seven times slower (2026-11-15,
# load 7.9 on 8 cores). PERF_IGNORE_LOAD=1 runs anyway.
if [ "$device" != windows ] && [ "${PERF_IGNORE_LOAD:-0}" != 1 ]; then
    if [ "$device" = macos ]; then
        cores=$(sysctl -n hw.ncpu)
        load=$(sysctl -n vm.loadavg | awk '{print $2}')
    else
        cores=$(nproc)
        load=$(awk '{print $1}' /proc/loadavg)
    fi
    if awk -v l="$load" -v c="$cores" 'BEGIN { exit !(l > c / 2) }'; then
        echo "The machine is busy (load $load on $cores cores; at most $((cores / 2)) for a timed run)."
        echo "Close what is using it (IDEs, other test runs) and try again, or set PERF_IGNORE_LOAD=1."
        exit 1
    fi
fi

# Timed with the ffmpeg the apps ship with, not the system's.
. tool/own_tools.sh

marker=$(mktemp)
trap 'rm -f "$marker"' EXIT
engine_args=()
gate_args=()
if [ "${PERF_ENGINE:-}" = native ]; then
    if [ "$device" != macos ]; then
        echo "PERF_ENGINE=native is a Mac's."
        exit 2
    fi
    engine_args=(--dart-define=ENGINE=native)
    gate_args=(--baselines tool/platform_check/perf_baselines/engine)
fi
flutter drive --driver=test_driver/integration_test.dart \
    --target=integration_test/platform_check_test.dart -d "$device" \
    --dart-define=WAIT=0 --dart-define=PERF_REPEATS=3 \
    ${engine_args[@]+"${engine_args[@]}"}

report=$(find build/platform_check -maxdepth 1 -name "$device-*.json" -newer "$marker" | sort | tail -1)
if [ -z "$report" ]; then
    echo "The run wrote no report."
    exit 1
fi
echo "Report: $report"
dart run tool/platform_check/perf_gate.dart "$report" \
    ${gate_args[@]+"${gate_args[@]}"} "$@"
