/// The Color page (Python `qml/ColorPage.qml` and `AddHudPopup.qml`): the
/// live preview with the overlays placed on it, the clock offset, the
/// overlay list, colour correction, source, output, logs and naming, and
/// the run's progress. On a phone (spec §9.2) the source is what was
/// picked from the library, the logs are the ones kept in the app, and the
/// results go into a new album; the page is otherwise the same.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:uwmedia_app/app/hud_kit.dart';
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/color/auto_color.dart';
import 'package:uwmedia_app/core/color/color_adjust.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';
import 'package:uwmedia_app/core/color/video_sharpness.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/metadata/media_dates.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/naming/output_naming.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/core/util/py_strftime.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/desktop_tracker.dart';
import 'package:uwmedia_app/engine/desktop/free_space.dart';
import 'package:uwmedia_app/engine/desktop/onnx_runtime.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/engine/file_picks.dart' as fs;
import 'package:uwmedia_app/engine/keep_awake.dart';
import 'package:uwmedia_app/engine/media_library.dart';
import 'package:uwmedia_app/engine/mobile_color_batch.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart';
import 'package:uwmedia_app/engine/photo_run.dart';
import 'package:uwmedia_app/engine/result_folder.dart';
import 'package:uwmedia_app/hud/hud_layer_stream.dart';
import 'package:uwmedia_app/pages/color/color_controller.dart';
import 'package:uwmedia_app/pages/color/review_page.dart';
import 'package:uwmedia_app/pages/color/subject_stage.dart';
import 'package:uwmedia_app/pages/color/video_page.dart';
import 'package:uwmedia_app/pages/shared/dive_match_button.dart';
import 'package:uwmedia_app/pages/shared/garmin_offer.dart';
import 'package:uwmedia_app/pages/shared/loading_icon.dart';
import 'package:uwmedia_app/pages/shared/logs_folder.dart';
import 'package:uwmedia_app/pages/shared/overlay_transparency_chip.dart';
import 'package:uwmedia_app/pages/shared/phone_files.dart';
import 'package:uwmedia_app/pages/shared/photos.dart';
import 'package:uwmedia_app/pages/shared/place_menu.dart';
import 'package:uwmedia_app/pages/shared/save_to.dart';
import 'package:uwmedia_app/pages/shared/subsurface_offer.dart';
import 'package:uwmedia_app/widgets/player_bar.dart';
import 'package:uwmedia_app/widgets/run_progress.dart';
import 'package:uwmedia_app/widgets/section_card.dart';
import 'package:uwmedia_app/widgets/video_timeline.dart';

const _selection = Color(0xFF3B82F6);

/// The preview's handles reach this far around a corner, in screen pixels.
const _handleReach = 16.0;

/// How long a press on the preview is held before the original is shown.
const originalHold = Duration(milliseconds: 300);

/// The engine on the desktop: ffmpeg, ffprobe and exiftool, and the
/// app's overlay drawing.
class DesktopColorPageEngine implements ColorPageEngine, FramePlayer {
  DesktopColorPageEngine(this.tools, this.kit, this.services);

  final DesktopTools tools;
  final HudKit kit;
  final AppServices services;
  ColorBatch? _batch;

  UnitSystem get _units => normalizeUnits(services.config.settings()['units']);

  @override
  Future<MediaTags?> metadata(String path) => tools.exiftool.metadata(path);

  @override
  Future<({double fps, int frames})> videoFacts(String path) async => (
    fps: await tools.ffmpeg.fps(path),
    frames: await tools.ffmpeg.frameCount(path),
  );

  // The preview's frames and facts stay ffmpeg's whichever engine writes
  // the videos: one picture to compare the two engines' results with.
  @override
  Future<RgbImage?> frameAt(
    String path,
    double seconds,
    int width,
    int height,
  ) => tools.ffmpeg.frameAt(path, seconds, width: width, height: height);

  @override
  Future<(int, int)> dimensions(String path) =>
      tools.ffmpeg.displayDimensions(path);

  @override
  bool get plays => true;

  // An ffmpeg a reading.
  @override
  bool get readsTwoAtOnce => true;

  // Played by ffmpeg whichever engine writes the videos, as the preview's
  // frames are; the hardware decodes where it can (a 4K HEVC clip is
  // otherwise slower than it plays).
  @override
  Stream<(double, RgbImage)> playFrames(
    String path,
    double seconds,
    double fps,
    int width,
    int height,
  ) async* {
    yield* tools.ffmpeg.playFrames(
      path,
      seconds,
      fps: fps,
      width: width,
      height: height,
      hwAccel: await tools.ffmpeg.isHwDecodable(path),
    );
  }

  @override
  Future<ui.Image> overlaid(
    ui.Image base,
    List<HudLayerSource> layers,
    Waypoint? waypoint,
    List<Waypoint>? waypoints,
  ) => PhotoRun(
    renderer: kit.renderer,
    painter: kit.painter,
    units: _units,
  ).overlaid(base, layers, waypoint, waypoints);

  @override
  Future<List<FileResult>> run(
    ColorBatchSettings settings,
    ColorBatchListener listener,
  ) async {
    final batch = _batch = ColorBatch(
      tools: tools,
      renderer: kit.renderer,
      painter: kit.painter,
      tempDir: services.tempDir,
      tanks: services.config.tankConfig().tanks,
      units: _units,
      native: services.nativeVideoEngine,
      nativeFrames: services.capabilities.nativeFrames,
      nativeMovingCrop: services.capabilities.movingCrop,
      // Where ffmpeg is beside an engine that cannot take every video.
      nativeFallback:
          !services.capabilities.nativeFrames &&
          services.capabilities.externalTools,
      joinsParts: services.capabilities.externalTools,
      nativeProRes: services.capabilities.nativeFrames,
    );
    try {
      // On a Mac: not slowed behind other windows (spec §10.98).
      return await withScreenOn(() => batch.run(settings, listener));
    } finally {
      // A later Stop is not for this batch.
      _batch = null;
    }
  }

  @override
  Future<void> stop() async => _batch?.stop();
}

/// The engine on a phone: the phone's media engine for videos, the app's
/// own readers for the dates, and the app's overlay drawing.
class MobileColorPageEngine
    implements ColorPageEngine, FramePlayer, QuickFrames {
  MobileColorPageEngine(
    this.engine,
    this.library,
    this.kit,
    this.services, {
    this.folders = const PlatformResultFolders(),
  });

  /// The folders of the phone's files, for results that go into one.
  final ResultFolders folders;

  final MobileMediaEngine engine;
  final MediaLibrary library;
  final HudKit kit;
  final AppServices services;
  MobileColorBatch? _batch;

  UnitSystem get _units => normalizeUnits(services.config.settings()['units']);

  @override
  Future<MediaTags?> metadata(String path) async => readDatesOrNull(path);

  // Played by the phone's engine where it has a reader for it.
  @override
  bool get plays =>
      services.capabilities.framePlayer && engine is PlatformMediaEngine;

  @override
  bool get readsTwoAtOnce => false;

  @override
  Stream<(double, RgbImage)> playFrames(
    String path,
    double seconds,
    double fps,
    int width,
    int height,
  ) => switch (engine) {
    final PlatformMediaEngine platform => platform.playFrames(
      path,
      seconds,
      fps,
      width,
      height,
    ),
    _ => const Stream.empty(),
  };

  @override
  Future<({double fps, int frames})> videoFacts(String path) async {
    final clip = await engine.probe(path);
    return (fps: clip.frameRate, frames: clip.totalFrames);
  }

  @override
  Future<RgbImage?> frameAt(
    String path,
    double seconds,
    int width,
    int height,
  ) => engine.frameAt(
    path,
    seconds,
    maxWidth: width,
    maxHeight: height,
    exact: true,
  );

  @override
  bool get quickFrames => services.capabilities.quickFrames;

  @override
  Future<RgbImage?> quickFrameAt(
    String path,
    double seconds,
    int width,
    int height,
  ) => engine.frameAt(
    path,
    seconds,
    maxWidth: width,
    maxHeight: height,
    quick: true,
  );

  @override
  Future<(int, int)> dimensions(String path) async {
    final clip = await engine.probe(path);
    return (clip.width, clip.height);
  }

  @override
  Future<ui.Image> overlaid(
    ui.Image base,
    List<HudLayerSource> layers,
    Waypoint? waypoint,
    List<Waypoint>? waypoints,
  ) => PhotoRun(
    renderer: kit.renderer,
    painter: kit.painter,
    units: _units,
  ).overlaid(base, layers, waypoint, waypoints);

  @override
  Future<List<FileResult>> run(
    ColorBatchSettings settings,
    ColorBatchListener listener,
  ) async {
    final batch = _batch = MobileColorBatch(
      engine: engine,
      library: library,
      renderer: kit.renderer,
      painter: kit.painter,
      tempDir: services.tempDir,
      tanks: services.config.tankConfig().tanks,
      units: _units,
      saveTo: services.capabilities.resultFolders
          ? keptSavePlace(services.config, folders, library)
          : null,
      movingCrop: services.capabilities.movingCrop,
      // A phone's "Open" shows the working copy of a run of one file.
      keepSingle: !services.capabilities.desktop,
    );
    // The copy kept from the run before goes when the next one starts.
    final before = _kept;
    _kept = null;
    if (before != null) {
      try {
        File(before).deleteSync();
      } on FileSystemException {
        // Not there.
      }
    }
    try {
      final results = await withScreenOn(
        () => batch.run(settings, _RunProgressTap(listener)),
        onStop: batch.stop,
      );
      _kept = results.map((r) => r.path).nonNulls.firstOrNull;
      return results;
    } finally {
      _batch = null;
    }
  }

  // The working copy a run of one file left for "Open".
  String? _kept;

  @override
  Future<void> stop() async => _batch?.stop();
}

/// Passes a run's news on to the page, and how many files are done to
/// the runner (Android's notification of the run).
class _RunProgressTap implements ColorBatchListener, RunPictureListener {
  _RunProgressTap(this.to);

  final ColorBatchListener to;
  final _report = RunProgressReporter();

  @override
  void started(int total) {
    _report.files(0, total);
    to.started(total);
  }

  @override
  void active(String file) => to.active(file);

  @override
  void finished(int done, int total, FileResult result) {
    _report.files(done, total);
    to.finished(done, total, result);
  }

  @override
  void progress(String file, double percent) {
    _report.file(percent);
    to.progress(file, percent);
  }

  @override
  void message(String line) => to.message(line);

  @override
  void wrote(String path) {
    final to = this.to;
    if (to is RunPictureListener) {
      (to as RunPictureListener).wrote(path);
    }
  }
}

/// The page on a phone: the phone's engine, a working folder for the
/// results before they go into the album, and the logs kept in the app.
Future<ColorController> phoneColorSetup(AppServices services) async {
  final kit = await services.hudKit();
  final bundled = await bundledTemplateFolder();
  TemplateTree list() => TemplateTree(
    bundled: bundled,
    user: DiskTemplateFolder(services.userTemplatesDir),
  );
  final profiles = services.config.colorProfiles(
    await rootBundle.loadString('assets/color.yaml'),
  );
  final engine = MobileColorPageEngine(
    const PlatformMediaEngine(),
    const PlatformMediaLibrary(),
    kit,
    services,
  );
  final controller = ColorController(
    config: services.config,
    gate: services.batches,
    home: services.home,
    engine: () async => engine,
    profiles: profiles,
    templates: list(),
    tempDir: services.tempDir,
    templateBytes: templateFileBytes,
    relistTemplates: list,
    watermarkStore: services.watermarks,
    partsJoined: services.capabilities.partsJoined,
    partsFaded: services.capabilities.partsFaded,
    subjectTracker: services.capabilities.subjectTracker
        ? const PlatformMediaEngine()
        : null,
    firstProfile: autoProfileName,
  )..setOutput(services.tempDir('uwmedia_color_out_').path);
  // Read while the page is shown: the kept logs' dives take seconds on a
  // phone (8.6 s for 119 logs on the iPhone, spec §10.89).
  unawaited(controller.setLogs(services.logStore.folder.path));
  return controller;
}

/// [files] (picked from the library) moved into a fresh working folder
/// made by [tempDir], a name that is there already numbered; the folder.
/// It takes the place of the page's folder before ([keepPicked]).
Directory collectPicked(
  List<String> files,
  Directory Function(String prefix) tempDir,
) {
  final dir = tempDir('uwmedia_picked_');
  final unique = UniquePaths(
    (path) => FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
  );
  for (final file in files) {
    final target = unique.unique(p.join(dir.path, p.basename(file)));
    try {
      File(file).renameSync(target);
    } on FileSystemException {
      File(file).copySync(target);
    }
  }
  keepPicked(colorPage, dir.path);
  return dir;
}

/// The page's file dialogs, so that a test can answer for them.
abstract interface class ColorDialogs {
  /// Photos and videos, several at once; empty when none was picked.
  Future<List<String>> pickFiles(String initialDirectory);
  Future<String?> pickFolder(String initialDirectory);
}

class SystemColorDialogs implements ColorDialogs {
  const SystemColorDialogs();

  @override
  Future<List<String>> pickFiles(String initialDirectory) async => [
    for (final file in await fs.openFiles(initialDirectory: initialDirectory))
      file.path,
  ];

  @override
  Future<String?> pickFolder(String initialDirectory) =>
      fs.getDirectoryPath(initialDirectory: initialDirectory);
}

/// What the page is made with: by default the assets, the user's
/// templates folder and the tools as found.
typedef ColorPageSetup = Future<ColorController> Function(AppServices);

Future<ColorController> defaultColorSetup(AppServices services) async {
  final kit = await services.hudKit();
  final bundled = await bundledTemplateFolder();
  TemplateTree list() => TemplateTree(
    bundled: bundled,
    user: DiskTemplateFolder(services.userTemplatesDir),
  );
  final profiles = services.config.colorProfiles(
    await rootBundle.loadString('assets/color.yaml'),
  );
  // One lookup of the tools, shared by every caller.
  Future<ColorPageEngine>? engine;
  return ColorController(
    config: services.config,
    gate: services.batches,
    home: services.home,
    keptLogsDir: services.logStore.folder.path,
    partsJoined: services.capabilities.partsJoined,
    partsFaded: services.capabilities.partsFaded,
    videoFormatOffered: services.capabilities.desktop,
    dehazeOffered: services.capabilities.desktop,
    playWidth: desktopPlayWidth,
    engine: () => engine ??= services
        .desktopTools()
        .then<ColorPageEngine>(
          (tools) => DesktopColorPageEngine(tools, kit, services),
        )
        .catchError((Object e) {
          // Tried again next time.
          engine = null;
          throw e;
        }),
    profiles: profiles,
    templates: list(),
    tempDir: services.tempDir,
    templateBytes: templateFileBytes,
    relistTemplates: list,
    watermarkStore: services.watermarks,
    subjectTracker: services.capabilities.onnxTracker
        ? _onnxTracker(services)
        : services.capabilities.subjectTracker
        ? const PlatformMediaEngine()
        : null,
    freeSpace: freeBytes,
  );
}

/// A computer's page (spec §10.223): from [desktopFixedFrom] the picture takes the height the rest leaves
/// (lower, the side scrolls); under [desktopSideFrom] of width the tools
/// are under the picture; the panel beside it is at most
/// [desktopPanelWidth] wide.
const desktopFixedFrom = 560.0;
const desktopSideFrom = 760.0;
const desktopPanelWidth = 440.0;

/// The most of the screen's height the preview takes on a phone (owner,
/// 2026-11-18: a portrait picture took too much).
const previewHeightShare = 0.42;

/// The same with the phone on its side, where 42 % of the short side left
/// a picture too small to judge and the controls are a scroll away either
/// way (owner, 2026-11-24).
const previewHeightShareLandscape = 0.8;

/// The most height the preview takes on a [screen]: a share of it, on a
/// phone by which way it is held.
/// A phone on its side: wide enough for the tools beside the picture,
/// and too low for the Save button under the whole page.
bool phoneOnItsSide(BoxConstraints page) =>
    page.maxWidth >= 560 && page.maxHeight < 520;

// What stands over and under the picture of a phone on its side: the
// line with "Select media", the dive's line, the play button's line.
const _phoneSideLines = 164.0;

/// The Review button's words where it stands at the end of the files'
/// line (a phone held upright).
const reviewShortLabel = 'Review';

/// From this width a phone's page (an iPad, a tablet) has the tools, and in
/// a run the progress, beside the picture (spec §10.206 (b), §10.232).
const phoneToolsBesideWidth = 700.0;

double previewRoom(Size screen, {required bool phone}) =>
    screen.height *
    (!phone
        ? 0.7
        : screen.width > screen.height
        ? previewHeightShareLandscape
        : previewHeightShare);

class ColorPage extends StatefulWidget {
  const ColorPage({
    super.key,
    required this.services,
    this.dialogs = const SystemColorDialogs(),
    this.setup = defaultColorSetup,
    this.phone = false,
    this.startPage = false,
    this.pickMedia,
    this.pickFiles = pickFromFiles,
    this.photos,
    this.open = openInSystem,
    this.openSaved = openSavedFile,
  });

  final AppServices services;
  final ColorDialogs dialogs;

  /// Opens a written file, or its folder, in the system's own program
  /// for it (0.2 fixing FIX10).
  final Future<bool> Function(Uri what) open;

  /// Shows a file a run saved, on a phone ([openSavedFile]).
  final Future<bool> Function(String path) openSaved;
  final ColorPageSetup setup;

  /// The phone's page: media from the library, the kept logs, results
  /// into an album (spec §9.2).
  final bool phone;

  /// Whether a phone with nothing chosen shows the page "Choose your
  /// photos and videos" in the tools' place. Off for now (owner,
  /// 2026-12-17: not decided whether it is kept; spec §10.210): the
  /// tools are shown at once, with "Select media" over the picture.
  final bool startPage;

  /// Photos and videos picked from the library (the phone's page); by
  /// default the library's own picker.
  final Future<List<String>> Function()? pickMedia;

  /// Photos and videos picked from the phone's files (the phone's page).
  final Future<List<String>> Function() pickFiles;

  /// Apple Photos beside the folders on the desktop's page (spec §10.50);
  /// by default the Mac's, where the app runs on one.
  final MediaLibrary? photos;

  @override
  State<ColorPage> createState() => _ColorPageState();
}

class _ColorPageState extends State<ColorPage> {
  ColorController? controller;
  Object? failed;
  final _diveTime = TextEditingController();

  // The clock offset is one row until it is opened.
  bool _offsetOpen = false;
  Timer? _hold;

  // Apple Photos on the desktop's page: the working folder of what was
  // picked there, and the one the results wait in on their way into an
  // album (with the output folder as it was before).
  String? _photosSource;
  String? _photosOut;
  String _outputBefore = '';
  bool _wasRunning = false;
  int _photosCount = 0;

  // While the results of a run are being saved into Photos: no new run,
  // and the switch stays as it is.
  bool _savingPhotos = false;

  MediaLibrary? get _photos => widget.phone
      ? null
      : widget.photos ??
            (widget.services.capabilities.photos
                ? const PlatformMediaLibrary()
                : null);

  Future<void> _fromPhotos() async {
    final c = controller!;
    final String? dir;
    try {
      dir = await pickFromPhotos(
        _photos!,
        widget.services.tempDir,
        page: colorPage,
      );
    } on Exception catch (e) {
      c.message('Could not pick from Photos: $e');
      return;
    }
    if (dir == null || !mounted) {
      return;
    }
    final picked = dir;
    setState(() {
      _photosSource = picked;
      _photosCount = mediaIn(picked).length;
    });
    await c.setSource(picked, remember: false);
  }

  void _intoPhotos(bool on) {
    final c = controller!;
    if (on) {
      _outputBefore = c.outputText;
      final dir = widget.services.tempDir('uwmedia_photos_out_').path;
      setState(() => _photosOut = dir);
      c.setOutput(dir, remember: false);
    } else {
      setState(() => _photosOut = null);
      c.setOutput(_outputBefore, remember: false);
    }
  }

  Future<void> _chooseAlbum() async {
    final album = await chooseResultAlbum(context, widget.services.config);
    if (album == null || !mounted) {
      return;
    }
    if (_photosOut == null) {
      _intoPhotos(true);
    } else {
      setState(() {});
    }
  }

  // A run that ended with the results waiting for Photos: into an album.
  void _runWatch() {
    final c = controller;
    if (c == null) {
      return;
    }
    final ended = _wasRunning && !c.isRunning;
    _wasRunning = c.isRunning;
    final out = _photosOut;
    final library = _photos;
    if (!ended || out == null || library == null) {
      return;
    }
    if (c.statusText == 'Stopped') {
      c.message(discardStopped(out));
      return;
    }
    // Into Photos: no file is left to open, no folder to show.
    c.forgetWritten();
    setState(() => _savingPhotos = true);
    unawaited(
      widget.services.jobs
          .during(
            savingIntoPhotosJob,
            () => saveFolderIntoPhotos(
              library,
              out,
              album: keptResultAlbum(widget.services.config),
              albumId: keptResultAlbumId(widget.services.config),
            ),
          )
          .then((lines) {
            if (mounted) {
              setState(() => _savingPhotos = false);
              lines.forEach(c.message);
            }
          }),
    );
  }

  // A press held on the picture itself (not on an overlay) shows the
  // original until it is let go.
  void _holdStarted() {
    _hold?.cancel();
    final c = controller!;
    if (c.dragging) {
      return;
    }
    _hold = Timer(originalHold, () => c.showOriginal = true);
  }

  void _holdEnded() {
    _hold?.cancel();
    _hold = null;
    controller?.showOriginal = false;
  }

  @override
  void initState() {
    super.initState();
    widget.services.templatesRevision.addListener(_templatesChanged);
    widget.services.watermarksRevision.addListener(_watermarksChanged);
    widget.services.keptLogsRevision.addListener(_keptLogsChanged);
    widget.services.profilesRevision.addListener(_profilesChanged);
    AppLog.timed(
      'Color',
      'Setting up the Color page',
      () => widget.setup(widget.services),
    ).then(
      (made) {
        if (!mounted) {
          made.dispose();
          return;
        }
        setState(() => controller = made);
        made
          ..addListener(_runWatch)
          ..addListener(_partWatch)
          ..refreshPreview();
      },
      onError: (Object e) {
        if (mounted) {
          setState(() => failed = e);
        }
      },
    );
  }

  // The space bar's place on a computer: the card of the preview, the
  // player's line and the part (owner, 2026-12-11). A press in the card
  // gives it the keys, unless something in it has them already.
  final _playKeys = FocusNode(debugLabel: 'the live preview');

  void _playKeysWanted() {
    if (widget.services.capabilities.desktop && !_playKeys.hasFocus) {
      _playKeys.requestFocus();
    }
  }

  // Space plays and stops, also with a button of the card in focus (it
  // is not pressed by it then); a field that is typed in keeps it.
  KeyEventResult _playKey(FocusNode node, KeyEvent event) {
    final c = controller;
    if (c == null ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.space ||
        !widget.services.capabilities.desktop ||
        !(c.canPlay || c.playing) ||
        FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    unawaited(c.togglePlay());
    return KeyEventResult.handled;
  }

  // The arrow keys' place on a computer: the part's ends (0.2 fixing
  // FIX9).
  final _partKeys = FocusNode(debugLabel: 'the part of the video');
  int _partMoves = 0;

  // An end of the part was moved: the arrow keys are its own from then
  // on, until something else is clicked.
  void _partWatch() {
    final c = controller;
    if (c == null || c.partMoves == _partMoves) {
      return;
    }
    _partMoves = c.partMoves;
    if (widget.services.capabilities.desktop && c.partEndMoved != null) {
      _partKeys.requestFocus();
    }
  }

  // Left and right move the end moved last by a second, with Shift by
  // one frame.
  KeyEventResult _partKey(FocusNode node, KeyEvent event) {
    final c = controller;
    if (c == null || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final sign = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1.0,
      LogicalKeyboardKey.arrowRight => 1.0,
      _ => null,
    };
    if (sign == null || c.partEndMoved == null) {
      return KeyEventResult.ignored;
    }
    c.nudgeMovedPartEnd(
      sign * (HardwareKeyboard.instance.isShiftPressed ? c.frameSeconds : 1),
    );
    return KeyEventResult.handled;
  }

  // A page saved in the Overlay Designer is offered at once.
  void _templatesChanged() => controller?.picker.reload();

  // Logs kept or removed on the Dive Logs page: the file shown is matched
  // to them again.
  void _keptLogsChanged() => controller?.loadDives();

  // A watermark added or changed on the Settings page is offered at once.
  void _watermarksChanged() => controller?.watermarksChanged();

  // Color Tuning saved or deleted a profile: the list read again.
  Future<void> _profilesChanged() async {
    String? bundled;
    try {
      bundled = await rootBundle.loadString('assets/color.yaml');
    } on Object {
      bundled = null;
    }
    if (!mounted) {
      return;
    }
    controller?.profilesChanged(widget.services.config.colorProfiles(bundled));
  }

  @override
  void dispose() {
    widget.services.templatesRevision.removeListener(_templatesChanged);
    widget.services.watermarksRevision.removeListener(_watermarksChanged);
    widget.services.keptLogsRevision.removeListener(_keptLogsChanged);
    widget.services.profilesRevision.removeListener(_profilesChanged);
    _hold?.cancel();
    _gone = true;
    for (final picture in _linePictures) {
      picture.dispose();
    }
    controller?.dispose();
    _partKeys.dispose();
    _playKeys.dispose();
    _diveTime.dispose();
    super.dispose();
  }

  // The desktop's source: files picked in the dialog, one or several.
  Future<void> _pickSourceFiles() async {
    final c = controller!;
    final files = await widget.dialogs.pickFiles(
      c.dialogDir(colorSourceDirField),
    );
    if (files.isEmpty || !mounted) {
      return;
    }
    c.rememberDialogDir(colorSourceDirField, p.dirname(files.first));
    setState(() => _photosSource = null);
    await c.setSourceFiles(files);
  }

  Future<void> _pickOutputFolder() async {
    final c = controller!;
    final path = await widget.dialogs.pickFolder(
      c.dialogDir(colorOutputDirField),
    );
    if (path == null || !mounted) {
      return;
    }
    c.rememberDialogDir(colorOutputDirField, path);
    if (_photosOut != null) {
      // Out of Photos again, into the folder picked.
      setState(() => _photosOut = null);
    }
    c.setOutput(path);
  }

  // Where the desktop's photos and videos come from and where the
  // results go: picked, not typed (owner, 2026-11-16; spec §10.65). The
  // button that picks them stands over the picture (spec §10.223).
  Widget _chooser() => PlaceMenuButton(
    label: chooseMediaLabel,
    icon: Icons.photo_library_outlined,
    filled: false,
    enabled: !controller!.isRunning,
    places: [
      (
        icon: Icons.description_outlined,
        label: filesPlaceLabel,
        onPressed: _pickSourceFiles,
      ),
      if (_photos != null)
        (
          icon: Icons.photo_library_outlined,
          label: photoLibraryPlaceLabel,
          onPressed: _fromPhotos,
        ),
    ],
  );

  // Where the results go, as the page says it; `null` before a folder
  // is chosen.
  String? _outputPlace() {
    final c = controller!;
    return _photosOut != null
        ? saveToText(null, keptResultAlbum(widget.services.config))
        : c.outputText.trim().isEmpty
        ? null
        : c.displayPath(c.outputText);
  }

  // The tab "Files" on a computer: what was chosen, where the results go
  // and how they are written.
  List<Widget> _filesPanel() {
    final c = controller!;
    final running = c.isRunning;
    final fromPhotos = _photosSource != null && c.sourceText == _photosSource;
    return [
      _heading('Photos and videos'),
      if (_photos != null) const PhotosFetching(),
      if (c.hasSource)
        SelectableText(
          fromPhotos ? fromPhotosText(_photosCount) : c.sourceSummary,
          style: const TextStyle(fontSize: 12),
        )
      else
        const MutedText(
          'None chosen yet: "$chooseMediaLabel" over the picture.',
          size: 12,
        ),
      _heading('Saved to'),
      SaveToPlace(
        location: _outputPlace(),
        enabled: !running && !_savingPhotos,
        places: [
          (
            icon: Icons.folder_outlined,
            label: folderPlaceLabel,
            onPressed: _pickOutputFolder,
          ),
          if (_photos != null)
            (
              icon: Icons.photo_library_outlined,
              label: saveToAlbumChoice,
              onPressed: _chooseAlbum,
            ),
        ],
      ),
      // The room the results take, and when the disk has not got it
      // (spec §10.96).
      if (c.spaceText.isNotEmpty)
        c.spaceShort
            ? Row(
                spacing: 6,
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: partlyMatchedColor,
                  ),
                  Expanded(
                    child: Text(
                      c.spaceText,
                      style: const TextStyle(
                        fontSize: 12,
                        color: partlyMatchedColor,
                      ),
                    ),
                  ),
                ],
              )
            : MutedText(c.spaceText),
      const Text('Output filename'),
      DropdownButton<String>(
        isExpanded: true,
        value: c.filenameFormat,
        items: [
          for (final label in c.filenameFormatList)
            DropdownMenuItem(value: label, child: Text(label)),
        ],
        onChanged: running ? null : (v) => c.filenameFormat = v!,
      ),
      Tooltip(
        message:
            'Leave a file alone when its output is already in the '
            'output folder, instead of writing a _1 copy. Lets an '
            'interrupted batch pick up where it stopped.',
        child: Row(
          children: [
            const Expanded(child: Text('Skip if target exists')),
            Switch(
              value: c.skipExisting,
              onChanged: running ? null : (v) => c.skipExisting = v,
            ),
          ],
        ),
      ),
      Row(
        children: [
          const Expanded(child: Text('Hardware acceleration')),
          Switch(
            value: c.hwAccel,
            onChanged: running ? null : (v) => c.hwAccel = v,
          ),
        ],
      ),
    ];
  }

  // The dive of the file shown, its logs and the clock offset: with the
  // overlays on a computer, which draw its values (spec §10.223).
  List<Widget> _diveLines() {
    final c = controller!;
    final running = c.isRunning;
    return [
      KeyedSubtree(key: _diveKey, child: _heading('The dive')),
      MutedText(_diveText()),
      DiveMatchButton(
        matches: c.diveMatches,
        pending: c.diveMatchesPending,
        onDiveLogs: () => widget.services.openPage(diveLogsTitle),
      ),
      GarminMissingOffer(
        services: widget.services,
        matches: c.garminMatches,
        enabled: !running,
        onKey: (set) => c.datesWithoutLogs = set,
        ask: _askGarmin,
        onAsked: () => setState(() => _askGarmin = false),
      ),
      SubsurfaceMissingOffer(
        services: widget.services,
        matches: c.garminMatches,
        enabled: !running,
      ),
      // With logs kept, the way to the Dive Logs page is in the list.
      DiveLogsLink(
        services: widget.services,
        kept: keptLogsIn(c.keptLogsDir),
        enabled: !running,
      ),
      _offsetRow(),
    ];
  }

  // A heading in a computer's panel.
  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(
      text,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    ),
  );

  Widget _preview(BoxConstraints constraints, {double? most}) {
    final c = controller!;
    // A wide phone page (an iPad) has room for a larger picture.
    // A computer's picture takes what its side of the page has (spec
    // §10.223), up to the preview's own width.
    var width = constraints.maxWidth.clamp(
      200.0,
      widget.phone ? 1200.0 : previewWorkingWidth.toDouble(),
    );
    var height = width * c.viewHeight / c.viewWidth;
    // An upright picture as wide as the page would fill the screen and
    // push the controls off it: no higher than a share of the screen.
    final room =
        most ?? previewRoom(MediaQuery.sizeOf(context), phone: widget.phone);
    if (height > room) {
      height = room;
      width = height * c.viewWidth / c.viewHeight;
    }
    final toFrame = c.viewWidth / width;
    final original = c.showOriginal && c.originalImage != null;
    final image = original ? c.originalImage : c.previewImage;
    // One finger on an overlay moves it; one finger on the picture moves
    // the picture under the window, two fingers zoom it (owner,
    // 2026-11-19: on the preview itself, no "Select picture…").
    final comparing = _comparing;
    void moveLine(Offset at) =>
        setState(() => _compareAt = (at.dx / width).clamp(0.0, 1.0));
    final listener = Listener(
      onPointerDown: (e) {
        if (comparing) {
          // A finger moves the line between the two pictures, nothing else.
          moveLine(e.localPosition);
          return;
        }
        _touches[e.pointer] = e.localPosition;
        _moved = 0;
        if (_touches.length > 1) {
          // A second finger: no overlay is moved, no original shown.
          _holdEnded();
          c.release();
          _swipeFrom = null;
          return;
        }
        if (!c.isRunning) {
          c.pressAt(
            e.localPosition.dx * toFrame,
            e.localPosition.dy * toFrame,
            _handleReach * toFrame,
          );
        }
        // A finger off the overlays on a picture not cut may swipe to
        // the next file (owner, 2026-12-23).
        _swipeFrom =
            e.kind == PointerDeviceKind.touch &&
                !c.dragging &&
                !c.outputCropped &&
                c.stepsFiles
            ? e.localPosition
            : null;
        _holdStarted();
      },
      onPointerMove: c.isRunning
          ? null
          : (e) {
              if (comparing) {
                moveLine(e.localPosition);
                return;
              }
              final before = _touches[e.pointer];
              if (before == null) {
                return;
              }
              if (_touches.length > 1) {
                final others = [
                  for (final MapEntry(:key, :value) in _touches.entries)
                    if (key != e.pointer) value,
                ];
                final other = others.first;
                _touches[e.pointer] = e.localPosition;
                if (!c.canCrop) {
                  return;
                }
                final was = (before - other).distance;
                final now = (e.localPosition - other).distance;
                if (was > 1 && now > 1) {
                  c.zoomCrop(now / was);
                }
                // The middle of the two moves half as far as the finger.
                final by = (e.localPosition - before) / 2;
                c.panCrop(by.dx / width, by.dy / height);
                return;
              }
              _touches[e.pointer] = e.localPosition;
              final from = _swipeFrom;
              if (from != null && (e.localPosition - from).distance > 6) {
                // A swipe, not a press held for the original.
                _holdEnded();
              }
              if (c.dragging) {
                c.dragTo(
                  e.localPosition.dx * toFrame,
                  e.localPosition.dy * toFrame,
                );
                return;
              }
              if (!c.canCrop) {
                return;
              }
              final by = e.localPosition - before;
              _moved += by.distance;
              if (_moved > 6) {
                // A drag, not a press held for the original.
                _holdEnded();
              }
              c.panCrop(by.dx / width, by.dy / height);
            },
      // A pinch on a trackpad.
      onPointerPanZoomStart: (_) => _trackpadScale = 1,
      onPointerPanZoomUpdate: c.isRunning || !c.canCrop
          ? null
          : (e) {
              if (e.scale > 0 && _trackpadScale > 0) {
                c.zoomCrop(e.scale / _trackpadScale);
              }
              _trackpadScale = e.scale;
            },
      onPointerUp: (e) {
        _touches.remove(e.pointer);
        _holdEnded();
        final from = _swipeFrom;
        _swipeFrom = null;
        if (from != null && _touches.isEmpty && !c.isRunning) {
          final by = e.localPosition - from;
          if (by.dx.abs() >= swipeReach && by.dx.abs() > 2 * by.dy.abs()) {
            final step = by.dx < 0 ? 1 : -1;
            if (step > 0 ? c.canStepFileOn : c.canStepFileBack) {
              unawaited(c.stepFile(step));
            }
          }
        }
        if (!c.isRunning) {
          c.release();
        }
      },
      onPointerCancel: (e) {
        _touches.remove(e.pointer);
        _holdEnded();
        c.release();
      },
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image != null) RawImage(image: image, fit: BoxFit.fill),
            if (comparing) ...[
              ClipRect(
                key: const ValueKey('compare original'),
                clipper: _LeftShare(_compareAt),
                child: RawImage(image: c.originalImage, fit: BoxFit.fill),
              ),
              Positioned(
                left: width * _compareAt - 1,
                top: 0,
                bottom: 0,
                child: const SizedBox(
                  width: 2,
                  child: ColoredBox(color: Colors.white),
                ),
              ),
              const Align(
                alignment: Alignment.topLeft,
                child: _PictureLabel('Original'),
              ),
              const Align(
                alignment: Alignment.topRight,
                child: _PictureLabel('Corrected'),
              ),
            ],
            if (image != null && _shownRaw(c))
              const Positioned(right: 8, bottom: 8, child: RawBadge()),
            if (c.previewLoading) const Center(child: LoadingIcon()),
            if (image == null && !c.previewLoading)
              const Center(child: AppIconMark(key: ValueKey('preview empty'))),
            if (original && !comparing)
              const Align(
                alignment: Alignment.topLeft,
                child: _PictureLabel('Original'),
              )
            else if (!comparing)
              CustomPaint(
                painter: _SelectionPainter(
                  box:
                      c.markDragBox ??
                      (c.selectedOverlay == null
                          ? null
                          : c.boxOf(c.selectedOverlay!)),
                  scale: 1 / toFrame,
                  dragging: c.dragging,
                ),
              ),
          ],
        ),
      ),
    );
    final sized = SizedBox(
      key: const ValueKey('preview'),
      width: width,
      height: height,
      // A touch on the preview is the picture's from the moment a finger
      // is down (it moves an overlay or the picture, two fingers zoom):
      // the page it lies in scrolls, and would take the drag and then
      // the second finger too.
      child: RawGestureDetector(
        gestures: {
          _PreviewTouch: GestureRecognizerFactoryWithHandlers<_PreviewTouch>(
            _PreviewTouch.new,
            (_) {},
          ),
        },
        child: listener,
      ),
    );
    // A picture made narrower for its height lies in the middle, on a
    // computer too: stretched to the card's width, it was wider than the
    // box and the pointer took it to be (owner, 2026-11-19).
    return Align(heightFactor: 1, child: sized);
  }

  // Whether the photo shown is a RAW file (its badge, owner, 2026-12-23).
  static bool _shownRaw(ColorController c) {
    final path = c.shownPath;
    return path != null && !c.showsVideo && isRawPath(path);
  }

  // Where a swipe to another file started; `null` when the finger is not
  // one.
  Offset? _swipeFrom;

  // The fingers on the preview and where each is; how far a single one
  // has gone since it came down; a trackpad pinch's last scale.
  final _touches = <int, Offset>{};

  // The picture split to compare (owner, 2026-12-19, for the store's "before
  // and after"; spec §10.235): the original left of [_compareAt] (a share
  // of the width), the corrected picture right of it.
  bool _compare = false;
  double _compareAt = 0.5;

  // Whether the split is shown: on, with both pictures, the colour on and
  // the video standing still (a playing video's frames have no original).
  bool get _comparing {
    final c = controller!;
    return _compare &&
        c.colorChecked &&
        !c.playing &&
        c.originalImage != null &&
        c.previewImage != null;
  }

  // Always there, off with the correction off: the line it stands on
  // keeps its height, and the picture its size, when a profile is chosen
  // or "Off" (owner on the Mac, 2026-12-26: "when i move from off to the
  // other profiles the video size is changed").
  Widget _compareButton({BoxConstraints? constraints}) => IconButton(
    key: const ValueKey('compare'),
    padding: constraints == null ? null : EdgeInsets.zero,
    constraints: constraints,
    icon: Icon(_compare ? Icons.compare : Icons.compare_outlined),
    isSelected: _compare && controller!.colorChecked,
    tooltip: _compare
        ? 'Compare off'
        : 'Compare: the original on the left, corrected on the right',
    onPressed: controller!.colorChecked
        ? () => setState(() {
            _compare = !_compare;
            _compareAt = 0.5;
          })
        : null,
  );
  double _moved = 0;
  double _trackpadScale = 1;

  // One end of the part to write: its name and time, a second earlier
  // and later (held: a frame), and the end put at the frame shown.
  Widget _partEnd(ColorController c, {required bool start}) {
    Widget step(String name, double seconds, IconData icon, String tip) {
      final frame = seconds.sign * c.frameSeconds;
      return IconButton(
        key: ValueKey(name),
        icon: Icon(icon, size: 20),
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        onPressed: c.canNudgePart(start: start, seconds: seconds)
            ? () => c.nudgePart(start: start, seconds: seconds)
            : null,
        onLongPress: c.canNudgePart(start: start, seconds: frame)
            ? () => c.nudgePart(start: start, seconds: frame)
            : null,
      );
    }

    final what = start ? 'start' : 'end';
    final at = start ? c.part.start : c.part.end;
    // The end the arrow keys move on a computer: the one moved last.
    final keyed =
        widget.services.capabilities.desktop && c.partEndMoved == !start;
    final time = Text(
      '${start ? 'Start' : 'End'} ${partClock(at)}',
      key: ValueKey('part $what text'),
      style: TextStyle(
        fontSize: 12,
        fontWeight: keyed ? FontWeight.w600 : null,
      ),
    );
    // "Here" has something to do when the frame shown is not that end
    // already.
    final here =
        c.canTrim &&
        !c.isRunning &&
        (c.scrubSeconds - at).abs() > c.frameSeconds / 2;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // As wide with any time, so the buttons stand still.
        SizedBox(
          width: 86,
          child: keyed
              ? Tooltip(
                  message:
                      'The arrow keys move the $what: 1 s, with Shift '
                      'one frame',
                  child: time,
                )
              : time,
        ),
        step(
          start ? 'part earlier' : 'part end earlier',
          -1,
          Icons.remove,
          'The $what 1 s earlier (hold: one frame)',
        ),
        step(
          start ? 'part start later' : 'part later',
          1,
          Icons.add,
          'The $what 1 s later (hold: one frame)',
        ),
        IconButton(
          key: ValueKey('part $what here'),
          icon: Icon(start ? Icons.first_page : Icons.last_page, size: 20),
          tooltip: start
              ? 'Start the part at the frame shown'
              : 'End the part at the frame shown',
          visualDensity: VisualDensity.compact,
          onPressed: !here ? null : (start ? c.partStartHere : c.partEndHere),
        ),
      ],
    );
  }

  // The written file, or its folder, in the system's own program; a
  // line when the system would not.
  Future<void> _openWritten(String path, {bool folder = false}) async {
    var opened = false;
    try {
      opened = folder || widget.services.capabilities.desktop
          ? await widget.open(Uri.file(path))
          : await widget.openSaved(path);
    } on Exception {
      opened = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open ${p.basename(path)}')),
      );
    }
  }

  // The page for the one video (spec §10.168): over this one, on the same
  // controller. While it is open the mark goes through the whole video;
  // back here it stays within the part chosen.
  bool _videoPageOpen = false;

  Future<void> _openVideoPage() async {
    final c = controller!;
    if (_videoPageOpen) {
      return;
    }
    _videoPageOpen = true;
    try {
      await c.pausePlay();
      if (!mounted) {
        return;
      }
      c.markFree = true;
      // The window's close button closes this page, not the app (owner,
      // 2026-12-15; spec §10.178).
      final closing = widget.services.closing;
      // One click comes twice on Windows (as a close and as a quit,
      // spec §10.219): the page is closed once, and both are taken.
      var taken = false;
      bool back() {
        if (taken) {
          return true;
        }
        if (!mounted || !_videoPageOpen) {
          return false;
        }
        taken = true;
        Navigator.of(context, rootNavigator: true).pop();
        return true;
      }

      closing?.back = back;
      try {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => Dialog.fullscreen(
            child: VideoPage(
              controller: c,
              desktop: widget.services.capabilities.desktop,
              units: normalizeUnits(widget.services.config.settings()['units']),
              beginStage: _beginStage,
              endStage: (stage, unwatch, {required keep}) {
                unwatch();
                c.closeSubjectStage(stage, keep: keep);
              },
            ),
          ),
        );
      } finally {
        if (closing?.back == back) {
          closing?.back = null;
        }
        await c.pausePlay();
        c.markFree = false;
      }
    } finally {
      _videoPageOpen = false;
    }
  }

  // The stage for the part chosen, as a job of the app while it follows
  // (spec §10.157); `null` when there is none to open.
  Future<({SubjectStage stage, void Function() unwatch})?> _beginStage() async {
    final c = controller!;
    final stage = await c.openSubjectStage();
    if (stage == null) {
      return null;
    }
    if (!mounted) {
      stage.dispose();
      return null;
    }
    final unwatch = widget.services.jobs.watch(
      stage,
      () => stage.following,
      'Following a subject',
      stop: () async => stage.stopFollowing(),
    );
    return (stage: stage, unwatch: unwatch);
  }

  // How to zoom, behind a mark (spec §10.205).
  static const _zoomTipPhone =
      'Zoom in with two fingers and drag the picture to the part to keep.';
  static const _zoomTipDesktop =
      'Zoom in with the slider or a pinch on the trackpad, and drag the '
      'picture to the part to keep.';

  // How far the picture is zoomed in, and the way back. On a computer
  // with a slider too: a mouse has no two fingers.
  List<Widget> _zoomRow() {
    final c = controller!;
    final zoom = 1 / c.cropSize;
    return [
      if (!widget.phone || c.cropSize < 1)
        Row(
          children: [
            const Icon(Icons.zoom_in, size: 18),
            if (widget.phone)
              const Spacer()
            else
              Expanded(
                child: Slider(
                  key: const ValueKey('crop zoom'),
                  min: 1,
                  max: 1 / minCropSize,
                  value: zoom.clamp(1, 1 / minCropSize),
                  onChanged: c.isRunning ? null : (v) => c.setCrop(size: 1 / v),
                ),
              ),
            Text('${zoom.toStringAsFixed(1)}×'),
            TextButton(
              onPressed: c.isRunning ? null : c.clearCrop,
              child: const Text('Reset'),
            ),
            if (!widget.phone) const InfoTip(_zoomTipDesktop),
          ],
        ),
    ];
  }

  /// How the clock offset works, behind a mark beside its buttons.
  static const clockOffsetHelp =
      'The overlay shows the dive at the time the camera wrote into the '
      'file. When the camera\'s clock and the dive computer\'s differ, the '
      'readings are early or late: the clock offset corrects that.\n\n'
      'The easy way: go to a frame where the dive computer can be read, '
      'type the dive time it shows (mm:ss) at "Computer shows" and press '
      'Set. That frame becomes that moment of the dive.\n\n'
      'By hand: the buttons move the overlay a second, ten seconds or a '
      'minute at a time until its depth follows the scene; 0 takes the '
      'correction away. Hours is for a camera left on another time zone.';

  Widget _offsetControls({bool heading = true}) {
    final c = controller!;
    final enabled = c.canSync && !c.isRunning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 2,
          children: [
            if (heading) const Text('Clock offset'),
            for (final (seconds, label) in const [
              (-60.0, '-1m'),
              (-10.0, '-10s'),
              (-1.0, '-1s'),
              (1.0, '+1s'),
              (10.0, '+10s'),
              (60.0, '+1m'),
            ])
              Tooltip(
                message:
                    'Move the overlay against the footage until its depth '
                    'follows the scene',
                child: TextButton(
                  onPressed: enabled ? () => c.nudgeOffset(seconds) : null,
                  child: Text(label),
                ),
              ),
            SizedBox(
              width: 72,
              child: Text(c.offsetSecondsText, textAlign: TextAlign.right),
            ),
            Tooltip(
              message: 'Back to no correction',
              child: TextButton(
                onPressed: enabled ? c.resetOffset : null,
                child: const Text('0'),
              ),
            ),
            const InfoTip(key: ValueKey('clock offset tip'), clockOffsetHelp),
          ],
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            const Text('Computer shows'),
            SizedBox(
              width: 80,
              child: TextField(
                controller: _diveTime,
                enabled: enabled,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'mm:ss',
                ),
                onSubmitted: c.syncToDiveTime,
              ),
            ),
            // What Set does is said behind the mark above, with the rest
            // (owner on the Mac, 2026-12-27; spec §10.278).
            OutlinedButton(
              onPressed: enabled
                  ? () => c.syncToDiveTime(_diveTime.text)
                  : null,
              child: const Text('Set'),
            ),
            const Text('Hours'),
            Tooltip(
              message: 'Whole hours, for a camera left on home time',
              child: DropdownButton<int>(
                value: c.offsetHours,
                items: [
                  for (var h = -12; h <= 14; h++)
                    DropdownMenuItem(
                      value: h,
                      child: Text('${h > 0 ? '+' : ''}$h h'),
                    ),
                ],
                onChanged: enabled ? (v) => c.setOffsetHours(v ?? 0) : null,
              ),
            ),
          ],
        ),
        if (c.offsetText.isNotEmpty) MutedText(c.offsetText),
      ],
    );
  }

  // The offset is one row that says what is set, opened to the controls
  // when it is to be changed (Python: the controls always there; spec
  // §10.62, on the desktop too since §10.64).
  Widget _offsetRow() {
    final c = controller!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _offsetOpen = !_offsetOpen),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              spacing: 8,
              children: [
                const Text('Clock offset'),
                Expanded(child: MutedText(c.offsetSummary, maxLines: 1)),
                Icon(_offsetOpen ? Icons.expand_less : Icons.expand_more),
              ],
            ),
          ),
        ),
        if (_offsetOpen) _offsetControls(heading: false),
      ],
    );
  }

  // The overlays added and the watermarks.
  List<Widget> _overlayControls() {
    final c = controller!;
    return [
      // As tall as its rows, each with its own way out (Python: a
      // list of a fixed height and "Remove Selected"; spec §10.62).
      if (c.overlays.isNotEmpty)
        DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF3A3A3A),
            border: Border.all(color: const Color(0xFF4A4A4A)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            children: [
              for (final (i, overlay) in c.overlays.indexed)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 12),
                  child: Row(
                    spacing: 6,
                    children: [
                      Expanded(child: Text(overlay.label)),
                      // How transparent the computer's picture is behind
                      // the readings: a chip, whose tap opens a slider
                      // (spec §10.260).
                      if (overlay.choice != null)
                        OverlayTransparencyChip(
                          title: overlay.label,
                          value: overlay.background,
                          onPick: c.isRunning
                              ? null
                              : (v) => c.setOverlayBackground(i, v),
                          onTry: (v) => c.previewOverlayBackground(i, v),
                        ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: 'Remove this overlay',
                        visualDensity: VisualDensity.compact,
                        onPressed: c.isRunning
                            ? null
                            : () => c.removeOverlayAt(i),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilledButton(
          onPressed: c.isRunning ? null : _addOverlay,
          child: const Text('+ Add Overlay…'),
        ),
      ),
      if (c.watermarkStore != null) ...[
        // Several can be on at once (owner, 2026-11-16). The label
        // on a line of its own, so the first one starts under it
        // like the rest (owner, 2026-11-24).
        // What the ticks do behind a mark, not as a text under them
        // (owner on the Mac, 2026-12-26; spec §10.277).
        Row(
          children: [
            const Text('Watermarks'),
            if (c.watermarkList.isNotEmpty)
              const InfoTip(
                key: ValueKey('watermarks tip'),
                'Those ticked go on every photo and video of the run, with '
                'or without a dive. Drag one on the preview to move it for '
                'this session.',
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final name in c.watermarkList)
              FilterChip(
                label: Text(name),
                selected: c.isWatermarkOn(name),
                onSelected: c.isRunning
                    ? null
                    : (on) => c.setWatermark(name, on),
              ),
          ],
        ),
        if (c.watermarkList.isEmpty)
          const MutedText(
            'Your logo or name on every photo and video: add it '
            'under Settings → My watermarks.',
            size: 11,
          ),
        if (c.watermarksMoved)
          Row(
            children: [
              const Expanded(
                child: MutedText(
                  'Moved on the preview: used so until the app is '
                  'closed. Settings keeps its own place.',
                  size: 11,
                ),
              ),
              TextButton(
                onPressed: c.isRunning ? null : c.resetWatermarkPlaces,
                child: const Text('Put back'),
              ),
            ],
          ),
      ],
    ];
  }

  // The part of the video to write, and the way to the Video page.
  List<Widget> _partControls() {
    final c = controller!;
    return [
      Focus(
        focusNode: _partKeys,
        onKeyEvent: _partKey,
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            // Each end of the part with its time and its own
            // buttons (0.2 fixing FIX9: the handles alone were
            // too coarse): a second earlier or later, a frame when
            // held, and "here" for the frame shown. Always there,
            // off where there is no room: neither the line's
            // width nor the page's height changes when a part is
            // set (owner, 2026-11-29: the page jumped).
            _partEnd(c, start: true),
            _partEnd(c, start: false),
            MutedText(
              c.trimmed
                  ? '${(c.part.end - c.part.start).toStringAsFixed(1)} s'
                  : 'The whole video',
              size: 12,
            ),
            IconButton(
              key: const ValueKey('whole video'),
              icon: const Icon(Icons.settings_backup_restore, size: 18),
              tooltip: 'The whole video again',
              visualDensity: VisualDensity.compact,
              onPressed: !c.trimmed || c.isRunning ? null : c.clearPart,
            ),
          ],
        ),
      ),
      // The parts; the Video page is the tab Edit's (owner, 2026-12-18:
      // the "Video…" button here "is not needed since we now have edit
      // tab"; spec §10.225).
      MutedText(c.partsText, key: const ValueKey('parts line'), size: 12),
    ];
  }

  Future<void> _addOverlay() async {
    final c = controller!..openPicker();
    await showDialog<void>(
      context: context,
      builder: (context) => _AddOverlayDialog(controller: c),
    );
  }

  Future<void> _pickMedia({required bool fromFiles}) async {
    final c = controller!;
    final pick = fromFiles
        ? widget.pickFiles
        : widget.pickMedia ?? () => const PlatformMediaLibrary().pick();
    final List<String> files;
    try {
      files = await pick();
    } on Exception catch (e) {
      c.message(
        'Could not pick from ${fromFiles ? 'Files' : 'the library'}: $e',
      );
      return;
    }
    if (files.isEmpty || !mounted) {
      return;
    }
    final dir = collectPicked(files, widget.services.tempDir);
    await c.setSource(dir.path);
  }

  // The line a video's mark, or the photo shown, is moved on.
  Widget _scrubLine() {
    final c = controller!;
    return c.showsVideo
        // A video: one line for where it stands and for the
        // part the run keeps (owner, 2026-11-29; spec
        // §10.126). It shows the whole video until a part
        // is set, then the part with a margin around it,
        // so that ten seconds of a long video can be set
        // finely.
        // The same zoom as the tab Edit's, kept from tab to tab (owner,
        // 2026-12-18: "isnt it better that all support zoom"; spec
        // §10.227).
        ? TimelineZoom(
            controller: c,
            name: 'color',
            line: (pinching) {
              final view = c.timelineView;
              return VideoTimeline(
                key: const ValueKey('video timeline'),
                seconds: c.videoSeconds,
                position: c.scrubSeconds,
                from: view.from,
                until: view.until,
                partStart: c.trimmed ? c.part.start : null,
                partEnd: c.trimmed ? c.part.end : null,
                // The other parts set on the tab Edit (spec §10.168),
                // fainter.
                others: [
                  for (final part in c.partList)
                    if (c.trimmed && part != c.part) part,
                ],
                // The video's pictures and the dive's depth along it, as
                // on the tab Edit (spec §10.223).
                pictures: _linePicturesNow(),
                depths: c.videoDepths,
                depthText: _depthText,
                // As high as the tab Edit's: the line does not change
                // from tab to tab.
                height: videoPageTimelineHeight,
                enabled: c.scrubEnabled && !c.isRunning,
                onSeek: (seconds) {
                  if (!pinching()) {
                    unawaited(c.scrubToSeconds(seconds));
                  }
                },
                onPart: c.canTrim
                    ? (start, end) {
                        if (!pinching()) {
                          c.setPart(start, end);
                        }
                      }
                    : null,
              );
            },
          )
        // Several photos: the slider goes through them.
        : Slider(
            key: const ValueKey('scrub'),
            min: c.scrubFrom.toDouble(),
            max: math.max(c.scrubUntil, c.scrubFrom + 1).toDouble(),
            value: c.scrubValue
                .clamp(c.scrubFrom, math.max(c.scrubUntil, c.scrubFrom + 1))
                .toDouble(),
            onChanged: c.scrubEnabled && !c.isRunning
                ? (v) => c.scrubTo(v.round(), dragged: true)
                : null,
          );
  }

  // Several files with a video first: the file shown and a step to the one
  // before and after (owner, 2026-12-18: "I can only view the first one in
  // the player"; spec §10.229).
  // [low]: a phone held upright, where the line is lower and has the way
  // to the Review page at its end (owner on the Galaxy S25, 2026-12-31:
  // the line "takes up too much space", the Review button "a whole
  // row"; spec §10.289).
  Widget _fileSteps({bool low = false}) {
    final c = controller!;
    const lowButton = BoxConstraints(minWidth: 40, minHeight: 36);
    final own = c.ownChoiceCount;
    return Row(
      children: [
        IconButton(
          key: const ValueKey('preview file back'),
          tooltip: 'The file before',
          icon: const Icon(Icons.chevron_left),
          padding: low ? EdgeInsets.zero : null,
          constraints: low ? lowButton : null,
          onPressed: c.canStepFileBack ? () => c.stepFile(-1) : null,
        ),
        Expanded(
          child: Text(
            c.fileStepText,
            key: const ValueKey('preview file'),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: low ? const TextStyle(fontSize: 13) : null,
          ),
        ),
        IconButton(
          key: const ValueKey('preview file on'),
          tooltip: 'The file after',
          icon: const Icon(Icons.chevron_right),
          padding: low ? EdgeInsets.zero : null,
          constraints: low ? lowButton : null,
          onPressed: c.canStepFileOn ? () => c.stepFile(1) : null,
        ),
        if (low && c.reviewOffered)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, end: 8),
            child: OutlinedButton.icon(
              key: const ValueKey('review photos'),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 32),
              ),
              icon: const Icon(Icons.grid_view, size: 16),
              // The number of photos is in the line beside it.
              label: Text(
                own == 0 ? reviewShortLabel : '$reviewShortLabel ($own)',
              ),
              onPressed: c.isRunning ? null : _openReviewPage,
            ),
          ),
      ],
    );
  }

  // -- a phone: the picture, one tool at a time, Save (spec §10.206) -------

  // The small pictures of the phone's timeline, and the video they are
  // of.
  List<ui.Image> _linePictures = const [];
  String? _linePicturesOf;
  bool _gone = false;

  Future<void> _loadLinePictures(String of) async {
    final c = controller!;
    final pictures = await c.timelinePictures(
      widget.phone ? videoPagePicturesPhone : videoPagePictures,
    );
    if (_gone || _linePicturesOf != of) {
      for (final picture in pictures) {
        picture.dispose();
      }
      return;
    }
    final old = _linePictures;
    setState(() => _linePictures = pictures);
    for (final picture in old) {
      picture.dispose();
    }
  }

  // The pictures along the line of the video shown, asked for when the
  // video is another one; none while they are made.
  List<ui.Image> _linePicturesNow() {
    final c = controller!;
    final of = '${c.videoName} ${c.videoSeconds}';
    if (of != _linePicturesOf && c.videoSeconds > 0) {
      _linePicturesOf = of;
      unawaited(_loadLinePictures(of));
    }
    return of == _linePicturesOf ? _linePictures : const [];
  }

  // A depth on the line, in the units of the settings.
  String _depthText(double metres) {
    final units = normalizeUnits(widget.services.config.settings()['units']);
    return '${depth(metres, units).toStringAsFixed(1)} ${depthLabel(units)}';
  }

  // A phone's line under a video: the Video page's timeline, with the
  // video's pictures, the dive's depth and the parts set there. It moves
  // the mark and nothing else; the parts are set on that page.
  Widget _phoneLine() {
    final c = controller!;
    final chosen = c.trimmed ? c.part : null;
    return VideoTimeline(
      key: const ValueKey('video timeline'),
      seconds: c.videoSeconds,
      position: c.scrubSeconds,
      partStart: chosen?.start,
      partEnd: chosen?.end,
      others: [
        for (final part in c.partList)
          if (part != chosen) part,
      ],
      pictures: _linePicturesNow(),
      depths: c.videoDepths,
      depthText: _depthText,
      height: videoPageTimelineHeightSide,
      enabled: c.scrubEnabled && !c.isRunning,
      onSeek: (seconds) => unawaited(c.scrubToSeconds(seconds, dragged: true)),
    );
  }

  _ColorTool _tool = _ColorTool.color;

  // A computer's lines on the dive, in the panel of the overlays.
  final _diveKey = GlobalKey();

  // The dives are to be looked for at Garmin: the line under the picture
  // was pressed while it said that no dive matched.
  bool _askGarmin = false;

  // The line under a computer's picture: to the dive, on the overlays'
  // tab, brought into view; with none matched and a Garmin key kept, the
  // files' dives are fetched at once (owner, 2026-12-21; spec §10.245).
  void _toDive() {
    final c = controller!;
    _chooseTool(_ColorTool.overlays);
    if (c.matchedDive == null && !c.divesLoading && !c.isRunning) {
      setState(() => _askGarmin = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final lines = _diveKey.currentContext;
      if (lines != null) {
        unawaited(Scrollable.ensureVisible(lines));
      }
    });
  }

  // Nothing chosen yet: the page says one thing.
  Widget _phoneStart() {
    final c = controller!;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              const Align(
                alignment: AlignmentDirectional.centerStart,
                child: Icon(
                  Icons.photo_library_outlined,
                  size: 48,
                  color: accent,
                ),
              ),
              Text(
                'Choose your photos and videos',
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const MutedText(
                'The colours of the dive are put back, and the depth and the '
                'time can be shown on the picture.',
                size: 15,
              ),
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  key: const ValueKey('pick library'),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text(fromLibraryLabel),
                  onPressed: () => _pickMedia(fromFiles: false),
                ),
              ),
              SizedBox(
                height: 52,
                child: OutlinedButton.icon(
                  key: const ValueKey('pick files'),
                  icon: const Icon(Icons.folder_outlined),
                  label: const Text(fromFilesLabel),
                  onPressed: () => _pickMedia(fromFiles: true),
                ),
              ),
              const Divider(),
              DiveLogsLink(
                services: widget.services,
                kept: widget.services.logStore.files().length,
              ),
              // Where the results go, and what the page need not say to
              // everyone every time behind a mark beside it (owner on the
              // phones, 2026-12-17; spec §10.205).
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  if (widget.services.capabilities.resultFolders)
                    Flexible(
                      child: SaveToButton(
                        config: widget.services.config,
                        enabled: !c.isRunning,
                        onChanged: () => setState(() {}),
                      ),
                    )
                  else
                    const Flexible(
                      child: MutedText(
                        'The results are saved into a new album.',
                      ),
                    ),
                  const InfoTip(
                    key: ValueKey('saved tip'),
                    'The results are saved here; the originals are left as they '
                    'are. Output names and the default profile are set on the '
                    'Settings page.',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // The dive of the file shown, as the page says it in a few words.
  String _diveText({bool short = false}) {
    final c = controller!;
    final dive = c.matchedDive;
    final taken = c.matchTime;
    return dive == null && c.divesLoading
        ? c.divesLoadingText
        : dive == null
        ? taken == null || short
              ? 'No dive matched to this file'
              // The time the logs were searched for: a camera clock off
              // by hours shows here.
              : 'No dive matched to this file (its time with the offset: '
                    '${pyStrftime(taken, '%Y-%m-%d %H:%M:%S')})'
        : 'Dive of ${pyStrftime(dive.startTime, '%Y-%m-%d %H:%M')}';
  }

  // The dive and the clock offset, a touch away from the picture.
  Future<void> _diveSheet() {
    final c = controller!;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => ListenableBuilder(
        listenable: c,
        builder: (context, _) => Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Text(
                  'The dive',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                MutedText(_diveText()),
                DiveMatchButton(
                  matches: c.diveMatches,
                  pending: c.diveMatchesPending,
                  onDiveLogs: () {
                    Navigator.of(sheet).pop();
                    widget.services.openPage(diveLogsTitle);
                  },
                ),
                GarminMissingOffer(
                  services: widget.services,
                  matches: c.garminMatches,
                  enabled: !c.isRunning,
                  onKey: (set) => c.datesWithoutLogs = set,
                ),
                SubsurfaceMissingOffer(
                  services: widget.services,
                  matches: c.garminMatches,
                  enabled: !c.isRunning,
                ),
                DiveLogsLink(
                  services: widget.services,
                  kept: widget.services.logStore.files().length,
                  enabled: !c.isRunning,
                ),
                const Divider(),
                _offsetControls(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // What the last run said, for those who want to read it.
  Future<void> _lastRunSheet() {
    final c = controller!;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => ListenableBuilder(
        listenable: c,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Text(
                  'Last run',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                ..._progressLines(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // A phone held upright has little room under the picture: the tabs and
  // the small pictures of the profiles and styles are lower there, so
  // that both rows are seen without scrolling (owner on the Galaxy S25,
  // 2026-12-31; spec §10.289). Set by [_phoneTools] before its panel.
  var _lowTools = false;

  /// A profile's or a style's small picture where the tools are low.
  static const lowTileWidth = 60.0;
  static const lowTileHeight = 40.0;

  // The height of a row of tiles: the picture, the gap and the name's
  // line at the size the system's text setting gives it.
  double _tileRowHeight() => _lowTools
      ? lowTileHeight + 4 + MediaQuery.textScalerOf(context).scale(12) * 1.5
      : 92;

  // One look: the frame shown as the profile makes it, and its name.
  Widget _lookTile(String name) {
    final c = controller!;
    return colorChoiceTile(
      side: _lowTools ? lowTileWidth : 68,
      height: _lowTools ? lowTileHeight : null,
      key: ValueKey('look $name'),
      label: profileLabel(name),
      image: c.lookImage(name),
      picked: c.look == name,
      onTap: c.isRunning ? null : () => c.look = name,
    );
  }

  // A video's profiles, each as three of its frames (a second in, the
  // middle, a second before the end) as the profile corrects them (spec §10.261): a
  // profile follows the light through the clip.
  List<Widget> _videoProfileRows(List<String> looks) {
    return [
      Column(
        key: const ValueKey('looks'),
        spacing: 6,
        children: [for (final name in looks) _videoProfileRow(name)],
      ),
    ];
  }

  // One of a video's profiles: three of its frames, and its name.
  Widget _videoProfileRow(String name) {
    final c = controller!;
    return Material(
      key: ValueKey('look $name'),
      color: c.look == name ? const Color(0xFF2B3A4A) : const Color(0xFF22272D),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: c.isRunning ? null : () => c.look = name,
        child: Padding(
          padding: const EdgeInsets.all(6),
          // The frames 64 by 40 where there is room, smaller on a narrow
          // phone; the name takes what is left.
          child: Row(
            spacing: 6,
            children: [
              for (var i = 0; i < ColorController.stripFrames; i++)
                Flexible(
                  flex: 2,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 64),
                    child: AspectRatio(
                      aspectRatio: 64 / 40,
                      child: _stripFrame(name, i),
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              Expanded(
                flex: 3,
                child: Text(
                  profileLabel(name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: c.look == name ? FontWeight.w600 : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // The [i]th frame of the profile [name]'s row.
  Widget _stripFrame(String name, int i) {
    final c = controller!;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF3A3A3A),
        borderRadius: BorderRadius.circular(4),
      ),
      child: switch (c.videoStrip(name)) {
        final strip? when i < strip.length => RawImage(
          image: strip[i],
          fit: BoxFit.cover,
        ),
        _ => null,
      },
    );
  }

  // Warmth, red, brightness and contrast by hand on top of the profile of
  // the picture shown, kept with that profile (spec §10.275).
  List<Widget> _adjustControls() {
    final c = controller!;
    if (!c.colorAdjustOffered) {
      return const [];
    }
    final on = c.colorAdjustProfile != null && !c.isRunning;
    final adjust = c.colorAdjust;
    return [
      // As high with "Reset" as without: nothing under it moves when a
      // slider is first moved.
      SizedBox(
        height: 32,
        child: Row(
          children: [
            Expanded(child: _heading('Adjust')),
            if (!adjust.isNone)
              TextButton(
                key: const ValueKey('reset adjustments'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: on ? c.resetColorAdjust : null,
                child: const Text('Reset'),
              ),
          ],
        ),
      ),
      // A low line each (owner, 2026-12-26: "can we compress to save
      // some space?"): a thin track and a small thumb.
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 2,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          showValueIndicator: ShowValueIndicator.never,
        ),
        child: Column(
          children: [
            // Sharpness is a photo's: a video has its own choice under
            // the sliders (owner, 2026-12-27; spec §10.279); Dehaze a
            // photo's on a computer (spec §10.286).
            for (final slider in c.colorAdjustSliders)
              SizedBox(
                height: 26,
                child: Row(
                  children: [
                    SizedBox(
                      width: 72,
                      child: Text(
                        slider.label,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        key: ValueKey('adjust ${slider.id}'),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        value: adjust.valueOf(slider),
                        min: slider.least,
                        max: 1,
                        divisions: slider.divisions,
                        onChanged: on
                            ? (v) => c.setColorAdjust(slider, v, settled: false)
                            : null,
                        onChangeEnd: on
                            ? (v) => c.setColorAdjust(slider, v)
                            : null,
                      ),
                    ),
                    SizedBox(
                      width: 34,
                      child: Text(
                        colorAdjustText(adjust.valueOf(slider)),
                        key: ValueKey('adjust ${slider.id} value'),
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontSize: 13, color: mutedText),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  // How much a video is sharpened after its colour (spec §10.273).
  List<Widget> _sharpnessControls() {
    final c = controller!;
    if (!c.videoSharpnessOffered) {
      return const [];
    }
    final on = c.colorChecked && !c.isRunning;
    return [
      _heading('Sharpness'),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: SegmentedButton<VideoSharpness>(
          key: const ValueKey('video sharpness'),
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            for (final level in VideoSharpness.values)
              ButtonSegment(value: level, label: Text(level.label)),
          ],
          selected: {c.videoSharpness},
          onSelectionChanged: on
              ? (picked) => c.videoSharpness = picked.first
              : null,
        ),
      ),
    ];
  }

  // A photo's style over its correction, and how strongly (spec
  // §10.261); and where the photo shown has a colour of its own, that.
  List<Widget> _styleControls({required bool row}) {
    final c = controller!;
    if (!c.stylesOffered) {
      return const [];
    }
    final on = c.colorChecked;
    final tiles = [
      for (final name in c.styleList)
        colorChoiceTile(
          side: _lowTools ? lowTileWidth : 68,
          height: _lowTools ? lowTileHeight : null,
          key: ValueKey('style $name'),
          label: name,
          image: name == colorStyleNone
              ? c.lookImage(c.shownChoice.look)
              : c.styleImage(name),
          picked: (c.colorStyle ?? colorStyleNone) == name,
          onTap: c.isRunning || !on
              ? null
              : () => c.colorStyle = name == colorStyleNone ? null : name,
        ),
    ];
    final own = c.shownOwnChoice;
    return [
      _heading('Style'),
      if (!on)
        const MutedText('A style goes over the correction: choose a profile.')
      else if (row)
        SizedBox(
          height: _tileRowHeight(),
          child: ListView.separated(
            key: const ValueKey('styles'),
            scrollDirection: Axis.horizontal,
            itemCount: tiles.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => tiles[i],
          ),
        )
      else
        Wrap(
          key: const ValueKey('styles'),
          spacing: 8,
          runSpacing: 8,
          children: tiles,
        ),
      if (on && c.colorStyle != null)
        StyleStrengthSlider(
          key: const ValueKey('style strength'),
          value: c.colorStyleStrength,
          onChanged: (v) => c.colorStyleStrength = v,
        ),
      if (c.shownHasOwn)
        Row(
          children: [
            Expanded(
              child: MutedText(
                own != null
                    ? 'This photo has a colour of its own: ${own.look}'
                          '${own.style == null ? '' : ' · ${own.style}'}. '
                          'The choices here are for the others.'
                    // Adjustments or a crop from the Review page (spec
                    // §10.281).
                    : 'This photo has settings of its own from Review '
                          'photos. The choices here are for the others.',
                size: 13,
              ),
            ),
            TextButton(
              key: const ValueKey('shown as the others'),
              onPressed: () => c.clearOwnChoice(c.shownPath!),
              child: const Text('As the others'),
            ),
          ],
        ),
    ];
  }

  // The way to the Review page, with two photos or more. Where the
  // tools are low it is at the end of the files' line ([_fileSteps]).
  List<Widget> _reviewButton() {
    final c = controller!;
    if (!c.reviewOffered || (_lowTools && c.stepsFiles)) {
      return const [];
    }
    final own = c.ownChoiceCount;
    return [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          key: const ValueKey('review photos'),
          icon: const Icon(Icons.grid_view, size: 18),
          label: Text(
            'Review ${c.reviewPhotos.length} photos'
            '${own == 0 ? '' : ' ($own with their own)'}…',
          ),
          onPressed: c.isRunning ? null : _openReviewPage,
        ),
      ),
    ];
  }

  bool _reviewOpen = false;

  Future<void> _openReviewPage() async {
    final c = controller!;
    if (_reviewOpen) {
      return;
    }
    _reviewOpen = true;
    try {
      await c.pausePlay();
      if (!mounted) {
        return;
      }
      // The window's close button closes this page, not the app (as the
      // Video page's, spec §10.178).
      final closing = widget.services.closing;
      var taken = false;
      bool back() {
        if (taken) {
          return true;
        }
        if (!mounted || !_reviewOpen) {
          return false;
        }
        taken = true;
        Navigator.of(context, rootNavigator: true).pop();
        return true;
      }

      closing?.back = back;
      try {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => Dialog.fullscreen(
            child: ColorReviewPage(controller: c, phone: widget.phone),
          ),
        );
      } finally {
        if (closing?.back == back) {
          closing?.back = null;
        }
      }
    } finally {
      _reviewOpen = false;
    }
  }

  // The controls of the tool chosen.
  List<Widget> _toolPanel(_ColorTool tool) {
    final c = controller!;
    final running = c.isRunning;
    switch (tool) {
      case _ColorTool.color:
        final looks = c.lookList;
        return [
          // On a phone the way to the Review page comes first: under the
          // styles it took scrolling to find (owner on the iPhone,
          // 2026-12-26; spec §10.277 (a)).
          ..._reviewButton(),
          if (c.showsVideo)
            ..._videoProfileRows(looks)
          else
            SizedBox(
              height: _tileRowHeight(),
              child: ListView.separated(
                key: const ValueKey('looks'),
                scrollDirection: Axis.horizontal,
                itemCount: looks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => _lookTile(looks[i]),
              ),
            ),
          // The style and the way to the Review page before the sliders
          // (owner on the Mac, 2026-12-26; spec §10.277); no text under
          // Auto.
          ..._styleControls(row: true),
          ..._adjustControls(),
          ..._sharpnessControls(),
        ];
      case _ColorTool.overlays:
        return [
          ..._overlayControls(),
          if (c.hasPlayLayers)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Tooltip(
                message: overlaysSwitchTip,
                child: FilterChip(
                  key: const ValueKey('preview overlays'),
                  label: const Text('Shown in the preview'),
                  selected: c.playOverlays,
                  onSelected: (on) => c.playOverlays = on,
                ),
              ),
            ),
        ];
      case _ColorTool.crop:
        final zoom = 1 / c.cropSize;
        return [
          Wrap(
            key: const ValueKey('picture shape'),
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (shape, label) in pictureShapeLabels)
                if (c.shapeChoices.contains(shape))
                  ChoiceChip(
                    label: Text(label),
                    selected: c.pictureShape == shape,
                    onSelected: running || !c.canShape
                        ? null
                        : (_) => c.pictureShape = shape,
                  ),
            ],
          ),
          MutedText(
            c.canShape
                ? c.pictureText
                : 'The shape and a part of the picture: with one photo or '
                      'one video selected.',
            size: 12,
          ),
          // Following a subject is on the video's own page, the tab
          // "Edit" (owner, 2026-12-17).
          if (c.canCrop) ...[
            if (c.cropSize < 1)
              Row(
                spacing: 8,
                children: [
                  const Icon(Icons.zoom_in, size: 18),
                  Text('${zoom.toStringAsFixed(1)}×'),
                  const Spacer(),
                  TextButton(
                    onPressed: running ? null : c.clearCrop,
                    child: const Text('Reset'),
                  ),
                ],
              ),
            const MutedText(_zoomTipPhone, size: 12),
          ],
        ];
      // No panel of its own: the tab opens the Video page.
      case _ColorTool.video:
        return const [];
      // A computer's alone.
      case _ColorTool.files:
        return _filesPanel();
      case _ColorTool.size:
        return [
          Wrap(
            key: const ValueKey('output size'),
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final label in c.outputSizeList)
                ChoiceChip(
                  label: Text(label),
                  selected: c.outputSize == label,
                  onSelected: running ? null : (_) => c.outputSize = label,
                ),
            ],
          ),
          const MutedText(
            'For the videos; photos keep their size. A video smaller than a '
            'size is not made larger.',
            size: 12,
          ),
        ];
    }
  }

  /// The height of the tools' tabs where the tools are low.
  static const lowTabsHeight = 44.0;

  // The tools, one chosen.
  Widget _toolTabs(List<_ColorTool> tools, _ColorTool tool) => Material(
    color: cardBackground,
    child: Row(
      children: [
        for (final t in tools)
          Expanded(
            child: InkWell(
              key: ValueKey('tool ${t.name}'),
              // A phone's tab Edit opens the Video page; a computer's is
              // that page, inside this one (spec §10.226).
              onTap: t == _ColorTool.video && widget.phone
                  ? (controller!.isRunning ? null : _openVideoPage)
                  : () => _chooseTool(t),
              child: Container(
                height: _lowTools ? lowTabsHeight : 64,
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: t == tool ? accent : Colors.transparent,
                      width: _lowTools ? 2 : 3,
                    ),
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: _lowTools ? 0 : 2,
                  children: [
                    Icon(
                      t.icon,
                      size: _lowTools ? 18 : 22,
                      color: t == tool ? accent : mutedText,
                    ),
                    // One line, made smaller where the tab is narrow
                    // (owner, 2026-12-17: the "s" of "Overlays" ended
                    // up on a line of its own).
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          t.label,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: _lowTools ? 11 : 12,
                            fontWeight: FontWeight.w500,
                            color: t == tool ? accent : mutedText,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );

  // Files chosen: the picture stays in view, with one tool's controls
  // under it (owner, 2026-12-17: "most users are not like me").
  // [save]: the Save button, when the page is a phone on its side and
  // has it beside the picture, not under the whole page (owner,
  // 2026-12-17: the picture and the tools were not all in view there).
  Widget _phoneTools(BoxConstraints page, {Widget? save}) {
    final c = controller!;
    final video = c.canPlay || c.playing;
    final tools = [
      _ColorTool.color,
      _ColorTool.overlays,
      _ColorTool.crop,
      // One video: its page, which sets the parts and more (owner,
      // 2026-12-17: the Video page "do the same and more").
      if (c.canTrim) _ColorTool.video,
      _ColorTool.size,
    ];
    final tool = tools.contains(_tool) ? _tool : _ColorTool.color;
    // A phone on its side has no room for a panel of its own: the whole
    // page scrolls there.
    final fixed = page.maxHeight >= 520;
    final wide = page.maxWidth >= phoneToolsBesideWidth || save != null;
    // Upright, with the panel under the picture.
    final low = _lowTools = !wide;
    // The marks of the dive's line, lower where the tools are.
    const lowMark = BoxConstraints(minWidth: 40, minHeight: 36);
    final top = [
      Padding(
        padding: low
            ? const EdgeInsets.fromLTRB(16, 0, 8, 2)
            : const EdgeInsets.fromLTRB(16, 4, 8, 4),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: MutedText(
                c.sourceCountText.isEmpty
                    ? 'No photos or videos chosen yet'
                    : c.sourceCountText,
                size: 12,
                maxLines: 2,
              ),
            ),
            PickMediaButton(
              label: 'Select media',
              filled: false,
              low: low,
              onPick: _pickMedia,
            ),
          ],
        ),
      ),
      ColoredBox(
        color: Colors.black,
        child: LayoutBuilder(
          builder: (context, inner) => _preview(
            inner,
            // On its side, a phone's picture takes what the page's
            // height has left beside the lines over and under it.
            most: save != null
                ? math.max(100, page.maxHeight - _phoneSideLines)
                : wide
                ? page.maxHeight * 0.7
                : fixed
                ? page.maxHeight * 0.36
                : null,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('dive chip'),
                  style: low
                      ? TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: const Size(0, 36),
                        )
                      : null,
                  onPressed: _diveSheet,
                  icon: Icon(
                    c.matchedDive != null ? Icons.check : Icons.schedule,
                    size: 18,
                  ),
                  label: Text(
                    _diveText(short: true),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            if (c.previewImage != null) ...[
              _compareButton(constraints: low ? lowMark : null),
              const InfoTip('Press and hold the picture to see the original.'),
            ],
          ],
        ),
      ),
      if (c.stepsFiles) _fileSteps(low: low),
      if (video)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            spacing: 4,
            children: [
              PlayerBar(
                name: 'preview',
                compact: true,
                playing: c.playing,
                time: c.scrubTimeText,
                onPlay: c.togglePlay,
                playTip: 'Play with the colour correction and the overlays',
                // Play and the line alone: a frame's step and the parts
                // are on the page "Edit" opens (owner, 2026-12-17; spec
                // §10.209).
                frameSteps: false,
              ),
              Expanded(child: _phoneLine()),
            ],
          ),
        )
      else if (c.scrubEnabled)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Expanded(child: _scrubLine()),
              Text(c.scrubTimeText),
              const SizedBox(width: 8),
            ],
          ),
        ),
    ];
    final tabs = _toolTabs(tools, tool);
    final panel = Padding(
      padding: _lowTools
          ? const EdgeInsets.fromLTRB(16, 10, 16, 12)
          : const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: _lowTools ? 8 : 12,
        children: _toolPanel(tool),
      ),
    );
    // A wide page (an iPad, a phone on its side): the picture to the
    // left, the tools beside it (owner, 2026-12-17: the phone's page on
    // an iPad "looks rather funny").
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: top,
              ),
            ),
          ),
          const VerticalDivider(width: 1),
          SizedBox(
            width: math.min(420, page.maxWidth * 0.42),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tabs,
                Expanded(
                  child: SingleChildScrollView(
                    child: save == null
                        ? panel
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              panel,
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  0,
                                  16,
                                  8,
                                ),
                                child: _phoneAboveSave(),
                              ),
                            ],
                          ),
                  ),
                ),
                ?save,
              ],
            ),
          ),
        ],
      );
    }
    return fixed
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...top,
              tabs,
              Expanded(child: SingleChildScrollView(child: panel)),
            ],
          )
        : SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [...top, tabs, panel],
            ),
          );
  }

  // -- a computer: the picture large, the tools beside it (spec §10.223) -----

  // A computer's page (owner, 2026-12-18, of the layouts shown: "do b"):
  // the phone's wide page, with the picture as large as the window lets
  // it be and the tools as tabs beside it, and Save at the panel's foot.
  Widget _desktop(BoxConstraints page) {
    final c = controller!;
    if (!c.wantLooks) {
      c.wantLooks = true;
    }
    final tools = [
      _ColorTool.color,
      // Always a tab of its own (owner, 2026-12-18: "it should be a
      // tab"; spec §10.223).
      _ColorTool.overlays,
      _ColorTool.crop,
      // One video: its page, with the parts and following a subject.
      if (c.canTrim) _ColorTool.video,
      _ColorTool.size,
      _ColorTool.files,
    ];
    final tool = tools.contains(_tool) ? _tool : _ColorTool.color;
    if (tool != _tool) {
      // The tab is gone (another choice than one video): back to Color,
      // the mark held to the part again.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && controller != null && !tools.contains(_tool)) {
          _chooseTool(_ColorTool.color);
        }
      });
    }
    _lowTools = false;
    final tabs = _toolTabs(tools, tool);
    final foot = _desktopFoot();
    // The tab Edit: the Video page inside this one, with this page's top,
    // tabs and Save (owner, 2026-12-18: "skip the edit window"; spec
    // §10.226).
    if (tool == _ColorTool.video) {
      return VideoPage(
        key: ValueKey('tab edit ${c.videoName} ${c.videoSeconds}'),
        controller: c,
        units: normalizeUnits(widget.services.config.settings()['units']),
        beginStage: _beginStage,
        endStage: (stage, unwatch, {required keep}) {
          unwatch();
          c.closeSubjectStage(stage, keep: keep);
        },
        frame: VideoPageFrame(top: _desktopTop(), tabs: tabs, foot: foot),
      );
    }
    final panel = Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: _desktopPanel(tool),
      ),
    );
    // A window narrower than a computer's smallest: one column that
    // scrolls, the picture over the tools.
    if (page.maxWidth < desktopSideFrom) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [_desktopPicture(fixed: false), tabs, panel, foot],
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _desktopPicture(fixed: page.maxHeight >= desktopFixedFrom),
        ),
        const VerticalDivider(width: 1),
        SizedBox(
          width: math.min(desktopPanelWidth, page.maxWidth * 0.4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tabs,
              Expanded(child: SingleChildScrollView(child: panel)),
              const Divider(height: 1),
              foot,
            ],
          ),
        ),
      ],
    );
  }

  // The picture side: what was chosen and the button to choose, the
  // picture, the dive, the player and the line. [fixed]: the picture
  // takes the height the rest leaves; otherwise it has a height of its
  // own and the page scrolls.
  Widget _desktopPicture({required bool fixed}) {
    final c = controller!;
    final video = c.canPlay || c.playing;
    final top = _desktopTop();
    final picture = ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, inner) =>
            Center(child: _preview(inner, most: fixed ? inner.maxHeight : 360)),
      ),
    );
    final under = Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  // The dive and its clock offset are with the overlays.
                  child: TextButton.icon(
                    key: const ValueKey('dive chip'),
                    onPressed: _toDive,
                    icon: Icon(
                      c.matchedDive != null ? Icons.check : Icons.schedule,
                      size: 18,
                    ),
                    label: Text(
                      _diveText(short: true),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              if (c.previewImage != null) ...[
                _compareButton(),
                const InfoTip(
                  'Press and hold the picture to see the original.',
                ),
              ],
            ],
          ),
          if (c.stepsFiles) _fileSteps(),
          // The bar the video is played from (spec §10.189).
          if (video)
            PlayerBar(
              name: 'preview',
              playing: c.playing,
              time: c.scrubTimeText,
              onPlay: c.togglePlay,
              playTip:
                  'Play with the colour correction and the overlays. The '
                  'space bar plays and stops.',
              onFrameBack: c.scrubEnabled && !c.isRunning
                  ? () => c.stepFrames(-1)
                  : null,
              onFrameOn: c.scrubEnabled && !c.isRunning
                  ? () => c.stepFrames(1)
                  : null,
              speed: c.playSpeed,
              onSpeed: (speed) => c.playSpeed = speed,
              leading: [
                if (c.hasPlayLayers)
                  Tooltip(
                    message: overlaysSwitchTip,
                    child: FilterChip(
                      key: const ValueKey('preview overlays'),
                      label: const Text('Overlays'),
                      selected: c.playOverlays,
                      onSelected: (on) => c.playOverlays = on,
                    ),
                  ),
              ],
            ),
          // The line a video is moved on; a photo has none (owner on the
          // Mac, 2026-12-19: an empty slider marked "Photo"; several
          // photos are stepped through with the arrows, spec §10.229).
          if (video) _scrubLine(),
          // The part of the video to write (spec §10.71, §10.75), on
          // one line where the side is wide enough.
          if (c.canTrim)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 4,
              children: _partControls(),
            ),
        ],
      ),
    );
    // On a computer the space bar plays and stops while one works on
    // this side (owner, 2026-12-11).
    return Focus(
      focusNode: _playKeys,
      onKeyEvent: _playKey,
      child: Listener(
        onPointerDown: (_) => _playKeysWanted(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            top,
            if (fixed) Expanded(child: picture) else picture,
            under,
          ],
        ),
      ),
    );
  }

  // Over a computer's picture: what was chosen and the button to choose.
  Widget _desktopTop() {
    final c = controller!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: MutedText(
              c.sourceCountText.isEmpty
                  ? 'No photos or videos chosen yet'
                  : c.sourceCountText,
              size: 13,
              maxLines: 1,
            ),
          ),
          _chooser(),
        ],
      ),
    );
  }

  // A tab chosen. On a computer the tab Edit is the Video page inside
  // this one (owner, 2026-12-18: "skip the edit window"; spec §10.226):
  // there the mark goes through the whole video, as on that page, and a
  // video that plays plays on when one comes or goes (owner, 2026-12-25).
  void _chooseTool(_ColorTool tool) {
    final c = controller!;
    if (tool == _tool) {
      return;
    }
    setState(() {
      _tool = tool;
      _askGarmin = false;
    });
    unawaited(c.switchMarkFree(!widget.phone && tool == _ColorTool.video));
  }

  // The controls of a computer's tab.
  List<Widget> _desktopPanel(_ColorTool tool) {
    final c = controller!;
    final running = c.isRunning;
    switch (tool) {
      case _ColorTool.color:
        return [
          // Every profile, as a small picture of the frame shown: a
          // computer lists them all (spec §10.211).
          if (c.showsVideo)
            ..._videoProfileRows(c.everyLook)
          else
            Wrap(
              key: const ValueKey('looks'),
              spacing: 8,
              runSpacing: 8,
              children: [for (final name in c.everyLook) _lookTile(name)],
            ),
          // The style and the way to the Review page before the sliders
          // (owner on the Mac, 2026-12-26; spec §10.277); no text under
          // Auto.
          ..._styleControls(row: false),
          ..._reviewButton(),
          ..._adjustControls(),
          ..._sharpnessControls(),
        ];
      case _ColorTool.overlays:
        return [..._overlayControls(), ..._diveLines()];
      case _ColorTool.crop:
        return [
          Wrap(
            key: const ValueKey('picture shape'),
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (shape, label) in pictureShapeLabels)
                if (c.shapeChoices.contains(shape))
                  ChoiceChip(
                    label: Text(label),
                    selected: c.pictureShape == shape,
                    onSelected: running || !c.canShape
                        ? null
                        : (_) => c.pictureShape = shape,
                  ),
            ],
          ),
          MutedText(
            c.canShape
                ? c.pictureText
                : 'The shape and a part of the picture: with one photo or '
                      'one video selected.',
            size: 12,
          ),
          if (c.canCrop) ..._zoomRow(),
          // Following a subject is in the tab Edit (owner, 2026-12-18;
          // spec §10.226).
        ];
      case _ColorTool.video:
      case _ColorTool.size:
      case _ColorTool.files:
        return _toolPanel(tool);
    }
  }

  // The foot of a computer's panel: how the run goes or how the last one
  // ended, and Save or Stop.
  Widget _desktopFoot() {
    final c = controller!;
    final count = c.runFileCount ?? 0;
    final said = c.isRunning || c.statusText != idleStatus;
    final lines = _progressLines(status: said);
    final place = _outputPlace();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          if (lines.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: lines,
                ),
              ),
            ),
          if (!c.isRunning && place != null)
            MutedText(
              savedToLine(place),
              key: const ValueKey('saved to line'),
              size: 12,
              maxLines: 1,
            ),
          StartStopButton(
            running: c.isRunning,
            onStartStop: _startOrStop,
            busyElsewhere: _busyElsewhere,
            height: 44,
            startLabel: count > 0
                ? 'Save $count file${count == 1 ? '' : 's'}'
                : 'Save',
            startIcon: Icons.save_alt,
          ),
        ],
      ),
    );
  }

  // What stands over the Save button: how the last run ended, and where
  // the results go.
  Widget _phoneAboveSave() {
    final c = controller!;
    final said = c.statusText != idleStatus;
    final more = c.timingText.isNotEmpty || c.messages.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (said)
          Row(
            spacing: 4,
            children: [
              Expanded(
                child: Text(
                  c.statusText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
              ),
              // "Open" for the one file it wrote (0.2 fixing FIX10).
              if (c.writtenFile != null)
                TextButton.icon(
                  key: const ValueKey('open written'),
                  onPressed: () => _openWritten(c.writtenFile!),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Open'),
                ),
              if (more)
                IconButton(
                  key: const ValueKey('last run'),
                  onPressed: _lastRunSheet,
                  icon: const Icon(Icons.info_outline, size: 20),
                  tooltip: 'What the last run said',
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        if (widget.services.capabilities.resultFolders)
          SaveToButton(
            config: widget.services.config,
            enabled: !c.isRunning,
            line: true,
            onChanged: () => setState(() {}),
          )
        else
          const MutedText('The results are saved into a new album.', size: 12),
      ],
    );
  }

  // Start asks first when the results will not fit on the disk, as far
  // as the page can tell (spec §10.96); Stop goes straight on.
  Future<void> _startOrStop() async {
    final c = controller!;
    if (!c.isRunning && c.spaceShort) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('The disk may fill up'),
          content: Text(
            '${c.spaceText}.\n\nThe run stops when the disk is full. '
            'Free some space or choose another folder for the results.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Start anyway'),
            ),
          ],
        ),
      );
      if (go != true) {
        return;
      }
    }
    await c.startOrStop();
  }

  // While a run goes: the whole run first (its bar, the files done and
  // the time left), then the one file in progress (owner, 2026-11-22: a
  // line naming every file worked on did not read well). After it, how
  // long it took, where it is and what it said.
  // "Open" (and on a computer "Show in folder") for the one file the
  // last run wrote; nothing when there is none.
  Widget? _writtenButtons(ColorController c) =>
      c.isRunning || c.writtenFile == null
      ? null
      : Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('open written'),
              onPressed: () => _openWritten(c.writtenFile!),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Open'),
            ),
            // A phone's file is in an album or a folder of the system's.
            if (widget.services.capabilities.desktop)
              TextButton.icon(
                key: const ValueKey('show written'),
                onPressed: () =>
                    _openWritten(p.dirname(c.writtenFile!), folder: true),
                icon: const Icon(Icons.folder_open, size: 18),
                label: const Text('Show in folder'),
              ),
          ],
        );

  // [now]: the file worked on and its own bar, under the total. A phone
  // has the total alone: the file's lines came and went from file to file
  // and the card jumped (owner, 2026-12-19: "total is enough"; spec
  // §10.232 (c)).
  List<Widget> _progressLines({bool status = true, bool now = true}) {
    final c = controller!;
    final current = c.currentFile;
    final others = c.activeFiles.length - 1;
    final fileFraction = c.currentFileFraction;
    return [
      if (c.isRunning) ...[
        _bar('Total', c.currentFraction),
        MutedText(
          [
            '${c.filesDone} of ${c.filesTotal} files',
            if (c.timingText.isNotEmpty) c.timingText,
          ].join(' · '),
          size: 11,
        ),
        if (now && current != null) ...[
          // One file is the whole run: its bar is the one above.
          if (c.filesTotal > 1 && fileFraction != null)
            _bar('Now', fileFraction),
          MutedText(
            'Now: $current${others > 0 ? ' and $others more' : ''}',
            size: 11,
          ),
        ],
      ] else if (c.timingText.isNotEmpty)
        MutedText(c.timingText, size: 11),
      // The count is in the lines above while the run goes.
      if (status && !(c.isRunning && c.statusText.startsWith('Processing')))
        SelectableText(
          c.statusText,
          style: const TextStyle(color: mutedText, fontSize: 12),
        ),
      // A run of one file: the file written, a tap away (owner,
      // 2026-12-01).
      if (status) ?_writtenButtons(c),
      if (c.messages.isNotEmpty)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: MutedText('${c.messages.length} messages'),
          children: [
            for (final line in c.messages)
              Align(
                alignment: Alignment.centerLeft,
                child: SelectableText(
                  line,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
          ],
        ),
    ];
  }

  // Why Start cannot be pressed now, if so: on a phone also while no
  // album or folder is chosen (spec §10.233).
  String? get _busyElsewhere {
    final owner = widget.services.batches.owner;
    return _savingPhotos
        ? 'Saving into Photos…'
        : owner != null && owner != colorPage
        ? 'Another operation ($owner) is already running'
        : widget.phone &&
              widget.services.capabilities.resultFolders &&
              !resultPlaceChosen(widget.services.config)
        ? choosePlaceFirstText
        : null;
  }

  // The phone's page while a run goes: the picture and the progress, the
  // settings (which cannot be changed then) out of the way. The picture
  // is the last photo written once there is one (owner, 2026-12-19: "update
  // the screen with the latest converted"); on a wide page (a tablet) it
  // stands beside the progress, never higher than the room (it covered the
  // screen; spec §10.232).
  Widget _phoneRunning(BoxConstraints constraints) {
    final c = controller!;
    final wide = constraints.maxWidth >= phoneToolsBesideWidth;
    final most = wide
        ? constraints.maxHeight - 64
        : previewRoom(MediaQuery.sizeOf(context), phone: true);
    final shown = c.runShown;
    final picture = SectionCard(
      children: [
        if (shown == null)
          LayoutBuilder(
            builder: (context, inner) => _preview(inner, most: most),
          )
        else ...[
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: math.max(120, most - 24)),
            child: AspectRatio(
              aspectRatio: shown.width / shown.height,
              child: RawImage(
                key: const ValueKey('run picture'),
                image: shown,
                fit: BoxFit.contain,
              ),
            ),
          ),
          MutedText('Saved: ${c.runShownName}', size: 11, maxLines: 1),
        ],
      ],
    );
    final progress = SectionCard(
      title: 'Progress',
      children: _progressLines(now: false),
    );
    return wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(flex: 3, child: picture),
              Expanded(flex: 2, child: progress),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [picture, progress],
          );
  }

  Widget _bar(String label, double fraction) => Row(
    spacing: 6,
    children: [
      SizedBox(width: 46, child: MutedText(label, size: 11)),
      Expanded(child: LinearProgressIndicator(value: fraction)),
      SizedBox(
        width: 40,
        child: MutedText('${(fraction * 100).round()}%', size: 11),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null) {
      return Center(
        child: failed == null
            ? const CircularProgressIndicator()
            : Text('The Color page could not start: $failed'),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([c, widget.services.batches]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          if (!widget.phone) {
            return _desktop(constraints);
          }
          // A phone (spec §10.206): nothing chosen, the page asks for the
          // photos and videos; chosen, the picture stays in view with one
          // tool's controls under it; in a run, the picture and the
          // progress.
          if (!c.wantLooks) {
            c.wantLooks = true;
          }
          final count = c.runFileCount;
          // Chosen: files a run would take. A source kept from before
          // whose files are gone is nothing chosen.
          final chosen = (count ?? 0) > 0;
          final showTools = !c.isRunning && (chosen || !widget.startPage);
          // A phone on its side: Save beside the picture, under the
          // tools, so the picture has the page's whole height.
          if (showTools && phoneOnItsSide(constraints)) {
            return _phoneTools(
              constraints,
              save: RunStartBar(
                running: false,
                onStartStop: c.startOrStop,
                busyElsewhere: _busyElsewhere,
                startLabel: chosen
                    ? 'Save $count file${count == 1 ? '' : 's'}'
                    : 'Save',
                startIcon: Icons.save_alt,
              ),
            );
          }
          return Column(
            children: [
              Expanded(
                child: c.isRunning
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: _phoneRunning(constraints),
                      )
                    : !chosen && widget.startPage
                    ? _phoneStart()
                    : _phoneTools(constraints),
              ),
              // Save and Stop under the page, with how the last run ended
              // and where the results go above the button.
              if (c.isRunning || chosen || !widget.startPage)
                RunStartBar(
                  running: c.isRunning,
                  onStartStop: c.startOrStop,
                  busyElsewhere: _busyElsewhere,
                  startLabel: chosen
                      ? 'Save $count file${count == 1 ? '' : 's'}'
                      : 'Save',
                  startIcon: Icons.save_alt,
                  above: c.isRunning ? null : _phoneAboveSave(),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The tools under the picture (a phone) or beside it (a wide page, a
/// computer), one shown at a time.
enum _ColorTool {
  color('Color', Icons.water_drop_outlined),
  overlays('Overlays', Icons.layers_outlined),
  crop('Crop', Icons.crop),
  video('Edit', Icons.movie_edit),
  size('Size', Icons.photo_size_select_large_outlined),
  files('Files', Icons.folder_outlined);

  const _ColorTool(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// The selected overlay's box and its corner handles on the preview.
class _SelectionPainter extends CustomPainter {
  _SelectionPainter({
    required this.box,
    required this.scale,
    required this.dragging,
  });

  final (int, int, int, int)? box;
  final double scale;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    final b = box;
    if (b == null) {
      return;
    }
    final rect = Rect.fromLTRB(
      b.$1 * scale,
      b.$2 * scale,
      b.$3 * scale,
      b.$4 * scale,
    );
    if (dragging) {
      canvas.drawRect(rect, Paint()..color = const Color(0x333B82F6));
    }
    final stroke = Paint()
      ..color = _selection
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(rect, stroke);
    for (final corner in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ]) {
      final handle = Rect.fromCenter(center: corner, width: 10, height: 10);
      canvas
        ..drawRect(handle, Paint()..color = Colors.white)
        ..drawRect(handle, stroke);
    }
  }

  @override
  bool shouldRepaint(_SelectionPainter old) =>
      old.box != box || old.scale != scale || old.dragging != dragging;
}

/// The overlay picker: brand, dive computer, page and tank setup.
class _AddOverlayDialog extends StatelessWidget {
  const _AddOverlayDialog({required this.controller});

  final ColorController controller;

  Widget _choice(
    String label,
    Map<String, String> choices,
    String? selected,
    void Function(String) onPick,
  ) => DropdownButtonFormField<String>(
    // A new field when the choices or the pick change above it.
    key: ValueKey('$label|$selected|${choices.keys.join(',')}'),
    initialValue: choices.values.contains(selected) ? selected : null,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final MapEntry(:key, :value) in choices.entries)
        DropdownMenuItem(value: value, child: Text(key)),
    ],
    onChanged: (v) {
      if (v != null) {
        onPick(v);
      }
    },
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.picker,
    builder: (context, _) {
      final c = controller.picker;
      return AlertDialog(
        title: const Text('Add Overlay'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              _choice(
                'Overlay brand',
                c.brandChoices,
                c.selectedBrand,
                c.selectBrand,
              ),
              if (c.computerVisible)
                _choice(
                  'Dive computer',
                  c.computerChoices,
                  c.selectedComputer,
                  c.selectComputer,
                ),
              _choice('Page', c.pageChoices, c.selectedPage, c.selectPage),
              if (c.variantChoices.isNotEmpty)
                _choice(
                  'Tank setup',
                  c.variantChoices,
                  c.selectedVariant,
                  c.selectVariant,
                ),
              if (c.error.isNotEmpty)
                Text(c.error, style: const TextStyle(color: Color(0xFFEF4444))),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (await controller.addPickedOverlay() && context.mounted) {
                Navigator.of(context).pop();
              }
            },
            child: const Text('Add'),
          ),
        ],
      );
    },
  );
}

/// The button that puts the window on the whole picture.
/// The shapes a video can be written in, as the Color page lists them.
const pictureShapeLabels = [
  (ShareShape.asShot, 'As shot'),
  (ShareShape.portraitCropped, 'Portrait 9:16'),
  (ShareShape.landscapeCropped, 'Landscape 16:9'),
  (ShareShape.squareCropped, 'Square 1:1'),
  (ShareShape.portraitBars, 'Portrait with bars'),
];

// Takes every touch on the preview at once; what the fingers do is read
// by the preview's own listener.
/// How far a finger goes sideways on the preview to step to the next or
/// the last file.
const swipeReach = 60.0;

class _PreviewTouch extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// A file or a folder opened in the system's own program for it.
Future<bool> openInSystem(Uri what) => launchUrl(what);

/// The left [share] of a box: the original's part of the compared picture.
class _LeftShare extends CustomClipper<Rect> {
  const _LeftShare(this.share);

  final double share;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * share, size.height);

  @override
  bool shouldReclip(_LeftShare old) => old.share != share;
}

/// A small label on the picture: "Original", "Corrected".
class _PictureLabel extends StatelessWidget {
  const _PictureLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(8),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xAA000000),
        borderRadius: BorderRadius.all(Radius.circular(4)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(text),
      ),
    ),
  );
}

// Windows' and Linux's tracker (spec §10.283): ffmpeg reads the frames,
// VitTrack on ONNX Runtime follows through them.
SubjectTracker _onnxTracker(AppServices services) {
  final os = currentEngineOs();
  final files = desktopTrackerFiles(
    bundledToolsDir(os, Platform.resolvedExecutable),
    os,
  );
  return DesktopSubjectTracker(
    probe: (path) async {
      final ffmpeg = (await services.desktopTools()).ffmpeg;
      final (width, height) = await ffmpeg.displayDimensions(path);
      return (
        width: width,
        height: height,
        fps: await ffmpeg.fps(path),
        duration: await ffmpeg.duration(path),
      );
    },
    frames: (path, seconds, fps, width, height) async* {
      final ffmpeg = (await services.desktopTools()).ffmpeg;
      yield* ffmpeg.playFrames(
        path,
        seconds,
        fps: fps,
        width: width,
        height: height,
        hwAccel: await ffmpeg.isHwDecodable(path),
      );
    },
    follower: () async {
      if (files == null) {
        throw OnnxException('the tracker is not in this build');
      }
      return IsolateBoxFollower.start(
        files.library,
        await File(files.model).readAsBytes(),
      );
    },
  );
}
