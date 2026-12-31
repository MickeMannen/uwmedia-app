/// The Color page's state (Python `backends/color_backend.py`): the
/// source, output and logs, colour correction and its profile, the name
/// pattern, "skip if target exists" and hardware encoding, the clock
/// offset between the camera and the dive computer, the overlays placed on
/// the preview (added from the template tree, moved and resized there),
/// the preview of the first source file with the dive matched to it, and
/// the batch run with its progress. Every field is kept in the settings
/// under the Python app's names.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/color/color_shader.dart';
import 'package:uwmedia_app/core/color/auto_color.dart';
import 'package:uwmedia_app/core/color/color_adjust.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';
import 'package:uwmedia_app/core/color/played_filter.dart';
import 'package:uwmedia_app/core/color/video_sharpness.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart';
import 'package:uwmedia_app/core/crop/subject_follow.dart';
import 'package:uwmedia_app/core/engine/compare.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/engine/space_estimate.dart';
import 'package:uwmedia_app/core/engine/video_format.dart';
import 'package:uwmedia_app/core/engine/video_parts.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/image_size.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/hud/true_size.dart';
import 'package:uwmedia_app/core/metadata/media_dates.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/naming/clock_offset.dart';
import 'package:uwmedia_app/core/naming/filename_formats.dart';
import 'package:uwmedia_app/core/naming/output_naming.dart';
import 'package:uwmedia_app/core/pages/display_paths.dart';
import 'package:uwmedia_app/core/pages/dive_matches.dart';
import 'package:uwmedia_app/core/pages/log_reading.dart';
import 'package:uwmedia_app/core/pages/run_estimate.dart';
import 'package:uwmedia_app/core/pages/run_timing.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/core/util/py_round.dart';
import 'package:uwmedia_app/core/watermark/watermark.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/exiftool.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/dive_library.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart';
import 'package:uwmedia_app/engine/mobile_video_run.dart';
import 'package:uwmedia_app/engine/overlay_background_file.dart'
    show setOverlayBackgroundFile;
import 'package:uwmedia_app/engine/photo_run.dart';
import 'package:uwmedia_app/engine/raw_photo.dart';
import 'package:uwmedia_app/engine/watermark_store.dart';
import 'package:uwmedia_app/hud/hud_layer_stream.dart';
import 'package:uwmedia_app/pages/color/photo_choices.dart';
import 'package:uwmedia_app/pages/color/subject_stage.dart';
import 'package:uwmedia_app/pages/color_tuning/color_tuning_controller.dart'
    show correctedSample, previewShader, sampleFilter;
import 'package:uwmedia_app/pages/shared/overlay_transparency_memory.dart';
import 'package:uwmedia_app/pages/shared/place_menu.dart';
import 'package:uwmedia_app/pages/shared/source_dates.dart';
import 'package:uwmedia_app/pages/shared/template_picker.dart';

/// A photo as Auto corrects it and what Auto chose, as a job for another
/// isolate.
(RgbImage, AutoColor) autoCorrectedJob((ColorProfile, RgbImage) job) {
  final choice = autoColorFor(job.$2, job.$1);
  return (choice.correct(job.$2), choice);
}

/// The page's name at the [BatchGate].
const colorPage = 'Color';

/// The width the preview frame is worked on at.
const previewWorkingWidth = 1920;

/// The comparisons as the page names them (spec §10.94): none, the
/// original beside the corrected picture, and a photo's wipe video.
const compareOffLabel = 'Off';
const compareChoices = {
  'Split, left and right': Compare(CompareKind.vertical),
  'Split, above and below': Compare(CompareKind.horizontal),
  'Split, diagonal': Compare(CompareKind.diagonal),
  'Wipe video, left to right': Compare(CompareKind.vertical, wipe: true),
  'Wipe video, top to bottom': Compare(CompareKind.horizontal, wipe: true),
  'Wipe video, diagonal': Compare(CompareKind.diagonal, wipe: true),
};

/// The output sizes as the page names them (spec §10.51).
const originalSizeLabel = 'As the original';
const whatsAppSizeLabel = 'WhatsApp';
const weChatSizeLabel = 'WeChat';
const instagramSizeLabel = 'Instagram / Facebook';

/// The settings fields of the page (the Python app's names).
const sourceField = 'source_input';
const outputField = 'output_input';
const colorSwitchField = 'color_switch';
const noOverwriteField = 'no_overwrite_switch';
const colorProfileField = 'color_profile';

/// The status before the first run.
const idleStatus = 'No batch running';

const offsetHoursField = 'color_offset_hours';

/// The page added last in "Add Overlay": brand, computer, page and tank
/// setup.
const overlayChoiceField = 'color_overlay_choice';
const offsetSecondsField = 'color_offset_seconds';
const filenameFormatField = 'filename_format_select';
const overlaysField = 'color_overlay_instances';

// The working folders of the overlays' copies.
const _overlayCopyPrefix = 'uwmedia_qt_color_overlay_';

/// The files picked one by one as the source (several: one is kept as
/// the source itself).
const sourceFilesField = 'color_source_files';
const colorSourceDirField = 'color_source_dialog_dir';
const colorOutputDirField = 'color_output_dialog_dir';

/// The hardware encoding switch, shared with Convertion and Overlay
/// Generator.
const hwAccelSwitchField = 'hw_accel_switch';

const _videoSuffixes = {'.mp4', '.mov', '.m4v', '.mkv', '.avi'};

/// The preview reads frames of these; other videos show no frame.
const _previewVideoSuffixes = {'.mp4', '.mov'};

/// An engine that also has a quick frame: the key frame nearest to a
/// time, read the system's fastest way and with its colours a shade
/// off. Shown while a mark is dragged, the frame itself after it (spec
/// §10.184); never what a result is made from.
abstract interface class QuickFrames {
  /// Whether it has one where the app runs.
  bool get quickFrames;

  Future<RgbImage?> quickFrameAt(
    String path,
    double seconds,
    int width,
    int height,
  );
}

/// What the page needs of the media engine.
abstract interface class ColorPageEngine {
  /// Every tag of a file; `null` when it cannot be read.
  Future<MediaTags?> metadata(String path);

  /// A video's frame rate and frame count.
  Future<({double fps, int frames})> videoFacts(String path);

  /// The frame at [seconds], as RGB at [width] x [height]; `null` when
  /// there is none.
  Future<RgbImage?> frameAt(String path, double seconds, int width, int height);

  /// A video's width and height.
  Future<(int, int)> dimensions(String path);

  /// Draws [layers] over [base] for [waypoint].
  Future<ui.Image> overlaid(
    ui.Image base,
    List<HudLayerSource> layers,
    Waypoint? waypoint,
    List<Waypoint>? waypoints,
  );

  /// Runs the batch (see [ColorBatch.run]).
  Future<List<FileResult>> run(
    ColorBatchSettings settings,
    ColorBatchListener listener,
  );

  /// Stops a run.
  Future<void> stop();
}

/// One overlay on the page: its layout file (a working copy), the label
/// the list shows, where the user put it, and the template page it was
/// picked from ([TemplatePicker.choice]), which the copy is made from
/// again when it is gone (spec §10.156).
class PlacedOverlay {
  PlacedOverlay({
    required this.id,
    required this.layoutPath,
    required this.label,
    this.choice,
    this.x = 0,
    this.y = 0,
    this.scale = 1,
    this.background = 1,
  });

  final int id;
  final String layoutPath;
  final String label;
  final Map<String, String>? choice;
  double x;
  double y;
  double scale;

  /// How much of the dive computer's picture shows, 0 to 1 (spec
  /// §10.260); written into the working copy, which only a template
  /// page's overlay ([choice]) has.
  double background;

  OverlayInstance get instance =>
      OverlayInstance(layoutPath: layoutPath, x: x, y: y, scale: scale);
}

/// A layout read from disk, with its skin.
class _LoadedLayout {
  _LoadedLayout(this.layout, this.skinBytes, this.skinSize);

  final Map<String, dynamic> layout;
  final Uint8List? skinBytes;
  final (int, int)? skinSize;
}

/// A watermark being moved on the preview: its name, the frame's shape,
/// where the pointer went down, and the mark's box then, in preview
/// frame pixels.
typedef _MarkDrag = ({
  String name,
  bool portrait,
  double startX,
  double startY,
  double x0,
  double y0,
  double w,
  double h,
});

/// A drag in progress on the preview.
class _Drag {
  _Drag.move(this.id, this.startX, this.startY, this.origX, this.origY)
    : resize = false,
      corner = '',
      anchorX = 0,
      anchorY = 0,
      origDiag = 1,
      origScale = 1,
      origW = 0,
      origH = 0;

  _Drag.resize(
    this.id,
    this.corner,
    this.anchorX,
    this.anchorY,
    this.origDiag,
    this.origScale,
    this.origW,
    this.origH,
  ) : resize = true,
      startX = 0,
      startY = 0,
      origX = 0,
      origY = 0;

  final int id;
  final bool resize;
  final double startX;
  final double startY;
  final double origX;
  final double origY;
  final String corner;
  final double anchorX;
  final double anchorY;
  final double origDiag;
  final double origScale;
  final double origW;
  final double origH;
}

const _oppositeCorner = {
  'top_left': 'bottom_right',
  'top_right': 'bottom_left',
  'bottom_left': 'top_right',
  'bottom_right': 'top_left',
};

/// The corners of a box, by name.
Map<String, (double, double)> cornerPoints((int, int, int, int) box) {
  final (x0, y0, x1, y1) = box;
  return {
    'top_left': (x0.toDouble(), y0.toDouble()),
    'top_right': (x1.toDouble(), y0.toDouble()),
    'bottom_left': (x0.toDouble(), y1.toDouble()),
    'bottom_right': (x1.toDouble(), y1.toDouble()),
  };
}

/// `0:00:10` for 10 seconds: Python's `str(timedelta(seconds=…))`.
String clockText(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  return '$h:${'$m'.padLeft(2, '0')}:${'$s'.padLeft(2, '0')}';
}

class ColorController extends ChangeNotifier
    implements ColorBatchListener, RunPictureListener {
  ColorController({
    required this.config,
    required this.gate,
    required this.home,
    required this.engine,
    required this.profiles,
    required this.templates,
    required this.tempDir,
    this.templateBytes,
    this.relistTemplates,
    this.watermarkStore,
    this.keptLogsDir,
    this.compareOffered = false,
    this.partsJoined = false,
    bool? partsFaded,
    this.videoFormatOffered = false,
    this.dehazeOffered = false,
    this.subjectTracker,
    this.playWidth = subjectPlayWidth,
    this.firstProfile,
    this.freeSpace,
    double Function()? clock,
    DateTime Function()? now,
    Future<RgbImage> Function((ColorProfile, RgbImage) job)? correct,
    Future<ColorShader?> Function()? shader,
    Future<RgbImage?> Function(String path)? readSmall,
  }) : timer = RunTimer(clock ?? _stopwatchClock()),
       partsFaded = partsFaded ?? partsJoined,
       _now = now ?? naiveNow,
       _correct = correct ?? ((job) => compute(correctedSample, job)),
       _shader = shader ?? previewShader(correct) {
    _restore();
    review = ReviewPictures(
      read: readSmall ?? _readSmall,
      correct: _correctSmall,
      correctPhoto: _correctOwnSmall,
      variantOf: _ownVariant,
      lookOff: lookOff,
      // Half the cores, up to four (owner, 2026-12-23: "4 by 4").
      workers: math.min(4, math.max(1, Platform.numberOfProcessors ~/ 2)),
    );
    reviewLarge = ReviewPictures(
      read: readSmall ?? (path) => _readSized(path, reviewLargeSide),
      correct: _correctSmall,
      correctPhoto: _correctOwnSmall,
      variantOf: _ownVariant,
      lookOff: lookOff,
      mostMade: 3,
      mostRead: 2,
      mostCorrected: 3,
    );
  }

  final ConfigStore config;
  final BatchGate gate;
  final String home;

  /// Where the app keeps the logs imported on the Dive Logs page (the
  /// desktop's page, spec §10.57); `null` where [setLogs] gives that
  /// folder (a phone's page).
  final String? keptLogsDir;

  /// The engine; throws when the tools are missing.
  final Future<ColorPageEngine> Function() engine;

  /// The bytes free on the disk of a folder, `null` when that cannot be
  /// told; without it (a phone) the page says nothing of the room the
  /// results take ([spaceText]).
  final Future<int?> Function(String dir)? freeSpace;

  // The preview's colour correction: the frame's own analysis off the UI
  // thread, then the filter drawn by the shaders (spec §6), or without
  // them worked out by the engine.
  final Future<RgbImage> Function((ColorProfile, RgbImage) job) _correct;
  final Future<ColorShader?> Function() _shader;

  /// The colour profiles by name (bundled and the user's), read again
  /// when Color Tuning changes them ([profilesChanged]).
  Map<String, Map<String, Object?>> profiles;

  /// The diver's watermarks; `null` where the page offers none.
  final WatermarkStore? watermarkStore;

  /// The template trees for the overlay picker.
  final TemplateTree templates;

  /// Makes a fresh working folder (`appTempDir` in the app).
  final Directory Function(String prefix) tempDir;

  /// The bytes of a template file (an asset or a file on disk).
  final Future<Uint8List?> Function(String path)? templateBytes;

  /// Lists the template trees again (after a save in the Overlay
  /// Designer).
  final TemplateTree Function()? relistTemplates;
  final RunTimer timer;
  final DateTime Function() _now;

  // -- fields ------------------------------------------------------------

  String _source = '';
  List<String> _sourceFiles = const [];
  String _output = '';
  String _logs = '';
  bool _color = true;
  bool _hwAccel = true;
  bool _skipExisting = false;
  late String _profile;
  String _filenameFormat = filenameFormatPresets.first.$1;
  int _offsetHours = 0;
  double _offsetSeconds = 0;
  final List<PlacedOverlay> overlays = [];
  int _nextId = 0;

  String get sourceText => _source;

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

  String get outputText => _output;
  String get logsText => _logs;
  bool get colorChecked => _color;
  bool get hwAccel => _hwAccel;
  bool get skipExisting => _skipExisting;
  String get colorProfile => _profile;
  String get filenameFormat => _filenameFormat;
  int get offsetHours => _offsetHours;
  double get offsetSeconds => _offsetSeconds;

  /// The profiles' names, and after them "Auto" (a profile worked out for
  /// each picture, `lib/core/color/auto_color.dart`) unless a profile of
  /// the user's has that name.
  List<String> get colorProfileList => [
    if (profiles.keys.isEmpty) 'default' else ...profiles.keys,
    if (!profiles.containsKey(autoProfileName)) autoProfileName,
  ];

  /// Whether the choice is "Auto".
  bool get autoColor =>
      _profile == autoProfileName && !profiles.containsKey(autoProfileName);

  /// What Auto chose for the frame shown, in a few words; `null` without
  /// one.
  String? get autoColorSummary =>
      _isAuto(shownChoice.look) ? _autoSummary : null;

  // Whether the look [name] is "Auto".
  bool _isAuto(String name) =>
      name == autoProfileName && !profiles.containsKey(autoProfileName);

  // The values of the profile [name]; for "Auto" the ones it starts from.
  // With the adjustments by hand kept for [name] laid on them (spec
  // §10.275): the same map each time until they or the profiles change,
  // as the pictures kept are told apart by it.
  Map<String, Object?>? _valuesOf(String name) {
    final plain = _plainOf(name);
    final adjust = _adjusts[name];
    if (adjust == null || adjust.isNone) {
      return plain;
    }
    final kept = _adjustedValues[name];
    if (kept != null && identical(kept.$1, plain) && kept.$2 == adjust) {
      return kept.$3;
    }
    final values = adjust.onto(plain ?? const {});
    _adjustedValues[name] = (plain, adjust, values);
    return values;
  }

  final _adjustedValues =
      <String, (Map<String, Object?>?, ColorAdjust, Map<String, Object?>)>{};

  // The profile [name] as it is, with no adjustment by hand.
  Map<String, Object?>? _plainOf(String name) => _isAuto(name)
      ? profiles[autoBaseProfileName] ?? profiles['default']
      : profiles[name];

  // The values of the look [look] for the photo at [path]: with the
  // photo's own adjustments where it has them (spec §10.281), else the
  // profile's. The same map each time, as [_valuesOf]'s.
  Map<String, Object?>? _valuesFor(String? path, String look) {
    final own = path == null ? null : _ownAdjusts[path];
    if (own == null) {
      return _valuesOf(look);
    }
    final plain = _plainOf(look);
    if (own.isNone) {
      return plain;
    }
    final key = '$path\u0000$look';
    final kept = _ownValues[key];
    if (kept != null && identical(kept.$1, plain) && kept.$2 == own) {
      return kept.$3;
    }
    final values = own.onto(plain ?? const {});
    _ownValues[key] = (plain, own, values);
    return values;
  }

  final _ownValues =
      <String, (Map<String, Object?>?, ColorAdjust, Map<String, Object?>)>{};
  String? _autoSummary;

  // The chosen profile's values; for "Auto" the ones it starts from.
  Map<String, Object?>? get _profileValues => _valuesOf(_profile);

  List<String> get filenameFormatList => [
    for (final (label, _) in filenameFormatPresets) label,
  ];

  String displayPath(String path) => contractHomePath(path, home) ?? path;

  void _remember(String key, Object? value) {
    try {
      config.setField(key, value);
    } on FileSystemException {
      // The config folder cannot be written: only not kept.
    }
  }

  void _restore() {
    final fields = config.fields();
    String text(String key) =>
        fields[key] is String ? fields[key] as String : '';
    _source = text(sourceField);
    final picked = fields[sourceFilesField];
    if (picked is List) {
      _sourceFiles = [...picked.whereType<String>()];
    }
    _output = text(outputField);
    _color =
        fields[colorSwitchField] is! bool || fields[colorSwitchField] as bool;
    _hwAccel =
        fields[hwAccelSwitchField] is! bool ||
        fields[hwAccelSwitchField] as bool;
    _skipExisting = fields[noOverwriteField] == true;
    _videoSharpness = videoSharpnessIn(fields);
    _adjusts = colorAdjustsIn(fields);
    final names = colorProfileList;
    _profile = names.contains(fields[colorProfileField])
        ? fields[colorProfileField] as String
        : names.contains(firstProfile)
        ? firstProfile!
        : names.first;
    final hours = fields[offsetHoursField];
    final seconds = fields[offsetSecondsField];
    _offsetHours = hours is num ? hours.truncate() : 0;
    _offsetSeconds = seconds is num ? seconds.toDouble() : 0;
    var format = fields[filenameFormatField];
    format = legacyPresetLabels[format] ?? format;
    if (filenameFormatList.contains(format)) {
      _filenameFormat = format as String;
    }
    final saved = fields[overlaysField];
    if (saved is List) {
      final kept = saved.whereType<Map<String, dynamic>>().toList();
      // A working copy that is gone (the working folders are swept a day
      // after their last change) is made again from its template page,
      // which takes a moment: the list is then filled in its order as
      // the copies come (spec §10.156).
      if (kept.any((e) => !_copyThere(e) && _keptChoice(e) != null)) {
        overlaysRestored = _remakeOverlays(kept);
        return;
      }
      for (final entry in kept) {
        if (_copyThere(entry)) {
          overlays.add(_keptOverlay(entry, entry['layout_path'] as String));
        }
        // A layout no longer there, of no known template page, is passed
        // over.
      }
    }
  }

  /// Done when the overlays kept from the last time are all in
  /// [overlays]: at once, unless a working copy had to be made again.
  Future<void> overlaysRestored = Future.value();

  static bool _copyThere(Map<String, dynamic> entry) {
    final path = entry['layout_path'];
    return path is String && File(path).existsSync();
  }

  // The template page of a kept overlay: as kept with it, or, for a list
  // kept by 0.2.5 (the working copy's path alone), told from the copy's
  // name.
  Map<String, String>? _keptChoice(Map<String, dynamic> entry) {
    final kept = entry['choice'];
    if (kept is Map) {
      return {
        for (final MapEntry(:key, :value) in kept.entries)
          if (key is String && value is String) key: value,
      };
    }
    final path = entry['layout_path'];
    return path is String &&
            p.basename(p.dirname(path)).startsWith(_overlayCopyPrefix)
        ? picker.choiceOfLayoutName(path)
        : null;
  }

  PlacedOverlay _keptOverlay(Map<String, dynamic> entry, String path) {
    final placed = PlacedOverlay(
      id: _nextId++,
      layoutPath: path,
      label: entry['label'] is String
          ? entry['label'] as String
          : p.basenameWithoutExtension(path),
      choice: _keptChoice(entry),
      x: entry['x'] is num ? (entry['x'] as num).toDouble() : 0,
      y: entry['y'] is num ? (entry['y'] as num).toDouble() : 0,
      scale: entry['scale'] is num ? (entry['scale'] as num).toDouble() : 1,
    );
    // A copy made again from its page has the page's own background:
    // the one chosen is written into it once more.
    final background = entry['background'];
    if (background is num &&
        placed.choice != null &&
        setOverlayBackgroundFile(path, background.toDouble())) {
      placed.background = background.toDouble().clamp(0.0, 1.0);
    }
    return placed;
  }

  // The kept overlays in their order, each working copy that is gone
  // made again; one whose template page is gone too is passed over. The
  // new copies' paths are kept.
  Future<void> _remakeOverlays(List<Map<String, dynamic>> kept) async {
    var at = 0;
    for (final entry in kept) {
      String? path;
      if (_copyThere(entry)) {
        path = entry['layout_path'] as String;
      } else {
        try {
          path = (await picker.materializeKept(
            _keptChoice(entry),
            _overlayCopyPrefix,
          ))?.layoutPath;
        } on FileSystemException {
          path = null;
        }
        if (_disposed) {
          return;
        }
      }
      if (path != null) {
        // Before anything added in the meantime.
        at = math.min(at, overlays.length);
        overlays.insert(at++, _keptOverlay(entry, path));
      }
    }
    _persistOverlays();
    await _compose();
  }

  void _persistOverlays() => _remember(overlaysField, [
    for (final o in overlays)
      {
        'layout_path': o.layoutPath,
        'label': o.label,
        'choice': ?o.choice,
        'x': o.x,
        'y': o.y,
        'scale': o.scale,
        if (o.background != 1) 'background': o.background,
      },
  ]);

  /// [background] tried on the overlay at [index] while its slider is
  /// moved (owner on the Mac, 2026-12-22: drawn again only when let go):
  /// written into the working copy and drawn, one drawing at a time and
  /// then once more with the newest, as a dragged overlay is; kept by
  /// [setOverlayBackground] when the slider is let go.
  void previewOverlayBackground(int index, double background) {
    if (index < 0 || index >= overlays.length) {
      return;
    }
    final overlay = overlays[index];
    if (overlay.choice == null ||
        !setOverlayBackgroundFile(overlay.layoutPath, background)) {
      return;
    }
    overlay.background = background;
    _layouts.remove(overlay.layoutPath);
    notifyListeners();
    unawaited(_composeNewest());
  }

  bool _composingNewest = false;
  bool _newestWanted = false;

  Future<void> _composeNewest() async {
    _newestWanted = true;
    if (_composingNewest) {
      return;
    }
    _composingNewest = true;
    try {
      while (_newestWanted && !_disposed) {
        _newestWanted = false;
        await _compose();
      }
    } finally {
      _composingNewest = false;
    }
  }

  /// Shows [background] (0 to 1) of the picture of the overlay at [index]
  /// behind its readings (spec §10.260). Only an overlay of a template
  /// page has it: its working copy is the app's own to change.
  Future<void> setOverlayBackground(int index, double background) async {
    if (index < 0 || index >= overlays.length) {
      return;
    }
    final overlay = overlays[index];
    if (overlay.choice == null ||
        !setOverlayBackgroundFile(overlay.layoutPath, background)) {
      return;
    }
    overlay.background = background;
    _layouts.remove(overlay.layoutPath);
    _persistOverlays();
    // Where the same page starts next, here and in the Overlay Generator.
    rememberBackground(config, overlay.choice, background);
    notifyListeners();
    await _compose();
  }

  /// Without [remember] the source is for this session only (a working
  /// folder of what was picked in Photos, gone at the next start), and the
  /// source remembered before is forgotten: the next start opens with
  /// nothing chosen, not with an older pick (owner on the Mac, 2026-12-19;
  /// spec §10.240).
  Future<void> setSource(String value, {bool remember = true}) async {
    if (value == _source && _sourceFiles.isEmpty) {
      return;
    }
    _source = value;
    _sourceFiles = const [];
    _ownChoices.clear();
    _ownAdjusts.clear();
    _ownCuts.clear();
    _ownValues.clear();
    review.clear();
    reviewLarge.clear();
    _remember(sourceField, remember ? value : '');
    _remember(sourceFilesField, const <String>[]);
    notifyListeners();
    await refreshPreview();
  }

  /// Files picked one by one as the source: one is [setSource]'s file.
  Future<void> setSourceFiles(List<String> files) async {
    if (files.length < 2) {
      if (files.isNotEmpty) {
        await setSource(files.single);
      }
      return;
    }
    _source = '';
    _sourceFiles = [...files];
    _ownChoices.removeWhere((path, _) => !_sourceFiles.contains(path));
    _ownAdjusts.removeWhere((path, _) => !_sourceFiles.contains(path));
    _ownCuts.removeWhere((path, _) => !_sourceFiles.contains(path));
    _ownValues.clear();
    review.clear();
    reviewLarge.clear();
    _remember(sourceField, '');
    _remember(sourceFilesField, _sourceFiles);
    notifyListeners();
    await refreshPreview();
  }

  // The files a run would take, as far as they are there.
  List<String>? _sourceList() => _sourceSettled()?.files;

  // [_sourceList] with what was left out of each RAW + JPEG pair.
  ({List<String> files, List<(String, String)> left})? _sourceSettled() {
    if (_sourceFiles.isNotEmpty) {
      return settledPairs([
        for (final file in _sourceFiles)
          if (File(file).existsSync()) file,
      ]);
    }
    final value = _source.trim();
    if (value.isEmpty) {
      return null;
    }
    if (FileSystemEntity.isDirectorySync(value)) {
      try {
        // As the run takes them: one file of a RAW + JPEG pair.
        return settledPairs(batchFiles(value));
      } on FileSystemException {
        return null;
      }
    }
    return File(value).existsSync() ? (files: [value], left: const []) : null;
  }

  /// Without [remember] the output is for this session only (a working
  /// folder on the way into Photos).
  void setOutput(String value, {bool remember = true}) {
    if (value != _output) {
      _output = value;
      if (remember) {
        _remember(outputField, value);
      }
      notifyListeners();
      unawaited(_refreshSpace());
    }
  }

  // -- the room the results take (spec §10.96) -------------------------------

  List<SourceSize> _sizes = const [];
  int? _free;
  int _spaceTicket = 0;

  // The source files' sizes and the room on the output's disk, read
  // again when the source or the output changes and when a run ends.
  Future<void> _refreshSpace() async {
    final free = freeSpace;
    if (free == null) {
      return;
    }
    final ticket = ++_spaceTicket;
    final sizes = <SourceSize>[];
    for (final file in _sourceList() ?? const <String>[]) {
      try {
        sizes.add((
          bytes: File(file).lengthSync(),
          video: _videoSuffixes.contains(p.extension(file).toLowerCase()),
        ));
      } on FileSystemException {
        // Gone meanwhile: the run says so.
      }
    }
    int? room;
    var dir = _output.trim();
    if (dir.isNotEmpty) {
      // The output need not be there yet: the nearest folder that is.
      while (!FileSystemEntity.isDirectorySync(dir) && p.dirname(dir) != dir) {
        dir = p.dirname(dir);
      }
      try {
        room = await free(dir);
      } on Object {
        room = null;
      }
    }
    if (ticket != _spaceTicket || _disposed) {
      return;
    }
    _sizes = sizes;
    _free = room;
    notifyListeners();
  }

  /// The bytes the run's results take, about, with the settings as they
  /// are; `null` with no source, no output, or where the free space is
  /// not asked for.
  int? get spaceNeeded {
    if (freeSpace == null || _sizes.isEmpty || _output.trim().isEmpty) {
      return null;
    }
    final compare = _color ? compareChoice : null;
    return estimatedOutputBytes(
      _sizes,
      rewritten: _color || overlays.isNotEmpty || _watermarkLayers().isNotEmpty,
      compare: compare != null,
      wipe: compare != null && compare.wipe,
      partFraction: _part != null && videoSeconds > 0
          ? partList.fold(0.0, (sum, p) => sum + p.end - p.start) / videoSeconds
          : null,
    );
  }

  /// "About 14.2 GB needed, 114.0 GB free" under the output, or that
  /// there is only so much; empty when [spaceNeeded] is.
  String get spaceText => switch (spaceNeeded) {
    null => '',
    final needed => spaceLine(needed, _free),
  };

  /// Whether the results will not fit, as far as can be told.
  bool get spaceShort => switch (spaceNeeded) {
    null => false,
    final needed => spaceIsShort(needed, _free),
  };

  /// The folder whose logs are read (a phone's page: the logs kept in
  /// the app). Nothing of it is kept: since §10.65 no page has a logs
  /// folder of the user's own.
  Future<void> setLogs(String value) async {
    if (value == _logs) {
      return;
    }
    _logs = value;
    notifyListeners();
    await loadDives();
  }

  set colorChecked(bool value) {
    if (value != _color) {
      _color = value;
      _remember(colorSwitchField, value);
      notifyListeners();
      unawaited(_compose());
    }
  }

  set hwAccel(bool value) {
    if (value != _hwAccel) {
      _hwAccel = value;
      _remember(hwAccelSwitchField, value);
      notifyListeners();
    }
  }

  set skipExisting(bool value) {
    if (value != _skipExisting) {
      _skipExisting = value;
      _remember(noOverwriteField, value);
      notifyListeners();
    }
  }

  set colorProfile(String value) {
    if (value != _profile) {
      _profile = value;
      _remember(colorProfileField, value);
      notifyListeners();
      unawaited(_compose());
    }
  }

  set filenameFormat(String value) {
    if (value != _filenameFormat) {
      _filenameFormat = value;
      _remember(filenameFormatField, value);
      notifyListeners();
    }
  }

  // The dialogs' folders: the source's starts in Pictures.
  String dialogDir(String field) => config.dialogDirFor(
    field,
    home: home,
    start: field == colorSourceDirField
        ? StartFolder.pictures
        : StartFolder.home,
  );

  void rememberDialogDir(String field, String folder) {
    try {
      config.rememberDialogDir(field, folder);
    } on FileSystemException {
      // Only not kept.
    }
  }

  /// How many files a run would take; `null` while that is not known.
  int? get runFileCount => _sourceList()?.length;

  /// "3 videos, 12 photos found" for the source, as a run would take it.
  String get sourceCountText {
    final settled = _sourceSettled();
    final files = settled?.files;
    if (settled == null || files == null) {
      return '';
    }
    if (files.isEmpty) {
      return 'No media files found';
    }
    final videos = files
        .where((f) => _videoSuffixes.contains(p.extension(f).toLowerCase()))
        .length;
    final photos = files.length - videos;
    // How many are a camera's RAW files: the system's picker of Photos
    // does not mark them (owner, 2026-12-16; spec §10.202).
    final raws = files.where(isRawPath).length;
    final plural = photos != 1 ? 's' : '';
    final parts = [
      if (videos > 0) '$videos video${videos != 1 ? 's' : ''}',
      if (photos > 0)
        raws == 0
            ? '$photos photo$plural'
            : raws == photos
            ? '$photos RAW photo$plural'
            : '$photos photo$plural ($raws RAW)',
    ];
    return '${parts.join(', ')} found${pairsTakenText(settled.left)}';
  }

  // -- dives and the preview ------------------------------------------------

  DiveLibrary _dives = DiveLibrary.none();
  ui.Image? _frame;
  ui.Image? _preview;
  double _viewW = previewWorkingWidth.toDouble();
  double _viewH = previewWorkingWidth * 9 / 16;
  String? _videoPath;
  double _fps = 30;
  DateTime? _creationDate;
  Dive? _dive;
  Waypoint? _waypoint;
  bool _scrubEnabled = false;
  int _scrubMax = 0;
  int _scrubValue = 0;
  String _scrubTimeText = '--';
  int _previewTicket = 0;
  int _composeTicket = 0;
  int _divesTicket = 0;
  int _matchTicket = 0;
  bool _divesLoading = false;
  int? _scrubWanted;
  bool _scrubQuick = false;
  bool _scrubbing = false;

  bool _stopRequested = false;
  bool _disposed = false;

  /// The preview with its overlays, `null` while there is none.
  ui.Image? get previewImage => _preview;

  /// The preview's frame as the file has it: no correction, no overlays.
  ui.Image? get originalImage => _frame;

  /// Whether the preview shows the original for now (a press held on it).
  bool get showOriginal => _showOriginal;
  bool _showOriginal = false;
  set showOriginal(bool value) {
    if (value != _showOriginal) {
      _showOriginal = value;
      notifyListeners();
    }
  }

  /// The preview frame's size (the overlays' coordinates).
  double get viewWidth => _viewW;
  double get viewHeight => _viewH;
  bool get scrubEnabled => _scrubEnabled;
  int get scrubMaximum => _scrubMax;
  int get scrubValue => _scrubValue;
  String get scrubTimeText => _scrubTimeText;

  /// The matched dive's start, for the preview's caption.
  Dive? get matchedDive => _dive;
  Waypoint? get matchedWaypoint => _waypoint;

  /// The time the first source file is matched to the logs at (its own
  /// with the clock offset added); `null` without a file.
  DateTime? get matchTime =>
      _creationDate == null || _firstSourceFile() == null ? null : _matchTime();

  /// Whether the logs' dives are being read: the page is shown meanwhile
  /// (a phone's kept logs take seconds, spec §10.89).
  bool get divesLoading => _divesLoading;

  /// What the preview's caption says while the logs are read: with how
  /// many of how many when new logs are read for the first time.
  String get divesLoadingText => logReadingCaption(_readDone, _readTotal);
  int _readDone = 0;
  int _readTotal = 0;

  /// Reads the logs folder's dives and matches the preview again.
  Future<void> loadDives() async {
    final ticket = ++_divesTicket;
    if (!_divesLoading) {
      _divesLoading = true;
      notifyListeners();
    }
    try {
      await _loadDives(ticket);
    } finally {
      if (ticket == _divesTicket) {
        _divesLoading = false;
        if (!_disposed) {
          notifyListeners();
        }
      }
    }
  }

  Future<void> _loadDives(int ticket) async {
    final folder = _logs.trim();
    // Every dive's times, without its samples: the log of the dive that
    // is matched is the only one read in full (spec §10.132).
    var dives = DiveLibrary.none();
    _readDone = 0;
    _readTotal = 0;
    try {
      dives = (await loadDiveLibrary(
        config.tankConfig().tanks,
        kept: keptLogsDir,
        folder: FileSystemEntity.isDirectorySync(folder) ? folder : null,
        onProgress: (done, total) {
          if (_disposed || ticket != _divesTicket) {
            return;
          }
          _readDone = done;
          _readTotal = total;
          notifyListeners();
        },
      )).dives;
    } on Object {
      // The run says which logs could not be read.
    }
    if (_disposed || ticket != _divesTicket) {
      return;
    }
    _dives = dives;
    unawaited(_readSourceDates());
    await _match();
    await _compose();
  }

  String? _firstSourceFile() => _sourceList()?.firstOrNull;

  // -- the dives of all the source files -------------------------------------

  // Each source file's own date. They are read only when there is a log
  // to match them to (one exiftool call a file on the desktop).
  late final _sourceDates = SourceDates(
    reader: () async => (await engine()).metadata,
    // The Review page's pictures first (owner, 2026-12-23).
    after: () => review.idle(),
    onRead: () {
      _matches = null;
      if (!_disposed) {
        notifyListeners();
      }
    },
  );
  DiveMatches? _matches;

  /// The dives the source files are matched to, as a run would match
  /// them (each file's own time with the clock offset); `null` while the
  /// files' dates are being read, and with no file or no log at all.
  DiveMatches? get diveMatches {
    final dates = _sourceDates.dates;
    if (dates == null || _dives.isEmpty) {
      return null;
    }
    final shift = Duration(microseconds: (_mediaShiftSeconds * 1e6).round());
    return _matches ??= matchDives(_dives.index, {
      for (final MapEntry(key: file, value: date) in dates.entries)
        file: date?.add(shift),
    });
  }

  /// Whether the files' dates are being read for [diveMatches].
  bool get diveMatchesPending =>
      _divesLoading || _sourceDates.reading && _dives.isNotEmpty;

  // Whether the files' dates are read though no log is kept.
  bool _datesWithoutLogs = false;

  /// A Garmin key is kept: the files' dates are read also when no log
  /// is kept, so that their dives can be looked for at Garmin
  /// ([garminMatches]; owner, 2026-12-03: with every log removed the
  /// page offered nothing).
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
    if (_dives.isNotEmpty || !_datesWithoutLogs) {
      return diveMatches;
    }
    final dates = _sourceDates.dates;
    if (dates == null) {
      return null;
    }
    final shift = Duration(microseconds: (_mediaShiftSeconds * 1e6).round());
    return matchDives(_dives.index, {
      for (final MapEntry(key: file, value: date) in dates.entries)
        file: date?.add(shift),
    });
  }

  Future<void> _readSourceDates() async {
    _matches = null;
    if (_dives.isEmpty && !_datesWithoutLogs) {
      return;
    }
    await _sourceDates.load(_sourceList() ?? const []);
  }

  void _setScrub(bool enabled, int maximum, int value, String text) {
    _scrubEnabled = enabled;
    _scrubMax = maximum;
    _scrubValue = value;
    _scrubTimeText = text;
  }

  /// The first source file's frame (a video's tenth, or the photo) at the
  /// working width, its date, and the dive matched to it.
  Future<void> refreshPreview() async {
    // Another source: a preview that plays stops.
    _stopPlaying();
    final ticket = ++_previewTicket;
    unawaited(_readSourceDates());
    unawaited(_refreshSpace());
    _videoPath = null;
    final files = _sourceList();
    _sourceCount = files?.length ?? 0;
    final first = files?.firstOrNull;
    // Several files, photos or videos: the preview steps from file to file
    // with the arrows (owner, 2026-12-18 for videos; 2026-12-19 for photos
    // too, in place of their slider: "arrows on the side looks better";
    // spec §10.229). The file shown stays while it is among them.
    final stepped = _files.isEmpty ? null : _files[_fileAt];
    _files = files != null && files.length > 1 ? files : const [];
    _fileAt = math.max(0, stepped == null ? 0 : _files.indexOf(stepped));
    final file = _files.isNotEmpty ? _files[_fileAt] : first;
    if (file != null && !_previewLoading) {
      _previewLoading = true;
      notifyListeners();
    }
    try {
      await _readPreview(ticket, file);
    } finally {
      if (ticket == _previewTicket && _previewLoading) {
        _previewLoading = false;
        if (!_disposed) {
          notifyListeners();
        }
      }
    }
  }

  /// Whether the file to show is still being read (the page shows the
  /// app's icon moving meanwhile; owner, 2026-11-19).
  bool get previewLoading => _previewLoading;
  bool _previewLoading = false;

  // How many files the run takes, as of the last [refreshPreview].
  int _sourceCount = 0;

  // The files the preview steps through when the source is several with a
  // video first (spec §10.229), and the one shown.
  List<String> _files = const [];
  int _fileAt = 0;

  /// Whether the preview steps from file to file: several files with a
  /// video first (several photos have the slider instead).
  bool get stepsFiles => _files.length > 1;

  /// The file shown among them: "GX010123.MP4 · 2 of 5".
  String get fileStepText => stepsFiles
      ? '${p.basename(_files[_fileAt])} · ${_fileAt + 1} of ${_files.length}'
      : '';
  bool get canStepFileBack => stepsFiles && _fileAt > 0 && !isRunning;
  bool get canStepFileOn =>
      stepsFiles && _fileAt < _files.length - 1 && !isRunning;

  /// The file [by] places on shown in the preview, its first frame, with
  /// its own date and dive (the dives are not read again).
  Future<void> stepFile(int by) async {
    if (!stepsFiles || isRunning) {
      return;
    }
    final at = (_fileAt + by).clamp(0, _files.length - 1);
    if (at == _fileAt) {
      return;
    }
    _stopPlaying();
    _fileAt = at;
    final ticket = ++_previewTicket;
    _previewLoading = true;
    notifyListeners();
    try {
      await _readPreview(ticket, _files[at], dives: false);
    } finally {
      if (ticket == _previewTicket && _previewLoading) {
        _previewLoading = false;
        if (!_disposed) {
          notifyListeners();
        }
      }
    }
  }

  Future<void> _readPreview(
    int ticket,
    String? file, {
    bool dives = true,
  }) async {
    if (file == null) {
      _grabbed = null;
      _setFrame(null);
      _dive = null;
      _waypoint = null;
      // No video, no part of one (the page read the part's frames from an
      // empty slider: "Invalid argument(s): 0", the iPhone's log of
      // 2026-11-19).
      _part = null;
      _others.clear();
      _markedAt = null;
      _partEndMoved = null;
      _timelineZoom = 1;
      _videoPath = null;
      _setScrub(false, 0, 0, '--');
      notifyListeners();
      return;
    }
    ColorPageEngine tools;
    try {
      tools = await engine();
    } on Exception catch (e) {
      if (ticket != _previewTicket || _disposed) {
        return;
      }
      _status = _reason(e);
      _setFrame(null);
      _setScrub(false, 0, 0, '--');
      notifyListeners();
      return;
    }
    // A photo is read while its date is: on Windows exiftool alone takes
    // a second or more to start, and a RAW file then waited for it before
    // it was developed (owner, 2026-12-21; spec §10.246).
    final raw = isRawPath(file);
    final watch = Stopwatch()..start();
    int? opened;
    final photo = _videoSuffixes.contains(p.extension(file).toLowerCase())
        ? null
        : _photo(file).then((image) {
            opened = watch.elapsedMilliseconds;
            return image;
          });
    DateTime created;
    try {
      created = localCreationDate(
        await tools.metadata(file),
        fileModified: fileModified(file),
      );
    } on FormatException {
      created = _now();
    } on Object {
      unawaited(photo?.then((image) => image?.dispose()));
      rethrow;
    }
    final dated = watch.elapsedMilliseconds;
    if (ticket != _previewTicket || _disposed) {
      unawaited(photo?.then((image) => image?.dispose()));
      return;
    }
    // Worked out here, set only if this is still the file to show.
    ui.Image? frame;
    RgbImage? grabbed;
    var fps = 30.0;
    var viewW = previewWorkingWidth.toDouble();
    var viewH = previewWorkingWidth * 9 / 16;
    String? video;
    (bool, int, int, String) scrub = (false, 0, 0, '--');
    if (_previewVideoSuffixes.contains(p.extension(file).toLowerCase())) {
      try {
        final facts = await tools.videoFacts(file);
        final (w, h) = await tools.dimensions(file);
        fps = facts.fps > 0 ? facts.fps : 30;
        final total = math.max(1, facts.frames);
        final index = math.min(10, total - 1);
        viewH = (previewWorkingWidth * h / w).truncateToDouble();
        final rgb = await tools.frameAt(
          file,
          index / fps,
          previewWorkingWidth,
          viewH.toInt(),
        );
        if (rgb != null) {
          grabbed = rgb;
          // Where the window is at this frame, when it follows a subject
          // set for this video before.
          final shaped = _shaped(rgb, seconds: index / fps, path: file);
          viewW = shaped.width.toDouble();
          viewH = shaped.height.toDouble();
          frame = await _imageOf(shaped);
          video = file;
          scrub = (
            true,
            math.max(1, total - 1),
            index,
            clockText(index ~/ fps),
          );
        }
      } on Exception {
        frame = null;
      }
    } else if (photo != null) {
      frame = await photo;
      if (frame != null) {
        // Kept as pixels too, for the window cut out of it.
        grabbed = await _rgbOf(frame);
        final shaped = grabbed == null ? null : _shaped(grabbed);
        if (shaped != null && !identical(shaped, grabbed)) {
          frame.dispose();
          frame = await _imageOf(shaped);
        }
        viewW = frame.width.toDouble();
        viewH = frame.height.toDouble();
        scrub = (false, 0, 0, 'Photo');
      }
    }
    if (ticket != _previewTicket || _disposed) {
      frame?.dispose();
      return;
    }
    _creationDate = created;
    if (video != _videoPath || _sourceCount != 1) {
      // Another video: its own part. And none in a run of several files
      // (owner, 2026-11-19).
      _part = null;
      _others.clear();
      _markedAt = null;
      _partEndMoved = null;
      _timelineZoom = 1;
    }
    if (video == null && _shape == ShareShape.portraitBars) {
      // No bars around a photo.
      _shape = ShareShape.asShot;
    }
    _videoPath = video;
    _shownPath = frame == null ? null : file;
    _grabbed = grabbed;
    _grabbedAt = scrub.$3 / fps;
    _fps = fps;
    if (frame != null) {
      _viewW = viewW;
      _viewH = viewH;
    }
    _setScrub(scrub.$1, scrub.$2, scrub.$3, scrub.$4);
    _setFrame(frame);
    if (dives) {
      await loadDives();
    } else {
      await _match();
      await _compose();
    }
    if (raw && ticket == _previewTicket) {
      // Where the time goes, for a report.
      AppLog.note(
        'Color',
        'The preview of a RAW photo: its date after $dated ms, the picture '
            'read after $opened ms, shown with its dive after '
            '${watch.elapsedMilliseconds} ms',
      );
    }
  }

  Future<ui.Image?> _photo(String path) async {
    try {
      final codec = await ui.instantiateImageCodec(
        // A RAW file developed, or the camera's JPEG in it (spec §10.172);
        // smaller where that is quicker (§10.221).
        await photoBytes(path, preview: true),
        targetWidth: previewWorkingWidth,
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      return image;
    } on Object {
      return null;
    }
  }

  static Future<RgbImage?> _rgbOf(ui.Image image) async {
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) {
      return null;
    }
    final rgba = data.buffer.asUint8List();
    final rgb = Uint8List(image.width * image.height * 3);
    for (var i = 0, o = 0; o < rgb.length; i += 4, o += 3) {
      rgb[o] = rgba[i];
      rgb[o + 1] = rgba[i + 1];
      rgb[o + 2] = rgba[i + 2];
    }
    return RgbImage(image.width, image.height, rgb);
  }

  static Future<ui.Image> _imageOf(RgbImage rgb) {
    final rgba = Uint8List(rgb.width * rgb.height * 4);
    for (var i = 0, o = 0; i < rgb.rgb.length; i += 3, o += 4) {
      rgba[o] = rgb.rgb[i];
      rgba[o + 1] = rgb.rgb[i + 1];
      rgba[o + 2] = rgb.rgb[i + 2];
      rgba[o + 3] = 255;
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

  void _setFrame(ui.Image? frame) {
    // The page may be showing the old frame itself (a press held on the
    // preview): it is told before the frame goes.
    if (_showOriginal) {
      _showOriginal = false;
      notifyListeners();
    }
    _frame?.dispose();
    _frame = frame;
    if (frame == null) {
      _preview?.dispose();
      _preview = null;
    }
  }

  /// The scrub slider moved to frame [index] of the previewed video: the
  /// slider follows at once; frames are read one at a time, the latest
  /// asked for next.
  ///
  /// [dragged]: the mark is being dragged. Where the engine has a quick
  /// frame (the key frame nearest by, [ColorEngine.frameAt]) it is shown
  /// first, and the frame itself when no newer place has been asked for
  /// meanwhile: the picture keeps up with the finger, and what stands
  /// when it rests is the frame the run starts from (spec §10.184).
  Future<void> scrubTo(int index, {bool dragged = false}) async {
    // The slider moved: a preview that plays stops.
    _stopPlaying();
    if (_videoPath == null) {
      return;
    }
    _scrubValue = index;
    _scrubTimeText = clockText(index ~/ _fps);
    notifyListeners();
    _scrubWanted = index;
    _scrubQuick = dragged;
    if (_scrubbing) {
      return;
    }
    _scrubbing = true;
    try {
      while (_scrubWanted != null && !_disposed) {
        final want = _scrubWanted!;
        _scrubWanted = null;
        final path = _videoPath;
        if (path == null) {
          break;
        }
        final ticket = _previewTicket;
        final tools = await engine();
        final quick =
            _scrubQuick &&
            tools is QuickFrames &&
            (tools as QuickFrames).quickFrames;
        RgbImage? rgb;
        try {
          final size = _grabbed;
          final width = size?.width ?? _viewW.toInt();
          final height = size?.height ?? _viewH.toInt();
          rgb = quick
              ? await (tools as QuickFrames).quickFrameAt(
                  path,
                  want / _fps,
                  width,
                  height,
                )
              : await tools.frameAt(path, want / _fps, width, height);
        } on Exception {
          rgb = null;
        }
        if (quick && _scrubWanted == null) {
          // Nothing newer was asked for: the frame itself next.
          _scrubWanted = want;
          _scrubQuick = false;
        }
        if (rgb == null || ticket != _previewTicket || _disposed) {
          continue;
        }
        if (quick) {
          // Shown and no more: the frame the page works from (the
          // subject, the window, the picture's size) stays the last one
          // read exactly.
          final image = await _imageOf(_shaped(rgb, seconds: want / _fps));
          if (ticket != _previewTicket || _disposed) {
            image.dispose();
            continue;
          }
          _setFrame(image);
          await _compose();
          continue;
        }
        final shaped = _shaped(rgb, seconds: want / _fps);
        final image = await _imageOf(shaped);
        if (ticket != _previewTicket || _disposed) {
          image.dispose();
          continue;
        }
        _grabbed = rgb;
        _grabbedAt = want / _fps;
        _viewW = shaped.width.toDouble();
        _viewH = shaped.height.toDouble();
        _setFrame(image);
        _syncWaypoint(want / _fps);
        await _compose();
      }
    } finally {
      _scrubbing = false;
    }
  }

  // -- playing the preview (spec §10.125) -----------------------------------

  /// Whether what the preview shows is a video's frame.
  bool get showsVideo => _videoPath != null;

  /// Where the shown video stands, in seconds.
  double get scrubSeconds => _elapsed;

  /// The video shown at [seconds], within the part the run keeps.
  Future<void> scrubToSeconds(double seconds, {bool dragged = false}) {
    if (_markFree) {
      // On the Video page the mark goes anywhere; the part it comes to
      // stand in is the one chosen.
      _chooseAt(seconds);
    }
    return scrubTo(
      (seconds * _fps).round().clamp(
        scrubFrom,
        math.max(scrubFrom, scrubUntil),
      ),
      dragged: dragged,
    );
  }

  /// Whether the preview can be played: a video is shown and no run goes.
  bool get canPlay => _videoPath != null && _scrubEnabled && !_running;

  /// Whether the preview is playing.
  bool get playing => _playing;
  bool _playing = false;
  int _playTicket = 0;

  void _stopPlaying() {
    if (_playing) {
      _playTicket++;
      _playing = false;
    }
  }

  /// The speed the preview is played at: 1 is the video's own, 0.5 half
  /// of it, 2 twice (spec §10.189). A change while it plays goes on from
  /// the frame shown.
  double get playSpeed => _playSpeed;
  double _playSpeed = 1;
  set playSpeed(double value) {
    if (value == _playSpeed || value <= 0) {
      return;
    }
    _playSpeed = value;
    notifyListeners();
  }

  /// Whether the Video page shows the video without the colour
  /// correction, the still frame and while it plays (spec §10.189). It
  /// stays until it is switched back, unlike [showOriginal].
  bool get playOriginal => _playOriginal;
  bool _playOriginal = false;
  set playOriginal(bool value) {
    if (value != _playOriginal) {
      _playOriginal = value;
      notifyListeners();
    }
  }

  /// Whether a video's preview shows the overlays, the still frame and
  /// while it plays (spec §10.190, §10.221); the run writes them either
  /// way.
  bool get playOverlays => _playOverlays;
  bool _playOverlays = true;
  set playOverlays(bool value) {
    if (value != _playOverlays) {
      _playOverlays = value;
      notifyListeners();
      if (!_playing) {
        unawaited(_compose());
      }
    }
  }

  /// Whether there is an overlay or a watermark to draw while playing.
  bool get hasPlayLayers => _videoPath != null && _layers().isNotEmpty;

  /// Plays from where the slider stands, or stops there.
  Future<void> togglePlay() async {
    if (_playing) {
      await pausePlay();
    } else {
      await play();
    }
  }

  /// Stops at the frame shown: the still frame comes back, with the
  /// overlays.
  Future<void> pausePlay() async {
    if (!_playing) {
      return;
    }
    await scrubTo(_scrubValue);
  }

  /// Plays the video in the preview from where the slider stands (from
  /// the part's start when it stands at its end), to the end of the part
  /// the run writes: the picture as the window cuts it, with the colour
  /// correction as it is set, the slider and the time going along, and
  /// the overlays with the dive's values of each frame's time (spec
  /// §10.190). Without sound. With the mark free (the
  /// Video page) it plays on from the mark to the video's end, through
  /// what is kept and what is not. Whether it played to its end (not
  /// stopped on the way).
  Future<bool> play() async {
    final path = _videoPath;
    if (path == null || _playing || !canPlay) {
      return false;
    }
    final ticket = ++_playTicket;
    _playing = true;
    notifyListeners();
    final free = _markFree && !_playingWritten;
    final until = free ? videoSeconds : part.end;
    var from = _elapsed;
    if (free) {
      if (from >= until - 2 / _fps) {
        from = 0;
      }
    } else if (from >= until - 2 / _fps || from < part.start) {
      from = part.start;
    }
    var stopped = false;
    var last = _scrubValue;
    // The overlays as one picture, drawn anew only when the dive's
    // sample changes (about once a second), and laid over each frame.
    ui.Image? layer;
    Object? layerOf;
    try {
      final tools = await engine();
      final layers = _layers();
      Future<ui.Image> overlaid(ui.Image base, double at) async {
        final sample = _sampleAt(at);
        final key = (sample?.timestamp, base.width, base.height);
        if (layer == null || layerOf != key) {
          final fresh = await overlayPicture(
            base.width,
            base.height,
            (clear) => tools.overlaid(
              clear,
              layers,
              // Made-up values while no dive is matched, as on the
              // still frame.
              _dive != null
                  ? (sample == null ? null : _dive!.shown(sample))
                  : Waypoint(
                      timestamp: _now(),
                      timeSinceStart: 0,
                      depth: 10.5,
                      temp: 22.0,
                    ),
              _dive?.waypoints,
            ),
          );
          layer?.dispose();
          layer = fresh;
          layerOf = key;
        }
        return laidOver(base, layer!);
      }

      // The whole picture at the stage's play width; the window is cut
      // out of each frame as out of the still one.
      final source = _grabbed;
      final sourceW = source?.width ?? _viewW.toInt();
      final sourceH = source?.height ?? _viewH.toInt();
      final w = math.max(2, math.min(playWidth, sourceW) ~/ 2 * 2);
      final h = math.max(2, (w * sourceH / sourceW / 2).round() * 2);
      // As many frames a second on the page at every speed, where the
      // video has them: twice the speed reads every other frame.
      final shown = _fps > 30 ? _fps / 2 : math.max(1.0, _fps);
      final player = tools is FramePlayer && (tools as FramePlayer).plays
          ? tools as FramePlayer
          : null;
      // The frames from a time at a speed; a change of the speed while it
      // plays goes on from the frame shown (spec §10.189, §10.221).
      Stream<(double, RgbImage)> opened(double start, double speed) {
        final rate = (shown / speed).clamp(1.0, math.max(1.0, _fps)).toDouble();
        Stream<(double, RgbImage)> grabbed() => grabbedFrames(
          (seconds, width, height) =>
              tools.frameAt(path, seconds, width, height),
          from: start,
          until: until,
          fps: rate,
          width: w,
          height: h,
          live: () => ticket == _playTicket && !_disposed,
          speed: speed,
        );
        return player != null
            ? playedOrGrabbed(
                player.playFrames(path, start, rate, w, h),
                grabbed,
              )
            : grabbed();
      }

      final frames = switchingFrames(
        opened,
        from: from,
        speed: () => _playSpeed,
        overlap: player?.readsTwoAtOnce ?? false,
      );
      // Each frame shown at its time from the last change of the speed.
      final watch = Stopwatch()..start();
      var paceFrom = from;
      var paceSpeed = _playSpeed;
      var shownAt = from;
      SubjectLook? look;
      // The analyses held steady and faded, as the run's are (spec
      // §10.290).
      final steady = PlayedFilter();
      var lookAt = double.negativeInfinity;
      var looking = false;
      var first = true;
      await for (final (at, frame, speed) in frames) {
        if (ticket != _playTicket || _disposed) {
          stopped = true;
          break;
        }
        if (at > until) {
          break;
        }
        if (speed != paceSpeed) {
          paceFrom = shownAt;
          paceSpeed = speed;
          watch.reset();
        }
        final shaped = _shaped(frame, seconds: at);
        if (first) {
          final own = await _subjectLook(shaped);
          look = own;
          if (own != null) {
            steady.add(at, own.$2);
          }
          lookAt = at;
          first = false;
          paceFrom = at;
          watch.reset();
        } else if (at - lookAt >= subjectLookSeconds && !looking) {
          // A later frame is analysed beside the playing.
          looking = true;
          lookAt = at;
          unawaited(
            _subjectLook(shaped)
                .then((fresh) {
                  if (ticket == _playTicket) {
                    look = fresh;
                    if (fresh != null) {
                      // From the frame shown when it arrives.
                      steady.add(shownAt, fresh.$2);
                    }
                  }
                })
                .whenComplete(() => looking = false),
          );
        }
        final due =
            ((at - paceFrom) / paceSpeed * 1e6).round() -
            watch.elapsedMicroseconds;
        if (due > 0) {
          await Future<void>.delayed(Duration(microseconds: due));
        }
        if (ticket != _playTicket || _disposed) {
          stopped = true;
          break;
        }
        final now = look;
        var image = await _subjectImage(
          shaped,
          _playOriginal || now == null
              ? null
              : (now.$1, steady.at(at) ?? now.$2),
        );
        if (_playOverlays && layers.isNotEmpty) {
          try {
            final drawn = await overlaid(image, at);
            image.dispose();
            image = drawn;
          } on Object {
            // Shown without the overlays.
          }
        }
        if (ticket != _playTicket || _disposed) {
          image.dispose();
          stopped = true;
          break;
        }
        _preview?.dispose();
        _preview = image;
        shownAt = at;
        last = (at * _fps).round().clamp(0, _scrubMax);
        _scrubValue = last;
        _scrubTimeText = clockText(last ~/ _fps);
        notifyListeners();
      }
    } on Exception {
      // What could not be played stops where it was.
      stopped = true;
    } finally {
      layer?.dispose();
      if (ticket == _playTicket && !_disposed) {
        // The end: the still frame of where it stopped, overlays and all.
        if (free) {
          _chooseAt(last / _fps);
        }
        await scrubTo(last);
      } else if (!_disposed) {
        stopped = true;
        notifyListeners();
      }
    }
    return !stopped;
  }

  bool _playingWritten = false;

  /// Plays what the run writes of the video: its parts one after the
  /// other, from the first (spec §10.167); one part or the whole video
  /// as [play] does. Each part with its own window.
  Future<void> playWritten() async {
    if (_playing || !canPlay) {
      return;
    }
    final list = partList;
    if (list.length < 2) {
      if (_part != null) {
        _scrubValue = scrubFromOf(part);
      }
      _playingWritten = true;
      try {
        await play();
      } finally {
        _playingWritten = false;
      }
      return;
    }
    _playingWritten = true;
    try {
      for (var i = 0; i < list.length; i++) {
        _choose(i);
        _scrubValue = scrubFromOf(list[i]);
        if (!await play() || _disposed) {
          break;
        }
      }
    } finally {
      _playingWritten = false;
    }
  }

  double get _mediaShiftSeconds => _offsetHours * 3600.0 + _offsetSeconds;

  DateTime _matchTime() => _creationDate!.add(
    Duration(microseconds: (_mediaShiftSeconds * 1e6).round()),
  );

  double get _elapsed => _videoPath == null ? 0 : _scrubValue / _fps;

  // The dive of the previewed file's time, its log read in full (from
  // the app's cache when it was read before).
  Future<void> _match() async {
    _matches = null;
    if (_creationDate == null) {
      return;
    }
    final ticket = ++_matchTicket;
    final dive = await _dives.diveAt(_matchTime());
    // A later match (another file, another offset) has the newer answer.
    if (_disposed || ticket != _matchTicket) {
      return;
    }
    _dive = dive;
    if (_dive != null) {
      _syncWaypoint(_elapsed);
    } else {
      _waypoint = null;
    }
  }

  // The first sample at or after the frame's time on the computer's
  // clock, as the Python page takes it.
  void _syncWaypoint(double elapsed) {
    final sample = _sampleAt(elapsed);
    _waypoint = sample == null ? null : _dive!.shown(sample);
  }

  // The dive's sample for the video at [elapsed] seconds; none without a
  // dive or away from its samples (its values "--", spec §10.10).
  Waypoint? _sampleAt(double elapsed) {
    final dive = _dive;
    if (dive == null || _creationDate == null) {
      return null;
    }
    final target = _matchTime().add(
      Duration(microseconds: (elapsed * 1e6).round()),
    );
    return dive.getWaypointNear(target) == null
        ? null
        : dive.waypoints
                  .where((w) => !w.timestamp.isBefore(target))
                  .firstOrNull ??
              dive.waypoints.last;
  }

  // -- overlays ----------------------------------------------------------------

  final Map<String, _LoadedLayout?> _layouts = {};

  _LoadedLayout? _layout(String path) => _layouts.putIfAbsent(path, () {
    try {
      final layout = loadLayoutFile(
        path,
        (file) => File(file).readAsStringSync(),
        context: p.context,
      );
      final skin = layout['hud_skin'];
      final skinPath = skin is Map ? skin['path'] : null;
      Uint8List? bytes;
      if (skinPath is String && skinPath.isNotEmpty) {
        final full = p.isAbsolute(skinPath)
            ? skinPath
            : p.join(p.dirname(path), skinPath);
        if (File(full).existsSync()) {
          bytes = File(full).readAsBytesSync();
        }
      }
      return _LoadedLayout(
        layout,
        bytes,
        bytes == null ? null : imageSize(bytes),
      );
    } on Object {
      return null;
    }
  });

  /// The box of [overlay] on the preview frame.
  (int, int, int, int)? boxOf(PlacedOverlay overlay) {
    final loaded = _layout(overlay.layoutPath);
    if (loaded == null) {
      return null;
    }
    return overlayPixelBox(
      loaded.layout,
      overlay.x,
      overlay.y,
      overlay.scale,
      _viewW.toInt(),
      _viewH.toInt(),
      skinSize: loaded.skinSize,
    );
  }

  List<HudLayerSource> _layers() => [
    for (final o in overlays)
      if (_layout(o.layoutPath) case final loaded?)
        HudLayerSource(
          loaded.layout,
          skinBytes: loaded.skinBytes,
          placement: (x: o.x, y: o.y, scale: o.scale),
        ),
    ..._watermarkLayers(),
  ];

  // -- the watermark -----------------------------------------------------------

  /// The watermarks by name.
  List<String> get watermarkList => [
    for (final mark in watermarkStore?.list() ?? const <Watermark>[]) mark.name,
  ];

  // -- the part of the video to write (spec §10.71) ---------------------

  ClipPart? _part;

  // -- several parts of the video (spec §10.167) ------------------------

  /// Whether this system writes several parts of a video as one video.
  final bool partsJoined;

  /// Whether it joins them with a fade too (Android's engine cuts only).
  final bool partsFaded;

  /// Whether the videos' format is a setting here (a computer, spec
  /// §10.169); elsewhere they are HEVC.
  final bool videoFormatOffered;

  /// Whether Dehaze is among the Adjust sliders (spec §10.286): on a
  /// computer, where its time on a photo's own size was measured.
  final bool dehazeOffered;

  /// The Adjust sliders for the picture shown: Sharpness and Dehaze are
  /// a photo's (a video has its own sharpness, spec §10.273).
  List<ColorAdjustSlider> get colorAdjustSliders => [
    for (final slider in ColorAdjustSlider.values)
      if (switch (slider) {
        ColorAdjustSlider.sharpness => !videoSharpnessOffered,
        ColorAdjustSlider.dehaze => dehazeOffered && !videoSharpnessOffered,
        _ => true,
      })
        slider,
  ];

  /// The Adjust sliders of one photo on the Review page.
  List<ColorAdjustSlider> get photoAdjustSliders => [
    for (final slider in ColorAdjustSlider.values)
      if (slider != ColorAdjustSlider.dehaze || dehazeOffered) slider,
  ];

  // The parts beside the one chosen ([_part]), each with the following
  // done in it and where its window rests.
  final List<_PartWork> _others = [];

  PartJoin _join = PartJoin.cut;

  /// How the parts are joined in the video written.
  PartJoin get partJoin => partsFaded ? _join : PartJoin.cut;
  set partJoin(PartJoin join) {
    if (join != _join && !_running && partsFaded) {
      _join = join;
      notifyListeners();
    }
  }

  /// The parts the run writes, in the video's order; empty for the whole
  /// video.
  List<ClipPart> get partList => _part == null
      ? const []
      : ([for (final other in _others) other.clip, _part!]
          ..sort((a, b) => a.start.compareTo(b.start)));

  /// The number of the part chosen in [partList] (the one the page's
  /// part buttons, its window and "Follow a subject…" work on); `null`
  /// for the whole video.
  int? get partIndex => _part == null ? null : partList.indexOf(_part!);

  /// "3 parts, 1:42 of 6:10".
  String get partsText => partsSummary(_runParts, videoSeconds);

  /// Whether part [index] of [partList] has a subject followed in it.
  bool partFollowed(int index) {
    final clip = partList[index];
    if (clip == _part) {
      return _subjectWay?.moves ?? false;
    }
    final work = _others.firstWhere((other) => other.clip == clip);
    return work.of == _videoPath && work.track.moves;
  }

  /// The shown video's file name; `null` without a video.
  String? get videoName => _videoPath == null ? null : p.basename(_videoPath!);

  /// [count] small pictures of the shown video, spread evenly over its
  /// length (the middle of each stretch), [height] high, as the camera
  /// shot them: for the Video page's timeline. Fewer where a frame
  /// cannot be read; none without a video. The caller disposes of them.
  Future<List<ui.Image>> timelinePictures(int count, {int height = 54}) async {
    final path = _videoPath;
    final length = videoSeconds;
    if (path == null || count < 1 || length <= 0) {
      return const [];
    }
    final frame = _grabbed;
    final w = frame?.width ?? _viewW.toInt();
    final h = frame?.height ?? _viewH.toInt();
    final width = math.max(2, (height * w / math.max(1, h) / 2).round() * 2);
    final pictures = <ui.Image>[];
    try {
      final tools = await engine();
      for (var i = 0; i < count; i++) {
        if (_disposed || path != _videoPath) {
          break;
        }
        final rgb = await tools.frameAt(
          path,
          (i + 0.5) * length / count,
          width,
          height,
        );
        if (rgb != null) {
          pictures.add(await _imageOf(rgb));
        }
      }
    } on Exception {
      // The line is shown without the pictures that could not be read.
    }
    return pictures;
  }

  /// The matched dive's depth through the shown video: the seconds into
  /// the video and the depth in metres of each of the dive's samples
  /// that falls in it; empty without a video or a dive. For the Video
  /// page's timeline (where the dive was deep or shallow helps to find a
  /// place).
  List<({double seconds, double depth})> get videoDepths {
    final dive = _dive;
    final length = videoSeconds;
    if (dive == null || _creationDate == null || length <= 0) {
      return const [];
    }
    final start = _matchTime();
    return [
      for (final point in dive.waypoints)
        if (point.depth case final depth?)
          if (point.timestamp.difference(start).inMicroseconds / 1e6
              case final seconds when seconds >= 0 && seconds <= length)
            (seconds: seconds, depth: depth),
    ];
  }

  /// The video shown [frames] frames on (negative: back), within what the
  /// mark may reach.
  Future<void> stepFrames(int frames) => scrubTo(
    (_scrubValue + frames).clamp(scrubFrom, math.max(scrubFrom, scrubUntil)),
  );

  bool _markFree = false;

  /// Whether the mark goes through the whole video (the Video page) or
  /// stays within the part chosen (the Color page, spec §10.75).
  bool get markFree => _markFree;
  set markFree(bool free) {
    if (free == _markFree) {
      return;
    }
    _markFree = free;
    notifyListeners();
    if (!free && _videoPath != null && _scrubEnabled) {
      // Back on the Color page: inside the part.
      final at = _scrubValue.clamp(scrubFrom, scrubUntil);
      if (at != _scrubValue) {
        unawaited(scrubTo(at));
      }
    }
  }

  /// [markFree] changed by a computer's tab Edit coming or going, with the
  /// preview playing on when it played (owner, 2026-12-25; spec §10.226
  /// (c)): into Edit on to the video's end, out of it on to the end of
  /// the part the frame shown lies in, that part chosen. It stops only
  /// where that frame lies in no part the run writes, at the mark brought
  /// back into the part, and while "Play the result" plays.
  Future<void> switchMarkFree(bool free) async {
    if (free == _markFree) {
      return;
    }
    if (!_playing || _playingWritten) {
      await pausePlay();
      markFree = free;
      return;
    }
    // The playing of before ends without a still frame; the next goes on
    // from the frame it showed.
    _stopPlaying();
    if (!free) {
      _chooseAt(_elapsed);
    }
    final inside =
        free ||
        (_elapsed >= part.start && _elapsed < part.end - 2 / math.max(1, _fps));
    _markFree = free;
    notifyListeners();
    if (inside) {
      await play();
    } else {
      await scrubTo(_scrubValue.clamp(scrubFrom, scrubUntil));
    }
  }

  /// The frame a part starts at.
  int scrubFromOf(ClipPart part) =>
      (part.start * _fps).round().clamp(0, math.max(0, _scrubMax));

  // The following done in the part chosen and where its window rests,
  // to be kept as the work of [clip].
  _PartWork _workOf(ClipPart clip) => _PartWork(
    clip,
    box: _subjectBox,
    at: _subjectAt,
    of: _subjectOf,
    track: _movedTrack,
    smoothness: _subjectSmoothness,
    followed: _subjectFollowed,
    right: _subjectRight,
    frame: _subjectFrame,
    cropAt: _cropAt,
    cropAtY: _cropAtY,
  );

  // [work] is the part chosen from now on.
  void _takeWork(_PartWork work) {
    _part = work.clip;
    _subjectBox = work.box;
    _subjectAt = work.at;
    _subjectOf = work.of;
    _subjectTrack = work.track;
    _subjectShift = (0, 0);
    _subjectSmoothness = work.smoothness;
    _subjectFollowed = work.followed;
    _subjectRight = work.right;
    _subjectFrame = work.frame;
    _cropAt = work.cropAt;
    _cropAtY = work.cropAtY;
    _partEndMoved = null;
    _partMoves++;
  }

  // Part [index] of [partList] chosen: the one before it keeps its work.
  bool _choose(int index) {
    final list = partList;
    if (index < 0 || index >= list.length || list[index] == _part) {
      return false;
    }
    final next = _others.firstWhere((other) => other.clip == list[index]);
    _others
      ..remove(next)
      ..add(_workOf(_part!));
    _takeWork(next);
    notifyListeners();
    return true;
  }

  // The part [seconds] lies in is chosen, when it is another than the one
  // chosen.
  void _chooseAt(double seconds) {
    final kept = _part;
    if (kept == null ||
        _running ||
        (seconds >= kept.start && seconds <= kept.end)) {
      return;
    }
    final list = partList;
    for (final (i, clip) in list.indexed) {
      if (seconds >= clip.start && seconds <= clip.end) {
        _choose(i);
        return;
      }
    }
  }

  /// Part [index] of [partList] chosen, the video shown at its start.
  void choosePart(int index) {
    if (_running) {
      return;
    }
    _stopPlaying();
    if (_choose(index)) {
      unawaited(scrubTo(scrubFromOf(_part!)));
    }
  }

  List<VideoPart> get _videoParts => [
    for (final clip in partList) VideoPart(clip.start, clip.end),
  ];

  /// Whether the mark stands in a part (its ends included).
  bool get markInPart =>
      partList.any((clip) => _elapsed >= clip.start && _elapsed <= clip.end);

  /// Whether a part can be added at the mark: it stands outside every
  /// part with room for one, and the system joins parts (the first part
  /// of a whole video needs no joining).
  bool get canAddPartHere =>
      canTrim &&
      !_running &&
      (_part == null || partsJoined) &&
      newPartAt(_videoParts, _elapsed, videoSeconds) != null;

  /// Where a part was marked to start (or end) and waits for its other
  /// end: the first press of "Mark" (spec §10.186); `null` when none
  /// waits.
  double? get markedAt => _markedAt;
  double? _markedAt;

  /// The part the place marked and the mark would make now; `null`
  /// where they make none (too near each other, a part between them).
  ({double start, double end})? get markedPartHere {
    final marked = _markedAt;
    if (marked == null) {
      return null;
    }
    // The mark on the last frame is the video's end: the part takes
    // that frame too.
    double place(double at) =>
        at >= videoSeconds - 1.5 / _fps ? videoSeconds : at;
    return markedPart(
      _videoParts,
      place(marked),
      place(_elapsed),
      videoSeconds,
    )?.clip;
  }

  /// Whether "Mark" does something at the mark: outside every part, on
  /// a system that takes one more part, and where a place waits, a
  /// place that makes a part with it.
  bool get canMarkHere =>
      canTrim &&
      !_running &&
      (_part == null || partsJoined) &&
      !markInPart &&
      (_markedAt == null || markedPartHere != null);

  /// "Mark": the first press keeps the mark's place, the next one makes
  /// the part between that place and the mark, in either order, and
  /// chooses it (not followed, its window resting where the one before
  /// had it).
  void markHere() {
    if (!canMarkHere) {
      return;
    }
    final made = markedPartHere;
    if (made == null) {
      _markedAt = _elapsed;
      notifyListeners();
      return;
    }
    _addPart(made);
  }

  /// The place marked is forgotten.
  void cancelMark() {
    if (_markedAt != null) {
      _markedAt = null;
      notifyListeners();
    }
  }

  /// A part added at the mark and chosen: [newPartSeconds] long where
  /// there is room, not followed, its window resting where the one
  /// before had it.
  void addPartHere() {
    if (!canAddPartHere) {
      return;
    }
    _addPart(newPartAt(_videoParts, _elapsed, videoSeconds)!.clip);
  }

  void _addPart(({double start, double end}) added) {
    _stopPlaying();
    _markedAt = null;
    final before = _part;
    if (before != null) {
      _others.add(_workOf(before));
      _subjectBox = null;
      _subjectAt = null;
      _subjectTrack = CropTrack();
      _subjectShift = (0, 0);
      _subjectFollowed = const Followed();
      _subjectRight = const {};
      _subjectFrame = null;
      _subjectOf = null;
    }
    _part = added;
    _partEndMoved = true;
    _partMoves++;
    notifyListeners();
    unawaited(_reshape());
  }

  /// Whether the part chosen can be split at the mark: both halves are
  /// the shortest part long at least.
  bool get canSplitHere =>
      _part != null &&
      partsJoined &&
      canTrim &&
      !_running &&
      _elapsed - part.start >= minClipPart &&
      part.end - _elapsed >= minClipPart;

  /// The part chosen split in two at the mark; the half from the mark on
  /// is the one chosen, and both keep the following done in the part.
  void splitHere() {
    if (!canSplitHere) {
      return;
    }
    _stopPlaying();
    final whole = _part!;
    final at = _elapsed;
    _others.add(_workOf((start: whole.start, end: at)));
    _part = (start: at, end: whole.end);
    _partEndMoved = null;
    _partMoves++;
    notifyListeners();
  }

  /// Whether there is a part to remove.
  bool get canRemovePart => _part != null && canTrim && !_running;

  /// The part chosen removed. The one before it is chosen then (the
  /// first, when it was the first); the last part removed leaves the
  /// whole video.
  void removePart() {
    if (!canRemovePart) {
      return;
    }
    _stopPlaying();
    if (_others.isEmpty) {
      clearPart();
      return;
    }
    final gone = _part!;
    _others.sort((a, b) => a.clip.start.compareTo(b.clip.start));
    final next = _others.lastWhere(
      (other) => other.clip.end <= gone.start,
      orElse: () => _others.first,
    );
    _others.remove(next);
    _takeWork(next);
    notifyListeners();
    unawaited(_markFree ? _reshape() : scrubTo(scrubFromOf(next.clip)));
  }

  // How far the part chosen may reach: to its neighbours.
  ClipPart get _reach {
    var start = 0.0;
    var end = videoSeconds;
    final kept = _part;
    if (kept != null) {
      for (final other in _others) {
        if (other.clip.end <= kept.start && other.clip.end > start) {
          start = other.clip.end;
        }
        if (other.clip.start >= kept.end && other.clip.start < end) {
          end = other.clip.start;
        }
      }
    }
    return (start: start, end: end);
  }

  // The way of a part's window as the run is given it: the way followed
  // in it, or where its window rests.
  CropTrack _wayOf(_PartWork work) =>
      work.of == _videoPath && work.track.isNotEmpty
      ? work.track
      : CropTrack([CropKeyframe(work.clip.start, work.cropAt, work.cropAtY)]);

  // The parts as the run takes them; `null` for the whole video. One
  // part as in 0.2 (its way is the output size's); of several each has
  // its own.
  VideoParts? get _runParts {
    final kept = _part;
    if (kept == null) {
      return null;
    }
    if (_others.isEmpty) {
      return VideoParts.one(kept);
    }
    final works = [..._others, _workOf(kept)]
      ..sort((a, b) => a.clip.start.compareTo(b.clip.start));
    return VideoParts([
      for (final work in works)
        VideoPart(
          work.clip.start,
          work.clip.end,
          track: _wayOf(work),
          smoothness: work.smoothness,
        ),
    ], join: partJoin);
  }

  /// The shown video's length in seconds; 0 without a video.
  double get videoSeconds =>
      _videoPath == null || _fps <= 0 ? 0 : (_scrubMax + 1) / _fps;

  /// Whether a part of the shown video can be chosen: the run's one
  /// file, a video longer than the shortest part.
  bool get canTrim => _sourceCount == 1 && videoSeconds > minClipPart;

  /// The part of the shown video the run writes: all of it until
  /// [setPart] says otherwise.
  ClipPart get part => _part ?? (start: 0, end: videoSeconds);

  /// Whether the run writes only a part of the shown video.
  bool get trimmed => _part != null;

  /// The part from [start] to [end] seconds, at least [minClipPart] long
  /// (the end that moved gives way); the preview shows the frame at the
  /// end that moved.
  void setPart(double start, double end, {bool show = true}) {
    final length = videoSeconds;
    if (!canTrim) {
      return;
    }
    final before = part;
    // Between its neighbours (spec §10.167): no frame in two parts.
    final reach = _reach;
    var from = start.clamp(reach.start, reach.end);
    var to = end.clamp(reach.start, reach.end);
    final startMoved = (from - before.start).abs() > (to - before.end).abs();
    if (to - from < minClipPart) {
      if (startMoved) {
        from = (to - minClipPart).clamp(reach.start, reach.end);
        to = from + minClipPart;
      } else {
        to = (from + minClipPart).clamp(reach.start, reach.end);
        from = to - minClipPart;
      }
    }
    final next = _others.isEmpty && from <= 0 && to >= length
        ? null
        : (start: from, end: to);
    if (next == _part) {
      return;
    }
    _part = next;
    _partEndMoved = !startMoved;
    _partMoves++;
    notifyListeners();
    // The frame shown stays when it is inside the part and the part was
    // set from it; else the end that moved is shown.
    final at = _scrubValue.clamp(scrubFrom, scrubUntil);
    if (show || at != _scrubValue) {
      unawaited(
        scrubTo(
          show
              ? ((startMoved ? from : to) * _fps).round().clamp(0, _scrubMax)
              : at,
        ),
      );
    }
  }

  /// The first and the last frame the scrub slider goes between: the
  /// part's own, so that a short part of a long video has the whole
  /// slider (owner, 2026-11-18).
  /// A slider with no frames (no file, or none read) has neither.
  int get scrubFrom => _part == null || _scrubMax < 1 || _markFree
      ? 0
      : (_part!.start * _fps).round().clamp(0, _scrubMax - 1);
  int get scrubUntil => _part == null || _scrubMax < 1 || _markFree
      ? _scrubMax
      : (_part!.end * _fps).round().clamp(scrubFrom + 1, _scrubMax);

  /// The part starts, or ends, at the frame shown.
  void partStartHere() => setPart(_elapsed, part.end, show: false);
  void partEndHere() => setPart(part.start, _elapsed, show: false);

  /// How far the timeline is zoomed in, 1 showing the whole video: one
  /// zoom for every tab of the Color page and the Video page, kept from
  /// one to the other (owner, 2026-12-18: "isnt it better that all
  /// support zoom"; spec §10.227). A new video is shown whole.
  double get timelineZoom => _timelineZoom;
  double _timelineZoom = 1;
  set timelineZoom(double zoom) {
    // No closer than two seconds across the line.
    final most = videoSeconds <= 2
        ? 1.0
        : math.min(videoSeconds / 2, maxTimelineZoom);
    final next = zoom.clamp(1.0, most);
    if (next != _timelineZoom) {
      _timelineZoom = next;
      notifyListeners();
    }
  }

  static const maxTimelineZoom = 64.0;

  /// The stretch of the video the timeline shows: all of it, or, zoomed
  /// in, a stretch around the mark held inside the video.
  ({double from, double until}) get timelineView {
    final length = videoSeconds;
    if (_timelineZoom <= 1 || length <= 0) {
      return (from: 0, until: length);
    }
    final span = length / _timelineZoom;
    final from = (scrubSeconds - span / 2).clamp(0.0, length - span);
    return (from: from, until: from + span);
  }

  /// The part made [seconds] longer at its start or at its end; the
  /// frame there is shown.
  void extendPart({required bool atStart, double seconds = 1}) => atStart
      ? setPart(part.start - seconds, part.end)
      : setPart(part.start, part.end + seconds);

  /// One frame of the shown video in seconds: the part's finest step.
  double get frameSeconds => _fps <= 0 ? 1 / 30 : 1 / _fps;

  // Where the part's start, or its end, is after a move by [seconds]:
  // inside the video and no nearer the other end than the shortest part.
  double _nudged(bool start, double seconds) {
    final reach = _reach;
    return start
        ? (part.start + seconds).clamp(
            reach.start,
            math.max(reach.start, part.end - minClipPart),
          )
        : (part.end + seconds).clamp(
            math.min(reach.end, part.start + minClipPart),
            reach.end,
          );
  }

  /// Whether the part's start (or its end) can move by [seconds]: there
  /// is room for it, and no run is going (0.2 fixing FIX9).
  bool canNudgePart({required bool start, required double seconds}) =>
      canTrim &&
      !_running &&
      (_nudged(start, seconds) - (start ? part.start : part.end)).abs() > 1e-9;

  /// The part's start, or its end, moved by [seconds] (negative is
  /// earlier), as far as there is room; the frame there is shown.
  void nudgePart({required bool start, required double seconds}) {
    final to = _nudged(start, seconds);
    start ? setPart(to, part.end) : setPart(part.start, to);
  }

  // Which end of the part moved last: `true` its end, `false` its
  // start, `null` when neither has since the video was opened.
  bool? _partEndMoved;
  int _partMoves = 0;

  /// The end of the part moved last (by its handle, its buttons or
  /// "here"), which is the one the arrow keys move on a computer (0.2
  /// fixing FIX9): `true` for the end, `false` for the start, `null`
  /// when none was moved in this video.
  bool? get partEndMoved => canTrim ? _partEndMoved : null;

  /// Counts the part's changes, so that the page can tell one from any
  /// other change.
  int get partMoves => _partMoves;

  /// The end moved last, moved by [seconds] (negative is earlier);
  /// whether there was one and room for it.
  bool nudgeMovedPartEnd(double seconds) {
    final end = partEndMoved;
    if (end == null || !canNudgePart(start: !end, seconds: seconds)) {
      return false;
    }
    nudgePart(start: !end, seconds: seconds);
    return true;
  }

  /// The whole video again.
  void clearPart() {
    if (_part != null) {
      _part = null;
      _others.clear();
      _partEndMoved = null;
      notifyListeners();
    }
  }

  /// What the page says of the part: "0:05.0 to 0:15.5 (10.5 s)".
  String get partText {
    const clock = partClock;
    final kept = part;
    return trimmed
        ? '${clock(kept.start)} to ${clock(kept.end)} '
              '(${(kept.end - kept.start).toStringAsFixed(1)} s)'
        : 'The whole video';
  }

  // -- before and after in one picture (spec §10.94) ----------------------

  /// Whether the page has the comparison at all: on a computer.
  final bool compareOffered;

  /// What follows a subject through a video on the subject stage (spec
  /// §10.123); `null` where the system has nothing that does.
  final SubjectTracker? subjectTracker;

  /// The width a video is played at in the preview: [subjectPlayWidth]
  /// on a phone, [desktopPlayWidth] on a computer.
  final int playWidth;

  /// The profile chosen where none was saved yet (a fresh install):
  /// "Auto" on a phone, whose page offers Off, Auto and vivid (spec
  /// §10.218); `null` for the first of the list, as on a computer.
  final String? firstProfile;

  String _compare = compareOffLabel;

  /// Whether a comparison can be chosen now: with one photo or one video
  /// and the colour correction on (there is nothing to compare without).
  bool get canCompare => compareOffered && _sourceCount == 1 && _color;

  /// The comparisons to choose from: the splits, and for a photo its
  /// wipe videos.
  List<String> get compareList => [
    compareOffLabel,
    for (final MapEntry(key: label, value: compare) in compareChoices.entries)
      if (!compare.wipe || _videoPath == null) label,
  ];

  /// The comparison chosen, by its name on the page ([compareOffLabel]
  /// for none). For this session only.
  String get compare =>
      canCompare && compareList.contains(_compare) ? _compare : compareOffLabel;

  set compare(String value) {
    if (value == _compare || !compareList.contains(value)) {
      return;
    }
    _compare = value;
    notifyListeners();
    unawaited(_compose());
  }

  /// The comparison the run writes; `null` for the corrected picture
  /// alone.
  Compare? get compareChoice => compareChoices[compare];

  // [original] and [corrected] in one picture as the run splits them,
  // for the preview.
  Future<ui.Image> _split(
    ui.Image original,
    ui.Image corrected,
    CompareKind kind,
  ) async {
    final edge = CompareEdge.split(kind, original.width, original.height);
    final corners = edge.farCorners;
    final far = ui.Path()
      ..addPolygon([for (final (x, y) in corners) ui.Offset(x, y)], true);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..drawImage(original, ui.Offset.zero, ui.Paint())
      ..save()
      ..clipPath(far)
      ..drawImage(corrected, ui.Offset.zero, ui.Paint())
      ..restore()
      ..drawLine(
        ui.Offset(corners.first.$1, corners.first.$2),
        ui.Offset(corners.last.$1, corners.last.$2),
        ui.Paint()
          ..color = const ui.Color(0xFFFFFFFF)
          ..strokeWidth = edge.lineWidth.toDouble(),
      );
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(original.width, original.height);
    } finally {
      picture.dispose();
    }
  }

  // -- output size (spec §10.51) and the part of the picture kept ------
  // -- (spec §10.75) -----------------------------------------------------

  String _outputSize = originalSizeLabel;
  ShareShape _shape = ShareShape.asShot;
  double _cropAt = 0.5;
  double _cropAtY = 0.5;
  double _cropSize = 1;

  // The video frame as it was grabbed, before the crop, and its time in
  // the video.
  RgbImage? _grabbed;
  double _grabbedAt = 0;

  /// The sizes a run can write its videos in: their own, the Resize
  /// page's resolutions, and its copies for sharing. A size says nothing
  /// of the picture's shape; that is [pictureShape].
  List<String> get outputSizeList => [
    originalSizeLabel,
    for (final (name, _, _, _) in convertResolutions) name,
    whatsAppSizeLabel,
    weChatSizeLabel,
    instagramSizeLabel,
  ];

  /// The size the run writes its videos in (photos keep theirs). For
  /// this session only: the next start is "as the original" again.
  String get outputSize => _outputSize;

  set outputSize(String value) {
    if (value == _outputSize || !outputSizeList.contains(value)) {
      return;
    }
    _outputSize = value;
    notifyListeners();
  }

  /// The chosen size as the page says it.
  String get outputSizeText => _outputSize;

  /// Whether the videos are written upright (9:16).
  bool get outputPortrait =>
      _shape == ShareShape.portraitCropped || _shape == ShareShape.portraitBars;

  /// The shape of the videos written: as shot, 9:16, 16:9 or 1:1 cut out
  /// of the picture, or 9:16 around the whole picture.
  ShareShape get pictureShape => canShape ? _shape : ShareShape.asShot;

  /// Whether the picture can be given a shape and a window: with one
  /// photo or one video selected (owner, 2026-11-19). A run of several
  /// files writes each as it is.
  bool get canShape => _sourceCount == 1;

  /// The shapes to choose from: no bars around a photo.
  List<ShareShape> get shapeChoices => [
    for (final shape in ShareShape.values)
      if (shape != ShareShape.portraitBars || _videoPath != null) shape,
  ];

  set pictureShape(ShareShape value) {
    if (value == _shape) {
      return;
    }
    final before = _windowShare;
    _shape = value;
    // Another shape's window is another window: the largest again.
    _cropSize = 1;
    _keepSpots(before);
    _remakeFollowed();
    notifyListeners();
    unawaited(_reshape());
  }

  // The window's width and height, fractions of the picture (the whole
  // picture when all of it is kept); `null` while no picture's size is
  // known.
  (double, double)? get _windowShare {
    final frame = cropFrame;
    final (w, h) =
        _subjectFrame ?? (frame == null ? (0, 0) : (frame.width, frame.height));
    if (w <= 0 || h <= 0) {
      return null;
    }
    final crop = shapeCrop(_shape, w, h, size: _cropSize);
    return crop == null ? (1, 1) : (crop.width / w, crop.height / h);
  }

  // The window got another shape or size on the page, from [before]:
  // where it stands and its keyframes stay on their spots of the picture
  // (spec §10.163). Not while the stage's window is taken, whose places
  // are for that window already.
  void _keepSpots((double, double)? before, {bool place = true}) {
    final now = _windowShare;
    if (_takingStage || before == null || now == null) {
      return;
    }
    final (oldW, oldH) = before;
    final (newW, newH) = now;
    if (place) {
      final (at, atY) = cropPlaceKept(
        _cropAt,
        _cropAtY,
        oldW: oldW,
        oldH: oldH,
        newW: newW,
        newH: newH,
      );
      _cropAt = at;
      _cropAtY = atY;
    }
    _subjectTrack = _subjectTrack.keptFor(
      oldW: oldW,
      oldH: oldH,
      newW: newW,
      newH: newH,
    );
  }

  /// The window's shape, width over height; `null` for the picture's own.
  double? get cropAspect => pictureShape.aspect;

  // -- the subject stage (spec §10.120) ---------------------------------------

  /// Whether a subject can be chosen to follow: the run is one video.
  bool get canFollowSubject =>
      _sourceCount == 1 && _videoPath != null && !_running;

  /// The box drawn around the subject (fractions of the picture) and the
  /// time in the video it was drawn at; none until one is drawn, and none
  /// for another video.
  ui.Rect? get subjectBox => _subjectBox;
  ui.Rect? _subjectBox;
  double? get subjectAt => _subjectAt;
  double? _subjectAt;
  String? _subjectOf;

  /// Where the window is through the video, as set on the stage; empty
  /// while it stands still. For the video shown and this run of the app
  /// only; the run does not move the window by it yet.
  CropTrack get subjectTrack => _movedTrack;
  CropTrack _subjectTrack = CropTrack();

  // How far the whole way was moved on the page after it was made, in
  // fractions of the picture (spec §10.165): a drag of the picture while
  // the window has a way moves every place of it. Kept beside the
  // keyframes and not in them, so that a place the picture's edge stops
  // comes back when the way is moved in again, and the followed places
  // made again for another window are moved too.
  (double, double) _subjectShift = (0, 0);
  (CropTrack, (double, double), (double, double), CropTrack)? _movedMemo;

  // The window's way as it is shown and written: the keyframes, moved.
  CropTrack get _movedTrack {
    final share = _windowShare;
    if (_subjectShift == (0.0, 0.0) || share == null || _subjectTrack.isEmpty) {
      return _subjectTrack;
    }
    final memo = _movedMemo;
    if (memo != null &&
        identical(memo.$1, _subjectTrack) &&
        memo.$2 == _subjectShift &&
        memo.$3 == share) {
      return memo.$4;
    }
    final moved = _subjectTrack.movedBy(
      _subjectShift.$1,
      _subjectShift.$2,
      width: share.$1,
      height: share.$2,
    );
    _movedMemo = (_subjectTrack, _subjectShift, share, moved);
    return moved;
  }

  double _subjectSmoothness = subjectSmoothness;
  Followed _subjectFollowed = const Followed();

  // The doubtful stretches of [_subjectFollowed] found right on the stage.
  Set<(double, double)> _subjectRight = const {};

  // The size of the video the subject was followed in, as the stage had
  // it (upright).
  (int, int)? _subjectFrame;

  // Whether the window's shape and size are being taken from the stage,
  // whose keyframes are already made for them.
  bool _takingStage = false;

  // The window got another shape or size on the page: the followed
  // keyframes are made again from the subject's boxes, as the stage does
  // it, so that the window stays on the subject (spec §10.123 (c)).
  // Those set by hand stay.
  void _remakeFollowed() {
    // The other parts' too (spec §10.171): the shape and the size are
    // the video's, so every part's window changed.
    for (final (i, work) in _others.indexed) {
      final frame = work.frame;
      if (frame == null || work.followed.isEmpty || work.of != _videoPath) {
        continue;
      }
      final crop = shapeCrop(_shape, frame.$1, frame.$2, size: _cropSize);
      if (crop == null) {
        continue;
      }
      _others[i] = work.withTrack(
        trackWithFollowed(
          work.track,
          work.followed,
          windowWidth: crop.width / frame.$1,
          windowHeight: crop.height / frame.$2,
          smoothness: work.smoothness,
        ),
      );
    }
    final frame = _subjectFrame;
    if (_takingStage ||
        frame == null ||
        _subjectFollowed.isEmpty ||
        _subjectOf == null ||
        _subjectOf != _videoPath) {
      return;
    }
    final (w, h) = frame;
    final crop = shapeCrop(_shape, w, h, size: _cropSize);
    if (crop == null) {
      // The whole picture is kept: no window to move.
      return;
    }
    _subjectTrack = trackWithFollowed(
      _subjectTrack,
      _subjectFollowed,
      windowWidth: crop.width / w,
      windowHeight: crop.height / h,
      smoothness: _subjectSmoothness,
    );
  }

  /// Whether a subject is set for the video shown: a box, keyframes or
  /// what following gave.
  bool get hasSubject =>
      _subjectOf != null &&
      _subjectOf == _videoPath &&
      (_subjectBox != null ||
          _subjectTrack.isNotEmpty ||
          !_subjectFollowed.isEmpty);

  /// Following dropped from the page (owner on the iPhone, 2026-12-04:
  /// the stage's "Start over" is undone by its "Cancel", and nothing on
  /// the page took it away): the subject's box, the keyframes, what
  /// following gave, and the window they shaped; the video is written
  /// as shot again, the whole picture.
  void stopFollowingSubject() {
    if (_running) {
      return;
    }
    _subjectBox = null;
    _subjectAt = null;
    _subjectTrack = CropTrack();
    _subjectShift = (0, 0);
    _subjectSmoothness = subjectSmoothness;
    _subjectFollowed = const Followed();
    _subjectRight = const {};
    _subjectFrame = null;
    _subjectOf = null;
    // Of several parts (spec §10.167) only this one's following goes:
    // the shape and the size are the video's, and the other parts'.
    if (canShape && _others.isEmpty) {
      pictureShape = ShareShape.asShot;
      clearCrop();
    }
    notifyListeners();
    // The window stands still again, also where nothing else changed.
    unawaited(_reshape());
  }

  /// The stage for the video shown, standing where the preview stands,
  /// or at the start of the part the run keeps when the preview stands
  /// at its end: nothing comes after that to follow a subject through,
  /// and the end is where the preview is left by cutting it (owner on the
  /// Mac, 2026-12-02);
  /// `null` when there is no video or it cannot be read. The caller hands
  /// it back with [closeSubjectStage].
  Future<SubjectStage?> openSubjectStage() async {
    final path = _videoPath;
    if (path == null || !canFollowSubject) {
      return null;
    }
    try {
      // A preview that plays stops: the stage plays the video itself, and
      // the Apple engine reads one video at a time for playing.
      await pausePlay();
      final tools = await engine();
      final (w, h) = await tools.dimensions(path);
      if (w <= 0 || h <= 0 || _disposed || path != _videoPath) {
        return null;
      }
      final same = _subjectOf == path;
      return SubjectStage(
        path: path,
        fps: _fps,
        seconds: videoSeconds,
        width: w,
        height: h,
        stillWidth: previewWorkingWidth,
        playWidth: playWidth,
        frameAt: (seconds, width, height) =>
            tools.frameAt(path, seconds, width, height),
        player: tools is FramePlayer ? tools as FramePlayer : null,
        lookOf: _subjectLook,
        imageOf: _subjectImage,
        // Placed by hand (no tracker, as on Android): the first place is
        // the part's first frame, so the stage opens there (owner,
        // 2026-12-17). With a tracker the subject is marked where the
        // user is, and followed both ways from there.
        at: subjectTracker == null || _elapsed >= part.end - 2 / _fps
            ? part.start
            : _elapsed,
        box: same ? _subjectBox : null,
        boxAt: same ? _subjectAt : null,
        shapes: [
          // The bars keep the whole picture: no window to move.
          for (final shape in shapeChoices)
            if (shape != ShareShape.portraitBars) shape,
        ],
        shape: _shape == ShareShape.portraitBars ? ShareShape.asShot : _shape,
        cropAt: _cropAt,
        cropAtY: _cropAtY,
        cropSize: _cropSize,
        partStart: part.start,
        partEnd: part.end,
        // The way as the page has moved it: the stage works on from
        // there.
        track: same ? _movedTrack : null,
        smoothness: same ? _subjectSmoothness : subjectSmoothness,
        tracker: subjectTracker,
        followed: same ? _subjectFollowed : const Followed(),
        right: same ? _subjectRight : const {},
      );
    } on Exception catch (e) {
      _status = _reason(e);
      notifyListeners();
      return null;
    }
  }

  /// Takes the subject chosen on [stage] and ends the stage; with [keep]
  /// false nothing is taken (the stage's "Cancel").
  void closeSubjectStage(SubjectStage stage, {bool keep = true}) {
    if (!keep) {
      stage
        ..stopFollowing()
        ..dispose();
      return;
    }
    _subjectBox = stage.box;
    _subjectAt = stage.boxAt;
    _subjectTrack = stage.track;
    _subjectShift = (0, 0);
    _subjectSmoothness = stage.smoothness;
    _subjectFollowed = stage.followed;
    _subjectRight = stage.right;
    _subjectFrame = (stage.width, stage.height);
    // A follow still going ends with the stage.
    stage.stopFollowing();
    _subjectOf = stage.box == null && stage.track.isEmpty ? null : stage.path;
    // The window is the page's own: its shape, size and resting place.
    final shape = stage.shape;
    final (at, atY, size) = (stage.restAt, stage.restAtY, stage.windowSize);
    // Where the stage stood: the page goes there too.
    final stood = stage.position;
    final path = stage.path;
    stage.dispose();
    if (!_disposed && !_running && canShape) {
      // The stage's keyframes are for this window already.
      _takingStage = true;
      try {
        if (_shape != ShareShape.portraitBars || shape != ShareShape.asShot) {
          pictureShape = shape;
        }
        if (canCrop) {
          setCrop(at: at, atY: atY, size: size);
        }
      } finally {
        _takingStage = false;
      }
    }
    if (!_disposed) {
      notifyListeners();
      if (!_running && _scrubEnabled && path == _videoPath) {
        // The frame the stage was left at, with the window where its way
        // has it there.
        unawaited(scrubToSeconds(stood));
      } else {
        // The window's way may be another, also where its shape, size
        // and resting place are as they were.
        unawaited(_reshape());
      }
    }
  }

  // The page's correction for [frame], its own analysis; none with the
  // correction off.
  Future<SubjectLook?> _subjectLook(RgbImage frame) async {
    if (!_color) {
      return null;
    }
    // Under Auto a video takes the profile Auto starts from, which is
    // what the values are then (spec §10.119 (b)).
    final job = (_shownProfile(_profileValues), frame);
    return (job.$1, await compute(sampleFilter, job));
  }

  // [frame] as a picture, corrected with [look].
  Future<ui.Image> _subjectImage(RgbImage frame, SubjectLook? look) async {
    if (look == null) {
      return _imageOf(frame);
    }
    final shader = await _shader();
    if (shader == null) {
      return _imageOf(ColorEngine(look.$1).applyFilter(frame, look.$2));
    }
    final base = await _imageOf(frame);
    try {
      return await shader.apply(base, look.$1, look.$2);
    } finally {
      base.dispose();
    }
  }

  /// Whether a window can be placed on the picture (the bars keep all of
  /// it).
  bool get canCrop => canShape && _shape != ShareShape.portraitBars;

  /// Whether a window is cut out of the picture.
  bool get outputCropped => _cut.cuts;

  /// What the page says of the part kept.
  String get pictureText => switch (pictureShape) {
    ShareShape.asShot =>
      _cropSize < 1
          ? 'As shot, ${(_cropSize * 100).round()} % of the picture'
          : 'As shot, the whole picture',
    ShareShape.portraitCropped =>
      _cropSize < 1
          ? 'Portrait, ${(_cropSize * 100).round()} % of the tallest window'
          : 'Portrait, cut out of the picture',
    ShareShape.portraitBars => 'Portrait, the whole picture between bars',
    ShareShape.landscapeCropped =>
      _cropSize < 1
          ? 'Landscape, ${(_cropSize * 100).round()} % of the widest window'
          : 'Landscape, cut out of the picture',
    ShareShape.squareCropped =>
      _cropSize < 1
          ? 'Square, ${(_cropSize * 100).round()} % of the largest window'
          : 'Square, cut out of the picture',
  };

  /// The frame the window is placed on (the video's frame or the photo
  /// as it was read, before the crop). `null` when no window is to be
  /// placed: the bars, or the run is not one file.
  RgbImage? get cropFrame {
    return canCrop ? _grabbed : null;
  }

  /// Where the window lies from left to right and from top to bottom, 0
  /// to 1 each, and its size: its share of the largest window of its
  /// shape the picture holds ([minCropSize] to 1).
  double get cropAt => _cropAt;
  double get cropAtY => _cropAtY;
  double get cropSize => _cropSize;

  /// Moves the window, or makes it another size.
  void setCrop({double? at, double? atY, double? size}) {
    final x = (at ?? _cropAt).clamp(0.0, 1.0);
    final y = (atY ?? _cropAtY).clamp(0.0, 1.0);
    final share = (size ?? _cropSize).clamp(minCropSize, 1.0);
    if (x == _cropAt && y == _cropAtY && share == _cropSize) {
      return;
    }
    final resized = share != _cropSize;
    final before = resized ? _windowShare : null;
    _cropAt = x;
    _cropAtY = y;
    _cropSize = share;
    if (resized) {
      // A place given with the size is the place meant.
      _keepSpots(before, place: at == null && atY == null);
      _remakeFollowed();
    }
    notifyListeners();
    unawaited(_reshape());
  }

  /// The whole picture again (the tallest window, for portrait), in the
  /// middle.
  void clearCrop() => setCrop(at: 0.5, atY: 0.5, size: 1);

  /// The picture zoomed by [factor] (above 1 is in: a smaller window).
  void zoomCrop(double factor) {
    if (canCrop && factor > 0 && factor.isFinite) {
      setCrop(size: _cropSize / factor);
    }
  }

  /// The picture moved under the finger by [dx] and [dy], shares of the
  /// preview's width and height: the window goes the other way.
  void panCrop(double dx, double dy) {
    final frame = cropFrame;
    final crop = frame == null ? null : _cut.cropOf(frame.width, frame.height);
    if (frame == null || crop == null) {
      return;
    }
    if (_subjectWay != null) {
      // The window has a way: the whole of it moves (spec §10.165), no
      // further than the window has room in the picture.
      final limitX = 1 - crop.width / frame.width;
      final limitY = 1 - crop.height / frame.height;
      final shift = (
        (_subjectShift.$1 - dx * crop.width / frame.width).clamp(
          -limitX,
          limitX,
        ),
        (_subjectShift.$2 - dy * crop.height / frame.height).clamp(
          -limitY,
          limitY,
        ),
      );
      if (shift != _subjectShift) {
        _subjectShift = shift;
        notifyListeners();
        unawaited(_reshape());
      }
      return;
    }
    final roomX = frame.width - crop.width;
    final roomY = frame.height - crop.height;
    setCrop(
      at: roomX <= 0 ? null : _cropAt - dx * crop.width / roomX,
      atY: roomY <= 0 ? null : _cropAtY - dy * crop.height / roomY,
    );
  }

  PictureCut get _cut => canShape
      ? PictureCut(shape: _shape, at: _cropAt, atY: _cropAtY, size: _cropSize)
      : const PictureCut();

  // The window's way through the one video it was set for on the subject
  // stage; `null` when there is none for what the run takes.
  CropTrack? get _subjectWay =>
      _sourceCount == 1 &&
          _videoPath != null &&
          _subjectOf == _videoPath &&
          _subjectTrack.isNotEmpty
      ? _movedTrack
      : null;

  // The part kept as the run is given it: the window where it rests, or,
  // when its keyframes all have it in one place, in that place (a single
  // "place set" on the stage is where the window stands; spec §10.155).
  // A window that moves is given as where it rests, with its way.
  PictureCut get _cutWritten {
    final cut = _cut;
    final way = _subjectWay;
    if (way == null || way.moves) {
      return cut;
    }
    final place = way.keyframes.first;
    return PictureCut(
      shape: cut.shape,
      at: place.at,
      atY: place.atY,
      size: cut.size,
    );
  }

  ShareCopy _copy(ShareSize size) {
    final cut = _cutWritten;
    return ShareCopy(
      size,
      cut.shape,
      cropAt: cut.at,
      cropAtY: cut.atY,
      cropSize: cut.size,
    );
  }

  /// The run's output size; `null` for the videos as they are.
  OutputSize? get outputSizeChoice {
    // The window's way through the one video it was set for (spec
    // §10.122). Asked for by the run after it has begun, so not by
    // [canFollowSubject], which is false while a run goes.
    final moved = _subjectWay;
    final way = (moved?.moves ?? false) ? moved : null;
    final cut = _cutWritten;
    final smooth = _subjectSmoothness;
    OutputSize share(ShareSize size) =>
        OutputSize.share(_copy(size), track: way, smoothness: smooth);
    return switch (_outputSize) {
      originalSizeLabel =>
        cut.whole
            ? null
            : OutputSize.original(cut, track: way, smoothness: smooth),
      whatsAppSizeLabel => share(shareWhatsApp),
      weChatSizeLabel => share(shareWeChat),
      instagramSizeLabel => share(shareInstagram),
      final name => OutputSize.resolution(
        name,
        cut: cut,
        track: way,
        smoothness: smooth,
      ),
    };
  }

  // The part kept of the frame at [seconds] of the video [path] (the one
  // shown when not said): the window where its way has it at that time
  // when it has one (the same asking as [_subjectWay]'s, which the run
  // is given by, so that the preview shows what is written; spec
  // §10.122 (f), §10.155), else where it rests.
  PictureCut _cutAt(double seconds, {String? path}) {
    final cut = _cut;
    final video = path ?? _videoPath;
    if (_sourceCount != 1 ||
        video == null ||
        _subjectOf != video ||
        _subjectTrack.isEmpty) {
      return cut;
    }
    final place = _movedTrack.placeAt(seconds, smoothness: _subjectSmoothness);
    return place == null
        ? cut
        : PictureCut(
            shape: cut.shape,
            at: place.$1,
            atY: place.$2,
            size: cut.size,
          );
  }

  // The grabbed frame as the run leaves it: the part inside the window
  // when one is cut out, so that the overlays are placed on what the run
  // will write. With [seconds], the frame's time in the video, the window
  // is where it is then.
  RgbImage _shaped(RgbImage rgb, {double? seconds, String? path}) {
    final cut = seconds == null ? _cut : _cutAt(seconds, path: path);
    final crop = cut.cropOf(rgb.width, rgb.height);
    if (crop == null) {
      return rgb;
    }
    final out = Uint8List(crop.width * crop.height * 3);
    for (var y = 0; y < crop.height; y++) {
      final from = ((crop.y + y) * rgb.width + crop.x) * 3;
      out.setRange(y * crop.width * 3, (y + 1) * crop.width * 3, rgb.rgb, from);
    }
    return RgbImage(crop.width, crop.height, out);
  }

  // The shown video frame made again from the grabbed one, after the
  // output size or its window changed.
  // Asked for again while one is being made (the window dragged): the
  // last asking is made when that one is done.
  bool _reshaping = false;
  bool _reshapeWanted = false;

  Future<void> _reshape() async {
    _reshapeWanted = true;
    if (_reshaping) {
      return;
    }
    _reshaping = true;
    try {
      while (_reshapeWanted && !_disposed) {
        _reshapeWanted = false;
        final grabbed = _grabbed;
        if (grabbed == null) {
          return;
        }
        final ticket = _previewTicket;
        final shaped = _shaped(grabbed, seconds: _grabbedAt);
        final image = await _imageOf(shaped);
        if (ticket != _previewTicket ||
            _disposed ||
            !identical(grabbed, _grabbed)) {
          image.dispose();
          // Another frame came meanwhile (a scrub): shaped again.
          _reshapeWanted = !_disposed;
          continue;
        }
        _viewW = shaped.width.toDouble();
        _viewH = shaped.height.toDouble();
        _setFrame(image);
        await _compose();
      }
    } finally {
      _reshaping = false;
    }
  }

  /// Whether the run puts the watermark called [name] on every file.
  bool isWatermarkOn(String name) =>
      watermarkStore?.selectedNames.contains(name) ?? false;

  void setWatermark(String name, bool on) {
    final store = watermarkStore;
    if (store == null || on == isWatermarkOn(name)) {
      return;
    }
    try {
      store.select(name, on);
    } on FileSystemException {
      // The config folder cannot be written: only not kept.
    }
    watermarksChanged();
  }

  /// The watermarks were changed (on the Settings page): drawn again.
  /// The profiles as Color Tuning left them (owner, 2026-12-18: a profile
  /// deleted there was "still visible in the color page"; spec §10.228).
  /// A choice that is gone gives way to the first profile, as at a start.
  void profilesChanged(Map<String, Map<String, Object?>> next) {
    profiles = next;
    final names = colorProfileList;
    if (!names.contains(_profile)) {
      _profile = names.contains(firstProfile) ? firstProfile! : names.first;
      _remember(colorProfileField, _profile);
    }
    // A photo's own choice of a profile that is gone: the run's.
    _ownChoices.removeWhere(
      (_, c) => c.look != lookOff && !names.contains(c.look),
    );
    review.clear();
    reviewLarge.clear();
    // A profile that is gone takes its adjustments with it: a new one of
    // its name starts as it is.
    final before = _adjusts.length;
    _adjusts.removeWhere((name, _) => !names.contains(name));
    if (_adjusts.length != before) {
      _remember(colorAdjustKey, colorAdjustsSaved(_adjusts));
    }
    _adjustedValues.clear();
    // The looks' pictures made again, a profile saved over included.
    _looksOf = null;
    _stripsOf = null;
    notifyListeners();
    unawaited(_compose());
    unawaited(_makeLooks());
  }

  void watermarksChanged() {
    _watermarkLayerOf = null;
    _pictureSizes.clear();
    notifyListeners();
    unawaited(_compose());
  }

  // The chosen watermarks as layers, read once per choice.
  String? _watermarkLayerOf;
  List<HudLayerSource> _watermarkLayersKept = const [];

  List<HudLayerSource> _watermarkLayers() {
    final store = watermarkStore;
    if (store == null) {
      return const [];
    }
    final marks = [for (final mark in store.selected) _placed(mark)];
    final key = jsonEncode([for (final mark in marks) mark.toJson()]);
    if (_watermarkLayerOf != key) {
      _watermarkLayerOf = key;
      _watermarkLayersKept = [for (final mark in marks) ?store.layerOf(mark)];
    }
    return _watermarkLayersKept;
  }

  // -- a watermark moved on the preview (user story U14.2) ---------------

  // Where a watermark was dragged to on the preview, by its name and the
  // frame's shape (portrait or not): for the session's runs only, the
  // watermark kept under Settings is not changed.
  final _markPlaces = <(String, bool), WatermarkPlace>{};

  // The pictures' sizes, read once.
  final _pictureSizes = <String, (int, int)?>{};

  _MarkDrag? _markDrag;

  Watermark _placed(Watermark mark) => mark.copyWith(
    place: _markPlaces[(mark.name, false)],
    placePortrait: _markPlaces[(mark.name, true)],
  );

  /// Whether a watermark was moved on the preview this session.
  bool get watermarksMoved => _markPlaces.isNotEmpty;

  /// The watermarks back at the places kept under Settings.
  void resetWatermarkPlaces() {
    if (_markPlaces.isEmpty) {
      return;
    }
    _markPlaces.clear();
    watermarksChanged();
  }

  // [mark]'s box on the preview frame (left, top, right, bottom); `null`
  // when it is not put on a frame of this shape.
  (double, double, double, double)? _markBox(Watermark mark) {
    final w = _viewW;
    final h = _viewH;
    if (w <= 0 || h <= 0 || !mark.usedOn(w.toInt(), h.toInt())) {
      return null;
    }
    final picture = mark.picture;
    final size = picture == null
        ? null
        : _pictureSizes.putIfAbsent(picture, () {
            final bytes = watermarkStore?.pictureBytes(mark);
            return bytes == null ? null : imageSize(bytes);
          });
    final (shareW, shareH) = watermarkShare(
      mark.shaped(portrait: h > w),
      pictureSize: size,
    );
    final markW = shareW * w;
    final markH = shareH * w;
    final (x, y) = watermarkCorner(
      mark.placeOn(w.toInt(), h.toInt()),
      w,
      h,
      markW,
      markH,
    );
    return (x, y, x + markW, y + markH);
  }

  /// The box of the watermark being moved, to draw around it.
  (int, int, int, int)? get markDragBox {
    final drag = _markDrag;
    final mark = watermarkStore?.selected
        .where((m) => m.name == drag?.name)
        .firstOrNull;
    final box = mark == null ? null : _markBox(_placed(mark));
    return box == null
        ? null
        : (box.$1.round(), box.$2.round(), box.$3.round(), box.$4.round());
  }

  // The watermark under ([x], [y]), the one drawn last first: taken to
  // be moved.
  bool _pressMark(double x, double y) {
    final marks = watermarkStore?.selected ?? const <Watermark>[];
    for (final mark in marks.reversed) {
      final box = _markBox(_placed(mark));
      if (box == null) {
        continue;
      }
      final (x0, y0, x1, y1) = box;
      if (x0 <= x && x <= x1 && y0 <= y && y <= y1) {
        _selected = null;
        _drag = null;
        _markDrag = (
          name: mark.name,
          portrait: _viewH > _viewW,
          startX: x,
          startY: y,
          x0: x0,
          y0: y0,
          w: x1 - x0,
          h: y1 - y0,
        );
        notifyListeners();
        return true;
      }
    }
    return false;
  }

  void _dragMark(_MarkDrag drag, double x, double y) {
    _markPlaces[(drag.name, drag.portrait)] = watermarkPlaceAt(
      drag.x0 + x - drag.startX,
      drag.y0 + y - drag.startY,
      _viewW,
      _viewH,
      drag.w,
      drag.h,
    );
    notifyListeners();
    unawaited(_composeWhileDragged());
  }

  // The last frame corrected, kept while the frame and the profile stay.
  ui.Image? _corrected;
  ui.Image? _correctedOf;
  String? _correctedProfile;
  Map<String, Object?>? _correctedValues;
  VideoSharpness? _correctedSharpness;

  // [base] (a copy of [frame]) with the page's colour correction, or as
  // it is with the correction off; the caller's to dispose. The
  // correction is the shown frame's own: a run follows the light through
  // a whole video, so its result can differ a little from this.
  Future<ui.Image> _coloured(ui.Image frame, ui.Image base) async {
    // The shown photo's own choice where it has one (spec §10.261).
    final choice = shownChoice;
    final profile = choice.look;
    if (profile == lookOff) {
      return base.clone();
    }
    final corrected = await _correctedFrame(frame, base, profile);
    return _styled(corrected, choice);
  }

  // [frame] corrected by the profile [profile], kept for the next time.
  Future<ui.Image> _correctedFrame(
    ui.Image frame,
    ui.Image base,
    String profile,
  ) async {
    // A photo's own adjustments where it has them (spec §10.281).
    final values = _valuesFor(_videoPath == null ? _shownPath : null, profile);
    final autoColor = _isAuto(profile);
    if (_corrected != null &&
        identical(_correctedOf, frame) &&
        _correctedProfile == profile &&
        identical(_correctedValues, values) &&
        _correctedSharpness == _videoSharpness) {
      return _corrected!.clone();
    }
    final data = await base.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) {
      return base.clone();
    }
    final rgba = data.buffer.asUint8List();
    final rgb = Uint8List(base.width * base.height * 3);
    for (var i = 0, o = 0; o < rgb.length; i += 4, o += 3) {
      rgb[o] = rgba[i];
      rgb[o + 1] = rgba[i + 1];
      rgb[o + 2] = rgba[i + 2];
    }
    final job = (_shownProfile(values), RgbImage(base.width, base.height, rgb));
    ui.Image? chosen;
    if (autoColor) {
      if (_videoPath != null) {
        // A video takes the profile Auto starts from as it is (spec
        // §10.119 (b)): shown as the run writes it.
        _autoSummary = 'a video is corrected with $autoBaseProfileName';
      } else {
        // A photo is shown as the run writes it: Auto's choice for it,
        // corrected by the engine (twice where the green is taken out),
        // beside the app's own work.
        final (picture, choice) = await compute(autoCorrectedJob, job);
        _autoSummary = choice.summary;
        chosen = await _imageOf(picture);
      }
    }
    final shader = await _shader();
    final image =
        chosen ??
        (shader == null
            ? await _imageOf(await _correct(job))
            : await shader.apply(
                base,
                job.$1,
                await compute(sampleFilter, job),
              ));
    if (_disposed) {
      return image;
    }
    _corrected?.dispose();
    _corrected = image;
    _correctedOf = frame;
    _correctedProfile = profile;
    _correctedValues = values;
    _correctedSharpness = _videoSharpness;
    return image.clone();
  }

  // [image] with the style of [choice] laid over it, for a photo; the
  // image itself (given over) without one.
  Future<ui.Image> _styled(ui.Image image, PhotoChoice choice) async {
    final style = colorStyleNamed(choice.style);
    if (style == null || _videoPath != null) {
      return image;
    }
    try {
      final shader = await _shader();
      if (shader != null) {
        return await shader.applyStyle(image, style, choice.strength);
      }
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) {
        return image.clone();
      }
      final rgba = applyColorStyle(
        data.buffer.asUint8List(),
        style,
        strength: choice.strength,
        stride: 4,
      );
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rgba,
        image.width,
        image.height,
        ui.PixelFormat.rgba8888,
        done.complete,
      );
      return await done.future;
    } on Object {
      // A style that cannot be laid over: the picture corrected without
      // it, not the original.
      return image.clone();
    } finally {
      image.dispose();
    }
  }

  // -- the looks: the frame shown, small, as each profile makes it ---------

  /// The name of the look with no colour correction.
  static const lookOff = 'Off';

  /// The bundled profiles the page leaves out: `vivid`, now the same as
  /// `punchy` ("Strong"; owner, 2026-12-26, spec §10.270). It stays a
  /// profile, and chosen before it is still shown.
  static const looksLeftOut = {'vivid'};

  /// The bundled profiles offered, as Natural, Strong and Warm.
  static const bundledLooks = ['default', 'punchy', 'warm'];

  /// The looks the page offers: [lookOff], "Auto", Natural, Strong and
  /// Warm, the user's own profiles, and the profile chosen where it is
  /// none of these.
  List<String> get lookList {
    final all = colorProfileList;
    return [
      lookOff,
      if (all.contains(autoProfileName)) autoProfileName,
      for (final name in all)
        if (name != autoProfileName &&
            (!looksLeftOut.contains(name) || name == _profile))
          name,
    ];
  }

  /// Every look, for a computer's page (spec §10.223): the same as
  /// [lookList] since the phone's page offers the three bundled ones too
  /// (spec §10.270).
  List<String> get everyLook => lookList;

  /// The look chosen: [lookOff] with the correction off.
  String get look => _color ? _profile : lookOff;

  set look(String name) {
    if (name == lookOff) {
      colorChecked = false;
    } else if (colorProfileList.contains(name)) {
      colorChecked = true;
      colorProfile = name;
    }
  }

  // -- styles and each photo's own colour (spec §10.261) --------------------

  /// The style laid over a photo's correction for the run; `null` for
  /// none. Kept for the run of the app only.
  String? get colorStyle => _style;
  String? _style;

  set colorStyle(String? name) {
    final next = colorStyleNamed(name)?.name;
    if (next != _style) {
      _style = next;
      notifyListeners();
      unawaited(_compose());
    }
  }

  /// How strongly the style is laid over, 0 to 1.
  double get colorStyleStrength => _styleStrength;
  double _styleStrength = 1.0;

  set colorStyleStrength(double value) {
    final next = value.clamp(0.0, 1.0);
    if (next != _styleStrength) {
      _styleStrength = next;
      notifyListeners();
      if (_style != null) {
        unawaited(_compose());
      }
    }
  }

  // The profile of [values] as the picture shown is corrected with: a
  // video's frame sharpened as the run will sharpen the video (spec
  // §10.273), not by the profile's photo sharpness.
  ColorProfile _shownProfile(Map<String, Object?>? values) {
    final map = (values ?? const {}).cast<String, dynamic>();
    return ColorProfile.fromMap(
      _videoPath == null
          ? map
          // A video's own sharpness, and no adjustment by hand of a
          // photo's on it (spec §10.279).
          : {
              ...map,
              'sharpness': _videoSharpness.amount,
              adjustSharpnessKey: 0.0,
              adjustDehazeKey: 0.0,
            },
    );
  }

  /// How much a video is sharpened after its colour (spec §10.273).
  VideoSharpness get videoSharpness => _videoSharpness;
  VideoSharpness _videoSharpness = VideoSharpness.normal;

  set videoSharpness(VideoSharpness value) {
    if (value == _videoSharpness) {
      return;
    }
    _videoSharpness = value;
    _remember(videoSharpnessKey, value.id);
    notifyListeners();
    if (_videoPath != null) {
      // The profiles' pictures and rows made again too.
      _looksOf = null;
      _stripsOf = null;
      unawaited(_compose());
    }
  }

  /// Whether the page offers the video's sharpness: a video is shown.
  bool get videoSharpnessOffered => _frame != null && _videoPath != null;

  // -- adjustments by hand, kept with the profile (spec §10.275) ------------

  Map<String, ColorAdjust> _adjusts = {};

  /// Whether the page offers the adjustments: a picture is shown.
  bool get colorAdjustOffered => _frame != null;

  /// The profile the adjustments shown are for: the look of the picture
  /// shown (a photo's own where it has one); `null` with the correction
  /// off, which has nothing to adjust.
  String? get colorAdjustProfile {
    final look = shownChoice.look;
    return look == lookOff ? null : look;
  }

  /// The adjustments of the picture shown's profile.
  ColorAdjust get colorAdjust =>
      _adjusts[colorAdjustProfile] ?? ColorAdjust.none;

  /// The adjustments kept for the profile [name].
  ColorAdjust colorAdjustOf(String name) => _adjusts[name] ?? ColorAdjust.none;

  /// [slider] moved to [value] (-1 to 1) for the picture shown's profile:
  /// the picture corrected again. While the slider is still held
  /// ([settled] false) nothing more; let go, the adjustments are kept in
  /// the settings and the profiles' small pictures made again.
  void setColorAdjust(
    ColorAdjustSlider slider,
    double value, {
    bool settled = true,
  }) => _setColorAdjust(colorAdjust.withValue(slider, value), settled);

  /// The picture shown's profile as it is again: no adjustment.
  void resetColorAdjust() => _setColorAdjust(ColorAdjust.none, true);

  void _setColorAdjust(ColorAdjust next, bool settled) {
    final name = colorAdjustProfile;
    if (name == null) {
      return;
    }
    final changed = next != colorAdjust;
    if (changed) {
      if (next.isNone) {
        _adjusts.remove(name);
      } else {
        _adjusts[name] = next;
      }
      notifyListeners();
      unawaited(_compose());
    }
    if (settled && (changed || _adjustsUnkept)) {
      _adjustsUnkept = false;
      _remember(colorAdjustKey, colorAdjustsSaved(_adjusts));
      // The Review page's pictures and the profiles' made again.
      review.clear();
      reviewLarge.clear();
      _looksOf = null;
      _stripsOf = null;
      unawaited(_makeLooks());
    } else if (changed) {
      _adjustsUnkept = true;
    }
  }

  // Whether a slider was moved and not let go yet.
  bool _adjustsUnkept = false;

  /// The styles a photo can take, after "None".
  List<String> get styleList => [colorStyleNone, ...colorStyleNames];

  /// Whether the page offers the styles: a photo is shown (a video has
  /// the profiles alone, owner 2026-12-23).
  bool get stylesOffered => _frame != null && _videoPath == null;

  /// What the run gives every photo without a choice of its own.
  PhotoChoice get runChoice =>
      (look: look, style: _style, strength: _styleStrength);

  // The photos given a colour of their own on the Review page.
  final _ownChoices = <String, PhotoChoice>{};

  /// The picture shown: its file.
  String? get shownPath => _shownPath;
  String? _shownPath;

  /// The colour of the photo at [path]: its own, or the run's.
  PhotoChoice choiceFor(String path) => _ownChoices[path] ?? runChoice;

  /// Whether the photo at [path] has something of its own: a colour,
  /// adjustments by hand or a part kept (spec §10.261, §10.281).
  bool hasOwnChoice(String path) =>
      _ownChoices.containsKey(path) ||
      _ownAdjusts.containsKey(path) ||
      _ownCuts.containsKey(path);

  /// How many of [reviewPhotos] have something of their own.
  int get ownChoiceCount => reviewPhotos.where(hasOwnChoice).length;

  /// Whether the photo shown has something of its own.
  bool get shownHasOwn {
    final path = _shownPath;
    return path != null && _videoPath == null && hasOwnChoice(path);
  }

  // -- a photo's own adjustments and part kept (spec §10.281) ---------------

  final _ownAdjusts = <String, ColorAdjust>{};
  final _ownCuts = <String, PictureCut>{};

  /// The adjustments by hand of the photo at [path]: its own, else those
  /// of its look's profile.
  ColorAdjust adjustFor(String path) =>
      _ownAdjusts[path] ?? colorAdjustOf(choiceFor(path).look);

  /// Whether the photo at [path] has adjustments of its own.
  bool hasOwnAdjust(String path) => _ownAdjusts.containsKey(path);

  /// The photos at [paths] given the adjustments [adjust] of their own; a
  /// photo whose look's profile has just those has none.
  void setOwnAdjust(Iterable<String> paths, ColorAdjust adjust) {
    for (final path in paths) {
      if (adjust == colorAdjustOf(choiceFor(path).look)) {
        _ownAdjusts.remove(path);
      } else {
        _ownAdjusts[path] = adjust;
      }
    }
    notifyListeners();
    unawaited(_compose());
  }

  /// The photo at [path] takes its profile's adjustments again.
  void clearOwnAdjust(String path) {
    if (_ownAdjusts.remove(path) != null) {
      notifyListeners();
      unawaited(_compose());
    }
  }

  /// The part kept of the photo at [path]: its own, else the whole photo.
  PictureCut cutFor(String path) => _ownCuts[path] ?? const PictureCut();

  /// The photos at [paths] written as the part [cut] of them; the whole
  /// photo is no part of its own.
  void setOwnCut(Iterable<String> paths, PictureCut cut) {
    for (final path in paths) {
      if (cut.whole || cut.shape == ShareShape.portraitBars) {
        _ownCuts.remove(path);
      } else {
        _ownCuts[path] = cut;
      }
    }
    notifyListeners();
  }

  /// The colour of the picture shown: a photo's own, else the run's.
  PhotoChoice get shownChoice {
    final path = _shownPath;
    final own = path == null || _videoPath != null ? null : _ownChoices[path];
    return own ?? runChoice;
  }

  /// The photo shown has a colour of its own: its choice; `null` else.
  PhotoChoice? get shownOwnChoice {
    final path = _shownPath;
    return path == null || _videoPath != null ? null : _ownChoices[path];
  }

  /// The photos at [paths] given [choice] of their own; a photo whose
  /// choice is the run's has none.
  void setOwnChoice(Iterable<String> paths, PhotoChoice given) {
    // No style without a correction.
    final choice = given.look == lookOff
        ? (look: lookOff, style: null, strength: given.strength)
        : given;
    final run = runChoice;
    for (final path in paths) {
      if (sameChoice(choice, run, offLook: lookOff)) {
        _ownChoices.remove(path);
      } else {
        _ownChoices[path] = choice;
      }
    }
    notifyListeners();
    unawaited(_compose());
  }

  /// The photo at [path] takes the run's colour again.
  void clearOwnChoice(String path) {
    final had = hasOwnChoice(path);
    _ownChoices.remove(path);
    _ownAdjusts.remove(path);
    _ownCuts.remove(path);
    if (had) {
      notifyListeners();
      unawaited(_compose());
    }
  }

  /// Every photo takes the run's colour again (the Review page's "Reset
  /// All").
  void clearOwnChoices() {
    if (_ownChoices.isNotEmpty ||
        _ownAdjusts.isNotEmpty ||
        _ownCuts.isNotEmpty) {
      _ownChoices.clear();
      _ownAdjusts.clear();
      _ownCuts.clear();
      notifyListeners();
      unawaited(_compose());
    }
  }

  /// [choice] for every photo: the run's, and no photo keeps its own.
  /// With [adjust] those adjustments too, as the look's profile's (kept
  /// in the settings, as the Color page's sliders'); a part kept of a
  /// photo stays that photo's.
  void useForAll(PhotoChoice choice, {ColorAdjust? adjust}) {
    _ownChoices.clear();
    _ownAdjusts.clear();
    if (adjust != null &&
        choice.look != lookOff &&
        adjust != colorAdjustOf(choice.look)) {
      if (adjust.isNone) {
        _adjusts.remove(choice.look);
      } else {
        _adjusts[choice.look] = adjust;
      }
      _remember(colorAdjustKey, colorAdjustsSaved(_adjusts));
      review.clear();
      reviewLarge.clear();
      _looksOf = null;
      _stripsOf = null;
      unawaited(_makeLooks());
    }
    _style = colorStyleNamed(choice.style)?.name;
    _styleStrength = choice.strength.clamp(0.0, 1.0);
    if (look != choice.look) {
      look = choice.look;
    } else {
      notifyListeners();
      unawaited(_compose());
    }
  }

  /// The photos the Review page shows: the picked files that are photos,
  /// one of each RAW + JPEG pair, the one the run takes.
  /// A folder as the source gives its photos, as the run takes them (a
  /// phone's picks are such a folder, owner, 2026-12-23).
  List<String> get reviewPhotos {
    if (!identical(_reviewOf, _sourceFiles) || _reviewFolder != _source) {
      _reviewOf = _sourceFiles;
      _reviewFolder = _source;
      _reviewPhotos = [
        for (final file in _reviewSource())
          if (!_videoSuffixes.contains(p.extension(file).toLowerCase())) file,
      ];
    }
    return _reviewPhotos;
  }

  List<String> _reviewSource() {
    if (_sourceFiles.isNotEmpty) {
      return settledPairs(_sourceFiles).files;
    }
    final folder = _source.trim();
    if (folder.isEmpty || !FileSystemEntity.isDirectorySync(folder)) {
      return const [];
    }
    try {
      return settledPairs(batchFiles(folder)).files;
    } on FileSystemException {
      return const [];
    }
  }

  List<String>? _reviewOf;
  String? _reviewFolder;
  List<String> _reviewPhotos = const [];

  /// Whether the Review page is offered: two photos or more picked.
  bool get reviewOffered => reviewPhotos.length > 1;

  /// The small pictures of the Review page.
  late final ReviewPictures review;

  /// The longer side of the Review page's pictures, in pixels.
  static const reviewSide = 480;

  /// The pictures of the Review page's photo shown large (owner on the
  /// Mac, 2026-12-26: the small one enlarged was "very low" in
  /// resolution; spec §10.277 (e)): a few, made when one is looked at.
  late final ReviewPictures reviewLarge;

  /// The longer side of the photo shown large, in pixels.
  static const reviewLargeSide = 2400;

  Future<RgbImage?> _readSmall(String path) => _readSized(path, reviewSide);

  // The photo at [path] with [side] across; `null` when it cannot be read.
  Future<RgbImage?> _readSized(String path, int side) async {
    final small = side <= reviewSide;
    final quick = photoThumbReader;
    if (quick != null && !isRawPath(path)) {
      // The system's small picture, where it has one.
      final read = await quick(path, side);
      if (read != null) {
        return read;
      }
    }
    try {
      final codec = await ui.instantiateImageCodec(
        await photoBytes(path, thumb: small, preview: !small),
        targetWidth: side,
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      try {
        return await _rgbOf(image);
      } finally {
        image.dispose();
      }
    } on Object {
      return null;
    }
  }

  Future<RgbImage> _correctSmall(RgbImage small, String look) =>
      _correctOwnSmall(small, look, null);

  // What tells a photo's pictures apart from the same look's of the
  // others: its own adjustments.
  String _ownVariant(String path, String look) {
    final own = _ownAdjusts[path];
    return own == null
        ? ''
        : [
            for (final slider in ColorAdjustSlider.values)
              own.valueOf(slider).toStringAsFixed(3),
          ].join(' ');
  }

  Future<RgbImage> _correctOwnSmall(
    RgbImage small,
    String look,
    String? path,
  ) async {
    final job = (
      ColorProfile.fromMap(
        (_valuesFor(path, look) ?? const {}).cast<String, dynamic>(),
      ),
      small,
    );
    return _isAuto(look)
        ? (await compute(autoCorrectedJob, job)).$1
        : await _correct(job);
  }

  /// The frame shown as the profile chosen makes it, with the style
  /// [name] laid over it at full strength, small; `null` until made.
  ui.Image? styleImage(String name) => _styleLooks[name];
  final _styleLooks = <String, ui.Image>{};
  // The small corrected frames the styles are laid over, by look.
  final _lookRgb = <String, RgbImage>{};
  String? _styleLooksOf;
  int _styleTicket = 0;

  Future<void> _makeStyleLooks() async {
    // Never while the page builds: it may be what asked.
    await Future<void>.value();
    if (_disposed) {
      return;
    }
    final base = _lookRgb[shownChoice.look];
    final key = '${shownChoice.look} ${identityHashCode(base)}';
    if (!_wantLooks || key == _styleLooksOf) {
      return;
    }
    if (base == null) {
      // Not made yet for the frame shown: the last frame's go.
      if (_styleLooks.isNotEmpty) {
        final old = [..._styleLooks.values];
        _styleLooks.clear();
        notifyListeners();
        for (final image in old) {
          image.dispose();
        }
      }
      return;
    }
    _styleLooksOf = key;
    final ticket = ++_styleTicket;
    final made = <String, ui.Image>{};
    for (final name in colorStyleNames) {
      final style = colorStyleNamed(name)!;
      made[name] = await imageOfRgb(
        RgbImage(base.width, base.height, applyColorStyle(base.rgb, style)),
      );
    }
    if (ticket != _styleTicket || _disposed) {
      for (final image in made.values) {
        image.dispose();
      }
      return;
    }
    final old = [..._styleLooks.values];
    _styleLooks
      ..clear()
      ..addAll(made);
    notifyListeners();
    for (final image in old) {
      image.dispose();
    }
  }

  // A photo's own choice as the run takes it.
  PhotoColor _photoColorOf(PhotoChoice choice, String path) {
    final off = choice.look == lookOff;
    return PhotoColor(
      profileName: choice.look,
      profile: off
          ? null
          : ColorProfile.fromMap(
              (_valuesFor(path, choice.look) ?? const {})
                  .cast<String, dynamic>(),
            ),
      auto: !off && _isAuto(choice.look),
      style: choice.style,
      styleStrength: choice.strength,
    );
  }

  // -- a video's profiles at its start, middle and end ------------------------

  /// The video shown at a tenth, half and nine tenths of its length as
  /// the profile [name] corrects each of those frames, small; `null`
  /// until made (spec §10.261).
  List<ui.Image>? videoStrip(String name) => _strips[name];
  final _strips = <String, List<ui.Image>>{};
  // The video the strips were last made for, and the one they show.
  String? _stripsOf;
  String? _stripsVideo;
  int _stripsTicket = 0;

  /// How many frames a strip has.
  static const stripFrames = 3;

  /// Where in a video of [seconds] the strips' frames are (owner,
  /// 2026-12-26; spec §10.261): a second in, half way, and a second
  /// before the end, so that the first and the last are not a fade or
  /// the camera being raised. A video shorter than 4 s: a quarter in,
  /// half way and three quarters.
  static List<double> stripTimes(double seconds) => seconds < 4
      ? [seconds / 4, seconds / 2, seconds * 3 / 4]
      : [1, seconds / 2, seconds - 1];

  Future<void> _makeStrips() async {
    final path = _videoPath;
    if (!_wantLooks || path == null || path == _stripsOf || _playing) {
      return;
    }
    _stripsOf = path;
    final ticket = ++_stripsTicket;
    final made = <String, List<ui.Image>>{};
    try {
      // Asked for while the page builds: what it shows changes after.
      final tools = await engine();
      if (ticket != _stripsTicket || _disposed) {
        return;
      }
      if (_stripsVideo != path) {
        // Another video: the last one's frames are not shown meanwhile.
        _stripsVideo = path;
        final old = [for (final strip in _strips.values) ...strip];
        _strips.clear();
        notifyListeners();
        for (final image in old) {
          image.dispose();
        }
      }
      final seconds = _scrubMax / (_fps > 0 ? _fps : 30);
      final width = lookSide;
      final height = math.max(1, (lookSide * _viewH / _viewW).round());
      final frames = <RgbImage>[];
      for (final at in stripTimes(seconds)) {
        final frame = await tools.frameAt(path, at, width, height);
        if (ticket != _stripsTicket || _disposed) {
          return;
        }
        if (frame == null) {
          // Asked again with the next frame shown.
          _stripsOf = null;
          return;
        }
        frames.add(frame);
      }
      for (final name in everyLook) {
        if (ticket != _stripsTicket || _disposed) {
          break;
        }
        final strip = <ui.Image>[];
        for (final frame in frames) {
          // A video under Auto takes the profile Auto starts from (spec
          // §10.119 (b)); each frame is analysed by itself, as the run
          // analyses the video every two seconds.
          final done = name == lookOff
              ? frame
              : await _correct((_shownProfile(_valuesOf(name)), frame));
          strip.add(await imageOfRgb(done));
        }
        made[name] = strip;
      }
    } on Object {
      // A strip that cannot be made is shown without its pictures.
    }
    if (ticket != _stripsTicket || _disposed) {
      for (final strip in made.values) {
        for (final image in strip) {
          image.dispose();
        }
      }
      return;
    }
    final old = [for (final strip in _strips.values) ...strip];
    _strips
      ..clear()
      ..addAll(made);
    notifyListeners();
    for (final image in old) {
      image.dispose();
    }
  }

  /// Whether the small pictures of the looks are made (the page asks
  /// for them; spec §10.206, §10.223). Off, nothing is worked out.
  bool get wantLooks => _wantLooks;
  bool _wantLooks = false;

  set wantLooks(bool value) {
    if (value == _wantLooks) {
      return;
    }
    _wantLooks = value;
    if (value) {
      unawaited(_makeLooks());
    }
  }

  /// The frame shown as the look [name] makes it, small; `null` until
  /// it is made.
  ui.Image? lookImage(String name) => _looks[name];

  final _looks = <String, ui.Image>{};
  ui.Image? _looksOf;
  int _looksTicket = 0;

  /// The longer side of a look's small picture, in pixels.
  static const lookSide = 128;

  Future<void> _makeLooks() async {
    final frame = _frame;
    if (!_wantLooks ||
        _playing ||
        frame == null ||
        identical(_looksOf, frame)) {
      return;
    }
    unawaited(_makeStrips());
    final ticket = ++_looksTicket;
    _looksOf = frame;
    final made = <String, ui.Image>{};
    final rgbs = <String, RgbImage>{};
    try {
      final scale = lookSide / math.max(frame.width, frame.height);
      final width = math.max(1, (frame.width * scale).round());
      final height = math.max(1, (frame.height * scale).round());
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawImageRect(
        frame,
        ui.Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      final small = await picture.toImage(width, height);
      picture.dispose();
      made[lookOff] = small;
      final data = await small.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data != null) {
        final rgba = data.buffer.asUint8List();
        final rgb = Uint8List(width * height * 3);
        for (var i = 0, o = 0; o < rgb.length; i += 4, o += 3) {
          rgb[o] = rgba[i];
          rgb[o + 1] = rgba[i + 1];
          rgb[o + 2] = rgba[i + 2];
        }
        final sample = RgbImage(width, height, rgb);
        rgbs[lookOff] = sample;
        // Every profile's: a computer shows them all (spec §10.223).
        for (final name in everyLook.skip(1)) {
          if (ticket != _looksTicket || _disposed) {
            break;
          }
          final auto = _isAuto(name);
          final job = (_shownProfile(_valuesOf(name)), sample);
          // A photo as Auto would choose for it; a video takes the
          // profile Auto starts from (spec §10.119 (b)).
          final done = auto && _videoPath == null
              ? (await compute(autoCorrectedJob, job)).$1
              : await _correct(job);
          rgbs[name] = done;
          made[name] = await _imageOf(done);
        }
      }
    } on Object {
      // A look that cannot be made is shown without its picture.
    }
    if (ticket != _looksTicket || _disposed) {
      for (final image in made.values) {
        image.dispose();
      }
      return;
    }
    final old = [..._looks.values];
    _looks
      ..clear()
      ..addAll(made);
    _lookRgb
      ..clear()
      ..addAll(rgbs);
    notifyListeners();
    for (final image in old) {
      image.dispose();
    }
    unawaited(_makeStyleLooks());
  }

  /// The preview frame, colour corrected when that is on, with the
  /// overlays drawn for the matched sample (a made-up one without a dive,
  /// so that they show).
  Future<void> _compose() async {
    final frame = _frame;
    final ticket = ++_composeTicket;
    if (frame == null) {
      notifyListeners();
      return;
    }
    unawaited(_makeLooks());
    unawaited(_makeStyleLooks());
    // Copies of its own: a scrub may replace the frame meanwhile.
    final plain = frame.clone();
    final original = frame.clone();
    ui.Image base;
    try {
      base = await _coloured(frame, plain);
    } on Object {
      // A frame that cannot be corrected is shown as it is.
      base = plain.clone();
    } finally {
      plain.dispose();
    }
    // A comparison: the original on one side, as the run writes it (a
    // wipe is shown as it stands half way).
    final compared = compareChoice;
    if (compared != null) {
      try {
        final split = await _split(original, base, compared.kind);
        base.dispose();
        base = split;
      } on Object {
        // Shown without the split.
      }
    }
    original.dispose();
    ui.Image composed;
    try {
      // "Overlays" off on a video: the still frame without them too (owner
      // on Windows, 2026-12-18; spec §10.221). The run still writes them.
      final layers = _videoPath != null && !_playOverlays
          ? const <HudLayerSource>[]
          : _layers();
      composed = layers.isEmpty
          ? base.clone()
          : await (await engine()).overlaid(
              base,
              layers,
              // Made-up values to place the overlays by while no dive is
              // matched.
              _dive != null
                  ? _waypoint
                  : _waypoint ??
                        Waypoint(
                          timestamp: _now(),
                          timeSinceStart: 0,
                          depth: 10.5,
                          temp: 22.0,
                        ),
              _dive?.waypoints,
            );
    } on Object {
      composed = base.clone();
    } finally {
      base.dispose();
    }
    if (ticket != _composeTicket || _disposed) {
      composed.dispose();
      return;
    }
    _preview?.dispose();
    _preview = composed;
    notifyListeners();
  }

  int? _selected;

  /// The overlay selected on the preview.
  PlacedOverlay? get selectedOverlay =>
      overlays.where((o) => o.id == _selected).firstOrNull;

  Future<void> removeOverlayAt(int index) async {
    if (index < 0 || index >= overlays.length) {
      return;
    }
    final removed = overlays.removeAt(index);
    if (removed.id == _selected) {
      _selected = null;
    }
    _persistOverlays();
    await _compose();
  }

  _Drag? _drag;

  /// The pointer went down at ([x], [y]) on the preview frame; [handle] is
  /// the handles' reach there, in frame pixels.
  void pressAt(double x, double y, double handle) {
    final selected = selectedOverlay;
    if (selected != null) {
      final box = boxOf(selected);
      if (box != null) {
        for (final MapEntry(key: corner, value: (cx, cy)) in cornerPoints(
          box,
        ).entries) {
          if ((x - cx).abs() <= handle && (y - cy).abs() <= handle) {
            final (anchorX, anchorY) = cornerPoints(
              box,
            )[_oppositeCorner[corner]]!;
            final (x0, y0, x1, y1) = box;
            _drag = _Drag.resize(
              selected.id,
              corner,
              anchorX,
              anchorY,
              math.max(
                1,
                math.sqrt(math.pow(x1 - x0, 2) + math.pow(y1 - y0, 2)),
              ),
              selected.scale,
              (x1 - x0).toDouble(),
              (y1 - y0).toDouble(),
            );
            notifyListeners();
            return;
          }
        }
      }
    }
    // A watermark lies above the overlays.
    if (_pressMark(x, y)) {
      return;
    }
    for (final overlay in overlays.reversed) {
      final box = boxOf(overlay);
      if (box == null) {
        continue;
      }
      final (x0, y0, x1, y1) = box;
      if (x0 - 0.5 <= x && x <= x1 + 0.5 && y0 - 0.5 <= y && y <= y1 + 0.5) {
        _selected = overlay.id;
        _drag = _Drag.move(overlay.id, x, y, overlay.x, overlay.y);
        notifyListeners();
        return;
      }
    }
    _selected = null;
    _drag = null;
    _markDrag = null;
    notifyListeners();
  }

  /// The pointer moved to ([x], [y]) on the preview frame.
  void dragTo(double x, double y) {
    if (_markDrag case final mark?) {
      _dragMark(mark, x, y);
      return;
    }
    final drag = _drag;
    final overlay = overlays.where((o) => o.id == drag?.id).firstOrNull;
    if (drag == null || overlay == null) {
      return;
    }
    double clamp(double v) => v.clamp(-0.5, 1.5);
    if (!drag.resize) {
      overlay
        ..x = clamp(drag.origX + (x - drag.startX) / _viewW)
        ..y = clamp(drag.origY + (y - drag.startY) / _viewH);
    } else {
      final diag = math.sqrt(
        math.pow(x - drag.anchorX, 2) + math.pow(y - drag.anchorY, 2),
      );
      final factor = math.max(0.05, diag / drag.origDiag);
      overlay.scale = math.max(0.1, drag.origScale * factor);
      final anchor = _oppositeCorner[drag.corner]!;
      final newW = drag.origW * factor;
      final newH = drag.origH * factor;
      final x0 = anchor.contains('right') ? drag.anchorX - newW : drag.anchorX;
      final y0 = anchor.contains('bottom') ? drag.anchorY - newH : drag.anchorY;
      overlay
        ..x = clamp(x0 / _viewW)
        ..y = clamp(y0 / _viewH);
    }
    notifyListeners();
    // The overlay follows the box (owner, 2026-11-19: the box ran ahead
    // of the overlay, which was drawn again only when let go).
    unawaited(_composeWhileDragged());
  }

  // Drawn again while the drag goes on: one drawing at a time, then once
  // more with where the overlay is by then.
  bool _composing = false;
  bool _composeWanted = false;

  Future<void> _composeWhileDragged() async {
    _composeWanted = true;
    if (_composing) {
      return;
    }
    _composing = true;
    try {
      while (_composeWanted && dragging && !_disposed) {
        _composeWanted = false;
        await _compose();
      }
    } finally {
      _composing = false;
    }
  }

  /// Whether an overlay is being moved or resized, or a watermark moved.
  bool get dragging => _drag != null || _markDrag != null;

  /// The pointer went up: the new place is drawn and kept.
  Future<void> release() async {
    if (_markDrag != null) {
      _markDrag = null;
      notifyListeners();
      await _compose();
      return;
    }
    if (_drag != null) {
      _drag = null;
      _persistOverlays();
      await _compose();
    }
  }

  // -- the overlay picker ----------------------------------------------------

  /// Brand, dive computer, page and tank setup over the template trees.
  late final TemplatePicker picker = TemplatePicker(
    templates,
    tempDir: tempDir,
    templateBytes: templateBytes,
    relist: relistTemplates,
  );

  /// The picker as "Add Overlay" opens it: on the page added last time,
  /// also after a restart (Python starts at the first brand each time;
  /// spec §10.62).
  void openPicker() => picker.restore(config.fields()[overlayChoiceField]);

  /// Adds the picked page as an overlay, at the bottom left of the
  /// preview. False with the picker's error set when there is no layout
  /// for the choice.
  Future<bool> addPickedOverlay() async {
    final picked = await picker.materialize(_overlayCopyPrefix);
    if (picked == null) {
      return false;
    }
    _remember(overlayChoiceField, picker.choice);
    final layoutPath = picked.layoutPath;
    _layouts.remove(layoutPath);
    // Seeded at the bottom left; dragged from there. Its size is the
    // computer's own beside the others' (spec §10.100).
    final manifest = picked.manifest;
    final skinSize = _layout(layoutPath)?.skinSize;
    final scale = trueSizeScale(
      widthMm: pictureWidthMm(picked.brand, picked.computer, manifest),
      layout: picked.layout,
      skinSize: skinSize,
    );
    final box = overlayPixelBox(
      picked.layout,
      0,
      0,
      scale,
      _viewW.toInt(),
      _viewH.toInt(),
      skinSize: skinSize,
    );
    final seedH = _viewH == 0 ? 0.0 : (box.$4 - box.$2) / _viewH.toInt();
    // The transparency chosen last for this page, here or in the Overlay
    // Generator (spec §10.260).
    final remembered = rememberedBackground(config, picker.choice);
    final background =
        remembered != null &&
            remembered < 1 &&
            setOverlayBackgroundFile(layoutPath, remembered)
        ? remembered
        : 1.0;
    _layouts.remove(layoutPath);
    overlays.add(
      PlacedOverlay(
        id: _nextId++,
        layoutPath: layoutPath,
        label: picker.shortLabel,
        choice: picker.choice,
        y: math.max(0, 1 - seedH),
        scale: scale,
        background: background,
      ),
    );
    _persistOverlays();
    await _compose();
    return true;
  }

  // -- the clock offset --------------------------------------------------------

  String get offsetSecondsText => formatOffset(_offsetSeconds);

  /// The offset in force in a few words, for a row that hides the
  /// controls.
  String get offsetSummary =>
      _mediaShiftSeconds == 0 ? 'None' : formatOffset(_mediaShiftSeconds);

  /// The offset in force, under the controls; empty without one.
  String get offsetText {
    final total = _mediaShiftSeconds;
    return total == 0
        ? ''
        : "${formatOffset(total)} added to every file's time before it is "
              'matched to the log';
  }

  /// A previewed file with a date and at least one dive loaded.
  bool get canSync => _creationDate != null && _dives.isNotEmpty;

  Future<void> setOffsetHours(int value) async {
    if (value == _offsetHours) {
      return;
    }
    _offsetHours = value;
    _remember(offsetHoursField, value);
    await _offsetChanged();
  }

  Future<void> nudgeOffset(double seconds) =>
      _setOffsetSeconds(_offsetSeconds + seconds);

  Future<void> resetOffset() => _setOffsetSeconds(0);

  Future<void> _setOffsetSeconds(double seconds) async {
    _offsetSeconds = seconds;
    _remember(offsetSecondsField, seconds);
    await _offsetChanged();
  }

  Future<void> _offsetChanged() async {
    await _match();
    await _compose();
  }

  /// The computer in the previewed frame shows dive time [text] ("12:34"):
  /// the seconds are set so that this frame lands on that moment of the
  /// dive. False, with the reason in the status, when that cannot be.
  Future<bool> syncToDiveTime(String text) async {
    final seconds = parseDiveTime(text);
    if (seconds == null) {
      _setStatus("Not a dive time: '$text' (use mm:ss)");
      return false;
    }
    final created = _creationDate;
    if (created == null) {
      _setStatus(
        'Select a source first - the offset is between its clock and the '
        "computer's",
      );
      return false;
    }
    // The matched dive; with none at this time, the one that starts
    // nearest.
    final start = _dive?.startTime ?? _dives.index.nearest(_matchTime())?.start;
    if (start == null) {
      _setStatus('Select a dive logs folder first');
      return false;
    }
    final onComputer = start.add(
      Duration(microseconds: (seconds * 1e6).round()),
    );
    final onCamera = created.add(
      Duration(microseconds: ((_offsetHours * 3600 + _elapsed) * 1e6).round()),
    );
    await _setOffsetSeconds(
      onComputer.difference(onCamera).inMicroseconds / 1e6,
    );
    _setStatus(
      'Synced: this frame is dive time ${text.trim()} - clock offset '
      '${formatOffset(_mediaShiftSeconds)}',
    );
    return true;
  }

  // -- the run ---------------------------------------------------------------

  String _status = idleStatus;
  bool _running = false;
  int _total = 0;
  int _done = 0;
  final List<String> _active = [];
  final Map<String, double> _filePercent = {};
  final List<String> _messages = [];
  Timer? _ticker;

  String get statusText => _status;

  /// The file the last run wrote, when it wrote one and no more, into a
  /// folder (not a phone's album); `null` otherwise, and from the next
  /// run's start.
  String? get writtenFile => _written;
  String? _written;

  /// The file written is no longer where the run put it: the page moves
  /// a run's results into Photos on a Mac, and there is then no file to
  /// open or folder to show (owner, 2026-12-02: "Open" failed there).
  void forgetWritten() {
    if (_written != null) {
      _written = null;
      notifyListeners();
    }
  }

  bool get isRunning => _running;
  int get filesDone => _done;
  int get filesTotal => _total;
  List<String> get activeFiles => List.unmodifiable(_active);

  /// The file in progress the page names: of the files worked on at once
  /// the one begun first.
  String? get currentFile => _active.firstOrNull;

  /// How far [currentFile] is, 0 to 1; `null` when it has not said (a
  /// photo says nothing until it is done).
  double? get currentFileFraction {
    final percent = _filePercent[currentFile];
    return percent == null ? null : (percent / 100).clamp(0.0, 1.0);
  }

  /// The run's warnings and errors, a line each.
  List<String> get messages => List.unmodifiable(_messages);

  double get overallFraction => _total == 0 ? 0 : _done / _total;

  /// The whole batch's encoding: each file's last percent (100 once it
  /// ended) over all files.
  double get currentFraction => _total == 0
      ? 0
      : math.min(
          1,
          _filePercent.values.fold<double>(0, (a, b) => a + b) / (_total * 100),
        );

  /// "Elapsed 4:12 · about 9:30 left": the time left is the run's own
  /// estimate (spec §10.97), by the files' sizes and their pace.
  String get timingText => timer.textWithLeft(_estimate?.remaining());

  RunEstimate? _estimate;

  // The run's files by name with their work: a file's size; for a
  // comparison every video the same, as each gives its ten seconds.
  Map<String, RunFile> _runFiles() {
    final sameVideos = _color && compareChoice != null;
    final files = <String, RunFile>{};
    for (final file in _sourceList() ?? const <String>[]) {
      final video = _videoSuffixes.contains(p.extension(file).toLowerCase());
      double weight;
      try {
        weight = video && sameVideos ? 1 : File(file).lengthSync().toDouble();
      } on FileSystemException {
        continue;
      }
      files[p.basename(file)] = (weight: weight, video: video);
    }
    return files;
  }

  void _setStatus(String text) {
    _status = text;
    AppLog.note('Color', text);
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
      _setStatus('Stopping…');
      await (await engine()).stop();
      return;
    }
    if (!hasSource || _output.trim().isEmpty) {
      _setStatus(
        'Nothing to run: select a source file or folder and an output first.',
      );
      return;
    }
    if (!gate.enter(colorPage, stop: _stopForClosing)) {
      return;
    }
    _stopPlaying();
    _running = true;
    _written = null;
    _runShownTicket++;
    _runShown?.dispose();
    _runShown = null;
    _runShownName = null;
    _stopRequested = false;
    _total = 0;
    _done = 0;
    _active.clear();
    _filePercent.clear();
    _estimate = null;
    _messages.clear();
    _drag = null;
    _status = 'Starting…';
    AppLog.note(
      'Color',
      'Run: ${_sourceList()?.length ?? 0} files, colour '
          '${_color ? _profile : 'off'}, ${overlays.length} overlays, size '
          '$_outputSize, $pictureText, part: $partText, into '
          // The folder's name only: a report carries no one's home path.
          '${p.basename(_output).startsWith('uwmedia_photos_out_') ? 'Photos' : 'the folder ${p.basename(_output)}'}',
    );
    timer.start();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
    notifyListeners();

    final pattern = filenameFormatPresets
        .where((preset) => preset.$1 == _filenameFormat)
        .firstOrNull
        ?.$2;
    final profile = _profileValues;
    var ok = false;
    try {
      final tools = await engine();
      if (_stopRequested) {
        // Stop came while the tools were looked for.
        throw const RunStopped();
      }
      final results = await tools.run(
        ColorBatchSettings(
          source: _source.trim(),
          // The picked files that are still there, as the page counts
          // them; when none is, all of them, so that the run names one.
          sourceFiles: switch (_sourceFiles
              .where((file) => File(file).existsSync())
              .toList()) {
            [] => _sourceFiles,
            final there => there,
          },
          output: _output.trim(),
          logsDir: _logs.trim().isEmpty ? null : _logs.trim(),
          keptLogsDir: keptLogsDir,
          colorProfileName: _color ? _profile : null,
          // With the videos' sharpness (spec §10.273); photos keep their
          // profile's.
          colorProfile: _color
              ? ColorProfile.fromMap({
                  ...(profile ?? const {}).cast<String, dynamic>(),
                  'video_sharpness': _videoSharpness.amount,
                })
              : null,
          autoColor: _color && autoColor,
          overlays: [for (final o in overlays) o.instance],
          watermarks: _watermarkLayers(),
          outputSize: outputSizeChoice,
          compare: compareChoice,
          videoFormat: videoFormatOffered
              ? videoFormatIn(config.settings())
              : VideoFormat.hevc,
          parts: {
            if ((_runParts, _videoPath) case (final parts?, final video?))
              video: parts,
          },
          filenameFormat: pattern == null || pattern.isEmpty ? null : pattern,
          noOverwrite: _skipExisting,
          hwAccel: _hwAccel,
          mediaShiftSeconds: _mediaShiftSeconds,
          colorStyle: _style,
          colorStyleStrength: _styleStrength,
          photoColors: {
            for (final path in {..._ownChoices.keys, ..._ownAdjusts.keys})
              path: _photoColorOf(choiceFor(path), path),
          },
          photoCuts: {..._ownCuts},
        ),
        this,
      );
      final failed = results
          .where((r) => r.status == FileStatus.error)
          .toList();
      ok = failed.isEmpty;
      // One file written, where the engine says where: the page can open
      // it (0.2 fixing FIX10).
      final written = [
        for (final r in results)
          if (r.status == FileStatus.done) ?r.path,
      ];
      _written = ok && written.length == 1 ? written.single : null;
      final skipped = results
          .where((r) => r.status == FileStatus.skipped)
          .length;
      _status = ok
          ? 'Finished: ${results.length - skipped} done'
                '${skipped > 0 ? ', $skipped skipped' : ''}'
          : '${failed.length} of ${results.length} '
                'file${results.length != 1 ? 's' : ''} failed: '
                '${failed.map((f) => '${f.file} (${f.error})').join('; ')}';
    } on RunStopped {
      _status = 'Stopped';
    } on Exception catch (e) {
      _status = _reason(e);
    } finally {
      _ticker?.cancel();
      _ticker = null;
      _running = false;
      _active.clear();
      timer.stop(ok: ok);
      gate.leave(colorPage);
      notifyListeners();
      unawaited(_refreshSpace());
    }
  }

  @override
  void started(int total) {
    _total = total;
    _estimate = RunEstimate(timer.clock, _runFiles(), total: total);
    _setStatus('Starting — 0 of $total files…');
  }

  @override
  void active(String file) {
    _estimate?.begun(file);
    if (!_active.contains(file)) {
      _active.add(file);
      notifyListeners();
    }
  }

  @override
  @override
  void wrote(String path) {
    if (_videoSuffixes.contains(p.extension(path).toLowerCase())) {
      return;
    }
    // Read now: a phone's working copy is removed once it is saved.
    Uint8List bytes;
    try {
      bytes = File(path).readAsBytesSync();
    } on FileSystemException {
      return;
    }
    unawaited(_showWritten(bytes, p.basename(path)));
  }

  /// The last photo the run wrote, small, shown while the run goes on
  /// (spec §10.232); `null` before one is written.
  ui.Image? get runShown => _runShown;
  ui.Image? _runShown;

  /// Its file's name.
  String? get runShownName => _runShownName;
  String? _runShownName;
  int _runShownTicket = 0;

  Future<void> _showWritten(Uint8List bytes, String name) async {
    final ticket = ++_runShownTicket;
    ui.Image image;
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: previewWorkingWidth,
        allowUpscaling: false,
      );
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    } on Object {
      return;
    }
    if (ticket != _runShownTicket || _disposed) {
      image.dispose();
      return;
    }
    _runShown?.dispose();
    _runShown = image;
    _runShownName = name;
    notifyListeners();
  }

  @override
  void finished(int done, int total, FileResult result) {
    _done = done;
    _total = total;
    _active.remove(result.file);
    _filePercent[result.file] = 100;
    _estimate?.ended(result.file, counted: result.status == FileStatus.done);
    if (result.status == FileStatus.error) {
      _messages.add('${result.file}: ${result.error}');
      AppLog.note('Color', '${result.file}: ${result.error}');
      unawaited(_noteFacts(result.file));
    }
    _setStatus(
      done >= total
          ? 'Finished — last file: ${result.file}'
          : 'Processing — $done of $total files done…',
    );
  }

  // What a file that failed is, into the log (spec §10.76): a report
  // then says what kind of video the run could not take.
  Future<void> _noteFacts(String name) async {
    final path = _sourceList()
        ?.where((file) => p.basename(file) == name)
        .firstOrNull;
    if (path == null) {
      return;
    }
    try {
      final size = File(path).lengthSync();
      var facts = '$name: $size bytes';
      if (_videoSuffixes.contains(p.extension(path).toLowerCase())) {
        final tools = await engine();
        final (w, h) = await tools.dimensions(path);
        final video = await tools.videoFacts(path);
        facts +=
            ', $w x $h, ${video.fps.toStringAsFixed(2)} fps, '
            '${video.frames} frames';
      }
      AppLog.note('Color', facts);
    } on Object catch (e) {
      AppLog.note('Color', '$name: could not be looked at ($e)');
    }
  }

  @override
  void progress(String file, double percent) {
    _filePercent[file] = percent;
    _estimate?.progress(file, percent);
    if (_status.startsWith('Starting') && _done < _total) {
      _status = 'Processing — $_done of $_total files done…';
    }
    if (_total == 1) {
      _status = 'Processing: $file — ${pyFormatFixed(percent, 0)}%';
    }
    notifyListeners();
  }

  @override
  void message(String line) {
    _messages.add(line);
    AppLog.note('Color', line);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_running) {
      // A batch nobody watches any more is stopped.
      unawaited(engine().then((tools) => tools.stop()));
    }
    _ticker?.cancel();
    _sourceDates.dispose();
    _frame?.dispose();
    _preview?.dispose();
    _corrected?.dispose();
    _runShown?.dispose();
    for (final image in _looks.values) {
      image.dispose();
    }
    for (final image in _styleLooks.values) {
      image.dispose();
    }
    for (final strip in _strips.values) {
      for (final image in strip) {
        image.dispose();
      }
    }
    review.dispose();
    reviewLarge.dispose();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }
}

// A part beside the one chosen (spec §10.167): its place in the video,
// the following done in it (as the subject stage left it) and where its
// window rests.
class _PartWork {
  const _PartWork(
    this.clip, {
    required this.box,
    required this.at,
    required this.of,
    required this.track,
    required this.smoothness,
    required this.followed,
    required this.right,
    required this.frame,
    required this.cropAt,
    required this.cropAtY,
  });

  final ClipPart clip;
  final ui.Rect? box;
  final double? at;
  final String? of;
  final CropTrack track;
  final double smoothness;
  final Followed followed;
  final Set<(double, double)> right;
  final (int, int)? frame;
  final double cropAt;
  final double cropAtY;

  _PartWork withTrack(CropTrack track) => _PartWork(
    clip,
    box: box,
    at: at,
    of: of,
    track: track,
    smoothness: smoothness,
    followed: followed,
    right: right,
    frame: frame,
    cropAt: cropAt,
    cropAtY: cropAtY,
  );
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

/// A time of the part as the page says it: "0:05.0".
String partClock(double seconds) {
  final tenths = (seconds * 10).round();
  return '${tenths ~/ 600}:${(tenths ~/ 10 % 60).toString().padLeft(2, '0')}'
      '.${tenths % 10}';
}
