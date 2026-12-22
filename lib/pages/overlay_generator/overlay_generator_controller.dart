/// The Overlay Generator page's state (Python
/// `backends/overlay_generator_backend.py`): the overlays to render
/// (picked from the template trees or a layout file of the user's), the
/// source and logs folder or a single log file, the output, the name
/// pattern, the size and format, and the run, one overlay after another,
/// with its two progress bars. The fields are kept in the settings under
/// the Python app's names, and the overlay list with them, which Python
/// does not keep (spec §10.156).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/color/color_engine.dart' show RgbImage;
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/hud/dummy_telemetry.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/image_size.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/true_size.dart';
import 'package:uwmedia_app/core/metadata/media_dates.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_index.dart';
import 'package:uwmedia_app/core/naming/output_naming.dart';
import 'package:uwmedia_app/core/pages/display_paths.dart';
import 'package:uwmedia_app/core/pages/dive_matches.dart';
import 'package:uwmedia_app/core/pages/run_timing.dart';
import 'package:uwmedia_app/core/util/py_round.dart';
import 'package:uwmedia_app/core/util/py_strftime.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/overlay_batch.dart';
import 'package:uwmedia_app/engine/dive_library.dart';
import 'package:uwmedia_app/engine/overlay_background_file.dart';
import 'package:uwmedia_app/hud/hud_layer_stream.dart';
import 'package:uwmedia_app/pages/shared/logs_folder.dart';
import 'package:uwmedia_app/pages/shared/overlay_transparency_memory.dart';
import 'package:uwmedia_app/pages/shared/place_menu.dart';
import 'package:uwmedia_app/pages/shared/source_dates.dart';
import 'package:uwmedia_app/pages/shared/template_picker.dart';

/// The page's name at the [BatchGate].
const overlayGeneratorPage = 'Overlay Generator';

const hudSourceField = 'hudpage_source_input';
const hudOutputField = 'hudpage_output_input';
const hudLogFileField = 'hudpage_log_file_input';
const hudLogFileModeField = 'hudpage_log_file_mode';
const hudFilenameFormatField = 'hudpage_filename_format_select';
const hudOverlaySizeField = 'hudpage_overlay_size';
const hudOutputFormatField = 'hudpage_output_format';

/// The brand, computer, page and tank setup the picker stands on, kept
/// whenever one of them changes and started on the next time (owner,
/// 2026-11-16, then at "+ Add" only; Python starts at the first brand
/// each time; spec §10.64, §10.162).
const hudOverlayChoiceField = 'hudpage_overlay_choice';

/// Whether the picker stands on "Custom…", and the file named there.
const hudOverlayCustomField = 'hudpage_overlay_custom';
const hudOverlayCustomPathField = 'hudpage_overlay_custom_path';

/// The overlays added, in their order: each with its label and the
/// template page it was picked from (`choice`), or the layout file of
/// the user's own (`layout_path`); never the working copy, which is made
/// again at the next start (spec §10.156).
const hudOverlaysField = 'hudpage_overlay_instances';

/// What the preview of an overlay's picture transparency is drawn over
/// (spec §10.260).
const previewBackdropField = 'hudpage_preview_backdrop';
const _overlayCopyPrefix = 'uwmedia_qt_hud_';
const hudSourceDirField = 'hudpage_source_dialog_dir';
const hudOutputDirField = 'hudpage_output_dialog_dir';

/// The files picked one by one as the source (several: one is kept as
/// the source itself).
const hudSourceFilesField = 'hudpage_source_files';
const hudCustomPathDirField = 'hudpage_custom_path_dialog_dir';
const _noOverwriteField = 'no_overwrite_switch';
const _hwAccelField = 'hw_accel_switch';

/// The name patterns offered, label and pattern.
const renderLogFormatPresets = [
  ('Original + overlay (GX010042_garmin_mk3i_main)', '{filename}_{hud}'),
  (
    'Date + time + overlay (20251101_121212_garmin_mk3i_main)',
    '{datetaken:%Y%m%d_%H%M%S}_{hud}',
  ),
];

const _legacyRenderLogFormatLabels = {
  'source_filename_hudname': 'Original + overlay (GX010042_garmin_mk3i_main)',
  'source_datetaken_hudname':
      'Date + time + overlay (20251101_121212_garmin_mk3i_main)',
};

/// The output formats offered, label and format.
const outputFormatChoices = [
  ('Transparent video (ProRes 4444 .mov)', overlayFormatProres),
  ('PNG sequence (folder of frames with alpha)', overlayFormatPng),
  ('Video on black (HEVC .mp4)', overlayFormatHevc),
];

/// The sizes offered: label, size and whether it is the whole frame.
const overlaySizeChoices = [
  ('1080p (template size)', '1080p', false),
  ('4K (2×)', '4k', false),
  ('Full frame 1080p', '1080p', true),
  ('Full frame 4K', '4k', true),
];

/// The brand list's last entry: a layout file of the user's.
const layoutCustom = 'Custom…';

/// What the page needs of the media engine.
abstract interface class OverlayGeneratorEngine {
  /// Every tag of a file; `null` when it cannot be read.
  Future<MediaTags?> metadata(String path);

  Future<List<FileResult>> runFolder(
    OverlayFolderSettings settings,
    ColorBatchListener listener,
  );

  Future<String> runLog({
    required String logPath,
    required String output,
    required String layoutPath,
    required OverlayLook look,
    bool hwAccel = true,
    void Function(double percent)? onProgress,
    void Function(String line)? onMessage,
    void Function(String step)? onStep,
  });

  Future<void> stop();

  /// Draws [layers] over [base] for [waypoint]: the preview of an
  /// overlay's picture transparency (spec §10.260).
  Future<ui.Image> overlaid(
    ui.Image base,
    List<HudLayerSource> layers,
    Waypoint? waypoint,
    List<Waypoint>? waypoints,
  );

  /// The frame at [seconds], as RGB at [width] x [height]; `null` when
  /// there is none.
  Future<RgbImage?> frameAt(String path, double seconds, int width, int height);
}

/// What the preview of an overlay's picture transparency is drawn over
/// (spec §10.260): a frame of the first video picked, a blue-green water,
/// or the squares an editor shows a clear picture with. (A photo of the
/// user's was offered too, and taken out the same day: "just complicated
/// for the user", owner, 2026-12-22.)
enum PreviewBackdrop { footage, water, squares }

/// One overlay to render: the label the list shows and its layout file.
typedef SelectedOverlay = ({String label, String layoutPath});

/// A kept log a whole dive can be rendered from: its file, and its first
/// dive's date, length and the file's name.
typedef LogChoice = ({String path, String label});

class OverlayGeneratorController extends ChangeNotifier
    implements ColorBatchListener, RunStepListener {
  OverlayGeneratorController({
    required this.config,
    required this.gate,
    required this.home,
    required this.engine,
    required this.picker,
    this.keptLogsDir,
    double Function()? clock,
  }) : timer = RunTimer(clock ?? _stopwatchClock()) {
    _restore();
    picker.restore(config.fields()[hudOverlayChoiceField]);
    _keptChoice = jsonEncode(picker.choice);
    picker.addListener(_keepChoice);
    overlaysRestored = _restoreOverlays();
  }

  // The picker's choice as it was last kept, so that a notice of the
  // picker's that changed nothing writes nothing.
  String _keptChoice = '';

  void _keepChoice() {
    final now = jsonEncode(picker.choice);
    if (now != _keptChoice) {
      _keptChoice = now;
      _remember(hudOverlayChoiceField, picker.choice);
    }
  }

  /// Done when the overlays kept from the last time are in [overlays]
  /// again (a template page's working copy takes a moment to make).
  late final Future<void> overlaysRestored;

  /// Where the app keeps the logs imported on the Dive Logs page: the
  /// logs the runs read (spec §10.65).
  final String? keptLogsDir;

  /// How many logs the app keeps.
  int get keptLogsCount => keptLogsIn(keptLogsDir);

  final ConfigStore config;
  final BatchGate gate;
  final String home;
  final Future<OverlayGeneratorEngine> Function() engine;
  final TemplatePicker picker;
  final RunTimer timer;

  String _source = '';
  String _output = '';
  String _logFile = '';
  List<String> _sourceFiles = const [];
  List<LogChoice> _logChoices = const [];
  int _logLoads = 0;
  bool _logFileMode = false;
  bool _skipExisting = false;
  bool _hwAccel = true;
  String _filenameFormat = renderLogFormatPresets[1].$1;
  String _overlaySize = '4K (2×)';
  String _outputFormat = outputFormatChoices.first.$1;
  bool _custom = false;
  String _customPath = '';
  final List<SelectedOverlay> overlays = [];

  // The template page each picked overlay came from, by its working copy.
  final Map<String, Map<String, String>> _choices = {};

  // How much of its computer's picture each template overlay shows, by
  // its working copy, when not all of it (spec §10.260).
  final Map<String, double> _backgrounds = {};

  void _persistOverlays() => _remember(hudOverlaysField, [
    for (final overlay in overlays)
      if (_choices[overlay.layoutPath] case final choice?)
        {
          'label': overlay.label,
          'choice': choice,
          'background': ?_backgrounds[overlay.layoutPath],
        }
      else
        {'label': overlay.label, 'layout_path': overlay.layoutPath},
  ]);

  /// Whether the overlay at [index] is a template page's, whose picture
  /// behind the readings can be faded ([setOverlayBackground]).
  bool hasBackground(int index) =>
      index >= 0 &&
      index < overlays.length &&
      _choices.containsKey(overlays[index].layoutPath);

  /// How much of its computer's picture the overlay at [index] shows.
  double backgroundOf(int index) => index >= 0 && index < overlays.length
      ? _backgrounds[overlays[index].layoutPath] ?? 1
      : 1;

  /// Shows [background] (0 to 1) of the picture of the overlay at [index]
  /// behind its readings (spec §10.260): written into its working copy,
  /// which only a template page's overlay has.
  void setOverlayBackground(int index, double background) {
    if (!hasBackground(index)) {
      return;
    }
    final path = overlays[index].layoutPath;
    _previewing.remove(path);
    if (!setOverlayBackgroundFile(path, background)) {
      return;
    }
    if (background >= 1) {
      _backgrounds.remove(path);
    } else {
      _backgrounds[path] = background.clamp(0.0, 1.0);
    }
    _persistOverlays();
    // Where the same page starts next, here and on the Color page.
    rememberBackground(config, _choices[path], background);
    previewTick.value++;
    notifyListeners();
  }

  /// [background] tried on the overlay at [index] while its slider moves:
  /// written into its working copy for the preview, kept by
  /// [setOverlayBackground] when let go.
  void previewOverlayBackground(int index, double background) {
    if (!hasBackground(index)) {
      return;
    }
    final path = overlays[index].layoutPath;
    if (setOverlayBackgroundFile(path, background)) {
      _previewing[path] = background;
      previewTick.value++;
    }
  }

  // The share tried while a slider moves, by working copy.
  final Map<String, double> _previewing = {};

  /// Counts the changes the preview is drawn again for.
  final ValueNotifier<int> previewTick = ValueNotifier(0);

  PreviewBackdrop _backdrop = PreviewBackdrop.water;

  /// What the preview is drawn over; a frame of the footage when it was
  /// chosen and there is a video, else water.
  PreviewBackdrop get backdrop =>
      _backdrop == PreviewBackdrop.footage && footageVideo == null
      ? PreviewBackdrop.water
      : _backdrop;

  void setBackdrop(PreviewBackdrop value) {
    _backdrop = value;
    _remember(previewBackdropField, value.name);
    previewTick.value++;
    notifyListeners();
  }

  /// The first video of the source, for [PreviewBackdrop.footage]: of the
  /// files picked, the file picked, or the folder's first by name.
  String? get footageVideo {
    if (_sourceFiles.isNotEmpty) {
      return _sourceFiles.where(isVideoPath).firstOrNull;
    }
    final source = _source.trim();
    if (source.isEmpty || _logFileMode) {
      return null;
    }
    if (isVideoPath(source) && File(source).existsSync()) {
      return source;
    }
    final dir = Directory(source);
    if (!dir.existsSync()) {
      return null;
    }
    try {
      final videos = [
        for (final entry in dir.listSync())
          if (entry is File && isVideoPath(entry.path)) entry.path,
      ]..sort();
      return videos.firstOrNull;
    } on FileSystemException {
      return null;
    }
  }

  /// The preview's size.
  static const previewWidth = 480;
  static const previewHeight = 270;

  /// The overlay at [index] drawn over [backdrop] with the readings of a
  /// made-up dive at its twelfth minute, as the Overlay Designer shows
  /// them; `null` when it cannot be drawn.
  Future<ui.Image?> previewOf(int index) async {
    if (index < 0 || index >= overlays.length) {
      return null;
    }
    final path = overlays[index].layoutPath;
    final Map<String, dynamic> layout;
    Uint8List? skin;
    try {
      layout = loadLayoutFile(
        path,
        (file) => File(file).readAsStringSync(),
        context: p.context,
      );
      final hudSkin = layout['hud_skin'];
      final skinPath = hudSkin is Map ? hudSkin['path'] : null;
      if (skinPath is String && skinPath.isNotEmpty) {
        final full = p.isAbsolute(skinPath)
            ? skinPath
            : p.join(p.dirname(path), skinPath);
        if (File(full).existsSync()) {
          skin = File(full).readAsBytesSync();
        }
      }
    } on Object {
      return null;
    }
    final choice = _choices[path];
    final entry = choice == null
        ? null
        : picker.templates.page(
            choice['brand'] ?? '',
            choice['computer'] ?? '',
            choice['page'] ?? '',
          );
    final dive = buildDummyDive(
      variant: choice?['variant'] ?? 'single_tank',
      ccr: entry?['dive'] == 'ccr',
    );
    const w = previewWidth;
    const h = previewHeight;
    final skinSize = skin == null ? null : imageSize(skin);
    final box = overlayPixelBox(layout, 0, 0, 1, w, h, skinSize: skinSize);
    final bw = math.max(1, box.$3 - box.$1);
    final bh = math.max(1, box.$4 - box.$2);
    final scale = math.min(0.9 * w / bw, 0.9 * h / bh);
    final base = await _backdropImage(w, h);
    try {
      return await (await engine()).overlaid(
        base,
        [
          HudLayerSource(
            layout,
            skinBytes: skin,
            placement: (
              x: (1 - bw * scale / w) / 2,
              y: (1 - bh * scale / h) / 2,
              scale: scale,
            ),
          ),
        ],
        waypointAt(dive, 12 * 60),
        dive.waypoints,
      );
    } on Object {
      return null;
    } finally {
      base.dispose();
    }
  }

  Future<ui.Image> _backdropImage(int w, int h) async {
    final chosen = backdrop;
    final file = chosen == PreviewBackdrop.footage ? footageVideo : null;
    if (file != null) {
      try {
        final picture = await _frameImage(file, w, h);
        if (picture != null) {
          return picture;
        }
      } on Object {
        // Drawn over water instead.
      }
    }
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final all = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    if (chosen == PreviewBackdrop.squares) {
      const size = 12.0;
      canvas.drawRect(all, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
      final grey = ui.Paint()..color = const ui.Color(0xFFCCCCCC);
      for (var y = 0; y * size < h; y++) {
        for (var x = 0; x * size < w; x++) {
          if ((x + y).isOdd) {
            canvas.drawRect(
              ui.Rect.fromLTWH(x * size, y * size, size, size),
              grey,
            );
          }
        }
      }
    } else {
      canvas.drawRect(
        all,
        ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset.zero,
            ui.Offset(0, h.toDouble()),
            const [
              ui.Color(0xFF3FA7B8),
              ui.Color(0xFF0F4C6B),
              ui.Color(0xFF06243A),
            ],
            const [0, 0.55, 1],
          ),
      );
    }
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(w, h);
    } finally {
      picture.dispose();
    }
  }

  Future<ui.Image?> _frameImage(String path, int w, int h) async {
    final rgb = await (await engine()).frameAt(path, 5, w, h);
    if (rgb == null) {
      return null;
    }
    final rgba = Uint8List(rgb.width * rgb.height * 4);
    for (var i = 0, o = 0; i < rgb.rgb.length; i += 3, o += 4) {
      rgba
        ..[o] = rgb.rgb[i]
        ..[o + 1] = rgb.rgb[i + 1]
        ..[o + 2] = rgb.rgb[i + 2]
        ..[o + 3] = 255;
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      rgb.width,
      rgb.height,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  // The kept overlays in their order: a template page's working copy
  // made again, a layout file of the user's as it is. One whose template
  // page or file is gone is passed over.
  Future<void> _restoreOverlays() async {
    final saved = config.fields()[hudOverlaysField];
    if (saved is! List) {
      return;
    }
    var at = 0;
    var changed = false;
    void add(Object? label, String path) {
      // Before anything added in the meantime.
      at = math.min(at, overlays.length);
      overlays.insert(at++, (
        label: label is String ? label : p.basenameWithoutExtension(path),
        layoutPath: path,
      ));
    }

    for (final entry in saved.whereType<Map<String, dynamic>>()) {
      final choice = entry['choice'];
      final path = entry['layout_path'];
      if (choice is Map) {
        final before = overlays.length;
        PickedLayout? picked;
        try {
          picked = await picker.materializeKept(choice, _overlayCopyPrefix);
          if (picked != null && !_disposed) {
            _toTrueSize(picked);
          }
        } on FileSystemException {
          picked = null;
        }
        if (_disposed) {
          return;
        }
        changed = changed || overlays.length != before;
        if (picked != null) {
          _choices[picked.layoutPath] = {
            for (final MapEntry(:key, :value) in choice.entries)
              if (key is String && value is String) key: value,
          };
          final background = entry['background'];
          if (background is num &&
              background < 1 &&
              setOverlayBackgroundFile(
                picked.layoutPath,
                background.toDouble(),
              )) {
            _backgrounds[picked.layoutPath] = background.toDouble().clamp(
              0.0,
              1.0,
            );
          }
          add(entry['label'], picked.layoutPath);
        }
      } else if (path is String && File(path).existsSync()) {
        add(entry['label'], path);
      }
    }
    if (changed) {
      // An overlay added or removed while the copies were made was kept
      // without those still to come.
      _persistOverlays();
    }
    notifyListeners();
  }

  String get sourceText => _source;
  String get outputText => _output;

  /// The files picked one by one, when several were; empty for a folder
  /// or one file ([sourceText]).
  List<String> get sourceFiles => List.unmodifiable(_sourceFiles);

  bool get hasSource => _source.trim().isNotEmpty || _sourceFiles.isNotEmpty;

  /// The source as the page shows it: the folder, the file, or the picked
  /// files' number and where they lie.
  String get sourceSummary {
    if (_sourceFiles.isEmpty) {
      return displayPath(_source);
    }
    final names = [for (final file in _sourceFiles) p.basename(file)];
    final folders = {for (final file in _sourceFiles) p.dirname(file)};
    return '${pickedFilesText(names)}'
        '${folders.length == 1 ? ' in ${displayPath(folders.single)}' : ''}';
  }

  /// The kept logs a whole dive can be rendered from: each log file with
  /// its first dive (the one the run renders), the newest first.
  List<LogChoice> get logChoices => List.unmodifiable(_logChoices);

  /// The kept logs read again (off the UI isolate), for [logChoices]; a
  /// chosen log that is gone is no longer chosen.
  Future<void> loadLogChoices() async {
    final dir = keptLogsDir;
    if (dir == null) {
      return;
    }
    final ticket = ++_logLoads;
    final tanks = config.tankConfig().tanks;
    // Every dive's times from the logs' index: no log is read in full
    // for the list or the matching (spec §10.132).
    final read = await loadDiveLibrary(tanks, kept: dir);
    if (_disposed || ticket != _logLoads) {
      return;
    }
    final first = <String, DiveEntry>{};
    for (final dive in read.all) {
      first.putIfAbsent(dive.logFilename, () => dive);
    }
    _logChoices = [
      for (final MapEntry(key: name, value: dive)
          in first.entries.toList()
            ..sort((a, b) => b.value.start.compareTo(a.value.start)))
        if (name.isNotEmpty)
          (
            path: p.join(dir, name),
            label:
                '${pyStrftime(dive.start, '%Y-%m-%d %H:%M')} · '
                '${(dive.duration / 60).round()} min · $name',
          ),
    ];
    _dives = read.dives.index;
    unawaited(_readSourceDates());
    // A log typed in an older version, or removed on Dive Logs since: the
    // list shows none chosen, so none is. (A loop: a closure here would
    // take the controller into what the isolate above is sent.)
    var kept = false;
    for (final choice in _logChoices) {
      kept = kept || choice.path == _logFile.trim();
    }
    if (!kept) {
      _logFile = '';
    }
    notifyListeners();
  }

  // -- the dives of the source files (spec §10.67(c)) -----------------------

  DiveIndex _dives = DiveIndex();
  DiveMatches? _matches;
  late final _sourceDates = SourceDates(
    reader: () async => (await engine()).metadata,
    onRead: () {
      _matches = null;
      notifyListeners();
    },
  );

  /// The dives the picked photos and videos are matched to, as a run
  /// would match them; `null` while their dates are being read, for a
  /// whole dive, and with no file or no log at all.
  DiveMatches? get diveMatches {
    final dates = _sourceDates.dates;
    if (dates == null || _logFileMode || _dives.isEmpty) {
      return null;
    }
    return _matches ??= matchDives(_dives, dates);
  }

  /// Whether the files' dates are being read for [diveMatches].
  bool get diveMatchesPending =>
      _sourceDates.reading && !_logFileMode && _dives.isNotEmpty;

  // The files a run would take, as far as they are there.
  List<String> _sourceList() {
    if (_sourceFiles.isNotEmpty) {
      return [
        for (final file in _sourceFiles)
          if (File(file).existsSync()) file,
      ];
    }
    final value = _source.trim();
    if (value.isEmpty) {
      return const [];
    }
    if (FileSystemEntity.isDirectorySync(value)) {
      try {
        return batchFiles(value);
      } on FileSystemException {
        return const [];
      }
    }
    return File(value).existsSync() ? [value] : const [];
  }

  // Whether the files' dates are read though no log is kept.
  bool _datesWithoutLogs = false;

  /// A Garmin key is kept: the files' dates are read also when no log
  /// is kept, so that their dives can be looked for at Garmin
  /// ([garminMatches]; owner, 2026-12-03).
  set datesWithoutLogs(bool value) {
    if (value == _datesWithoutLogs) {
      return;
    }
    _datesWithoutLogs = value;
    if (value && _dives.isEmpty) {
      unawaited(_readSourceDates().then((_) => notifyListeners()));
    }
  }

  /// [diveMatches] for the offer to fetch from Garmin: with no log kept
  /// and a Garmin key, every file with its time and no dive.
  DiveMatches? get garminMatches {
    if (_dives.isNotEmpty || !_datesWithoutLogs || _logFileMode) {
      return diveMatches;
    }
    final dates = _sourceDates.dates;
    return dates == null ? null : matchDives(_dives, dates);
  }

  // Read only when there are files to match (not for a whole dive) and a
  // log to match them to (one exiftool call a file), or Garmin to look
  // for one at.
  Future<void> _readSourceDates() async {
    _matches = null;
    if (!_logFileMode && (_dives.isNotEmpty || _datesWithoutLogs)) {
      await _sourceDates.load(_sourceList());
    }
  }

  String get logFileText => _logFile;
  bool get logFileMode => _logFileMode;
  bool get skipExisting => _skipExisting;
  bool get hwAccel => _hwAccel;
  String get filenameFormat => _filenameFormat;
  String get overlaySize => _overlaySize;
  String get outputFormat => _outputFormat;
  bool get isCustom => _custom;

  /// Whether the output can be seen through, so that a picture's
  /// transparency shows (spec §10.260): not a video on black.
  bool get outputHasAlpha =>
      outputFormatChoices.where((c) => c.$1 == _outputFormat).firstOrNull?.$2 !=
      overlayFormatHevc;
  String get customPathText => _customPath;

  String displayPath(String path) => contractHomePath(path, home) ?? path;

  /// The dialogs' folders: the source's starts in Pictures.
  String dialogDir(String field) => config.dialogDirFor(
    field,
    home: home,
    start: field == hudSourceDirField ? StartFolder.pictures : StartFolder.home,
  );

  void rememberDialogDir(String field, String folder) =>
      _remember(field, folder);

  void _remember(String key, Object? value) {
    try {
      config.setField(key, value);
    } on FileSystemException {
      // Only not kept.
    }
  }

  void _restore() {
    final fields = config.fields();
    String text(String key) =>
        fields[key] is String ? fields[key] as String : '';
    _source = text(hudSourceField);
    _output = text(hudOutputField);
    _backdrop =
        PreviewBackdrop.values
            .where((b) => b.name == fields[previewBackdropField])
            .firstOrNull ??
        PreviewBackdrop.water;
    final picked = fields[hudSourceFilesField];
    if (picked is List) {
      _sourceFiles = [...picked.whereType<String>()];
    }
    _logFile = text(hudLogFileField);
    _custom = fields[hudOverlayCustomField] == true;
    // A file of the user's that is gone is not named again.
    final custom = text(hudOverlayCustomPathField);
    _customPath = custom.isNotEmpty && File(custom).existsSync() ? custom : '';
    _logFileMode = fields[hudLogFileModeField] == true;
    _skipExisting = fields[_noOverwriteField] == true;
    _hwAccel = fields[_hwAccelField] is! bool || fields[_hwAccelField] as bool;
    var format = fields[hudFilenameFormatField];
    format = _legacyRenderLogFormatLabels[format] ?? format;
    if (renderLogFormatPresets.any((preset) => preset.$1 == format)) {
      _filenameFormat = format as String;
    }
    final size = fields[hudOverlaySizeField];
    if (overlaySizeChoices.any((choice) => choice.$1 == size)) {
      _overlaySize = size as String;
    }
    final output = fields[hudOutputFormatField];
    if (outputFormatChoices.any((choice) => choice.$1 == output)) {
      _outputFormat = output as String;
    }
  }

  void _set(String key, Object? value, void Function() apply) {
    apply();
    _remember(key, value);
    notifyListeners();
  }

  /// A folder, or one file, as the source.
  set sourceText(String v) => setSource(v);

  /// Without [remember] the source is for this session only (a working
  /// folder of what was picked in Photos, gone at the next start), and the
  /// source remembered before is forgotten: the next start opens with
  /// nothing chosen, not with an older pick (owner on the Mac, 2026-12-19;
  /// spec §10.240).
  void setSource(String v, {bool remember = true}) {
    _sourceFiles = const [];
    _source = v;
    _remember(hudSourceFilesField, const <String>[]);
    _remember(hudSourceField, remember ? v : '');
    notifyListeners();
    unawaited(_readSourceDates());
  }

  /// Files picked one by one as the source: one is [sourceText]'s file.
  void setSourceFiles(List<String> files) {
    if (files.length < 2) {
      if (files.isNotEmpty) {
        sourceText = files.single;
      }
      return;
    }
    _sourceFiles = [...files];
    _remember(hudSourceFilesField, _sourceFiles);
    _set(hudSourceField, '', () => _source = '');
    unawaited(_readSourceDates());
  }

  set outputText(String v) => setOutput(v);

  /// Without [remember] the output is for this session only (a working
  /// folder on the way into Photos).
  void setOutput(String v, {bool remember = true}) {
    _output = v;
    if (remember) {
      _remember(hudOutputField, v);
    }
    notifyListeners();
  }

  /// Whether the output is a folder of frames for each overlay, not a
  /// video.
  bool get outputIsFrames => outputFormatChoices.any(
    (choice) => choice.$1 == _outputFormat && choice.$2 == overlayFormatPng,
  );

  set logFileText(String v) => _set(hudLogFileField, v, () => _logFile = v);
  set logFileMode(bool v) {
    _set(hudLogFileModeField, v, () => _logFileMode = v);
    unawaited(_readSourceDates());
  }

  set skipExisting(bool v) =>
      _set(_noOverwriteField, v, () => _skipExisting = v);
  set hwAccel(bool v) => _set(_hwAccelField, v, () => _hwAccel = v);
  set filenameFormat(String v) =>
      _set(hudFilenameFormatField, v, () => _filenameFormat = v);
  set overlaySize(String v) =>
      _set(hudOverlaySizeField, v, () => _overlaySize = v);
  set outputFormat(String v) =>
      _set(hudOutputFormatField, v, () => _outputFormat = v);

  set customPathText(String v) {
    _customPath = v;
    _remember(hudOverlayCustomPathField, v);
    notifyListeners();
  }

  /// The brand list's choice: a brand's key, or [layoutCustom].
  void selectBrand(String key) {
    _custom = key == layoutCustom;
    _remember(hudOverlayCustomField, _custom);
    if (!_custom) {
      picker.selectBrand(key);
    }
    notifyListeners();
  }

  OverlayLook get _look {
    final format = outputFormatChoices
        .firstWhere((c) => c.$1 == _outputFormat)
        .$2;
    final (_, size, fullFrame) = overlaySizeChoices.firstWhere(
      (c) => c.$1 == _overlaySize,
    );
    return (format: format, size: size, fullFrame: fullFrame);
  }

  /// Adds the picked overlay, or the custom layout file, to the list.
  Future<void> addOverlay() async {
    if (_custom) {
      final path = _customPath.trim();
      if (path.isEmpty) {
        return;
      }
      if (!layoutSuffixes.contains(p.extension(path).toLowerCase())) {
        _setStatus(
          'Only a layout file (.json) or a HUD package (.zip) can be added '
          'here.',
        );
        return;
      }
      overlays.add((label: p.basenameWithoutExtension(path), layoutPath: path));
    } else {
      final picked = await picker.materialize(_overlayCopyPrefix);
      if (picked == null) {
        return;
      }
      _choices[picked.layoutPath] = picker.choice;
      _toTrueSize(picked);
      // The transparency chosen last for this page, here or on the Color
      // page (spec §10.260).
      final remembered = rememberedBackground(config, picker.choice);
      if (remembered != null &&
          remembered < 1 &&
          setOverlayBackgroundFile(picked.layoutPath, remembered)) {
        _backgrounds[picked.layoutPath] = remembered;
      }
      overlays.add((label: picker.shortLabel, layoutPath: picked.layoutPath));
    }
    _persistOverlays();
    notifyListeners();
  }

  /// The working copy of a picked template drawn at its computer's real
  /// size beside the others (spec §10.100): its skin's scale is set in
  /// the copy, which the overlay-only video takes its size from. A
  /// template without a known width, or one drawn as a shape, is left.
  void _toTrueSize(PickedLayout picked) {
    final skin = picked.layout['hud_skin'];
    final skinPath = skin is Map ? skin['path'] : null;
    (int, int)? skinSize;
    if (skinPath is String && skinPath.isNotEmpty) {
      final file = File(
        p.isAbsolute(skinPath)
            ? skinPath
            : p.join(p.dirname(picked.layoutPath), skinPath),
      );
      if (file.existsSync()) {
        skinSize = imageSize(file.readAsBytesSync());
      }
    }
    final sized = trueSizedLayout(
      picked.layout,
      widthMm: pictureWidthMm(picked.brand, picked.computer, picked.manifest),
      skinSize: skinSize,
    );
    if (!identical(sized, picked.layout)) {
      File(picked.layoutPath)
          .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(sized));
    }
  }

  void removeOverlayAt(int index) {
    if (index >= 0 && index < overlays.length) {
      final path = overlays.removeAt(index).layoutPath;
      _choices.remove(path);
      _backgrounds.remove(path);
      _persistOverlays();
      notifyListeners();
    }
  }

  // -- the run -----------------------------------------------------------------

  String _status = 'No batch running';
  String _overlayProgress = '';
  bool _running = false;
  bool _stopRequested = false;
  bool _logMode = false;
  int _runTotal = 0;
  int _runIndex = 0;
  int _filesTotal = 0;
  int _filesDone = 0;
  String _currentFile = '';
  double _filePct = 0;
  // A step after the render ([step]), until the next file or overlay.
  String _step = '';
  final List<String> _messages = [];
  Timer? _ticker;

  String get statusText => _status;
  String get overlayProgressText => _overlayProgress;
  bool get isRunning => _running;
  List<String> get messages => List.unmodifiable(_messages);

  /// False until the run has said how many files the source holds.
  bool get progressKnown => _filesTotal > 0;

  double get _runFraction {
    if (_filesTotal <= 0) {
      return 0;
    }
    var done = _filesDone.toDouble();
    if (_filesTotal == 1 && _filesDone == 0) {
      done = _filePct / 100;
    }
    return (done / _filesTotal).clamp(0.0, 1.0);
  }

  /// The overlay in flight: its files.
  double get currentProgress => _runFraction;

  String get currentProgressText {
    if (!_running || _filesTotal <= 0) {
      return '';
    }
    if (_step.isNotEmpty) {
      return _step;
    }
    if (_logMode || _filesTotal == 1) {
      final name = _currentFile.isNotEmpty
          ? _currentFile
          : (_logMode ? p.basename(_logFile.trim()) : '');
      return 'Rendering $name - ${pyFormatFixed(_filePct, 0)} %'.replaceAll(
        '  ',
        ' ',
      );
    }
    if (_filesDone >= _filesTotal) {
      return 'All $_filesTotal videos done';
    }
    final text =
        'Video ${math.min(_filesDone + 1, _filesTotal)} of $_filesTotal';
    return _currentFile.isEmpty ? text : '$text: $_currentFile';
  }

  /// The whole batch: files times overlays.
  double get totalProgress => _runTotal <= 0
      ? 0
      : ((math.max(0, _runIndex - 1) + _runFraction) / _runTotal).clamp(
          0.0,
          1.0,
        );

  String get totalProgressText {
    if (!_running || _runTotal <= 0 || _filesTotal <= 0) {
      return '';
    }
    final total = _filesTotal * _runTotal;
    final done =
        math.max(0, _runIndex - 1) * _filesTotal +
        math.min(_filesDone, _filesTotal);
    final unit = _logMode ? 'render' : 'video render';
    return '$done of $total ${unit}s ($_filesTotal × $_runTotal overlays)'
        .replaceAll('(1 × ', '(1 log × ');
  }

  String get timingText => timer.text(totalProgress);

  void _setStatus(String text) {
    _status = text;
    AppLog.note('Overlay Generator', text);
    notifyListeners();
  }

  // The app is closed during the run (spec §10.157): the page's Stop.
  Future<void> _stopForClosing() async {
    if (_running) {
      await startOrStop();
    }
  }

  /// Start, or Stop while a run is going.
  Future<void> startOrStop() async {
    if (_running) {
      _stopRequested = true;
      _setStatus('Aborting…');
      await (await engine()).stop();
      return;
    }
    if (_logFileMode) {
      final log = _logFile.trim();
      if (overlays.isEmpty || log.isEmpty || _output.trim().isEmpty) {
        _setStatus(
          'Nothing to run: select a dive, an output folder, and at least '
          'one overlay first.',
        );
        return;
      }
      if (!File(log).existsSync()) {
        _setStatus('Log file not found: $log');
        return;
      }
    } else if (overlays.isEmpty ||
        !hasSource ||
        _output.trim().isEmpty ||
        keptLogsCount == 0) {
      _setStatus(
        'Nothing to run: choose photos and videos, where to save and at '
        'least one overlay, and import dive logs on the Dive Logs page '
        'first.',
      );
      return;
    }
    if (!gate.enter(overlayGeneratorPage, stop: _stopForClosing)) {
      return;
    }
    _running = true;
    _stopRequested = false;
    _logMode = _logFileMode;
    _runTotal = overlays.length;
    _runIndex = 0;
    _messages.clear();
    timer.start();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
    notifyListeners();

    final failed = <String>[];
    final queue = [...overlays];
    final look = _look;
    final pattern = renderLogFormatPresets
        .firstWhere((preset) => preset.$1 == _filenameFormat)
        .$2;
    try {
      final tools = await engine();
      for (final overlay in queue) {
        if (_stopRequested) {
          break;
        }
        _runIndex++;
        _overlayProgress = 'Overlay $_runIndex of $_runTotal: ${overlay.label}';
        _status = 'Starting…';
        _filesTotal = _logMode ? 1 : 0;
        _filesDone = 0;
        _currentFile = '';
        _filePct = 0;
        _step = '';
        notifyListeners();
        try {
          if (_logMode) {
            final written = await tools.runLog(
              logPath: _logFile.trim(),
              output: _output.trim(),
              layoutPath: overlay.layoutPath,
              look: look,
              hwAccel: _hwAccel,
              onProgress: (pct) => progress(p.basename(_logFile.trim()), pct),
              onMessage: message,
              onStep: step,
            );
            _filesDone = 1;
            _status = 'Done: ${p.basename(written)}';
          } else {
            final results = await tools.runFolder(
              OverlayFolderSettings(
                source: _source.trim(),
                sourceFiles: _sourceFiles,
                output: _output.trim(),
                keptLogsDir: keptLogsDir,
                layoutPath: overlay.layoutPath,
                look: look,
                filenameFormat: pattern,
                noOverwrite: _skipExisting,
                hwAccel: _hwAccel,
              ),
              this,
            );
            final errors = results.where((r) => r.status == FileStatus.error);
            if (errors.isNotEmpty) {
              failed.add(
                '${overlay.label} (${errors.map((e) => '${e.file}: ${e.error}').join(', ')})',
              );
            }
          }
        } on RunStopped {
          break;
        } on Exception catch (e) {
          failed.add('${overlay.label} (${_reason(e)})');
        }
      }
    } on Exception catch (e) {
      failed.add(_reason(e));
    } finally {
      _ticker?.cancel();
      _ticker = null;
      final aborted = _stopRequested;
      _status = aborted
          ? 'Aborted'
          : failed.isEmpty
          ? 'Done'
          : 'Done - ${failed.length} of $_runTotal overlays failed: '
                '${failed.join('; ')}';
      _overlayProgress = '';
      _step = '';
      _filesTotal = 0;
      _running = false;
      timer.stop(ok: !aborted && failed.isEmpty);
      gate.leave(overlayGeneratorPage);
      notifyListeners();
    }
  }

  @override
  void started(int total) {
    _filesTotal = total;
    _filesDone = 0;
    _currentFile = '';
    if (total == 0) {
      _status = 'No files found in the Source folder';
    }
    notifyListeners();
  }

  @override
  void active(String file) {
    _step = '';
    _currentFile = file;
    _filePct = 0;
    notifyListeners();
  }

  @override
  void finished(int done, int total, FileResult result) {
    _step = '';
    _filesDone = done;
    _filesTotal = total;
    _filePct = 0;
    final status = result.status.name;
    _status =
        '${status[0].toUpperCase()}${status.substring(1)}: ${result.file}';
    if (result.status == FileStatus.error) {
      _messages.add('${result.file}: ${result.error}');
      AppLog.note('Overlay Generator', '${result.file}: ${result.error}');
    }
    notifyListeners();
  }

  @override
  void progress(String file, double percent) {
    _filePct = percent.clamp(0.0, 100.0);
    notifyListeners();
  }

  @override
  void step(String text) {
    _step = text;
    _status = text;
    notifyListeners();
  }

  @override
  void message(String line) {
    _messages.add(line);
    AppLog.note('Overlay Generator', line);
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    previewTick.dispose();
    picker.removeListener(_keepChoice);
    _ticker?.cancel();
    _sourceDates.dispose();
    if (_running) {
      // No further overlay starts either.
      _stopRequested = true;
      unawaited(engine().then((tools) => tools.stop()));
    }
    super.dispose();
  }
}

String _reason(Exception e) => switch (e) {
  FormatException(:final message) => message,
  EngineException() => e.toString(),
  _ => '$e',
};

double Function() _stopwatchClock() {
  final watch = Stopwatch()..start();
  return () => watch.elapsedMicroseconds / 1e6;
}
