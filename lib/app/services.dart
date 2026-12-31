/// What the pages share: what the app may do on this device, the config
/// files, the external tools on the desktop and the one batch allowed at
/// a time.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/hud_kit.dart';
import 'package:uwmedia_app/core/app_paths.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/hud/sidemount_tanks.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/app_window.dart';
import 'package:uwmedia_app/engine/desktop/exiftool.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/engine/divecomputer/ble_link.dart';
import 'package:uwmedia_app/engine/garmin_client.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart';
import 'package:uwmedia_app/engine/native_tools.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/engine/template_import.dart';
import 'package:uwmedia_app/engine/watermark_store.dart';

/// What became of files opened with UWMedia: how many went to the dive
/// logs, the overlays added, and the overlay zips that could not be.
typedef ReceivedFiles = ({
  int logs,
  List<String> overlays,
  List<String> problems,
});

/// Why a phone takes no overlay page zip.
const phoneOverlayRefused = 'overlays are added on a computer, not on a phone';

/// What a phone says after [received]'s overlays; '' when there were none.
String receivedOverlaysText(ReceivedFiles received) => [
  if (received.overlays.isNotEmpty)
    'Overlay added: ${received.overlays.join(', ')}. Choose it under '
        '"+ Add Overlay…" on the Color page.',
  for (final problem in received.problems) 'Could not add $problem',
].join(' ');

/// What the app may do where it runs (spec §0, §9). Pages and features
/// ask this, not the platform.
class Capabilities {
  const Capabilities({
    required this.desktop,
    this.mobileEngine = false,
    this.photos = false,
    this.resultFolders = false,
    this.nativeVideo = false,
    bool? nativeFrames,
    this.nativeVideoDefault = false,
    this.movingCrop = true,
    this.subjectTracker = false,
    this.bundledTracker = false,
    this.onnxTracker = false,
    this.framePlayer = false,
    this.quickFrames = false,
    this.updateCheck = true,
    this.shareSheet = false,
    this.engineJoins = false,
    this.engineFades = false,
    bool? externalTools,
  }) : externalTools = externalTools ?? desktop,
       nativeFrames = nativeFrames ?? nativeVideo;

  /// The capabilities of the system the app runs on.
  /// [onnxTracker]: whether the build has ONNX Runtime and the tracker's
  /// model among its tools (Windows and Linux, spec §10.283).
  factory Capabilities.ofPlatform({bool onnxTracker = false}) => Capabilities(
    desktop: Platform.isMacOS || Platform.isWindows || Platform.isLinux,
    mobileEngine: Platform.isAndroid || Platform.isIOS,
    photos: Platform.isMacOS,
    resultFolders: Platform.isIOS || Platform.isAndroid,
    nativeVideo: Platform.isMacOS || Platform.isWindows,
    nativeFrames: Platform.isMacOS,
    nativeVideoDefault: Platform.isWindows || Platform.isMacOS,
    // Every engine moves it since 2026-11-30 (roadmap D4: Android and
    // Windows' own).
    movingCrop: true,
    // Apple's Vision; on Android VitTrack on ONNX Runtime (spec §10.267),
    // and on Windows and Linux where the build has them (§10.283).
    subjectTracker:
        Platform.isMacOS || Platform.isIOS || Platform.isAndroid || onnxTracker,
    bundledTracker: Platform.isAndroid || onnxTracker,
    onnxTracker: onnxTracker,
    framePlayer: Platform.isIOS || Platform.isAndroid,
    // Android's exact frame is decoded from the key frame before it,
    // seconds for a 4K clip; its retriever gives the key frame at once.
    quickFrames: Platform.isAndroid,
    // The phones only (owner, 2026-12-02, after the Mac's test: no
    // sharing from the desktop apps).
    shareSheet: Platform.isIOS || Platform.isAndroid,
    // The Apple engine and Android's join parts; only Apple's fades.
    engineJoins: Platform.isMacOS || Platform.isIOS || Platform.isAndroid,
    engineFades: Platform.isMacOS || Platform.isIOS,
    externalTools:
        (Platform.isMacOS || Platform.isWindows || Platform.isLinux) &&
        !(storeBuild && Platform.isMacOS),
    updateCheck:
        !Platform.isIOS &&
        !Platform.isAndroid &&
        !(storeBuild && Platform.isMacOS),
  );

  /// The full app: external ffmpeg and exiftool, source and output
  /// folders, the editing pages. Phones and tablets get the subset.
  /// Whether the system has a sheet to hand a file to another app
  /// (`docs/0.2_fixing.md` FIX11): the phones. On a computer a file to
  /// send is shown in its folder.
  final bool shareSheet;

  /// Whether the system's own media engine joins the parts of a video
  /// (spec §10.167), and whether it fades one into the next.
  final bool engineJoins;
  final bool engineFades;

  /// Whether several parts of a video are written as one here: by
  /// ffmpeg where it is, else by the engine. And whether with a fade.
  bool get partsJoined => externalTools || engineJoins;
  bool get partsFaded => externalTools || engineFades;

  final bool desktop;

  /// The phone's own media engine (`MediaEngine.kt` on Android,
  /// `MediaEngine` in the iOS runner): videos colour corrected, overlaid
  /// and converted on the phone.
  final bool mobileEngine;

  /// Apple Photos beside the folders on a desktop (the Mac): a source to
  /// pick from and an album to save into (spec §10.50).
  final bool photos;

  /// A phone's results into a folder of its files instead of an album
  /// (the runner's folder picker on iOS, the system's document tree on
  /// Android; `lib/engine/result_folder.dart`).
  final bool resultFolders;

  /// A desktop whose runner has the phones' media engine beside ffmpeg
  /// (the Mac, `apple/MediaEngine.swift`): the videos of Color and Resize
  /// can be written by it ([videoEngineKey], `docs/design/macos-remove-ffmpeg.md`).
  final bool nativeVideo;

  /// Whether that engine also writes a video of pictures the app draws
  /// (the Overlay Generator's ProRes and HEVC, a photo's wipe video) and
  /// every video it is given. The Mac's does; Windows' own engine has no
  /// ProRes and no decoder for some cameras' files, so there ffmpeg
  /// writes the drawn videos and takes a video the engine cannot
  /// (`docs/design/windows-remove-ffmpeg.md`).
  final bool nativeFrames;

  /// Whether that engine writes the videos when the user has chosen no
  /// engine: on Windows (spec §10.127), where it corrects a 4K video
  /// several times as fast as ffmpeg and ffmpeg takes what it cannot
  /// read or write, and on a Mac (owner, 2026-12-02, spec §10.148).
  final bool nativeVideoDefault;

  /// Whether the runner's media engine moves a crop window through a
  /// video (spec §10.122). The Apple engine does; Windows' own engine
  /// and Android's do not yet. On Windows ffmpeg then writes such a
  /// video; on Android the window stands still and the run says so.
  final bool movingCrop;

  /// Whether the runner's media engine follows a subject through a video
  /// (spec §10.123): Apple's Vision on the Mac and the iPhone, with
  /// either video engine chosen, and VitTrack on ONNX Runtime on Android
  /// (spec §10.267). Elsewhere the window is moved by hand.
  final bool subjectTracker;

  /// Whether the subject is followed by VitTrack on ONNX Runtime from
  /// Dart, with ffmpeg reading the frames (Windows and Linux with the
  /// library among the tools, spec §10.283), and not by the engine in the
  /// app's runner.
  final bool onnxTracker;

  /// Whether the build carries a tracker of its own, whose licences the
  /// About page lists: Android's VitTrack and ONNX Runtime (spec §10.267).
  final bool bundledTracker;

  /// Whether a phone's media engine hands out a video's frames one
  /// after the other fast enough to play it (spec §10.120): the Apple
  /// engine does, and Android's from 0.3.1 (spec §10.214), except for
  /// a video it cannot read that way (HDR), which is played a frame at
  /// a time ([playedOrGrabbed]). (The desktops play by ffmpeg.)
  final bool framePlayer;

  /// Whether the phone's engine has a quick frame beside the exact one
  /// (the key frame nearest by, spec §10.184): Android's, whose exact
  /// frame is slow. Shown while the mark of a video is dragged.
  final bool quickFrames;

  /// ffmpeg and exiftool as programs the app starts: every desktop
  /// build but the Mac App Store's ([storeBuild]), which has only the
  /// runner's media engine and the app's own readers (spec §10.74).
  final bool externalTools;

  /// "Check for updates" on the About page (it asks GitHub for the
  /// latest release): not where the app comes from a store, the iPhone,
  /// Android (Google Play; there is no other Android download) and the
  /// Mac App Store build, whose updates are the store's and whose
  /// sandbox on the Mac has no network (spec §10.110).
  final bool updateCheck;
}

/// The build for the Mac App Store (`--dart-define=UWMEDIA_STORE=true`):
/// no ffmpeg and no exiftool (`docs/design/macos-remove-ffmpeg.md` step 7).
const storeBuild = bool.fromEnvironment('UWMEDIA_STORE');

/// A development build's version (`--dart-define=UWMEDIA_DEV=...`, made by
/// `tool/dev_build.sh`; spec §10.274): "0.4.0-dev.58 (1ca5f5e)", shown on
/// the About page in place of pubspec's. Empty in a release or store build.
const devVersion = String.fromEnvironment('UWMEDIA_DEV');

/// The setting that says which engine writes the videos on a desktop
/// that has both ([Capabilities.nativeVideo]): [videoEngineFfmpeg] or
/// [videoEngineNative]. When nothing is set it is the system's own
/// ([videoEngineIn]).
const videoEngineKey = 'video_engine';
const videoEngineFfmpeg = 'ffmpeg';
const videoEngineNative = 'native';

/// The engine in force with [settings] on a system with [capabilities]:
/// the one set, else the runner's engine where it is the default
/// ([Capabilities.nativeVideoDefault]: Windows, owner, 2026-11-29, spec
/// §10.127; the Mac, owner, 2026-12-02, spec §10.148), else ffmpeg.
String videoEngineIn(
  Map<String, Object?> settings,
  Capabilities capabilities,
) => switch (settings[videoEngineKey]) {
  videoEngineNative => videoEngineNative,
  videoEngineFfmpeg => videoEngineFfmpeg,
  _ =>
    capabilities.nativeVideo && capabilities.nativeVideoDefault
        ? videoEngineNative
        : videoEngineFfmpeg,
};

/// What the Settings page calls the two (0.2 fixing FIX12: "Native
/// engine", not the system's name for it). The system's own is what is
/// used unless FFmpeg is chosen, on Windows (spec §10.127) and on a Mac
/// (spec §10.148).
const videoEngineLabels = {
  videoEngineFfmpeg: 'FFmpeg',
  videoEngineNative: 'Native engine (preferred)',
};

/// What the app is doing that closing it would cut short (spec §10.157):
/// a run of Color, the Overlay Generator or Resize, tags being written,
/// results saved into Photos, dives downloaded from a dive computer, a
/// subject followed. The desktop asks before it closes while there is
/// one; a read that leaves nothing half done is not held here.
class RunningJobs {
  final _jobs = <Object, ({String name, Future<void> Function()? stop})>{};
  Completer<void>? _idle;

  /// Says that [name] goes on, until [end] is given what this returns.
  /// [stop] ends it as its own Stop does, for the app that is closed.
  Object begin(String name, {Future<void> Function()? stop}) {
    final job = Object();
    _jobs[job] = (name: name, stop: stop);
    return job;
  }

  /// The job [begin] returned is over; nothing for one over already.
  void end(Object? job) {
    if (_jobs.remove(job) != null && _jobs.isEmpty) {
      _idle?.complete();
      _idle = null;
    }
  }

  /// [work] as the job [name].
  Future<T> during<T>(
    String name,
    Future<T> Function() work, {
    Future<void> Function()? stop,
  }) async {
    final job = begin(name, stop: stop);
    try {
      return await work();
    } finally {
      end(job);
    }
  }

  /// The job [name] for as long as [going] says so, asked whenever
  /// [of] changes; what is returned ends the watch, and the job with it.
  VoidCallback watch(
    Listenable of,
    bool Function() going,
    String name, {
    Future<void> Function()? stop,
  }) {
    Object? job;
    void look() {
      if (going() && job == null) {
        job = begin(name, stop: stop);
      } else if (!going() && job != null) {
        end(job);
        job = null;
      }
    }

    of.addListener(look);
    look();
    return () {
      of.removeListener(look);
      end(job);
      job = null;
    };
  }

  bool get isEmpty => _jobs.isEmpty;

  /// What goes on, each name once, in the order they began.
  List<String> get names => {for (final job in _jobs.values) job.name}.toList();

  /// Stops every job that can be stopped and waits until all of them are
  /// over (a job without a Stop is short: tags being written), at most
  /// [within]. A Stop that fails or does not come back holds up nothing
  /// beyond that.
  Future<void> stopAll({Duration within = const Duration(seconds: 5)}) async {
    if (_jobs.isEmpty) {
      return;
    }
    final idle = (_idle ??= Completer<void>()).future;
    for (final job in _jobs.values.toList()) {
      final stop = job.stop;
      if (stop != null) {
        unawaited(
          Future.sync(stop).catchError((Object e) {
            AppLog.note('App', '${job.name} could not be stopped: $e');
          }),
        );
      }
    }
    await idle.timeout(within, onTimeout: () {});
  }
}

/// What [RunningJobs] calls a run's results being saved into Photos.
const savingIntoPhotosJob = 'Saving into Photos';

/// Only one of Color, Overlay Generator and Convertion runs at a time:
/// they would all compete for ffmpeg and the processor.
class BatchGate extends ChangeNotifier {
  BatchGate({this.jobs});

  /// Where the batch that runs is said to be running, for the app that
  /// is closed meanwhile; `null` in a test without it.
  final RunningJobs? jobs;

  String? _owner;
  Object? _job;

  /// The page whose batch is running, `null` when none is.
  String? get owner => _owner;

  /// Whether [page] may start a batch now.
  bool isFreeFor(String page) => _owner == null || _owner == page;

  /// Takes the gate for [page]; false when another page holds it. [stop]
  /// ends the batch as the page's Stop does.
  bool enter(String page, {Future<void> Function()? stop}) {
    if (!isFreeFor(page)) {
      return false;
    }
    if (_owner == null) {
      _job = jobs?.begin(page, stop: stop);
    }
    _owner = page;
    notifyListeners();
    return true;
  }

  void leave(String page) {
    if (_owner == page) {
      _owner = null;
      jobs?.end(_job);
      _job = null;
      notifyListeners();
    }
  }
}

/// ffmpeg, ffprobe and exiftool, found.
typedef DesktopTools = ({FfmpegTools ffmpeg, Exiftool exiftool});

/// The page of kept dive logs, where an opened log and a page's "Dive
/// Logs…" button lead.
const diveLogsTitle = 'Dive Logs';

class AppServices {
  AppServices({
    required this.capabilities,
    required this.config,
    required this.home,
    ToolFinder Function()? toolFinder,
    Directory Function(String prefix)? tempDir,
    Directory Function()? dataDir,
    MobileMediaEngine Function()? nativeEngine,
    SecretStore? secrets,
    GarminClient? garmin,
    this.diveComputers = const SystemDiveComputerRadio(),
    RunningJobs? jobs,
    this.closing,
  }) : jobs = jobs ?? RunningJobs(),
       secrets = secrets ?? const SystemSecretStore(),
       garmin = garmin ?? GarminClient(),
       _toolFinder = toolFinder ?? ToolFinder.forThisMachine,
       _nativeEngine = nativeEngine ?? PlatformMediaEngine.new,
       tempDir = tempDir ?? appTempDir,
       dataDir = dataDir ?? userDataDir;

  final Capabilities capabilities;
  final ConfigStore config;

  /// Where the app keeps a secret (the user's Garmin key).
  final SecretStore secrets;

  /// Garmin's Personal API (spec §10.128).
  final GarminClient garmin;

  /// The radio to the dive computers near (Bluetooth LE, spec §10.130).
  final DiveComputerRadio diveComputers;

  /// The user's home folder: where the file dialogs start the first time,
  /// and what the path fields write as `~`.
  final String home;
  final ToolFinder Function() _toolFinder;
  final MobileMediaEngine Function() _nativeEngine;

  /// What goes on that closing the app would cut short.
  final RunningJobs jobs;

  /// The desktop window's question before it closes during one of
  /// [jobs]; the shell gives it the dialog. `null` where there is no
  /// window to close (a phone, a test).
  final CloseGuard? closing;
  late final BatchGate batches = BatchGate(jobs: jobs);

  /// The runner's media engine when this desktop has one and the user
  /// chose it for the videos, or it is the system's default and nothing
  /// was chosen ([videoEngineIn]); `null` for ffmpeg.
  MobileMediaEngine? get nativeVideoEngine =>
      capabilities.nativeVideo &&
          (!capabilities.externalTools ||
              videoEngineIn(config.settings(), capabilities) ==
                  videoEngineNative)
      ? _nativeEngine()
      : null;

  /// [nativeVideoEngine] for a video of pictures the app draws; `null`
  /// where the engine writes none ([Capabilities.nativeFrames]).
  MobileMediaEngine? get nativeFramesEngine =>
      capabilities.nativeFrames ? nativeVideoEngine : null;

  /// Counts the unit system's changes (Advanced): the open pages that show
  /// numbers listen and show them again (Python's `unitsChanged`).
  final ValueNotifier<int> unitsRevision = ValueNotifier(0);

  /// Counts the saves of the Overlay Designer: the pages that offer
  /// templates list them again (Python's `templatesChanged`).
  final ValueNotifier<int> templatesRevision = ValueNotifier(0);

  /// The diver's watermarks (spec §10.45).
  WatermarkStore get watermarks => WatermarkStore(
    config,
    Directory(p.join(dataDir().path, watermarksFolder)),
  );

  /// Counts the changes of the watermarks (Settings): the pages that offer
  /// them list them again.
  final ValueNotifier<int> watermarksRevision = ValueNotifier(0);

  /// Counts the saves and deletes of colour profiles (Color Tuning): the
  /// Color page lists them again (owner, 2026-12-18; spec §10.228).
  final ValueNotifier<int> profilesRevision = ValueNotifier(0);

  /// The page a page asks the shell to show, by its title (the Dive Logs
  /// page from a page that needs logs); the shell shows it and clears
  /// this.
  final ValueNotifier<String?> pageAsked = ValueNotifier(null);

  /// Asks the shell for the page [title].
  void openPage(String title) => pageAsked.value = title;

  /// Makes a fresh working folder (`appTempDir` in the app).
  final Directory Function(String prefix) tempDir;

  /// The app's data folder (`userDataDir` in the app).
  final Directory Function() dataDir;

  /// What draws overlays, with the saved sides and sidemount names of the
  /// tanks for the overlays that show two (spec §10.104).
  Future<HudKit> hudKit() async {
    final kit = await HudKit.load();
    kit.renderer.sidemount = SidemountTanks(config.tankConfig().tanks);
    return kit;
  }

  /// The Tank Sensor Names were saved: the overlays drawn from now on
  /// follow them, and the pages that match dives read their logs again,
  /// as a dive takes its tanks' names when its log is read (owner,
  /// 2026-12-19: a name saved did not reach the Color page's overlay
  /// until the app was started again).
  void tankNamesSaved() {
    keptLogsRevision.value++;
    final loading = HudKit.loading;
    if (loading != null) {
      unawaited(
        loading.then<void>((kit) {
          kit.renderer.sidemount = SidemountTanks(config.tankConfig().tanks);
        }, onError: (Object _) {}),
      );
    }
  }

  /// The dive logs kept in the app on a phone (spec §12.3).
  LogStore get logStore =>
      LogStore(Directory(p.join(dataDir().path, logStoreFolder)));

  /// Counts the logs kept from outside the Dive Logs page (a log opened
  /// with UWMedia): the page lists them again and shows [logsMessage].
  final ValueNotifier<int> logsRevision = ValueNotifier(0);

  /// What the last of those imports did.
  String logsMessage = '';

  /// Counts the changes to the logs kept in [logStore] (imported, opened
  /// with UWMedia, removed): the pages that match dives read them again.
  final ValueNotifier<int> keptLogsRevision = ValueNotifier(0);

  /// The user's own overlay pages (a phone lists them under Settings).
  List<UserOverlay> userOverlayPages() =>
      userOverlays(DiskTemplateFolder(userTemplatesDir));

  /// Removes one of the user's own overlay pages, and tells the pages
  /// that offer them. Throws a [FileSystemException] when it cannot.
  void removeUserOverlayPage(UserOverlay overlay) {
    removeUserOverlay(userTemplatesDir, overlay);
    templatesRevision.value++;
  }

  /// The files of [paths] (opened with UWMedia on a phone) taken in as
  /// dive logs kept in [logStore], with the Dive Logs page told. An
  /// overlay page zip is refused (spec §10.81). Says how many were
  /// treated as logs and which overlays were refused.
  Future<ReceivedFiles> receiveFiles(List<String> paths) async {
    final logs = <String>[];
    final overlays = <String>[];
    final problems = <String>[];
    for (final path in paths) {
      final name = p.basename(path);
      var page = false;
      if (p.extension(path).toLowerCase() == '.zip') {
        try {
          page = isPageZip(File(path).readAsBytesSync());
        } on FileSystemException {
          // The log store says what is wrong with it.
        }
      }
      if (!page) {
        logs.add(path);
        continue;
      }
      // No overlays of the user's own on a phone (owner, 2026-11-19):
      // there is no way there to remove one again.
      problems.add('$name: $phoneOverlayRefused');
    }
    if (logs.isNotEmpty) {
      final names = logs.map(p.basename).join(', ');
      logsMessage = 'Opened $names. ${importSummary(logStore.import(logs))}';
      logsRevision.value++;
      keptLogsRevision.value++;
    }
    return (logs: logs.length, overlays: overlays, problems: problems);
  }

  /// The folder of the user's own templates: the one set on the Advanced
  /// page, else `templates` in the data folder (Python
  /// `user_templates_dir`, which also makes it; here it is only read).
  String get userTemplatesDir =>
      userTemplatesFolder(config.settings(), dataDir());

  /// The tools as the settings and the machine have them now (a path set
  /// on the Advanced page counts from the next run on). Throws an
  /// [EngineException] that says how to install the missing ones.
  Future<DesktopTools> desktopTools() async {
    if (!capabilities.externalTools) {
      // A build without them: the engine and the app's own readers
      // answer in their place.
      return storeDesktopTools(_nativeEngine(), currentEngineOs());
    }
    final finder = _toolFinder();
    final found = await AppLog.timed(
      'Tools',
      'Looking for ffmpeg, ffprobe and exiftool',
      () => finder.findAll(config.settings()),
    );
    final missing = [
      for (final tool in [toolFfmpeg, toolFfprobe, toolExiftool])
        if (!found.containsKey(tool)) tool,
    ];
    if (missing.isNotEmpty) {
      throw EngineException(installationInstructions(missing, finder.os));
    }
    return (
      ffmpeg: FfmpegTools(
        ffmpeg: found[toolFfmpeg]!,
        ffprobe: found[toolFfprobe],
        os: finder.os,
      ),
      exiftool: Exiftool(found[toolExiftool]!),
    );
  }
}

/// The user's templates folder for [settings]: the one set on the Advanced
/// page, else `templates` in [dataDir] (Python `user_templates_dir`, which
/// also makes it; here it is only read).
String userTemplatesFolder(Map<String, dynamic> settings, Directory dataDir) {
  final set = settings['templates_dir'];
  return set is String && set.isNotEmpty
      ? set
      : p.join(dataDir.path, 'templates');
}

/// The home folder from the environment ('' when it says none).
String homeFromEnvironment(Map<String, String> env) =>
    env['HOME'] ?? env['USERPROFILE'] ?? '';
