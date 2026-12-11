# Images of the 0.2.x releases

Taken by the owner on 2026-12-04 (app 0.2.4): the iPhone and the Mac. The screenshots themselves are local only (git ignores images);
this list is in git. `originals/` holds them as taken; the other folders
are made from them at the sizes each store takes.

What they show, new since 0.1.x: Follow a subject (the shape of the
video, the check of the tracking, the result), a part of a video, the
dive log matched from Garmin, and the dive computers over Bluetooth.

## Which image goes where

| # | Shows | App Store, iPhone | App Store, Mac | Google Play |
|---|---|---|---|---|
| 1 | Color: dive log matched, the preview with dive-computer overlays and a watermark | `iphone-1-color` | `mac-1-color` | `play-phone-1-color` |
| 2 | Color: a portrait 9:16 cut of a photo, with the overlays and a watermark | `iphone-2-portrait` | | `play-phone-2-portrait` |
| 3 | Color: a part of the video, the clock offset | `iphone-3-part` | | `play-phone-3-part` |
| 4 | Follow a subject: the shape of the video | `iphone-4-follow-shape` | `mac-2-follow-shape` | `play-phone-4-follow-shape` |
| 5 | Follow a subject: the check, or what will be written | `iphone-5-follow-result` | `mac-3-follow-check` | `play-phone-5-follow-result` |
| 6 | Dive Logs: the list, Fetch from Garmin | `iphone-6-dive-logs` | | `play-phone-6-dive-logs` |
| 7 | Dive Logs: dive computers over Bluetooth, Garmin | `iphone-7-dive-computers` | | `play-phone-7-dive-computers` |

## The folders

| Folder | For | Size |
|---|---|---|
| `app-store-iphone-6.9/` | App Store Connect, iPhone 6.9" (the one required) | 1320 x 2868 |
| `app-store-iphone-6.5/` | iPhone 6.5", scaled from 6.9" | 1284 x 2778 |
| `app-store-iphone-6.3/` | iPhone 6.3", scaled from 6.9" | 1206 x 2622 |
| `app-store-mac/` | App Store Connect, Mac: the app's window cut out of the screen, on a dark edge | 2560 x 1600 |
| `play/` | Google Play, phone: scaled to Play's longest 2:1 shape, dark edges at the sides | 1080 x 2104 |
| `originals/` | as taken | 1320 x 2868, 3360 x 2100 |

Google Play's feature graphic and icon are unchanged: use
`../v0.1.x/store/play/play-feature-1024x500.png` and `play-icon-512.png`.

## Before uploading

- The Play images are iPhone screenshots (the iPhone's status bar);
  Play accepts them, an Android phone's would look more at home.
- `mac-1-color`: the output folder's path on the Color page is
  blurred (the original in `originals/` is not).
- The Mac App Store listing has 3 new images; the 0.1.x ones for
  Overlay Generator, Overlay Designer, Log Viewer, Resize and before
  and after (`../v0.1.x/store/mac-store-*.jpg`) still show those pages.
