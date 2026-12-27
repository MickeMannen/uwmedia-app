# UWMedia

UWMedia gives underwater photos and videos their colour back and puts the
dive computer's numbers on them: depth, temperature, dive time or a whole
dive-computer face, taken from the dive log for the moment each frame was
shot. One app for Windows, macOS, Linux, iPhone and Android.

Website: [uwmedia.app](https://uwmedia.app/), with screenshots, what is
new, and questions and answers.

| As shot | Colour corrected | With the dive and a watermark |
|---|---|---|
| ![The frame as shot: blue-green](docs/images/v0.1.x/frame-original.jpg) | ![The same frame, colour corrected](docs/images/v0.1.x/frame-corrected.jpg) | ![Corrected, with depth, temperature and a watermark](docs/images/v0.1.x/frame-overlay.jpg) |

![Color on a Mac: a turtle, three dive computers' screens from the dive log and a watermark](docs/images/v0.3.x/mac-color-overlay.jpg)

| iPhone: before and after | Android: the dive on the picture |
|---|---|
| <img src="docs/images/v0.3.x/iphone-compare.jpg" alt="Color on an iPhone: the original and the corrected photo side by side" width="300"> | <img src="docs/images/v0.3.x/android-color-overlay.jpg" alt="Color on an Android phone: three dive computers' screens on a photo" width="300"> |

![Follow a subject on an iPad: a box around a clownfish, which the cut of the video then follows](docs/images/v0.3.x/ipad-follow.jpg)

## What it does

- **Color**: colour correction worked out from the picture itself, every
  two seconds of a video, with a live preview. Originals are never changed.
  "Before and after" shows the original and the corrected picture side by
  side, and cameras' RAW photos are read too.
- **Follow a subject**: a portrait, square or landscape cut of a wide
  video that keeps a diver or a fish in it as it moves.
- **Dive logs**: matched to photos and videos by time; reads FIT, UDDF and
  the exports of common dive computers and logbooks.
- **Overlays**: dive-computer faces and plain layouts, changed or built in
  the Overlay Designer, or written alone as a transparent video for a
  video editor.
- **Resize**, **Color Tuning**, **Tag Editor** (camera dates that are
  wrong) and the **Dive Profile Builder** (a dive log by hand).

## Dive-computer overlays

The overlays draw the screen of these dive computers, with the dive log's
numbers in it, each in the screen layouts listed:

| Dive computer | Screens |
|---|---|
| Garmin Descent Mk3i | main, standard, CCR, gases, transceiver, gauge |
| Garmin Descent X50i | main, gases, CCR, dynamic depth, gauge |
| Shearwater Perdix 2 | main, tec, CCR, info screens, gauge |
| Shearwater Perdix 3 | main, air integration, standard, tec, CCR, info screens, gauge |
| Shearwater Peregrine TX | main, air integration, mini displays, info screens, gauge |
| Shearwater Petrel | main, tec, CCR (setpoint and 3 cells), info screens, gauge |
| Shearwater Teric | main, standard, CCR, info screens, gauge |
| Shearwater Tern | main, standard, info screens, gauge |
| Suunto EON Core | classic, prominent, tank, graphical, CCR, gauge |
| Suunto EON Steel Black | classic, prominent, tank, graphical, CCR, gauge |
| Suunto Nautic | main, NDL / TTS with ppO2 / MOD |
| TUSA TC1 (IQ1301) | normal, simple |
| TUSA DC Solar Link (IQ1204) | basic display |
| Halcyon Symbios Handset | main, detailed, info, depth chart, bottom timer, CCR main, CCR detailed; each with or without tank pods |
| Halcyon Symbios HUD | main, info, CCR main, CCR simplified, see-through; with or without tank pods |
| AP Diving 2020VISION Colour Display (Inspiration, Evolution) | dive screen, oxygen exposure |

Beside them come plain overlays that fit any computer: depth and
temperature as a row, a column or a box (dark or light, and in two rows
for portrait video), and the dive profile with a dot where you are, also
with deco. The Overlay Designer changes any of them or makes a new one.

## Computer and phone

On a computer the app does all of it, with FFmpeg and ExifTool included
in the download, except in the downloads for an Intel Mac and for Linux on
ARM: there, install them yourself (`brew install ffmpeg exiftool`, or
`sudo apt install ffmpeg libimage-exiftool-perl`); FFmpeg must be 9 or
later. On a phone or a tablet it does Color (Follow a subject
included), Resize, Color Tuning, the dive logs and a simple tag editor,
with the system's own video engine; the iPad uses its whole screen.

- Windows, macOS, Linux: the [releases page](https://github.com/MickeMannen/uwmedia-app/releases/latest).
- iPhone and iPad:

  <a href="https://apps.apple.com/app/uwmedia/id6839809637"><img src="docs/images/app-store-badge.svg" alt="Download on the App Store" height="48"></a>
- Android: in a beta test on Google Play, see below.

## Android beta: testers wanted

UWMedia for Android is in a closed test on Google Play before it can be
released there, and Google asks for at least 12 testers who keep it for
14 days. To join:

1. Send an email to [contact@uwmedia.app](mailto:contact@uwmedia.app)
   from (or naming) the Google account you use on your phone, and you
   are added to the testers.
2. Open [the test's page on Google Play](https://play.google.com/apps/testing/org.christersson.uwmedia),
   signed in with the same account, and press "Become a tester".
3. Install UWMedia from Google Play, and keep it installed for at least
   14 days.

Problems and ideas: About, "Report a problem" in the app, or
contact@uwmedia.app.

## Thank you

Thank you to Dom Robinson for very valuable CCR log files to Perdix, Inspiration and Symbios: [Deep Wreck Diver on YouTube](https://www.youtube.com/@DeepWreckDiver).

## License

MIT, see [LICENSE](LICENSE). The ffmpeg, ffprobe and exiftool shipped
with the desktop builds are separate programs under their own licences
(`assets/licenses/`, and About in the app). The dive computers are read by
libdivecomputer (LGPL 2.1 or later), whose unchanged source is in
`third_party/libdivecomputer` and which is built as a library of its own
beside the app.

## Code signing policy

- macOS: the download is signed with the author's Apple Developer ID
  (Mikael Christersson) and notarised by Apple, built from this
  repository by the "Release Build" workflow on GitHub-hosted runners.
- Windows and Linux: the downloads are not signed yet. Windows shows
  "unknown publisher" when the installer is started; "More info" and
  "Run anyway" start it. Compare the file with the one on the
  [releases page](https://github.com/MickeMannen/uwmedia-app/releases)
  if it came from anywhere else.
- Files from third parties shipped with the app (the Flutter engine,
  ffmpeg, ffprobe, exiftool) are theirs; on macOS they are signed as
  part of the app, as notarising requires.
- Committers, reviewers and approvers:
  [Mikael Christersson](https://github.com/MickeMannen); every release is
  started by hand.
- [Privacy policy](PRIVACY.md): this program will not transfer any
  information to other networked systems unless specifically requested by
  the user or the person installing or operating it. (Its requests, the
  update check on the About page, the fetch from Garmin with your own
  key and the fetch from Subsurface's cloud with your own account, are
  sent only when you press their buttons.)

## Development

```bash
flutter pub get
git config core.hooksPath .githooks   # pre-commit runs the default suite
tool/run_tests.sh 1                   # format check, analyzer, tests
```

[CONTRIBUTING.md](CONTRIBUTING.md) covers setup, the test levels and the
test-data rules; [docs/](docs/README.md) holds the spec, the roadmaps and
the design notes.
