#!/bin/bash
# A development build, with its own version on the About page (spec
# §10.274):
#
#   tool/dev_build.sh apk|ios|macos [more options for flutter build]
#
# The version is the branch's next release, "-dev." and the number of
# commits on the branch since it was made from the one before (v0.4 from
# v0.3), then the commit: "0.4.0-dev.58 (1ca5f5e)", with ", changed" when
# the tree has changes not committed. A branch whose pubspec version is
# already of its series (v0.3 at 0.3.8) gets the next patch: 0.3.9-dev.N.
# Store and release builds do not use this script and show their pubspec
# version as before; pubspec.yaml is not touched.
#
# apk: arm64, and a copy signed with the debug key beside it, for an
# install over the copy on a test phone (`adb install -r`). ios and macos:
# release builds as `flutter build` makes them.
set -euo pipefail
cd "$(dirname "$0")/.."

target=${1:-}
case "$target" in
  apk | ios | macos) shift ;;
  *)
    echo "usage: tool/dev_build.sh apk|ios|macos [flutter build options]" >&2
    exit 2
    ;;
esac

label=$(tool/dev_version.sh)
echo "Development build: $label"

case "$target" in
  apk)
    flutter build apk --release --target-platform android-arm64 \
      --dart-define=UWMEDIA_DEV="$label" "$@"
    signer=$(ls -d ~/Library/Android/sdk/build-tools/* | sort -V | tail -1)/apksigner
    "$signer" sign --ks ~/.android/debug.keystore --ks-pass pass:android \
      --ks-key-alias androiddebugkey \
      --out build/app/outputs/flutter-apk/app-release-debugkey.apk \
      build/app/outputs/flutter-apk/app-release.apk
    echo "Debug-key copy: build/app/outputs/flutter-apk/app-release-debugkey.apk"
    ;;
  ios)
    flutter build ios --release --dart-define=UWMEDIA_DEV="$label" "$@"
    ;;
  macos)
    flutter build macos --release --dart-define=UWMEDIA_DEV="$label" "$@"
    ;;
esac
echo "Built $label"
