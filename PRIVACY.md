# Privacy policy

UWMedia works on the photos, videos and dive logs on your own device.
They stay there: the app has no account, no analytics, no advertising and
no crash reporting, and its author receives nothing from it.

This program will not transfer any information to other networked systems
unless specifically requested by the user or the person installing or
operating it.

## What the app sends, and when

- **The update check.** When you press "Check for updates" on the About
  page, the app asks GitHub (`api.github.com`) for the latest release of
  this project. GitHub sees the request as it sees any visit (your IP
  address); nothing about you, your media or your dive logs is in it. The
  app never checks by itself.
- **Fetch from Garmin** (only if you set it up). On the Dive Logs page you
  can give the app a key you made in your Garmin Connect account. The key
  is kept in your system's own store for secrets (the Keychain on Apple
  devices, the Android Keystore, Windows' data protection, the Secret
  Service on Linux) and is sent to Garmin only
  (`personal.connectapi.garmin.com`), when you press "Fetch from Garmin"
  or "Fetch … from Garmin" on the Color page or the Overlay Generator.
  The app then asks Garmin for the list of your dives and for the dive
  logs you fetch, and keeps them on the device. It only reads from
  Garmin and never changes anything there. "Forget the key" removes the
  key from the device. What Garmin does with the requests is under
  Garmin's privacy policy.
- **Fetch from Subsurface's cloud** (only if you set it up). On the Dive
  Logs page you can give the app the mail address and the password of
  your Subsurface "Cloud storage" account. They are kept in your
  system's own store for secrets and are sent to Subsurface's cloud
  servers only (`ssrf-cloud-eu.subsurface-divelog.org`,
  `ssrf-cloud-us.subsurface-divelog.org` or
  `cloud.subsurface-divelog.org`), when you press "Fetch". The app then
  asks for your dive log as it is there and keeps it on the device. It
  only reads from the cloud and never changes anything there. "Forget
  the account" removes the mail address and the password from the
  device. What Subsurface's cloud does with the requests is under
  Subsurface's privacy policy.
- **Dive computers over Bluetooth.** When you look for dive computers or
  download from one, the app talks to the computer over Bluetooth, on
  the spot. That is a radio link between your device and the dive
  computer, not the internet; the dives are kept on the device.
- **Reporting a problem.** "Copy report", "Save report…" and "Mail the
  report" on the About page put the report on your clipboard, in a file
  or in a new mail in your own mail app. The app sends nothing itself:
  you read the report and decide whether to send it.
- **Links.** A link in the app (the project page, a dive computer maker's
  site) opens in your web browser, and what happens there is between you
  and that site.

Nothing else leaves the device. The tools packaged with the desktop app
(ffmpeg, ffprobe and exiftool) are run on your files locally.

## What the app keeps on the device

Your settings, the dive logs you import, fetch or download, the list of
your Garmin dives, and the overlay templates you make are saved in the
app's own folders on the device; the Garmin key and the account of
Subsurface's cloud in the system's store for secrets. Removing the app's data removes them.

## Questions

Mail <contact@uwmedia.app>, or open an issue at
<https://github.com/MickeMannen/uwmedia-app/issues>.
