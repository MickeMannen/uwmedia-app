# Changelog

All notable changes to the UWMedia app are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions are the
git tags.

## [0.4.1] - 2026-12-31

### Added

- Color: sliders under the profiles, on computers and phones: Warmth, Red, Brightness and Contrast, to adjust the profile chosen by hand, and Sharpness for photos (from no sharpening to much more than the profile's own). The preview follows as you drag, photos and videos are saved the same way, and each profile remembers its own adjustments; Reset brings the profile back as it is.
- Color: a Sharpness choice for videos, beside the profiles: Normal (as before), Crisp or Sharp. The preview shows it, and the choice is kept for the next video. Sharper videos are larger files and show more grain in dark or murky water.
- Color: styles for a photo, under the profiles: Golden, Tropical, Deep blue, Soft, Film and Black & white, each shown as a small picture of your photo, with a strength slider. The profile still corrects the water from each photo; the style gives the result its own colour. Videos keep the profiles alone.
- Color: with two photos or more, "Review photos…" opens a page with every photo as it will be saved. Pick any photo to give it its own profile and style, or copy one photo's colour to all or to the photos you check. These choices last until the app is closed.
- Color: on the Review page, double-click a photo (tap it twice on a phone) to see it large over the others; click it, the cross or Escape to go back.
- Color: on the Review page, the Adjust sliders (Warmth, Red, Brightness, Contrast, Sharpness) for the photo you picked, for that photo alone. "Reset" takes it back to its profile's; "Apply to All" gives every photo the same.
- Color: on the Review page, crop each photo on its own: choose a shape (As shot keeps the photo's aspect ratio, or Portrait, Landscape, Square) and zoom in. Show the photo large to drag it to the part you want, and zoom there with the scroll wheel or two fingers. The photo is saved as that part.
- Log Viewer and Dives: move the pointer over the depth profile, or a finger along it on a phone, to see the time, the depth, the deco stop, the time to surface and each tank's pressure at that point of the dive.
- Log Viewer and Dives: the dive list is folded by month, as on the Dive Logs page, so a long list is easy to get through. The newest month is open, and each month shows how many dives it holds.
- Log Viewer and Dives: the depth profile also draws the no-deco limit and each tank's pressure, and shows the no-deco limit at the pointer. Click a name in the legend to hide or show its line.
- Color and Overlay Generator: when a photo or video has no dive and you have set up Subsurface's cloud on the Dive Logs page, "Fetch from Subsurface" is offered there, next to the Garmin offer.
- Dive Logs: a "Priority of log sources" section. When the same dive came from more than one source (Garmin, Subsurface's cloud, a dive computer, imported files), you set which source counts. It is grey while all your logs come from one source.
- Dive Logs: "Fetch from Subsurface" is beside "Import logs…" and "Fetch from Garmin" once the cloud account is set up.
- Color: an (i) mark beside the clock offset explains how to set it.
- Color: a RAW photo shows "RAW" in the lower right corner of the preview and of its pictures on the Review page.
- Color: swipe the preview sideways to go to the next or previous photo or video, as well as using the arrows.
- iPhone and Android: the Review page is there for photos picked from the library too.
- iPhone and Android: a Dives page lists every dive kept in the app, newest first. Tap one to see its depth profile, as on a computer's Log Viewer: the deco ceiling, the PO2 of a rebreather, the tanks, the events and the dive's details, with arrows to the next dive.
- iPhone and Android: a dive your Garmin split in two can be merged on the Dives page. The merged dive is kept in the app and listed in place of its two halves, which are kept too and come back if you delete the merged one; the Color page matches photos and videos to the merged dive.
- Log Viewer and Dives: Merge works for UDDF and Subsurface logs too, not only Garmin. The merged dive is saved in the same format as its two halves, with both halves' samples, gases and tanks.
- Windows and Linux: Follow a subject follows a diver or a fish by itself, as on the Mac and the phones: draw a box around it and choose "Follow it", forward and back, with the doubtful places shown. Until now the window was moved by hand there.
- Android: Follow a subject follows a diver or a fish by itself, as on the iPhone: draw a box around it and tap "Follow it", forward and back, with the doubtful places shown. Until now the window was moved by hand on Android.
- Dive Profile Builder: a calendar button beside Start opens a date picker and then a time picker, starting from the time typed (or now); typing the start works as before.
- Color, on computers: a Dehaze slider for photos among the Adjust sliders, from 0 to 100. It lifts the haze of the water between you and the subject, so a murky or distant shot gets its depth and colour back; a clear shot hardly changes. High values show more grain in open water. Colours are held back at high values, so a faint tint in dark water (a night shot lit by a torch) grows less. Also for one photo on the Review page. Videos and the phones do not have it yet.

### Changed

- Color, on a phone held upright: the tabs and the small pictures of the profiles and styles are lower, so the profiles and the styles are both seen under the photo without scrolling. On the Review page the corrections and styles are one row each, moved sideways.
- Color, Review photos: the Adjust sliders now change the photo while you drag them, not only when you let go, so a value can be fine-tuned by eye.
- Color, Review photos: a photo shown large says "Loading the full picture…" until the sharp picture is there, and the photo stays in view while a change is being made instead of going blank.
- Windows and Linux: RAW photos open faster on the Review page and at the start of a run; the app no longer works out a RAW file's white balance twice.
- Color: Style and "Review photos…" now come before the Adjust sliders, so the Review page is easier to find; on a phone "Review photos…" is the first thing on the Color tab. The text under Auto is gone, and the text under Watermarks is behind an (i) mark beside the heading.
- Log Viewer: the page opens on the logs imported on the Dive Logs page. Opening a log file or a folder shows only those dives; "The imported logs" in the same menu brings the others back. The lines with the file names, the number of dives added, the number of samples and the note on sensor names are gone.
- Color: on the Review page, "Reset All" puts every photo back to the Color page's colour and "Apply to All" gives every photo the chosen photo's colour; they replace "As the others" and "Use … for all". The line above the photos is gone, its (i) stays.
- Resize: on a computer the "Choose videos…" and "Save to…" buttons are on one row, with the number of videos and the destination under them.
- Follow a subject: the button that opens every control (the subject's box, the window and the keyframes) is now called "Advanced".
- Color: the "Before and after" list is gone from a computer's Color tab; the Compare button under the picture shows the original against the corrected picture. A comparison can no longer be saved as a file from the page.
- Color: the help texts under a video's profiles and under Sharpness are gone, to leave room for the controls.
- Color: the colour profiles are now Natural, Strong and Warm, three looks that are easy to tell apart, on phones and computers alike. Warm gives sand and reef a warmer tone. Vivid no longer turns bright water near the surface pink; it is now the same as Strong and is only shown if you chose it before.
- Color: open blue water with nothing in front of it keeps its blue instead of turning grey, pink or peach, in photos and in the open-water stretches of a video.
- Color: a photo that already has strong reds, such as a red sponge close up, no longer has them pushed to neon.
- About: UWMedia is licensed under the Apache License 2.0 from this version on; versions up to 0.3 stay under the MIT License.
- Follow a subject: a Smoothness slider on the Check step calms how the window follows the subject, and moving it changes the followed path at once. Following is a little calmer than before at the start.
- Log Viewer: Merge offers only dives from the same dive computer, so with two computers on one dive the other computer's next dive is no longer offered.
- Color: a video's profiles are shown as rows of three frames, a second in, the middle and a second before the end of the clip, so you can see how each profile follows the light through it.
- Color on a computer: a video that plays keeps playing when you switch to the Edit tab or back, instead of stopping. Back on another tab it stops only if it is outside the part that will be saved.

### Fixed

- Color: a playing video's colours no longer jump from second to second in the preview (seen where something large moves through open water). The preview's correction is now steadied and faded as the saved video's is.
- Windows: when you stop a run, the half-written video is removed even if Windows still holds the file for a moment. It could stay in the output folder under the name of a finished video.
- iPhone and Android: Color failed on photos with no date in them, such as pictures saved from a chat or screenshots ("Could not extract metadata"), and saved nothing. They are now corrected and saved like any other photo, with the file's own time.
- Color: the picture no longer changes size when you go from "Off" to a profile or back.
- Garmin logs: the deco ceiling now uses the gradient factors set on your computer instead of 30/70, so a no-deco dive no longer shows a ceiling in the Log Viewer, on the Dives page and in overlays.
- Overlays, Log Viewer and Dives: a log that records no NDL now gets one worked out from the dive at the log's gradient factors. A log that records its own NDL keeps it. The worked-out NDL treats each dive as the first of the day.
- Dive Profile Builder: the readout that follows the pointer over the chart is no longer cut off at the bottom near the deepest point or in the corners; it moves above the pointer when there is no room below.

## [0.3.8] - 2026-12-24

### Fixed

- Overlays: on the Halcyon Symbios HUD's rebreather screens the gas after CC or BO is written as the HUD writes it, the oxygen over the helium ("21" over "00"), not "21/00" on one line. Reported by [Deep Wreck Diver](https://www.youtube.com/@DeepWreckDiver), with a photo taken into the HUD.
- Overlays: the Symbios HUD's rebreather screens show "SP" and the setpoint only when the log has a setpoint, as the HUD does; a dive from a Symbios log no longer shows "SP --" between DEPTH and TIME. Also reported by Deep Wreck Diver.

## [0.3.7] - 2026-12-22

### Added

- Color, Overlay Generator: each overlay has a Picture transparency chip for the dive computer's picture behind the readings; a tap opens a slider in 5 % steps, from 0 % (solid, as before) to 100 % (only the readings on the photo or video). In the Overlay Generator the slider has a preview of the overlay over a frame of your footage, water or see-through squares, and it needs a transparent output (ProRes 4444 or PNG sequence). A dive computer page starts at the transparency chosen for it last, on either page. On the Halcyon Symbios HUD, 0 % is the display's black square.
- Overlays: "No tank" for every Halcyon Symbios page that shows a tank pressure, on the Handset and the HUD, for diving without tank pods. The rebreather screens, the bottom timer, the depth chart and the info screen get "With tanks" beside it. The Overlay Designer picks No tank by itself for a log without tank pressures.

### Changed

- Color, Overlay Generator: the list of overlays names each one short, by model and page ("Symbios HUD · CCR Main Screen"), with the tank setup when it is not the usual one, so a row fits a phone's width.

## [0.3.6] - 2026-12-22

### Added

- Dive logs: logs of Halcyon's Symbios Handset (its LOG…CSV files) are read, with the computer's own NDL, TTS, stops, ceiling, GF and SurfGF, the gas, the three oxygen cells and the tank pressures.
- Overlays: Halcyon's Symbios HUD, the display in the mask: the main screen for one tank or sidemount, the info screen, and two rebreather screens (the three oxygen cells, or their average), with the tank pressures along the curved scales.
- Overlays: a compass that turns with the diver, on the Symbios HUD and as an element to add in the Overlay Designer. It needs a log with the heading in it, as Halcyon's Symbios Handset writes; without one its band stays empty.
- Overlays: "No tank" beside Single tank and Sidemount for the Descent Mk3i and the Descent X50i, for diving without a transmitter: battery and time of day, and on the X50i the time to surface, temperature and PO2, in place of the tank pressure, VSAC and ATR. The Overlay Designer picks it by itself for a dive logged without a tank pressure.
- Garmin logs: the watch's battery level is read, for the overlays that show it.

### Changed

- Overlays: the Garmin rebreather pages have no tank pressure or VSAC any more, as a Descent takes no transmitter on a rebreather dive; the time to surface, temperature or CNS is there instead.
- Overlays: the Perdix 2's rebreather page shows the diluent's PO2 (DilPO2) where the tank pressure T1 stood, as Shearwater's CC screen does.
- Overlays: the Shearwater rebreather pages are called CCR: "CCR (setpoint)" on the Perdix 2, Perdix 3 and Petrel, "CCR (3 cells)" on the Petrel and "CCR (Standard)" on the Teric.

### Fixed

- Overlays: long and deep dives fit on every dive computer. A dive time or time to surface over 99 minutes, more than 100 m, long stops, feet, a high CNS, a GF or gas time of three digits and a trimix such as 10/70 no longer run off the screen or onto another text: the long value is drawn a little smaller, or the text moved (Perdix 2, Perdix 3, Petrel, Peregrine, Teric, Tern, Suunto EON Core, EON Steel Black and Nautic, Descent Mk3i and X50i, 2020VISION and the generic boxes).
- Overlays: AP Diving's 2020VISION cut off the first digit of a no-stop time or a time to surface over 99 minutes; three digits fit now, and the no-stop time reads 999 from the first frame, where it said 99+ for a moment.
- Dive logs: a rebreather dive exported from Shearwater Cloud now has the right CNS, ceiling, GF99 and SurfGF. They were worked out as if the diluent was breathed on open circuit (a 68 m dive ended at 8 % CNS where the computer said 91 %). Its gas and setpoint are shown too.
- Overlay Designer: Play no longer hangs the app. In a large window the pictures were asked for faster than they could be drawn; each is drawn about ten times faster now, and the ones already out of date are skipped.
- Overlay Designer: an element with nothing to show at the moment (an NDL shown only after a deco stop clears, a tank pressure your log does not have) is marked by a frame the size of its value, no longer by its name at full size, which ran far off the dive computer's screen.
- Overlay Generator: a long dive rendered from its log no longer seems to hang at the end. Writing the dive's date into the video took minutes for a large ProRes file; it is done at once now, and the page says what it is doing after a video is rendered.

## [0.3.5] - 2026-12-21

### Added

- Overlays: a third dive profile, "Deco live", shows the whole dive's line from the start but shades each deco stop only when the dive reaches it, and keeps it on the graph after it clears.
- Overlay Designer: a depth graph has "Reveal deco over time", the same build-up of the deco stops for your own overlays.
- Overlays: AP Diving's 2020VISION Colour Display, the wrist display of the Inspiration and Evolution rebreathers: the dive screen (the three cells, the setpoint, the diluent, NST, or in deco TTS and the ceiling) and the oxygen exposure screen.

### Changed

- Overlays: a dive profile no longer has a vertical line through the graph at the current moment; the dot that marks the diver is a little larger instead. This holds for every overlay with a depth graph, your own included.
- Overlays: the two dive profiles under Generic are now one, "Dive Profile", with the pages Plain and Deco (and Deco live). An overlay chosen before as "Dive Profile Deco" opens as its Deco page.
- Color and Overlay Generator on a computer: after picking from Photos, the next start of the app opens with nothing chosen. Before, it went back to the photos or videos chosen from Files before, which looked as if the pick was not remembered. (A pick from Photos is a copy for that session only; a pick from Files is still remembered.)

### Fixed

- Color: a photo's preview opens sooner, a RAW photo's on Windows most of all: the picture is now read while the date is, not after it.
- Color on a computer: a click on "No dive matched to this file" under the picture now fetches the missing dives from Garmin, when a Garmin key is set, and shows how it goes. Before, it only changed to the Overlays tab, and did nothing when that tab was already open.
- Dive Logs: dives fetched from the Color or Overlay Generator page are in the list at once, and with logs of two computers so is "Two computers on one dive", where you set which computer counts. Before, they came only after a restart.
- Dive logs: an AP Inspiration log from AP DiveSight now has its CNS (it read 0 % all dive), the computer's own time to the surface, the gradient factors set on the computer (not 30/70), the ceiling as the computer shows it with the matching stop (a stop read "10.4 m" for 10 s), and the computer's name.

## [0.3.4] - 2026-12-19

### Added

- iPad: the app is an iPad app, always on the whole screen with the wide layout, never in a window (it was shown in a phone-sized window).
- Color: "Compare" beside the picture splits it in two, the original on the left and the corrected picture on the right, with a line you drag across to see the difference.
- Color Tuning: a profile of your own can now be deleted ("Delete Profile" on a computer, "Delete…" on a phone), after a question to confirm. The profiles that come with the app cannot be deleted. The Color page's list follows at once, and a profile saved or made in Color Tuning shows there without a restart.
- Color: with several files chosen, photos or videos, the preview now steps from one to the next with the arrows beside "GX010123.MP4 · 2 of 5", each with its own picture, date and dive (and a video its timeline). Before, only the first video could be seen and played, and photos had a slider.

### Changed

- Phones: Color, Resize and the Tag Editor save only into an album or a folder you have chosen under "Save to…"; Save stays grey until then. Before, with none chosen, each run made a new album.
- Color on a phone: while a run goes, the picture is the photo saved last, with its name under it, so you can watch the results come in (it stayed the first file's preview). The progress shows the total alone, so it no longer jumps from file to file.
- Color on a tablet or an iPad: during a run the picture stands beside the progress and fits the screen (it covered the whole screen, with the progress out of view).
- Watermarks: the editor keeps the sample picture at the top while the controls under it scroll, so the size, the opacity, the text and its colour can be changed while the mark stays in view (on a phone you had to scroll up and down to see each change). On a phone the picture steps aside while the keyboard is up, so the name or text being typed stays in view.
- Color: a RAW + JPEG pair now says "DSC09702.jpeg: not used, DSC09702.arw used" in the run's messages, in place of the unclear "not taken, … of the same picture is".

### Fixed

- Color on a computer: a photo no longer has an empty slider marked "Photo" under it; the line under the picture is there for a video only.
- Color on a computer: the line above Save reads "Saved to the album … in Photos" (it had a capital "The" in the middle of the sentence).
- Resize on a computer, saving into Photos: "Output files" lists the files by name, not inside the app's working folder, whose long path showed there.
- Color Tuning: the line under the buttons shows the photo's name alone, not its whole path (for a photo from Photos, a long path inside the app's working folder).
- Phones: a page's name shows once, in the bar at the top; Resize, Settings, Dive Logs, the Tag Editor and About showed it a second time under the bar.
- iPad: the Resize page's Start is as wide as the cards above it, under them, no longer across the whole screen.
- Dive Logs: tank sensor names saved under "Tank Sensor Names…" show at once on the Color page's overlays and in the Overlay Generator; before, the overlay kept the sensor's number until the app was started again.

## [0.3.3] - 2026-12-18

### Changed

- Menu on a computer: every page now has the same narrow menu, each page's icon with its name under it. Before, the Color page showed the icons alone and the other pages a wide list, so the page moved sideways when going to or from Color.
- Color on a computer: the Edit tab is now the Video page's work in the Color page itself, with no page opening over it. Parts, following a subject and "Play the result" are in the panel, one under the other; the timeline zooms there and the player can step from part to part. Save, the other tabs and the menu stay in view. The "Video…" button under the timeline is gone.
- Color on a computer: the timeline zooms on every tab (the mouse wheel, the zoom buttons, a double-click for the whole video), and the zoom stays when you change tab, so a part keeps its size on the line. It no longer zooms in on a short part by itself.
- Color on a computer: "Follow" is no longer on the Crop tab; following a subject is in the Edit tab only, as on the phone.
- Video page on a phone: the timeline's zoom (two fingers) is kept when you leave the page and come back to it.

## [0.3.2] - 2026-12-18

### Changed

- Color on a computer: a new layout, as on the phone. The picture is much larger, with the player and the timeline (now with the video's pictures and the dive's depth) under it, and the tools are tabs beside it: Color, Overlays, Crop, Edit, Size and Files, with Save at the foot. Every profile is shown as a small picture to click. The menu shows its icons only while the Color page is open, with the names on hover.
- Video page on a computer: the same layout as the Color page. The picture is much larger, with the player and the timeline under it, and the tools are tabs beside it: Parts (mark, split, remove, the ends of a part, a cut or a fade, and the list of the parts) and Follow, with "Play the result" and "Done" at the foot.
- Color on a computer: a video plays sharper in the preview, at 1280 pixels wide instead of 960.
- Color and Video page, a video: "Overlays" off takes the overlays off the still picture too, not only while it plays; the run still writes them. The switch now stands to the left of the speed buttons.
- Windows and Linux, Color: a RAW photo opens in the preview several times quicker; the preview is developed at half the size, which is still more than it shows.
- Following a subject on Windows, Linux and Android: "Draw subject" and the Subject step are gone, as nothing follows a drawn subject there; the window is placed by hand with keyframes.
- Color on a phone: a fresh install starts on "Auto", so the looks shown are Off, Auto and vivid from the start. Before, "default" was chosen and shown too, and fell out of the row once another look was chosen.
- About, Report a problem: the report carries the log of the app's present run only, from its start, not the earlier runs' lines too.

### Fixed

- Windows: the app can be closed again. After the window's close button had closed the Video page, the app could no longer be closed with it.
- Color and Video page on a computer: changing the speed while a video plays no longer makes it stand still for up to a second; it plays on at the new speed.

## [0.3.1] - 2026-12-17

### Changed

- Color on a phone: before anything is chosen, the picture's place and the profiles' boxes show the app's icon, not black.
- Following a subject where the window is placed by hand (Android, Windows, Linux): "Follow" now opens at the start of the part, where the first place is set, not where the video happened to stand.

### Fixed

- Android: a video plays more smoothly on the Color page, the Video page and while following a subject. The app now reads the video straight through while it plays; before, it opened the video again for every frame shown.
- Color on a phone held on its side: the whole picture, every tool (Color, Overlays, Crop, Edit, Size) and Save are now in view at once, with Save beside the picture. Before, the picture and the tools were cut off.
- Color on a phone: the names of the tools (Color, Overlays, Crop, Edit, Size) stay on one line and are made smaller where the screen is narrow. Before, the last letter of "Overlays" could fall onto a second line.
- Video page on a phone held on its side: the buttons (Mark, Undo, Remove, Start here, End here, Follow, Play the result) are now there too, beside the picture. Before, they were only shown with the phone upright.

## [0.3.0] - 2026-12-17

### Added

- Color, Overlay Generator on iPhone, Android and the Mac App Store version: a photo's result now keeps the camera, the lens and the exposure details (shutter time, aperture, ISO, focal length) of the original, not only its date. This holds for RAW photos too.
- Tag Editor: RAW photos are now listed, so you can see their date and camera. They are shown only: a RAW file is never changed, and the batch actions skip them and say how many.
- Overlays: the Halcyon Symbios Handset, with its main screen, detailed screen, info screen, depth chart and bottom timer, and the two-tank versions for sidemount. Its screens are made from the manual; the compass and the list of deco stops are left out, as a dive log does not hold them.
- Color: a page of its own for a video, "Video…" under the preview (on
  a phone the tab "Edit"). The
  picture across the whole page, a timeline with small pictures of the
  video and the dive's depth drawn over them, a zoom for long videos,
  and buttons to step a frame at a time: easier to find a place than in
  the small preview.
- Color, the Video page: a part is made with "Mark". Press it where
  the part starts and again where it ends (or the other way round); the
  timeline shows the place marked and what the part would keep. Inside
  a part the button is "Split". "Undo" forgets a place marked.
- Android, Color: the picture follows the mark of a video while it is
  dragged (a quick frame first, the exact one when the mark rests); it
  lagged well behind the finger.
- Color, the Video page on a phone: two fingers on the timeline zoom it,
  and with the phone on its side the picture fills the screen, with the
  timeline under it. Upright, every button has a place of its own and
  is greyed when it has nothing to do, so none moves while you play and
  mark.
- Color, videos: several parts of one video written as one video. On the
  Video page a part is added, split or removed at the mark, each part
  can follow its own subject (the steps open inside the page), and the
  parts are joined with a plain cut
  or a short fade. "Play the result" plays them one after the
  other. On a computer the parts are also listed beside the picture, and
  a click on one goes to it. The window's close button there goes
  back to the Color page instead of closing the app. On every system; on Android the parts are joined with a cut
  only.
- Color: cameras' RAW photos (Sony ARW, Canon CR2, Nikon NEF, Fujifilm
  RAF, Olympus ORF, Panasonic RW2, Pentax PEF, DNG) open as photos and
  are written as JPEG; the RAW file is never changed. On a Mac and an
  iPhone the system develops the RAW data, on Windows and Linux the
  LibRaw library shipped with the app (it does not straighten the
  lens's distortion); on Android the camera's own JPEG inside the file
  is used for now, and the run says so. Where the RAW data is
  developed, the white balance is the app's own, set on the RAW data
  and not on the finished picture.
  Color Tuning, the Overlay Designer's background and the Overlay
  Generator take RAW photos too.
- Color, Overlay Generator: of a RAW + JPEG pair (two files of one name
  from a camera set to save both) one is taken: the RAW file where the RAW
  data is developed, the JPEG on Android for now. The run says
  which was left out. A RAW photo picked from Photos is taken as RAW
  where Photos offers it.
- Settings: "RAW photos", where the RAW data is developed: develop a RAW photo
  with the app's own white balance (as before) or with the camera's.
- Dive Logs: "Subsurface's cloud", a new place to fetch dives from. Give
  the mail address and the password of your Subsurface "Cloud storage"
  account once, and "Fetch" brings your log as it is there. The account
  is kept in the system's store for secrets, and the app only reads
  from the cloud.
- Settings (Mac, Windows, Linux): "Video format", what the Color page
  writes its videos as. H.265 (HEVC) as before, H.264 for a video that
  must play everywhere (with a higher bit rate, so the picture is as
  good), or ProRes 422 for a video you go on to edit, in a MOV file.
- Overlays: a depth meter, an upright scale from the surface to the
  dive's greatest depth with a clear marker at the depth now, made for
  the edge of a portrait video. Four come with the app under Generic,
  "Depth meter": at the left or the right edge, with or without the
  dive time under the scale. In the Overlay Designer it is a new kind
  of element to add to any overlay.
- Overlays: a strip along the left or the right edge of a portrait
  video, the height of the picture: the depth, a scale down to the
  dive's greatest depth with a marker at the depth now, then the dive
  time, NDL or stop, temperature and tank pressure. Under Generic,
  "Depth meter".

### Changed
- Color on iPhone and Android: a new page. "Select media" at the top chooses your photos and videos. The picture stays in view, with one tool at a time under it: Color (a small picture of each choice: Off, Auto, the stronger "vivid", and your own profiles), Overlays, Crop and Size, and "Edit" opens the Video page for one video, where its parts are set and a subject is followed. The dive and the clock offset open from the line under the picture, and the button at the foot says what it does ("Save 12 files"). Under a video there is one play button and a timeline with small pictures of the video and the dive's depth; a part of the video is set under "Edit".
- Color: less text on the page, most of all on a phone. On a computer the button to follow a subject is named "Follow" and stands beside the picture's shape, and the lines on how to zoom and on what happens to the originals are now behind an info mark (tap it, or hold the pointer over it).
- Overlays, Halcyon Symbios: two screens for rebreather dives, "CCR Main Screen" (the mode CC or BO, the gas, and the pO2 in place of the tank pressure) and "CCR Detailed Screen" (the three pO2 sensors, the setpoint, the diluent's and the oxygen's pressure with their bars). The heading and the second time to the surface are left out.
- Color: with a RAW + JPEG pair among the chosen files, the line under the source now says which of the two is taken ("2 photos found. RAW + JPEG pair detected, RAW is used"). Before, only the run's log said it.
- Color: the line under the source says how many of the chosen photos are RAW ("1 RAW photo found", "5 photos (2 RAW) found"), also after a pick from Photos, whose own window does not mark RAW.
- Color and the Video page: a new bar to play a video from, with a large Play button, round buttons to step a frame back and on, the time shown large, and a choice of speed (half, normal, twice). On the Video page "Original" shows the video without the colour correction.
- Color and the Video page: the overlays and watermarks are now shown while a video plays, with the dive's values following the video. "Overlays" on the player bar switches them off while playing.

- Overlay Generator: the overlay picker remembers what it stands on
  (brand, computer, page, tank setup, and "Custom…" with its file) the
  next time the app is started, also when nothing was added; and it
  stays on its choice after a save in the Overlay Designer instead of
  jumping to the first brand. The Color page's picker stays too.

### Fixed

- Overlays: SAC, VSAC and the gas time no longer flash between a number and "--" (or "wait") with a dive log whose samples are not evenly spaced, such as Subsurface's export of a Garmin dive. In the preview and in the written video.
- Overlay Designer: the "Page" list is as wide as its longest name, so the depth meters' names are no longer cut off.
- Color, Overlay Generator: with a whole dive log in one large file
  (Subsurface's export, or the fetch from its cloud) the preview and
  each file of a run waited while the whole log was read again: a
  minute on a phone with 555 dives. Only the matched dive is read now.
- Dive Logs: a log that holds two dives starting at the same second (the
  same dive kept twice, as Subsurface does for two computers) stopped the
  page from being drawn. Both dives are listed now.
- Color, videos: the colour no longer swings when something colourful
  passes the camera. A school of yellow fish in front of open water
  could turn the water dark for a few seconds; now one odd moment is
  ignored and a real change of light or depth is followed smoothly
  over some seconds. For every profile.
- Color: dragging the picture after "Follow a subject…" moves the
  window's whole way, so the subject can be put a little off the
  middle through the whole video; before, the drag did nothing that
  could be seen.
- Color and "Follow a subject…": a crop window you placed by hand stays
  on the same spot of the picture when you zoom or change its shape;
  before, it slid away from what you had put it on.

## [0.2.8] - 2026-12-14

No changes to the app since 0.2.7. The first full release since 0.2.5:
it brings what the pre-releases 0.2.6 and 0.2.7 held, listed below.

## [0.2.7] - 2026-12-14

### Added

- Color (desktop): the space bar plays and stops the preview while you
  work in the Live preview card (the picture, the player's line, the
  part to write). The same in "Follow a subject…", on every step.

### Changed

- "Save to…", "An album in Photos…" (Mac, iPad, iPhone): the albums are
  listed under the folders they lie in in Photos, as "Diving" with its
  albums in it; a folder opens with a click or a tap. Of two albums
  with the same name in different folders, the one you choose is the
  one the files go into.

### Fixed

- Color, "Follow a subject…": going back to the subject you marked and
  forward again no longer follows it once more; the step's way on is
  "Next", and "Follow again" is there for when you want it.
- Color, "Follow a subject…": the player's line and the frame steps stay
  within the part of the video you chose to write, as on the Color page.

## [0.2.6] - 2026-12-11

### Changed

- Log Viewer and Overlay Designer: the lists of dives are newest first,
  so the dive just made is at the top and not below every earlier one.

### Fixed

- Color: a photo or video of open water gets much less of the dark
  edges and corners it got before, when a picture with nothing dark in
  it had its slightly darker edges turned much darker by the
  correction. Your own profiles get this too; Color Tuning's new "Black
  Point Max" sets it.
- Overlay Generator: the overlays you have added are still in the list
  the next time the app is started, in the same order, a layout file of
  your own included; before, the list was empty after every restart and
  each overlay had to be added again.
- Color: the overlays on the preview stay, where and as large as you put
  them, however long the app has been closed; before, they were gone
  when the app was started again a day or more later.
- Color: after "Follow a subject…" the preview shows the crop window
  where it will be in the video written, at the frame shown and while
  it plays; before, it stood still in the preview and the subject
  drifted out of it, though the video written was right.
- Color: "Done" in "Follow a subject…" leaves the preview at the frame
  you were looking at in the guide.
- Color, "Follow a subject…": the doubtful places you marked "Looks
  right" are still marked when the guide is opened again.
- Color, "Follow a subject…": a single place set for the window is
  where the window is, in the preview and in the video written; before,
  the window went back to the middle.
- Color: zooming or changing the shape on the page after following a
  subject keeps the window on the subject; before, the video written
  had the window beside it until the guide was opened again.
- Color, "Follow a subject…": a place you corrected by touching the
  picture no longer pulls the window back there after you mark the
  subject again and follow it anew.
- Color (iPhone, Mac): opening "Follow a subject…" while the preview
  plays stops the preview; before, the two could disturb each other and
  leave the preview at the wrong time.
- Color: touching "Follow a subject…" twice in a row no longer opens
  the guide twice.
- Desktop: closing the app while something is running (Color, Resize,
  the Overlay Generator, tags being written, a save into Photos, a
  dive computer download, a subject being followed) asks first: "Keep
  running" or "Stop and close". Before, the app just ended, and the
  video tool could go on working by itself afterwards.
- Color and Overlay Generator (desktop): Stop no longer leaves the
  half-written video of the file it interrupted in the output folder.

## [0.2.5] - 2026-12-04

### Added

- Color, the log: each video a run writes is noted with its size, length
  and bit rate beside the source's, so a problem report shows what was
  written without asking.

### Fixed

- Color, Follow a subject: a subject once set can be taken away again.
  "Stop following" beside "Follow a subject…" drops the subject and its
  keyframes and writes the video as shot, the whole picture; before,
  only the guide's "Start over" cleared it, and its "Cancel" undid that.
- Windows, FFmpeg on a PC with Intel graphics: when Intel's HEVC encoder
  refuses ffmpeg's default "low power" mode, it is tried once more
  without it before falling back to software. Where it still refuses,
  Windows' own engine (Settings, Video engine) is the fast choice.
- Color, the log of a run on the system's own engine named FFmpeg's
  encoder as if FFmpeg wrote the videos; it now names the engine.
- Color, Overlay, Resize and Tag Editor (desktop): the log no longer
  warns "QuickTime:TimeZone doesn't exist or isn't writable" twice after
  every video, nor repeats exiftool's "ExtractEmbedded option may find
  more tags" hint. The date with its time zone is written as before.

## [0.2.4] - 2026-12-04

### Known issues

- Resize, "Share…" (iPhone): WeChat shows a shared copy as a document
  in the chat, not as a video. Until it is fixed, send it from Photos
  inside WeChat; the copy is saved there too. WhatsApp is not affected.

### Added

- Dive Logs: tap a dive to set its start, an hour either way or to a
  date and time, for a computer whose clock was wrong (a summer time not
  set). Photos and videos are matched at the new time, and the log
  itself stays as the computer wrote it, so a new download keeps the
  correction. "Back to the computer's time" undoes it.

### Changed

- Dive Logs, download from a dive computer over Bluetooth: the screen
  stays on while the dives come in, so the phone no longer locks itself
  and stops the download. Shorter texts on how to start it.

## [0.2.3] - 2026-12-03

### Known issues

- Resize, "Share…" (iPhone): WeChat shows a shared copy as a document
  in the chat, not as a video. Until it is fixed, send it from Photos
  inside WeChat; the copy is saved there too. WhatsApp is not affected.

### Changed

- Color, "Follow a subject…" on Windows, Linux and Android: where the
  app cannot follow a subject by itself, the second step now moves the
  window (drag it onto the subject at the times you choose) instead of
  drawing a box that did nothing. The guide has three steps there.
- About, the problem report: an error's long trace is cut short and a
  line that repeats is listed once, so the report can be read and sent.

### Fixed

- Mac (App Store version): "Play" did nothing, on the Color page and in
  "Follow a subject…". It plays again.
- Color, "Follow a subject…": following stops at the ends of the part
  you kept, so it is quicker and the yellow line stays inside the part.
- Windows: when the graphics card's encoder is not used with FFmpeg,
  the problem report now says why it would not start.

## [0.2.2] - 2026-12-03

### Known issues

- Resize, "Share…" (iPhone): WeChat shows a shared copy as a document
  in the chat, not as a video. Until it is fixed, send it from Photos
  inside WeChat; the copy is saved there too. WhatsApp is not affected.

### Added

- Color and Overlay Generator, Garmin: when a photo or video has no dive
  log here and a Garmin key is kept, "Look for the dive at Garmin"
  finds the dive of that time and fetches its log alone. No need to
  fetch a period of dives first.

- Color (computers): the arrow keys move the end of the part you moved
  last, one second a press, one frame with Shift. That end's time is
  shown in bold.

- Color (iPhone, Android): "Open" after a run of one file, in the
  "Last run" card. It shows the photo or video just written.

### Fixed

- Color, "Follow a subject…": on a video whose end was cut, the guide
  opened on the part's last frame, where a subject cannot be followed
  from, so the video written stood still. It now opens at the start of
  the part.

- Color, "Follow a subject…": closing the guide no longer breaks its
  picture for a moment (seen as errors in the problem report).

- Color (Mac): after a run saved into Photos, "Open" and "Show in
  folder" are no longer shown; the file is in the library, and the
  buttons failed.

### Changed

- Settings, Video engine (Mac download): the native engine is now the
  one used unless you choose FFmpeg, as on Windows, and is named
  "Native engine (preferred)". If you chose FFmpeg before, that stays.

- Color and Overlay Generator, Garmin: "Fetch … from Garmin" is offered
  only where a Garmin key is kept.

- Resize (Mac): the copies for sharing are shown in their folder
  ("Show in folder"), as on Windows and Linux. The share sheet is on
  the phones only.

## [0.2.1] - 2026-12-02

### Changed

- Color and Resize (Windows and Mac downloads, "Native engine"): a
  camera's uncompressed sound (Sony's PCM) is kept as it is in the video
  written, as with FFmpeg; before, it became AAC. For clips that go on
  to a video editor.

- Windows, "Native engine": the encoder is asked to hold the bitrate
  asked for. On Intel graphics the video came out at half to three
  quarters of it.

- Resize: "Send…" is now "Share…", as it opens the system's own share
  sheet; with one copy the app's name is no longer shown beside it.

- Color, "Follow a subject…" (Windows, Linux, Android): the guide says
  to move the window to the subject, without the line about the Mac and
  the iPhone.

- Problem report (desktop): a Color run's log names the encoder its
  videos were written with, and on Windows which of the graphics card's
  encoders open, so a slow run can be explained from the report.

- Color: the line under the timeline that said to drag the ends of the
  yellow band is gone; the buttons and the band say it themselves.

## [0.2.0] - 2026-11-30

The builds were made again on 2026-12-02 with the first fixes from
testing 0.2.0; they are first under each heading.

### Added

- Color, "Follow a subject…": "Start over" at the top of the guide
  drops the subject's box and the window's keyframes and goes back to
  the first step. The guide still opens with what was set last time.

- Color (desktop): after a run that wrote one file, "Open" shows it
  in the system's own player or viewer, and "Show in folder" opens the
  folder it is in.

- Tags: every photo and video the app writes says so: "UWMedia" and
  its version as Software (and XMP's CreatorTool), which viewers show,
  and the version alone in a tag of the app's own
  (`XMP-uwmedia:Version`), on the computers and the phones.

- Resize: "Send…" after a run that made a copy for WhatsApp, WeChat or
  Instagram / Facebook: it asks which one when there are several and
  hands it to the system's share sheet, where you pick the app (iPhone,
  Android, Mac). On Windows and Linux the button shows the folder.

- Dive Logs: the app can fetch your dives from Garmin itself. Make a key
  in Garmin Connect, paste it under "How to get your logs", and "Fetch
  from Garmin" takes the dives that are not here yet: those of the last
  3 months, or the last month, year, 2 or 5 years, or all of them. The
  newest come first, the list fills in as the fetch goes, and the dives
  are listed under the names they have at Garmin. The key is kept in
  the system's store for secrets, and the app only reads from Garmin.
  When Garmin asks the app to slow down, the fetch waits and goes on by
  itself.
- Color, Overlay Generator: when photos or videos match no kept log but
  Garmin has a dive at their time, "Fetch 2 dives from Garmin" fetches
  just those logs and matches again.
- Dive Logs: dives can be downloaded straight from a dive computer over
  Bluetooth (Shearwater and many others; not Garmin, which is fetched
  from Garmin). "Look for dive computers" under "How to get your logs"
  lists the ones near, and "Download" takes the dives that are not here
  yet. Not yet tried with a real dive computer.
- Dive Logs: when two dive computers logged the same dive, you decide
  which one counts. Put your computers in order under "Two computers on
  one dive" (the one at the top is used where it has the dive), and use
  "Use this one" on a dive to choose another for that dive.
- Dive Logs: "Delete all dive logs" below the list, after a question.
  The Garmin key, the tank sensor names and the order of computers are
  kept, and the logs can be fetched from Garmin or downloaded again.
- Color: with one video selected, "Follow a subject…" opens the video
  large over the page and takes you through four steps: choose the
  shape of the video, drag a box around the subject, check the places
  where the window may have gone wrong, and play the result as it will
  be written, colour-corrected. The video the run writes then has the
  crop window moving with the subject. On a Mac and an iPhone the app
  follows the subject by itself, back to the start and on to the end,
  and says how far it is in per cent; the places where it may have gone
  on to something else are listed with the reason, for you to check. It
  holds a large, distinct subject such as a diver; a small fish among
  similar ones is easily lost. The window can also be placed by hand at
  chosen times (keyframes): a tap puts its middle there, a drag moves it
  from wherever the finger starts, its frame too, so the subject stays
  in sight. A player goes a frame at a time, at half and double speed.
  On Windows, Linux and Android the window is placed by hand. Play has
  no sound.
- Color: a Play button under the live preview plays the video with the
  colour correction and the crop as they are set, so you see what a run
  will make of it before starting one. The overlays are hidden while it
  plays and come back when it stops; there is no sound. On Android it
  plays with fewer frames.
- Color: "Auto" in the profile list chooses the correction for each
  photo from the picture, set from the owner's own choices among
  versions of 192 photos. A deep photo with little red left gets
  `punchy` as it is. A photo that still has red (shallower, or lit by a
  lamp) keeps more of that red, so reefs and fish come out less grey,
  without the green tint that leaves in the parts short of red; a
  bright frame is not washed out. What was chosen for each photo is
  written to the app's log. Videos are corrected with `punchy` under
  Auto.
- Windows: the app's own video engine, "Windows (Media Foundation)",
  writes the videos of the Color and Resize pages on the graphics card,
  several times faster than FFmpeg (a 10-second 4K clip in 4 seconds
  where FFmpeg took 35, on a PC with an RTX 2060). It is used unless you
  choose FFmpeg under Video engine on the Settings page (a choice of
  FFmpeg made before stays). A video it cannot read or write is written
  by FFmpeg in the same run, and the run says so.
- Garmin logs: the heart rate of a chest strap that stores its beats
  during the dive and hands them to the watch afterwards is now read, so
  the Log Viewer's heart rate column and the overlays' heart rate field
  show it. Heart rate that the watch logs itself was already read.
- About: a problem can be reported by mail. "Mail the report" copies the
  report and opens a mail to contact@uwmedia.app to paste it into; the
  address is shown on phones and computers alike.
- Color: a run warns first when the app uses an FFmpeg older than 9,
  whose videos come out with shifted colours; About says it too. The
  downloads ship FFmpeg 9.
- Intel Mac, Linux on ARM: the Settings page says that FFmpeg and
  ExifTool are not included in these downloads, and how to install them.

### Changed

- Dive Logs: a dive fetched from Garmin no longer has a number before
  its name. The number was the dive computer's own count, which is not
  the one Garmin Connect shows (a dive that is 525 there could be 48
  here).

- Resize: one short line under the sizes in place of the long
  explanation; the details are behind the info mark beside it (the
  pointer over it, or a tap on a phone).

- Color Tuning: the reset beside a slider goes back to the value the
  profile shown has, not to the default profile's (a long press still
  gives that). The phone's sliders have the reset too.

- Color: the start and the end of the part to write each have their
  own buttons under the timeline: a second earlier or later (hold for
  one frame), and "here" to put that end at the frame shown, so a part
  can be set exactly by playing to the place and pausing.

- Settings, Video engine: the two are named "Native engine" (on
  Windows "Native engine (preferred)") and "FFmpeg", with one line
  under the choice; what each can and cannot do is behind the info
  mark beside it.

- Dive logs: many logs no longer slow the pages down. The app remembers
  each dive's times once and reads only the log of the dive a photo or
  video belongs to, where it read every log before. With a thousand
  long dives, opening the Color page or starting a run took the better
  part of a minute; it now takes about a second. The first read of new
  logs uses several processor cores, and the Dive Logs page shows how
  far it is ("Reading new dive logs: 1240 of 5000, about 3 min left");
  the Color page says the same under its preview. Logs can be imported
  and fetched while it reads. The Overlay Designer, the Log Viewer and
  the tank names' list work the same way: the Log Viewer lists a folder
  of thousands of logs at once and reads a dive when you select it.
- Phones: the app keeps at most about 300 MB of dives in memory (it was
  up to some 600 MB), as it now holds only the dives your photos and
  videos belong to.
- Dive Logs: the tank sensors are named here, below the logs, instead of
  on the Settings page (phones) and the Advanced page (computers).
- Color: a video has one timeline under the preview in place of two
  sliders: a ruler of times with a marker where the video stands, and
  the part to keep as a yellow band whose ends you drag, with its start
  and end times written on it. The same timeline is in "Follow a
  subject…".
- Color: the `vivid` profile is new: `punchy` with more vibrance and a
  red fill that eases off where the picture still has red. The old
  `vivid` differed little from `default` and was seldom the better
  picture. A profile of your own is not touched.
- Color Tuning on a phone: Exposure, which changed nothing, and Darkness
  are one Brightness slider: right brighter, left darker, never black.
  Each slider is one line with its value beside it, so all of them fit
  under the picture.
- Color Tuning: Red restore and Blue reduce on a phone now visibly add
  red and take blue away, along their whole length; before, Blue reduce
  did nothing and Red restore little. On a computer they are the new Red
  Push and Blue Push sliders. A profile you made before looks as it did.
- Privacy policy: says what the app sends now: the fetch from Garmin
  with your own key (to Garmin only, on your press), Bluetooth to a dive
  computer, and the report you mail yourself.
- Android: the About page has no "Updates" card. The app comes from
  Google Play, which updates it.

### Fixed

- Color, "Follow a subject…": the video written now has the window
  following the subject as set in the guide. The window stood still in
  the written video, so a portrait video showed the wrong part of the
  picture.

- iPhone, iPad and the Mac's own video engine: the colour of a clip that
  does not say how many frames it has is analysed on its real last frame,
  not the frame before it.
- Color Tuning, iPhone: the photo picked is named as in Photos
  ("IMG_1234.HEIC") rather than by a long temporary name, and is the
  original, not a copy made again as a JPEG.

## [0.1.6] - 2026-11-27

### Added

- About: the build number is shown when the mouse rests on the version
  (a long press on a phone), and it is in the report, to tell two builds
  of one version apart.
- Overlays: two TUSA dive computers, the TC1 (its Normal and Simple
  displays) and the DC Solar Link (IQ1204), each on a picture of the
  computer. The layouts follow the owners' manuals; the TC1's Simple
  display also follows a picture of that display.
- Tank Sensor Names: a sensor can have a second name for sidemount
  overlays and be marked as worn left or right. "Micke01" on a backmount
  overlay can be "Left" on a sidemount one, and the left tank is always
  shown as the left one, whatever the order of the list.
- Tank Sensor Names: each sensor says in how many of your dives it is and
  when it was last used, so you can tell which sensor is which tank.
- Tank Sensor Names: with imperial units a tank's size is given in cubic
  feet at its rated pressure.
- Watermarks (Mac): "Add picture…" and the editor's "Sample picture…"
  offer the photo library beside files, as the other pages do. Before,
  a logo or a sample kept in Photos had to be exported to a file first.
- Watermarks: a watermark has its own size for portrait photos and
  videos, as it has its own place there. Show Portrait in the editor and
  move the size slider; until you do, it keeps the landscape size.

### Changed

- iPhone: the app opens on its own dark background, without the white
  flash before the first page.
- Settings: the folders under "Locations" and the tank names' file are
  shown as "UWMedia's own folder › layouts" while they are in the app's
  own folder, in place of a path too long to read. Hover for the path.
- About, Mac App Store: the "Third-Party Licenses" card no longer lists
  FFmpeg and ExifTool as "not found". The store's app does not use them,
  so there was nothing to find.
- Tag Editor (phones): the corrected copies are saved where "Save to…"
  says, an album you choose or a folder in Files, as on Color and
  Resize. Before, it could only make a new album.
- iPhone: the About page no longer has "Check for updates"; the App
  Store updates the app, when it is there.
- Tank Sensor Names (Settings on a phone, Advanced on a computer): a
  simpler window. It lists the tank sensors of the Garmin dive logs on the
  Dive Logs page, with no log files to pick or folder to scan; the order
  is changed by dragging. The buttons to scan logs, add a serial by hand
  and remove a sensor are gone.
- Dive logs: the app reads each dive log once and remembers it while it
  is open, for every page. The Log Viewer, the Overlay Generator, the
  Overlay Designer and Color no longer read all the imported logs again
  each time; only a new or changed log is read. The first read is also
  faster, as several logs are read at the same time.
- Phones, Watermarks: one "Add picture…" button, which asks whether the
  picture comes from the photo library or from Files, where there were
  two buttons.
- Color Tuning: the profiles that come with the app ("default", "vivid",
  "punchy") can no longer be changed. Move the sliders and save them as a
  profile of your own; your own profiles are saved over as before. A
  profile of yours that has one of those three names is no longer used:
  save it under another name.
- Watermarks: a watermark can lie closer to the picture's edges. The
  margin is a quarter of what it was, so a watermark already placed
  against an edge or in a corner moves outward a little.
- Phones, Color: the preview is larger when the phone is held on its
  side.
- Phones, Resize: "Output files" lists the file names alone, without the
  folder.
- Phones, Tag Editor: "Pick photos and videos" asks whether they come
  from the photo library or from Files, as on Color and Resize, so the
  dates of what a camera card or a cable copy left on the phone can be
  changed too.

### Fixed

- Android: the last buttons of a page are no longer partly under the
  system's bar at the bottom (Tank Sensor Names, Dive Logs, Color
  Tuning).
- Android: the notification of a run shows how far the run is, as the
  page does. It only said that the app was working.
- Android: UWMedia is offered for a dive log in more places: a .fit,
  .uddf or .ssrf file is now also taken by its ending, and a Garmin .fit
  that Android takes for another kind of file. Sharing a log to UWMedia
  works; some file managers may still not offer the app for a tapped
  file.
- About, "Report a problem": the log now says how long the app's start
  took step by step, which tool runs were slow, and what was still
  going when the app was closed. It helps to find why an app is slow to
  start or to close.
- Windows: the window closes at once when you click the close button.
  Before, it could stay on the screen for more than ten seconds while
  the app shut down.
- Color: the watermarks to tick start under the "Watermarks" label, in
  line with each other.

## [0.1.5] - 2026-11-24

### Added

- Color: a new profile, "punchy", for pictures with more colour and
  contrast, closer to what is posted on Instagram and Facebook. The
  reef, corals and fish get warmer and stronger colours while the water
  stays as blue as with "default". It works for photos and videos.
- Color Tuning: two new sliders, Vibrance and Contrast, to set how much
  colour and contrast a profile of your own adds.

### Changed

- Color: the "subtle" profile is no longer bundled; the choices are
  "default", "vivid" and "punchy". A "subtle" profile you saved yourself
  stays.
- Color: an overlay you add starts at its dive computer's real size
  beside the others. A Descent X50i is now wider than a Perdix, as on
  the arm, where it was drawn a third narrower; the Shearwater handsets
  start a third smaller than before and the Garmin and Suunto ones
  larger. Overlays already placed keep their size, and any overlay can
  still be dragged larger or smaller.
- Overlay Generator: the overlay videos and pictures follow the same
  real sizes, so an X50i overlay is larger than before and a Perdix one
  smaller. An overlay made earlier has the old size; make it again if
  you mix old and new ones in one edit.

### Fixed

- Overlays, Shearwater Perdix 3 (Main with one tank or sidemount): the
  "T1" or "MAX" label is no longer written over the safety stop's time.
  With sidemount the GTR and SAC numbers stand clear of "T2".
- Overlays, Shearwater Perdix 2 (Main with sidemount): "GTR" stands
  clear of the tank picture beside T1, and the yellow box of a low tank
  pressure no longer reaches up into the tank picture.

## [0.1.4] - 2026-11-23

### Fixed

- Windows: Color and Resize no longer fail with
  "FFmpeg Error" when Windows cannot give ffmpeg its older video
  decoder, as on a PC where a second user is logged in. A run that
  fails with the graphics card's decoder is now tried once more without
  it, and Color is a little faster on H.264 video.
- Mac: a run no longer slows down when UWMedia is behind other windows.
  Color with overlays and the Overlay Generator took up to five times as
  long there as with the app in front; the Mac also stays awake until a
  run of Color, Resize or the Overlay Generator has ended.

## [0.1.3] - 2026-11-22

### Added

- Color: with several photos picked, the slider under the live preview
  steps through them, so each photo can be looked at with its color
  correction and overlays before the run. It names the photo shown,
  "DSC08854.JPG · 3 of 679".
- Color, on a computer: under the output the page says how much room
  the results will take, about, and how much is free on that disk. When
  they will not fit it warns, and Start asks before going on. A run
  that fills the disk anyway stops with a plain message.

### Changed

- Color: the progress of a run shows the whole run first (one bar, the
  files done and the time left) and then the one file in progress,
  instead of two bars and a line naming every file being worked on.
- Color: the time left of a run is worked out from the sizes of the
  files, the pace of the files just finished and how far the videos in
  progress really are. Before, every file counted the same, and with
  videos of different lengths the figure stayed far too high.
- Color: a photo named by its date ends in the hundredths of a second
  instead of the milliseconds ("20261107_105639_23.jpg", before
  "…_233.jpg"). Two files of a run that would still get the same name
  are numbered "_1", "_2", and one never writes over the other.
- Color and Overlay Generator, on a computer: with several files picked
  the source line shows how many there are and their folder ("679 files
  in ~/DivingMedia/…/photo") instead of listing the first names.
- macOS: the download is a disk image (.dmg) instead of a zip: open it
  and drag UWMedia to Applications. The image is signed and notarised
  as the app is.

### Fixed

- Color, on a computer: the window no longer stands still for seconds
  when a run of many photos starts; the photos are written in the
  background.

## [0.1.2] - 2026-11-22

### Added

- Color, on a computer: "Before and after" writes the original and the
  color corrected picture in one, split left and right, above and below
  or diagonally, with the overlays on both sides. A video's comparison
  is ten seconds at most; the file is named "… compare".
- Color, on a computer: a photo can be written as a four-second wipe
  video in which an edge moves across the still photo and uncovers the
  color corrected picture.

## [0.1.1] - 2026-11-21

### Changed

- macOS: the download is signed with a Developer ID and notarised by
  Apple, so it opens without a Gatekeeper warning.
- Android: Color analyses a video at the exact frames and reads their
  colours as the computers and the iPhone do, so a phone's correction
  of a clip comes much closer to the desktop's.

## [0.1.0] - 2026-11-21

### Added

- About: UWMedia's own MIT licence is in the app, first in "Open-source
  licenses", instead of a pointer to the repository.
- Dive Logs, on a computer: drop log files, a Garmin zip or a whole
  folder on the page to import them, as with "Import logs…".
- Overlay Designer and Dive Profile Builder: "The imported logs" opens
  the logs kept on the Dive Logs page, so a log need not be looked for
  again on disk.
- Color: drag a watermark on the preview to move it for this session's
  runs, for example off a diver's face; "Put back" returns it to the
  place set under Settings, which is not changed.
- Overlay Designer, on a computer: checkout mode for working on the
  built-in templates. A development build started with
  `--dart-define=UWMEDIA_CHECKOUT=true` from a checkout of the source
  saves a built-in page straight into the source's templates. An
  installed app is unchanged.
- Color: write only a part of a video, on a computer too. With one
  video selected, drag the two ends of "Part to write" under the preview
  to where the part starts and ends (the preview follows), for the ten
  seconds worth sharing of a long video. When an end is let go the
  slider shows the part with 5 seconds before and after it, so it can be
  set finely; drag an end into those seconds to make the part longer.
  The slider above it goes over the part alone, so a frame is easy to
  find.
- Color: zoom in on a part of the picture, for a photo or a video, for
  landscape and for portrait. With one file selected, choose the shape
  above the preview ("As shot", "Portrait 9:16", "Landscape 16:9",
  "Square 1:1" or "Portrait with bars"), then zoom in on the preview
  itself with two fingers (on a computer: the slider under it, or a
  pinch on the trackpad) and drag the picture to the part to keep. What
  the preview shows is what is written. A landscape video can so be cut out of an upright one. The overlays and
  the watermark are laid on the part kept. A run of several files
  writes each as it is.
- Color: the app's icon moves on the preview while a photo or a video is
  being read, so a slow first picture does not look like nothing
  happened.
- About: "Report a problem" makes a report of the app's version, the
  system and what the last runs said, to copy (or save, on a computer)
  and send when something goes wrong. Nothing is sent by the app itself.
- Windows, macOS and Linux downloads: FFmpeg and ExifTool come inside
  the app, so there is nothing else to install. The About page says
  which versions.
- Settings (Mac): "Video engine" chooses what writes the videos of the
  Color and Resize pages and of the Overlay Generator (ProRes 4444 with
  transparency, HEVC): FFmpeg as before, or macOS's own engine, which
  is faster and leaves the Mac free for other work. FFmpeg stays the
  choice until you change it. macOS's engine reads no MKV or AVI.
- iPhone, iPad and macOS's engine: a result keeps its camera's maker and
  model also when the camera wrote them in a place of its own (Sony,
  DJI).
- iPhone, iPad and macOS's engine: a 10-bit video stays 10-bit (HEVC
  Main 10) when it is colour corrected, overlaid or resized, where it
  came out 8-bit before. Copies for sharing are 8-bit H.264 as before.
- Color and Resize (phones and tablets): "Save to" takes an album of
  your choosing ("An album in Photos…"): type its name, or on the iPhone
  tap one of your albums. It is remembered for both pages and the next
  start. "A new album in Photos" is no longer a choice there.
- Watermarks: drag a watermark to where you want it, on a sample picture
  of your own, instead of choosing one of nine places (the list of places
  is gone). Put a finger anywhere on the picture and the mark follows; it
  still snaps to the edges and the middle. Landscape and portrait photos
  and videos each have their own place.
- Watermarks: a watermark can be for landscape photos and videos only,
  or for portrait ones only, so that you can have one mark for each
  ("Put it on landscape / portrait photos and videos" in its editor).
- Overlays: the simple row and column (Generic → Simple) now come for a
  sidemount pair too: choose "Sidemount" and both tanks show, each under
  its own name.
- Overlays: "Two rows for portrait" under Generic → Simple, dark and
  light: the same values in two rows with large letters, across the
  bottom of an upright photo or video, where the one-row overlay gets
  small.
- Watermarks: several watermarks on the same photos and videos (a logo
  and a name, say): tick the ones you want on the Color and Resize pages.
- Watermarks: a text watermark can have any colour, not only the four in
  the list.
- Watermarks (computers): the sample picture you place a watermark on
  can be a video too; its middle frame is shown.
- Color and Resize (Android): "Save to" lets the results go into a
  folder you pick instead of a new album in the gallery, as on the
  iPhone. Not yet tried on a phone.
- Color and Resize (iPhone, iPad): "Save to" lets the results go into a
  folder you choose in Files (on the phone, iCloud Drive or a drive)
  instead of a new album in Photos. The choice is remembered for both
  pages.
- Dive Logs (desktop): the page the phones have. Import your logs (a
  Garmin "Export Original" zip as it is) and they are kept in the app, so
  the Color page and the Overlay Generator find the dives without a folder
  being set up first.
- Color and Resize (phones and tablets): "From Files" beside the library
  pick, for photos and videos that a camera card, a drive or a cable copy
  left in the Files app (iOS) or a folder (Android) and that are not in
  the photo library.
- Overlays: VSAC (gas use in litres a minute) is worked out for dives
  whose log has tank sizes and pressures but no VSAC of its own (UDDF,
  Subsurface, Suunto), so the X50i and other VSAC fields show a value
  instead of `--`.
- Tank Sensor Names: each sensor can have a tank size in litres, so
  Garmin dives whose watch did not log VSAC get one from the transmitter
  pressures (and any log without sizes of its own).
- Overlay Designer: the sample dive has SAC and VSAC, so those fields can
  be checked in the preview.
- Overlay Designer: arc gauges and segment bars under Add element. An arc
  fills a circular track by a value (NDL, time to surface, tank pressure),
  with optional divisions; a segment bar lights a stack of segments by a
  value (an ascent-rate bar, 2 m/min a segment). Set their range, angles,
  segments and colours in the inspector.
- Overlay Designer: a text element can sit on a filled Box of its own
  colour (a Nautic's stop timer); empty the Box field for none.
- Dive logs: Suunto app dive exports (.json, from the EON Steel / EON
  Core, Nautic, D5 and Ocean) open in the Log Viewer, the Overlay
  Designer and the Dive Profile Builder, with the computer's own no-deco
  time, time to surface, ceiling, tank pressures (also sidemount), gas
  time, gas switches and alarms. Other JSON files in a log folder are
  ignored.
- Dive Profile Builder: an opened Suunto export brings its gases, tank
  sizes and gas switches into the plan.
- Overlays: templates for the Suunto EON Steel Black and EON Core, laid
  out from Suunto's product photos and the manuals: the Classic grid with
  its ascent bar and no-deco scale, Classic (CCR), Prominent with its
  no-deco arc, Prominent: tank, Graphical and the Gauge timer. The arc
  turns orange with the ascent time in deco and yellow with the stop
  counter at the safety stop.
- Overlays: templates for the Suunto Nautic: the Main Screen with its
  cells, the amber safety-stop pill, the orange DECO tag and the red
  warning panel, in single-tank and sidemount variants (both tanks'
  pressures with their bars), and an NDL / TTS, ppO2 / MOD page. The Dive
  Profile Builder can pose as the EON Steel Black, EON Core and Nautic.
- Overlays: Suunto colours and alerts from the manuals: the NDL, PO2, tank
  pressure and ascent-rate colours, the safety stop counted between 2.4
  and 6 m on dives over 10 m, the deco window and its 0.6 m safe margin,
  and the device's own pop-ups (Ascent speed, Ceiling broken, pO2 high,
  Tank pressure, CNS 80%, Change gas…). A custom overlay can borrow them
  by picking Suunto as its rules.
- Overlays: a Main: AI page for the Shearwater Peregrine TX (gas, T1
  pressure with its bar, GTR) and the Perdix 3 (T1 in the top slot, gas,
  GTR and SAC), so a dive with a tank transmitter shows its tank and gas
  time on the main screen instead of an info page.
- Overlays: the Shearwater Teric and Tern pages show the ascent-rate
  arrows beside the depth with the rate as a number (m/min or ft/min), as
  the watches do.
- Overlays: on the Shearwater Peregrine TX, Perdix 2, Petrel, Teric and
  Tern a deco stop reads "6m 2min" with the units small and in blue, as on
  the real screens.
- Overlays: the Garmin Descent Mk3i pages show the watch's alerts
  ("Approaching NDL", "PO2 is high", ...) from the dive log, the message
  alone on the screen; before, the Mk3i showed no alerts at all.
- Overlay Designer: the sample sidemount dive lets the two cylinders
  drift over 35 bar apart before the first change, so the tank-switch cue
  (the Perdix box, the X50i's blue pressure and arrows, "Breathe from ...")
  can be checked without a log.
- Resize: your watermark on the copies. Choose it under "Watermark" on
  the page; it is the same choice as on the Color page.
- iPhone and Android: Settings → My overlays lists the overlays you have
  imported, each with Remove.
- Android: the notification of a run has a Stop button and shows how far
  the whole run is ("File 3 of 7"), not only the current video.
- Color: "Output size". Colour-correct, add overlays and make the video
  small in one run: choose a resolution or a copy for WhatsApp or
  Instagram / Facebook. With a cropped portrait size the preview shows
  the part that is kept, a slider moves it, and overlays and the
  watermark are placed on that part. On the computer and on the phones.
- macOS: Apple Photos beside the folders on the Color, Resize and Tag
  Editor pages. "From Photos…" opens the Photos picker for the source,
  and "Save into Photos" puts the results into a new album instead of a
  folder. The originals in Photos are left as they are.
- Resize: copies for sharing. Switch on "WhatsApp", "WhatsApp, portrait"
  or "Instagram / Facebook, portrait" and the run also makes small H.264
  copies that play wherever you send them, each with its size in
  megabytes shown beforehand.
- Resize: portrait copies of landscape video. Choose "Cropped" and drag
  the window on the preview to the part of the picture to keep, or "Whole
  picture, with bars". On the computer and on the phones.
- Overlays: six simple ones for every dive computer, under Generic →
  Simple: a row along the bottom, a column in the corner and a compact
  box, each dark or light. They show depth, dive time, NDL (the deco stop
  while in deco) and, on the row and the column, temperature, gas and tank
  pressure. On the computer and on the phones.
- Android: a run goes on when you switch to another app or the screen
  goes off. A notification shows that UWMedia is working and how far the
  current video is; tap it to come back.
- iPhone and Android: your own overlays from the Overlay Designer. Export
  the page as a zip on the computer, send it to the phone and open it with
  UWMedia (or pick it under Settings → My overlays); it is then offered on
  the Color page beside the bundled ones.
- Watermarks: put your own logo (PNG or JPEG) or a line of text on every
  photo and video the Color page makes, with or without a dive log. Add
  them under Settings → My watermarks, with a corner, a size and an
  opacity that fit any picture shape, then choose one on the Color page;
  the preview shows it.
- Color: the preview shows the colour correction of the chosen profile,
  not only the overlays, so the result is seen before a run. Press and
  hold the preview to see the picture as the camera took it, and let go
  to see the correction again.
- Resize: each size says about how many megabytes the video will be, so
  the one that fits a message or an upload can be picked before the run.
- Resize (desktop): several videos can be picked for one run; each is
  made into the chosen sizes that are not above its own.
- Settings (desktop): the dive-logs folder is one setting for the whole
  app. Set it on the Color page, the Overlay Generator or under Settings →
  Locations, and every page uses it.
- macOS: the app is "UWMedia" (`org.christersson.uwmedia`) and runs
  outside the App Sandbox, so the file dialogs and ffmpeg work and it
  shares its settings, profiles and templates with the Python app. The
  other platforms carry the same name and id.
- App: the page menu of the Python app, as a rail on a wide window and a
  menu on a narrow one; pages not yet built say so. Phones and tablets
  list only their pages.
- Convertion (desktop): downscale a video to 1080p, 720p, 480p and 360p in
  one go, with the file names shown before the run, a progress bar with
  the time left, Stop, and the date and timezone carried over to each
  file.
- Tag Editor (desktop): a folder's photos and videos with their four date
  tags, DJI's corrected dates, Write, Revert, "Update All (DJI)", one
  timezone for every file of the folder (after a question), and a
  viewer of all of a file's tags with a filter.
- Tag Editor (desktop): "Shift all files" moves the date of every photo and
  video in the folder by the same hours and minutes, for a camera whose
  clock was wrong, optionally giving them a new timezone offset; files
  that could not be written are named afterwards.
- Color (desktop): colour-correct a folder of photos and videos, or one
  file, and burn in overlays for the dive of the moment each was taken:
  a live preview of the first file with the overlays you add from the
  bundled and your own templates, moved and resized with the mouse; the
  clock offset between camera and dive computer, nudged or set from the
  dive time the computer shows in the frame; naming, "Skip if target
  exists" and hardware encoding; up to four files at once with progress,
  the time left and Stop.
- Dive Profile Builder (desktop): build a made-up dive for testing
  overlays: set the scale, click waypoints into the chart and drag them,
  give gases depth ranges, end the dive with its safety or deco stops,
  hover for depth, gas, PO2, NDL or deco, CNS and tanks, and save it as
  UDDF, Garmin FIT or Subsurface XML; open such a log again to edit it, or
  import another log as a plan. Open circuit, sidemount and CCR.
- Overlay Designer (desktop): edit an overlay page on its skin: pick it by
  brand, computer, page and tank setup; click, Cmd/Ctrl-click or drag a
  box to select elements, drag or nudge them with the arrow keys, snap to
  a grid and to each other, align, distribute, resize, copy and paste,
  undo and redo; every element's look in the inspector; add text, labels,
  badges, tank icons, the depth graph, tissue bar, ascent chevrons,
  notices and tank switch arrows; preview on the dummy dive at any time or
  in a forced state, played at 10x, in metres or feet, in Design view or
  on a full frame. The bundled pages are read-only: Save as makes your
  own copy, and New custom starts a page on your own image or a rounded
  rectangle. A page you save is offered at once on the Color and Overlay
  Generator pages.
- Overlay Designer (desktop): under More, put a photo or video behind
  Frame preview and scrub through it, load dive logs and see the sample
  for each moment (with the hours between the camera's and the log's
  clocks), preview a loaded dive on its own, look at the raw data of the
  sample shown, and export a page as a zip or import one as a new page.
- Tag Editor (phones and tablets): pick photos and videos from the library
  and see their dates and timezone offsets; set one file's date, or shift
  them all for a camera whose clock was wrong; the corrected copies are
  saved into a new album, and the originals stay as they are.
- Dive Logs (phones and tablets): import your dive logs (Garmin .fit, or
  the zip Garmin Connect's "Export Original" gives; Shearwater and
  Subsurface exports, UDDF), see their dives, remove a log; with
  step-by-step help for getting the logs off Garmin Connect and
  Shearwater Cloud.
- Dive Logs (phones and tablets): "Open with UWMedia" and "Share to
  UWMedia" for a .fit, .uddf, Subsurface or Shearwater file (or Garmin's
  zip) from Files, Mail or the browser: the log is kept and the Dive Logs
  page opens with it listed.
- Color Tuning (phones and tablets): pick a photo and tune a colour profile
  with one slider per stage (blend, red restore, blue reduce, de-haze,
  exposure, darkness, sharpness), the original beside the result; save it
  for the Color page.
- Color (phones and tablets): pick photos and videos from the library, colour-correct
  them and burn in overlays for the dive of the moment, matched against
  the logs kept in the app; the same live preview with the overlays moved
  and resized by touch, and the same clock offset, as on the desktop. The
  results go into a new album; the originals stay as they are. The screen
  stays on while a run goes.
- Convertion (phones and tablets): downscale a video from the library to 1080p, 720p,
  480p or 360p (HEVC), each saved into a new album with the video's date.
- Color Tuning (phones and tablets): a video's frame can be the sample, as
  well as a photo.
- iPhone: photos picked from the library come as the files they are, under
  their own names: an HEIC stays an HEIC and a corrected copy from the Tag
  Editor keeps the picture untouched (before, every photo was compressed
  again as a JPEG on the way in).
- iPhone: an export that iOS interrupts (the screen locked, the app left)
  starts again when you are back in the app, and says so if it cannot.
- Windows: the app is `uwmedia.exe`, named "UWMedia" in its window and
  file details.
- Settings (phones and tablets): metric or imperial units, the default
  colour profile, how output files are named, hardware encoding, and the
  names and order of your Garmin tank sensors, read from logs you pick.
- About: the app's version, a check for a newer release, the licence,
  the ffmpeg and exiftool in use, the overlay fonts and every open-source
  licence, and the links.
- Advanced (desktop): metric or imperial units for the whole app, the
  folders of your layouts, templates and colour profiles, the ffmpeg and
  exiftool the app uses (checked before they are taken), and the tank
  sensor names with their order, filled from a folder of Garmin logs.
- Overlay Generator (desktop): render overlays on their own, to lay over
  footage in an editor: for every video and photo of a folder, matched to
  its dive, or for a whole dive of one log file; as transparent ProRes
  4444, a PNG sequence or video on black, at the template's size, 4K or
  the full frame, with progress for each overlay and for the batch.
- Overlay Generator (desktop): a custom layout can also be one of the
  older `.zip` HUD packages (a layout with its skin image), as in the
  Python app; the outputs are named after the zip.
- Color Tuning (desktop): load a sample picture and see it corrected
  beside the original while you move the 26 colour sliders; start from
  any profile, reset a slider, and save the profile or a new one for the
  Color page.
- Log Viewer (desktop): open dive log files or a folder and see every dive
  as UWMedia reads it: the fields, tanks and sensors, the depth profile,
  a rebreather's PO2 strip, the events and every sample with a filter.
  Garmin logs get "Adjust time" for a wrong dive computer clock and
  "Merge" for a dive split in two; both save a new file.

### Changed

- Computers: the ffmpeg in the download is now the same version, 9.0.2,
  on Windows, macOS and Linux, built by the project itself with its
  source published beside it; your own ffmpeg still works in its place.
- Computers: until a folder has been picked in it, a dialog for photos
  and videos opens in your Pictures folder and one for dive logs in
  Downloads, where an export lands, instead of your home folder.
- Windows: the app comes as an installer (`UWMedia-windows-x64-<version>-setup.exe`)
  instead of a zipped folder; it installs for you alone or, with
  administrator rights, for everyone, with a Start menu entry and an
  uninstaller.
- Color, computers: a long clip's colour fades are prepared several at
  once, so a run gets to the encode sooner, and Stop ends it within
  about a second while they are prepared (it waited until all were
  done).
- Overlays: a photo or video from the surface before the descent, after
  the dive computer started the dive, shows the overlay with the depth as
  "--" until you go down (it showed 0.0 m).

- About: "Report a problem" now also tells what the Tag Editor wrote or
  could not write, the logs imported or removed on Dive Logs, and each
  file saved into Photos or a folder on a phone, so a problem there can
  be reported too.
- Color, Overlay Generator: in a video, a flashing value now really
  flashes, half a second in its warning colour and half a second not, as
  on the dive computer: a depth above a broken deco ceiling, a ppO2 out
  of range, a tank at its critical reserve, the fastest ascent rate. A
  photo keeps the warning colour. Before, a flashing value stayed in its
  warning colour in a video too.
- Mac: "Save to…" → "An album in Photos…" on the Color, Resize and
  Overlay Generator pages asks which album, as on the iPhone: one of
  your albums, or a new name. The album is remembered; before, the entry
  asked nothing and made a new album for each run.
- Color, Overlay Generator: a run starts at once instead of reading
  every dive log again first; it takes the dives the page has already
  read. A log added or changed since, or other tank names, is still
  read again.
- Color: a video now gets the same colours as a photo with the same
  profile. The video's colour correction carried the profile's
  sharpening in a way that sharpened nothing but moved some colours a
  little; videos are still not sharpened.
- Phones: an overlay zip opened with UWMedia or shared to it is no longer
  added, since a phone has no way to remove it again. Overlays are added
  on a computer.
- Color, "Output size": a list of sizes only, in its own card. Whether
  the videos are written as shot or in portrait is chosen above the
  preview, and works with every size, the videos' own included.
- Resize (computers, FFmpeg): with "Hardware acceleration" on the source
  is now decoded by hardware too where that is safe. A 4K HEVC clip from
  an action camera that took four and a half minutes to bring to 1080p
  takes half a minute.
- Color (phones and tablets): an upright photo or video no longer fills
  the screen; the preview takes at most about two fifths of its height.
- Settings (phones and tablets): "My overlays" is gone from the page.
  An overlay zip from the Overlay Designer is still added by opening it
  with UWMedia or sharing it to the app; an added overlay cannot be
  removed in the app for now.
- Dive Logs: the page opens at once. Each log is read when it is
  imported or changed, not every time the page is opened.
- Color: "Resize…" opens the output size, and for a portrait size the
  crop window, dragged on the picture as it was on the Resize page. The
  overlays and the watermark are laid on the part that is kept, so the
  crop belongs here.
- Resize: one list of sizes. WhatsApp, WeChat (new) and Instagram /
  Facebook stand beside 1080p to 360p and keep the video's shape; the
  crop and the portrait copies have moved to the Color page.
- Color, Resize, Color Tuning (phones and tablets): one button to pick
  photos and videos, which asks whether from the photo library or from
  Files, instead of two buttons.
- Color: each added overlay has its own remove button, and the list takes
  only the room of its overlays. "Add Overlay" opens on the overlay you
  added last time instead of starting from the first brand.
- Color, Resize, Overlay Generator (computers): the photos and videos
  are chosen with one button, as on the phones: one file or several at
  once, or on a Mac the Photos library. A "Save to…" button chooses where
  the results go (a folder, or on a Mac a new album in Photos), and the
  place chosen stands under it. Paths are no longer typed.
- Color, Resize, Tag Editor (Mac): after you pick from the Photos
  library the page says "Fetching … from Photos…" until the files have
  come, which takes a while for ones still in iCloud. "Cancel" beside it
  gives the pick up.
- Overlay Generator (Mac): photos and videos can be picked from the
  Photos library, and the overlays can be saved into a new album in
  Photos (not for a PNG sequence, which is a folder of frames), as on
  Color and Resize.
- Tag Editor (computers): one "Choose photos and videos…" button, as on
  Color and Resize: files picked one or several at a time, a folder, or
  on a Mac the Photos library. Picking single files is new.
- Log Viewer: one "Open dive logs…" button: files, a folder, or the
  logs you have imported on the Dive Logs page, without looking for
  where they are kept.
- Color Tuning (Mac): "Load Image…" can take the sample photo from the
  Photos library.
- Color and Resize (phones and tablets): the place the results are saved
  to stands under the "Save to…" button instead of on it, so the button
  stays short.
- Dive logs (computers): the pages read only the logs imported on the
  Dive Logs page; the dive-logs folder is gone from Color, the Overlay
  Generator and Settings. If you had a folder set, the Dive Logs page
  offers to import its logs once.
- Color, Overlay Generator: a button says whether your photos and
  videos have their dive logs: green when every file is matched to a
  dive, orange when some are not, red when none is. Press it for the
  list of the files with the dive each was matched to. The separate
  "Dive Logs…" button is shown only while no log is imported; from the
  list it is one press away when a file has no dive.
- Overlay Generator: an overlay for a whole dive is made from a dive
  chosen in a list of your imported logs, instead of a log file.
- Color (computers): the clock offset is one line showing the offset
  set, opened when you want to change it, as on the phones, and the
  preview's box starts level with the "Color correction" box beside it.
- Overlay Generator: the overlay picker starts on the overlay you added
  last time instead of the first brand.
- Color (computers): a long video is analysed several times faster (under
  a minute instead of six for a 16-minute 4K clip), starts encoding at
  once instead of after a wait of minutes, and needs far less memory and
  temporary disk space while it runs.
- Color (phones and tablets): the clock offset is one line showing the
  offset set, opened when you want to change it, and the count of dive
  logs is gone, so the page is shorter.
- Resize (phones and tablets): the output sizes stand in two columns.
- Color Tuning (phones and tablets): one large picture instead of two
  small ones (press and hold it to see the original). It stays in view
  while you scroll the sliders, and Save asks whether to overwrite the
  profile or save a new one.
- Color: a video whose colour changes along the way now moves smoothly
  from one correction to the next, on computers, phones and tablets.
  Before, the colour jumped every two seconds where the light kept
  changing (a descent, a swim towards the surface). On a computer such a
  video takes about as long to write as one with a single correction.
- App icon: the UWMedia icon of the Python app on every platform, instead
  of Flutter's placeholder.
- Color (phones and tablets): picking the photos and videos comes first
  on the page, above the preview, instead of far down under the settings.
- Color (phones and tablets): Start stays at the foot of the screen
  wherever the page is scrolled to. While a run goes the page shows only
  the picture, the progress and Stop; afterwards how it ended stands above
  Start and its messages are in a "Last run" card at the end of the page.
- Resize (phones and tablets): the same. Start stays at the foot of the
  screen; while a run goes the page shows only the video's name, the files
  being made, the progress and Stop; afterwards how it ended and how long
  it took stand above Start.
- Dive Logs (phones and tablets): the kept logs are listed by month, the
  newest month open and the others folded, so a long list stays short.
- Color: when no dive matches the file, the preview says which time the
  logs were searched for, so a camera clock that is hours off (or a
  missing timezone) is seen at once.
- Desktop: the window opens at a size that fits the screen (most of it,
  at least 1280 x 800) instead of a small one, remembers its size, place
  and whether it was maximised, and cannot be made smaller than 1100 x
  720, the least the pages fit in. A window left on a screen that is gone
  opens on the main screen again.
- App: the "Convertion" page is now "Resize", and the desktop's "Advanced"
  page is "Settings", as on the phones.
- Color: photos are colour corrected about ten times faster (a 25-megapixel
  photo in about two seconds instead of twenty), with exactly the same
  result, and the page stays responsive while they are.
- Color, Color Tuning: the preview's colour correction is drawn by the
  graphics card, so scrubbing through a video and moving a tuning slider
  show the corrected picture at once instead of after half a second.

### Fixed

- Android: a video converted from a camera that records uncompressed
  sound (PCM) now plays with sound on the phone; the sound was kept but
  in a form phone players do not play.
- Android: picking a large video in Files (a camera clip in a cloud folder,
  for example) no longer closes the app.
- Color, Windows: the colour-corrected preview of a photo or a video
  frame is no longer upside down (Color Tuning's was right only when
  sharpening was on). The files written were never affected.
- Overlay Designer, on a computer: the design view is sharp on a screen
  scaled to 125 or 150 % (as is usual on Windows); it was drawn at
  fewer pixels than shown and blown up, so text and lines looked coarse.
- Color, phones: the page shows at once when the app starts; with many
  dive logs kept in the app it stayed empty for several seconds (about
  8 s on an iPhone with 119 logs) while they were read. It now says
  "Reading the dive logs…" until they are.
- Color and Overlay Generator, computers: a long clip on a nearly full
  disk stops at once saying how much room the run needs and how much is
  free, instead of filling the disk (about 1.4 GB an hour of clip).
- Android: a dive log picked on the phone keeps its own name; the
  picker passed a `.fit` log on as `.bin`, and Dive Logs refused it as
  "not a dive log". A FIT log saved under another name is now also
  known as FIT by its contents, and kept as `.fit`.
- Color: removing the file while a part of a video was set no longer
  leaves the page with an error.
- Windows: a folder under your home folder is shown short, as `~\…`,
  as it is on a Mac (the whole path was shown).
- Overlay Designer, Windows: your own pages with tank variants (single
  tank, sidemount) open; they said the page's file was missing.

- Dive Logs: the same dive in two logs (a log imported twice under
  different names, or one dive exported in two formats) is listed once.
  The other log says which log holds the dive, and the month's count
  no longer counts it twice.
- Overlays, Garmin Descent X50i: the tank icons on Main and CC stand level with
  the foot of the pressure digits; they hung a little below them.
- Color: on a computer the live preview keeps the picture's own shape,
  and the box around an overlay sits on the overlay. The picture was
  stretched to the width of its card, so the box drifted off the overlay
  the further right it was moved, and the overlay lagged the mouse.
- Color Tuning: the sliders open at the values of the profile shown. They
  were at other values for Sharpness and Darkness, so the preview did not
  show what a run with that profile does.
- Windows: a long clip whose colour changes often no longer risks a run
  that will not start because its command is too long.
- Color and Overlay Generator: a photo or a part of a video taken more than
  a minute before or after the dive shows "--" in the overlay, where it
  showed the dive's first or last values (a photo on the boat half an hour
  before the dive looked as if taken under water).
- Mac: what is picked from Photos no longer fills the disk. A page's
  copies of its earlier pick are removed when it picks again, where they
  were kept until the app was started a day later.
- Color (Mac, FFmpeg): a video could lose frames with "Hardware
  acceleration" on (90 of 2832 on a Sony 4K clip at 50 frames a second),
  so that it came out shorter than its sound. A Sony camera's H.264
  videos are now decoded by FFmpeg itself on a Mac, which loses none and
  is faster for them. A run also says so when a result has fewer frames
  than its source.
- iPhone, iPad: saving into Photos works when UWMedia has access to
  chosen photos only (or to add photos only). Photos allows no album
  then, so the results go into the library without one, and the run says
  that full access is needed for an album. Before, nothing was saved.
- Phones and tablets: a Sony camera's video now has its timezone and
  local time. Tag Editor showed only the UTC date, the Color page looked
  for the dive at the UTC time and found none, and the results lost the
  local time; the camera's own timezone tag is read now, and the result
  gets the local time with its offset as on the desktop.
- Color (phones and tablets): logs imported or removed on the Dive Logs
  page are matched to the file already picked at once; before, the preview
  kept saying that no dive matched until the file was picked again.
- Color Tuning (phones): the line under the buttons shows the picked
  picture's name instead of its whole path, which took several lines and
  left little room for the sliders.
- Color: a video whose colour changes along the way (from the shallows
  down to depth, or a torch switched on) now gets the correction of each
  part. Before, a computer used the correction of the clip's first seconds
  for all of it; the phones already followed the change.
- Color: a video or photo whose analysed frame is completely black (a clip
  that fades in from black) no longer fails; that frame gets no
  correction.
- Color: the colour correction of a camera's video looks at its frames as
  the Python app does, so a clip gets the same correction in both apps
  (camera clips are tagged BT.709, which the analysis read differently
  and which could move a clip's red by a few percent).
- Color (iPhone): the colour correction of a video now comes out as on
  the desktop for the same clip and profile; before, the iPhone read the
  frames for the analysis and applied the correction with other colour
  conversions, enough to change the result visibly on underwater footage.
- iPhone: pressing Stop during a video export with sound no longer
  crashes the app.
- iPhone: when the phone is locked or UWMedia is left during a video
  export, the export starts again from the beginning once the app is back;
  the progress now goes back with it and a message says so, instead of
  standing still as if it had stopped.
- Color: videos are corrected as in the Python app again; footage with
  sharp colour edges could come out noticeably bluer.
- Tag Editor: the timezone Mode list no longer runs past the edge of a
  narrow window.
- Overlay Designer: a notice's Style buttons (Text, Banner, Box, Frame)
  wrap inside the inspector; Frame ran past the panel's edge, where it
  could hardly be clicked.
- Overlays: the Shearwater Peregrine TX, Perdix 2, Petrel, Perdix 3,
  Teric and Tern pages draw their text at the manuals' sizes in a tall
  condensed font: depth, dive time, NDL, stop badges, info rows, Tec / CC
  rows and gauge pages were a half to two thirds as tall as on the real
  screens. Feet fit before the ascent arrows, and a deco stop's ↑ / ↓
  marker shows.
- Overlays: the Shearwater Perdix 3 Main Screen and Standard pages show
  the breathing gas's O2 percentage from the log (32% for Nx32, 18/50 for
  a trimix) above the gas badge; it read 21% whatever the gas.
- Overlays: the Garmin Descent X50i pages fit the watch's real display;
  the bottom row ran past the display's lower edge and the right column
  over the dark glass by the light sensor.
- Overlays: Shearwater Perdix 2, Peregrine TX and Petrel warnings sit under
  the blue line and inside the screen, instead of touching the line and
  running onto the bezel at the bottom left.
- Overlays: a Shearwater tank pressure below the reserve gets a yellow /
  red box that hugs the digits, as in the manuals, instead of covering the
  tank label, the pressure bar or the blue line.
- Overlays: the vertical BAR / PSI beside a Shearwater tank pressure runs
  the digits' full height, level with them, instead of sitting small and
  raised (sidemount pages included).
- Overlays: the Shearwater Perdix 3 safety-stop time sits below the SAFETY
  box instead of overlapping it.
- Overlays: the warning triangle on Garmin Descent X50i alerts shows its
  exclamation mark.
- Overlays: Tec and CC pages on the Perdix 2, Petrel and Perdix 3 show
  time to surface in whole minutes, and the Perdix 2 and Petrel Tec / CC
  screens are black instead of a grey panel with fixed ascent arrows. The
  Teric and Tern Main pages show the gas as its O2 percentage with the
  cylinder, and the Tern's right slot shows MAX by default.
- Color, Overlay: a run with a dive-log folder no longer stops at once with
  "object is unsendable"; the logs are read and the run goes on.
- Color, Overlay, Resize (desktop): videos from DJI cameras run with
  ffmpeg 9 instead of failing with "ffprobe gave no size", and keep their
  real bit rate and frame count.
