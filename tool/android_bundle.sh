#!/bin/bash
# Builds the app bundle for Google Play (build/app/outputs/bundle/release/
# app-release.aab), signed with the upload key named in
# android/key.properties, and checks that it is. Refuses without that
# file: a bundle signed with the debug key is refused by Play, and one
# signed with another key than the first upload's as well.
#   tool/android_bundle.sh
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f android/key.properties ]; then
  echo "android/key.properties is missing: the upload key's place and" >&2
  echo "passwords (storeFile, storePassword, keyAlias, keyPassword)." >&2
  exit 1
fi
store=$(sed -n 's/^storeFile=//p' android/key.properties)
case "$store" in /*) ;; *) store="android/app/$store" ;; esac
if [ ! -f "$store" ]; then
  echo "The keystore named in android/key.properties is not there: $store" >&2
  exit 1
fi

bundle=build/app/outputs/bundle/release/app-release.aab
rm -f "$bundle"
if ! flutter build appbundle --release "$@"; then
  # Flutter checks the finished bundle with the SDK's command-line tools
  # (apkanalyzer) and calls the build failed when they are not installed,
  # though the bundle is written. The same is checked here by hand: the
  # symbols of the app's and Flutter's libraries are in the bundle apart
  # from the libraries.
  listing=$([ -f "$bundle" ] && unzip -l "$bundle" || true)
  if [ ! -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}/cmdline-tools" ] &&
    [[ "$listing" == *debugsymbols/arm64-v8a/libapp.so.sym* ]] &&
    [[ "$listing" == *debugsymbols/arm64-v8a/libflutter.so.sym* ]]; then
    echo
    echo "Flutter's own check of the bundle could not run: the Android SDK's"
    echo "command-line tools are not installed (Android Studio, Settings,"
    echo "Android SDK, SDK Tools, \"Android SDK Command-line Tools\")."
    echo "The bundle is written and holds its symbols; going on."
  else
    exit 1
  fi
fi
signer=$(keytool -printcert -jarfile "$bundle" | sed -n 's/^Owner: //p' | sed -n 1p)
if [ -z "$signer" ] || echo "$signer" | grep -q "Android Debug"; then
  echo "The bundle is not signed with the upload key (signer: ${signer:-none})." >&2
  exit 1
fi
version=$(sed -n 's/^version: //p' pubspec.yaml)
echo
echo "Bundle:  $bundle ($(du -h "$bundle" | cut -f1))"
echo "Version: $version (the number after + must be higher than the last upload's)"
echo "Signer:  $signer"
