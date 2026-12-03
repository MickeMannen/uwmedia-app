#!/bin/bash
# The phones' media engine tried on an iPhone simulator (owner,
# 2026-12-03): integration_test/media_engine_test.dart on the platform
# check's clip, which a simulator reads from the Mac. The simulator is
# started for it and shut down again when this script started it. A
# simulator has no hardware encoder, so this says that the engine's
# calls work and what they write, not how fast.
#   tool/sim_engine_test.sh [simulator name]
set -euo pipefail
cd "$(dirname "$0")/.."

name=${1:-}
if [ -n "$name" ]; then
  line=$(xcrun simctl list devices available | grep -F "    $name (" | head -1)
else
  line=$(xcrun simctl list devices available | grep -E '^    iPhone ' | head -1)
fi
if [ -z "$line" ]; then
  echo "No iPhone simulator found (Xcode, Settings, Components)." >&2
  exit 1
fi
id=$(echo "$line" | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
echo "Simulator: $(echo "$line" | sed -E 's/^ +//')"

started=0
if ! echo "$line" | grep -q '(Booted)'; then
  xcrun simctl boot "$id"
  started=1
fi
finish() {
  if [ "$started" = 1 ]; then
    xcrun simctl shutdown "$id" || true
  fi
}
trap finish EXIT
xcrun simctl bootstatus "$id" >/dev/null

flutter test integration_test/media_engine_test.dart -d "$id" \
  --dart-define=CLIP="$PWD/integration_test/platform_check/perf_clip.mp4"
