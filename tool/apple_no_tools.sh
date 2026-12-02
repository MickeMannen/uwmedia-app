#!/bin/bash
# The rule of AGENTS.md (Builds; owner, 2026-12-02): a build that goes to
# Apple (the Mac App Store's, the iPhone's, TestFlight included) holds no
# ffmpeg, ffprobe or exiftool and none of their libraries. Given an app
# bundle, this stops with an error when one of them is inside.
# tool/build_store.sh and tool/build_ios_store.sh call it before signing.
set -euo pipefail
app="$1"
found=$(find "$app" \( -name ffmpeg -o -name ffprobe -o -name exiftool \
    -o -name 'ffmpeg.exe' -o -name 'ffprobe.exe' \
    -o -name 'libavcodec*' -o -name 'libavformat*' -o -name 'libavutil*' \
    -o -name 'libavfilter*' -o -name 'libavdevice*' \
    -o -name 'libswscale*' -o -name 'libswresample*' \) -print)
if [ -n "$found" ]; then
    echo "A build for Apple must hold no ffmpeg, ffprobe or exiftool (AGENTS.md, Builds). Found:" >&2
    echo "$found" >&2
    exit 1
fi
echo "No ffmpeg, ffprobe or exiftool in $app"
