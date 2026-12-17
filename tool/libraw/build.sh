#!/bin/bash
# Builds uwraw (tool/libraw/uwraw.cpp) on LibRaw for this system, into
# build/libraw/: the tool the app develops cameras' RAW files with where
# the system has no decoder of its own (spec §10.183).
#
#   tool/libraw/build.sh [windows]
#
# Without a word: for the system it is run on. "windows": uwraw.exe,
# cross-built on Linux with mingw-w64 as the download's ffmpeg is
# (tool/ffmpeg/docker.sh), into build/libraw/windows/.
#
# LibRaw's source is fetched from libraw.org and checked against the
# sha256 below; it is built as a static library with its own plain
# Makefile (zlib only: no libjpeg, no lcms, no RawSpeed), and uwraw is
# linked with it. On Linux and for Windows everything is linked in (the
# C library and the compiler's own too) and the demosaicing runs on every
# core (OpenMP); the Mac's build, which is not shipped, is plain.
# tool/libraw/build.cmd builds on Windows itself with Visual Studio.
set -euo pipefail

VERSION=0.21.4
SHA256=6be43f19397e43214ff56aab056bf3ff4925ca14012ce5a1538a172406a09e63

target="${1:-}"
cd "$(dirname "$0")/../.."
root=build/libraw
work="$root${target:+/$target}"
mkdir -p "$work"
archive="$root/LibRaw-$VERSION.tar.gz"
source="$work/LibRaw-$VERSION"

if [ ! -f "$archive" ]; then
  curl -fsSL -o "$archive" "https://www.libraw.org/data/LibRaw-$VERSION.tar.gz"
fi
if command -v sha256sum >/dev/null; then
  sum=$(sha256sum "$archive" | cut -d' ' -f1)
else
  sum=$(shasum -a 256 "$archive" | cut -d' ' -f1)
fi
if [ "$sum" != "$SHA256" ]; then
  echo "LibRaw-$VERSION.tar.gz is not the file expected (sha256 $sum)" >&2
  exit 1
fi
if [ ! -d "$source" ]; then
  tar -xzf "$archive" -C "$work"
fi

cxx=c++
flags="-O3 -I. -w -DUSE_ZLIB"
link=""
libs="-lz -lm"
out="$work/uwraw"
case "$target" in
"")
  if [ "$(uname -s)" = Linux ]; then
    flags="$flags -fopenmp"
    link="-static -fopenmp"
  else
    flags="$flags -DLIBRAW_NOTHREADS"
    link="-DLIBRAW_NOTHREADS"
  fi
  ;;
windows)
  # The posix-threaded mingw-w64 (OpenMP needs it), and its ar in the
  # place of the system's, which LibRaw's Makefile names outright.
  cxx=x86_64-w64-mingw32-g++-posix
  mkdir -p "$work/bin"
  ln -sf "$(command -v x86_64-w64-mingw32-ar)" "$work/bin/ar"
  ln -sf "$(command -v x86_64-w64-mingw32-ranlib)" "$work/bin/ranlib"
  PATH="$PWD/$work/bin:$PATH"
  flags="$flags -fopenmp -DLIBRAW_NODLL"
  link="-static -fopenmp -municode -DLIBRAW_NODLL"
  libs="-lz -lws2_32"
  out="$work/uwraw.exe"
  ;;
*)
  echo "usage: tool/libraw/build.sh [windows]" >&2
  exit 64
  ;;
esac

make -C "$source" -f Makefile.dist -j4 CC="${cxx/g++/gcc}" CXX="$cxx" \
  CFLAGS="$flags" lib/libraw.a >/dev/null
# shellcheck disable=SC2086
"$cxx" -std=c++11 -O2 -I"$source" $link \
  -o "$out" tool/libraw/uwraw.cpp "$source/lib/libraw.a" $libs
echo "Built $out (LibRaw $VERSION)"
