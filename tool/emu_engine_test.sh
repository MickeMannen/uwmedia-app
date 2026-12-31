#!/bin/bash
# The phones' media engine tried on an Android emulator (owner,
# 2026-12-03): integration_test/media_engine_test.dart on the platform
# check's clip, copied into the app's own folder on the emulator. The
# emulator is started for it, without a window, and ended again. An
# emulator has no hardware encoder, so this says that the engine's calls
# work and what they write, not how fast.
#   tool/emu_engine_test.sh [the emulator's name]
# It needs the Android SDK with "emulator", "platform-tools" and an
# emulator made (default name "uwmedia"), and a JDK. With ANDROID_HOME
# not set they are looked for under ~/sdk (UWMEDIA_ANDROID_SDK names
# another folder), as on the owner's Mac mini: android, jdk, avd,
# android-user and gradle there, so that nothing is written elsewhere.
# EMU_GPU chooses the emulator's graphics (default: its own choice).
set -euo pipefail
cd "$(dirname "$0")/.."

sdk=${UWMEDIA_ANDROID_SDK:-$HOME/sdk}
if [ -z "${ANDROID_HOME:-}" ] && [ -d "$sdk/android" ]; then
  export ANDROID_HOME=$sdk/android ANDROID_SDK_ROOT=$sdk/android
  export ANDROID_USER_HOME=$sdk/android-user ANDROID_AVD_HOME=$sdk/avd
  export GRADLE_USER_HOME=$sdk/gradle
  if [ -d "$sdk/jdk/Contents/Home" ]; then
    export JAVA_HOME=$sdk/jdk/Contents/Home
  elif [ -d "$sdk/jdk" ]; then
    export JAVA_HOME=$sdk/jdk
  fi
fi
if [ -z "${ANDROID_HOME:-}" ] || [ ! -x "$ANDROID_HOME/emulator/emulator" ]; then
  echo "No Android emulator found (ANDROID_HOME, or $sdk/android)." >&2
  exit 1
fi
if [ -n "${JAVA_HOME:-}" ]; then
  export PATH=$JAVA_HOME/bin:$PATH
fi

avd=${1:-uwmedia}
port=5584
serial=emulator-$port
adb=$ANDROID_HOME/platform-tools/adb
package=org.christersson.uwmedia
clip=integration_test/platform_check/perf_clip.mp4
log=$(mktemp -t uwmedia_emulator)

"$ANDROID_HOME/emulator/emulator" -avd "$avd" -port "$port" \
  -no-window -no-audio -no-snapshot -no-boot-anim \
  ${EMU_GPU:+-gpu "$EMU_GPU"} >"$log" 2>&1 &
pid=$!
finish() {
  "$adb" -s "$serial" emu kill >/dev/null 2>&1 || true
  # Its own ending first; then the process, if it is still there.
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  kill "$pid" 2>/dev/null || true
  rm -f "$log"
}
trap finish EXIT

echo "Emulator: $avd, starting"
booted=
for _ in $(seq 1 150); do
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "The emulator ended while starting:" >&2
    tail -20 "$log" >&2
    exit 1
  fi
  if [ "$("$adb" -s "$serial" shell getprop sys.boot_completed 2>/dev/null |
    tr -d '\r')" = 1 ]; then
    booted=1
    break
  fi
  sleep 2
done
if [ -z "$booted" ]; then
  echo "The emulator did not start within five minutes:" >&2
  tail -20 "$log" >&2
  exit 1
fi
abi=$("$adb" -s "$serial" shell getprop ro.product.cpu.abi | tr -d '\r')
release=$("$adb" -s "$serial" shell getprop ro.build.version.release | tr -d '\r')
echo "Emulator: Android $release, $abi"
case "$abi" in
  arm64-v8a) target=android-arm64 ;;
  x86_64) target=android-x64 ;;
  *)
    echo "No build for an emulator of $abi." >&2
    exit 1
    ;;
esac

# The app once, for its folder to put the clip in; the test's own build
# then goes over it, the folder kept.
flutter build apk --debug --target-platform "$target"
"$adb" -s "$serial" install -r -d build/app/outputs/flutter-apk/app-debug.apk
"$adb" -s "$serial" push "$clip" /data/local/tmp/perf_clip.mp4
"$adb" -s "$serial" shell "run-as $package sh -c \
  'mkdir -p files && cp /data/local/tmp/perf_clip.mp4 files/'"

flutter test integration_test/media_engine_test.dart -d "$serial" \
  --no-uninstall --dart-define=EMULATOR=true \
  --dart-define=CLIP="/data/data/$package/files/perf_clip.mp4"
