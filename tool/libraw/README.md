# uwraw: LibRaw for the downloads

The app develops a camera's RAW file with Apple's decoder on a Mac and
an iPhone. Windows and Linux have nothing of their own, so the downloads
for them are to ship `uwraw` beside ffmpeg: a small program of this
project (`uwraw.cpp`, about 150 lines) on the LibRaw library. The app
runs it as it runs ffmpeg (`lib/engine/desktop/libraw_tool.dart`, spec
§10.183); where it is missing, the camera's JPEG inside the RAW file is
read as before.

    uwraw [--half] [--gains R G B] INPUT OUTPUT.bmp

sRGB, 8 bits, upright, cut to the frame the camera's JPEG has, written
as an uncompressed BMP. `--gains` are the app's white balance, each
colour's multiple of the camera's own.

## Building

LibRaw 0.21.4 is fetched from libraw.org (checked by its sha256) and
built as a static library with zlib only; `uwraw` is linked with it.

- **macOS:** `tool/libraw/build.sh`, into `build/libraw/`. For trying
  only: a Mac develops with Apple's decoder and ships no `uwraw`.
- **Linux:** the same script on Linux. Everything is linked in, so the
  one file runs on any distribution, and the demosaicing runs on every
  core (OpenMP).
- **Windows:** `tool/libraw/build.sh windows` on Linux cross-builds
  `uwraw.exe` with mingw-w64, as the download's ffmpeg is built: one
  file with nothing beside it, on every core. `tool\libraw\build.cmd`
  builds it on Windows itself with Visual Studio's Build Tools: one
  file too, but on one core (Visual Studio's OpenMP needs
  `vcomp140.dll` beside the program).
- Gitea's job "LibRaw tool" (`.gitea/workflows/libraw.yml`) builds the
  Linux and the cross-built Windows one when this folder changes and
  keeps them as the run's files.

Measured on the owner's Sony ILCE-6700 ARW (26 MP), whole picture
(2026-12-16):

| Where | Build | Time |
|---|---|---|
| The Mac (M-series) | clang, one core | 0.8 s |
| Gitea's Linux runner (12 threads) | gcc, every core | 1.2 s |
| The Windows PC (i5-9400F, 6 cores) | mingw-w64 cross-built, every core | 2.5 s |
| The same PC | Visual Studio, one core | 3.6 s |
| The same PC | Visual Studio, every core, needs `vcomp140.dll` | 1.45 s |

At half size 0.2 to 0.5 s everywhere. The Linux, the cross-built
Windows and the Visual Studio builds write the same picture, byte for
byte; the Mac's differs in a handful of values by one step. The
cross-built `uwraw.exe` needs only what Windows has itself
(`KERNEL32`, `msvcrt`, `WS2_32`). On Windows the file names are read as
UTF-16 (`wmain`), tried with a folder named with å and ö. The
cross-built one is the one meant for the deps release: built as
ffmpeg is, one file, on every core.

## In the downloads

The deps release `deps-2026.12` holds `uwraw-windows-amd64.exe` and
`uwraw-linux-amd64` (Gitea's run 656) and LibRaw's source archive
(`tool/DEPS_RELEASE.md`); their sha256 are in
`assets/licenses/BINARY_MANIFEST.json`, and `tool/fetch_tools.dart`
(run by `tool/bundle_tools.sh`) places the tool beside ffmpeg in a
Windows or Linux build. LibRaw is used under the CDDL 1.0, its text in
`assets/licenses/LIBRAW_LICENSE.txt` and in the app's licences.

## Not done yet

- The app's own side run on Windows and Linux with the tool in a build
  (a Dev release), and the pictures judged by eye against Apple's.
- No lens correction: LibRaw does not straighten a lens's distortion or
  lift its corners, which Apple's decoder and the camera's JPEG do.
- Never in a build that goes to Apple's stores (AGENTS.md, "Builds"):
  those use the system's decoder only.
