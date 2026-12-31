/// The Color page's batch on the desktop (Python `cli_main.py` as the page
/// starts it: `main` for a file or a folder, `process_single_file` for
/// each file, `_parallel_worker` for several at once): the dives of a
/// folder of logs, and every photo and video of the source colour
/// corrected, given its overlays for the dive of the moment it was taken,
/// or copied, each under the name the settings give, with its metadata
/// carried over.
///
/// The page starts the runs in the app instead of the CLI (spec §10.35).
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/color/auto_color.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/engine/compare.dart';
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart';
import 'package:uwmedia_app/core/engine/progress.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/engine/space_estimate.dart';
import 'package:uwmedia_app/core/engine/video_format.dart';
import 'package:uwmedia_app/core/engine/video_parts.dart';
import 'package:uwmedia_app/core/engine/written_note.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/metadata/media_dates.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/model/dive_choice.dart';
import 'package:uwmedia_app/core/naming/output_naming.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/desktop/color_run.dart';
import 'package:uwmedia_app/engine/desktop/exiftool.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/overlay_run.dart';
import 'package:uwmedia_app/engine/desktop/process_runner.dart';
import 'package:uwmedia_app/engine/desktop/stopped_output.dart';
import 'package:uwmedia_app/engine/desktop/wipe_run.dart';
import 'package:uwmedia_app/engine/dive_cache.dart';
import 'package:uwmedia_app/engine/dive_library.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart';
import 'package:uwmedia_app/engine/mobile_video_run.dart';
import 'package:uwmedia_app/engine/photo_run.dart';
import 'package:uwmedia_app/engine/raw_photo.dart';
import 'package:uwmedia_app/hud/hud_layer_stream.dart';
import 'package:uwmedia_app/hud/hud_painter.dart';

/// One overlay of the run: a layout file and where the user put it
/// (fractions of the frame, and a scale), as the page's overlay list and
/// Python's `--overlays-file` entries hold it.
class OverlayInstance {
  const OverlayInstance({
    required this.layoutPath,
    this.x = 0,
    this.y = 0,
    this.scale = 1,
  });

  factory OverlayInstance.fromJson(Map<String, dynamic> json) =>
      OverlayInstance(
        layoutPath: json['layout_path'] as String,
        x: (json['x'] as num? ?? 0).toDouble(),
        y: (json['y'] as num? ?? 0).toDouble(),
        scale: (json['scale'] as num? ?? 1).toDouble(),
      );

  final String layoutPath;
  final double x;
  final double y;
  final double scale;

  Map<String, Object?> toJson() => {
    'layout_path': layoutPath,
    'x': x,
    'y': y,
    'scale': scale,
  };

  OverlayInstance moved({double? x, double? y, double? scale}) =>
      OverlayInstance(
        layoutPath: layoutPath,
        x: x ?? this.x,
        y: y ?? this.y,
        scale: scale ?? this.scale,
      );
}

/// What the log says of the profile Auto chose for the photo [name].
String autoPhotoMessage(String name, AutoColor choice) =>
    '$name: $autoProfileName chose ${choice.summary}';

/// What a run says of a video under Auto.
String autoVideoMessage(String name) =>
    '$name: $autoProfileName chooses for photos; a video is corrected with '
    '$autoBaseProfileName.';

/// What the page asks of a run.
class ColorBatchSettings {
  const ColorBatchSettings({
    required this.source,
    required this.output,
    this.sourceFiles = const [],
    this.logsDir,
    this.keptLogsDir,
    this.colorProfileName,
    this.colorProfile,
    this.autoColor = false,
    this.overlays = const [],
    this.filenameFormat,
    this.noOverwrite = false,
    this.hwAccel = true,
    this.mediaShiftSeconds = 0,
    this.watermarks = const [],
    this.outputSize,
    this.parts = const {},
    this.compare,
    this.videoFormat = VideoFormat.hevc,
    this.colorStyle,
    this.colorStyleStrength = 1.0,
    this.photoColors = const {},
    this.photoCuts = const {},
  });

  /// The photos with a part kept of their own (the Review page, spec
  /// §10.281), by their source file; the others take the run's.
  final Map<String, PictureCut> photoCuts;

  /// The part kept of the photo [source]; `null` for the whole photo.
  PictureCut? photoCutOf(String source) {
    final cut = photoCuts[source] ?? outputSize?.pictureCut;
    return cut != null && cut.cuts ? cut : null;
  }

  /// The style laid over a photo's correction (spec §10.261), by
  /// [colorStyleStrength]; `null` for none. Videos have none.
  final String? colorStyle;
  final double colorStyleStrength;

  /// The photos with a colour of their own (the Review page, spec
  /// §10.261), by their source file; the others take the run's.
  final Map<String, PhotoColor> photoColors;

  /// The settings [source] is written with: the run's, or for a photo
  /// with a colour of its own that colour (its profile, Auto and style).
  ColorBatchSettings forFile(String source) {
    final own = photoColors[source];
    if (own == null) {
      return this;
    }
    return ColorBatchSettings(
      source: this.source,
      output: output,
      sourceFiles: sourceFiles,
      logsDir: logsDir,
      keptLogsDir: keptLogsDir,
      colorProfileName: own.profile == null ? null : own.profileName,
      colorProfile: own.profile,
      autoColor: own.auto,
      overlays: overlays,
      filenameFormat: filenameFormat,
      noOverwrite: noOverwrite,
      hwAccel: hwAccel,
      mediaShiftSeconds: mediaShiftSeconds,
      watermarks: watermarks,
      outputSize: outputSize,
      parts: parts,
      compare: compare,
      videoFormat: videoFormat,
      colorStyle: own.style,
      colorStyleStrength: own.styleStrength,
      photoCuts: photoCuts,
    );
  }

  /// The style of a photo written with these settings; `null` for none
  /// and without the correction.
  ColorStyle? get photoStyle =>
      colorCorrect ? colorStyleNamed(colorStyle) : null;

  /// What the videos are written as (spec §10.169); a copy for sharing
  /// is H.264 whatever this says.
  final VideoFormat videoFormat;

  /// Before and after the colour correction in one picture (spec
  /// §10.94): a split photo or video, or a photo's wipe video; `null`
  /// for the corrected picture alone. Only with a colour profile.
  final Compare? compare;

  /// A file, or a folder of them.
  final String source;

  /// Files picked one by one, run as a folder's are; [source] is not
  /// looked at then (spec §10.65).
  final List<String> sourceFiles;

  /// A folder, or for a single source a file name.
  final String output;

  /// The dive-logs folder; `null` or empty without one.
  final String? logsDir;

  /// Where the app keeps the logs imported on the Dive Logs page, read
  /// with the folder's (spec §10.57); `null` on a page without them.
  final String? keptLogsDir;

  /// The colour profile's name and values; `null` without colour
  /// correction.
  final String? colorProfileName;
  final ColorProfile? colorProfile;

  /// "Auto": each photo gets a profile of its own, worked out from the
  /// picture and starting from [colorProfile] (`autoColorFor`). A video
  /// takes [colorProfile] as it is so far.
  final bool autoColor;
  final List<OverlayInstance> overlays;

  /// The name pattern; `null` keeps each source's name.
  final String? filenameFormat;
  final bool noOverwrite;
  final bool hwAccel;

  /// The camera's clock offset, added to a file's time before it is
  /// matched to a dive (the output keeps the file's own time).
  final double mediaShiftSeconds;

  /// The diver's watermark: a layer drawn on every file, above the
  /// overlays; `null` for none.
  final List<HudLayerSource> watermarks;

  /// The size the videos are written in; `null` for their own (spec
  /// §10.51). Photos keep theirs.
  final OutputSize? outputSize;

  /// The parts to write of a video, by its source file (spec §10.71,
  /// §10.167): a video not named is written whole, one with several
  /// parts as one video of them, joined. Only the runs through the
  /// runner's media engine take it.
  final Map<String, VideoParts> parts;

  bool get colorCorrect => colorProfile != null;

  NamingArgs get naming => NamingArgs(
    filenameFormat: filenameFormat,
    keepFilename: filenameFormat == null,
    overlayLayoutPaths: [for (final o in overlays) o.layoutPath],
    color: colorProfile == null ? null : colorProfileName ?? 'default',
    noOverwrite: noOverwrite,
  );
}

/// The colour of one photo, chosen for it alone (spec §10.261): the
/// profile's name and values (`null` values for no correction), whether
/// it is "Auto", and the style laid over it.
class PhotoColor {
  const PhotoColor({
    required this.profileName,
    required this.profile,
    this.auto = false,
    this.style,
    this.styleStrength = 1.0,
  });

  final String profileName;
  final ColorProfile? profile;
  final bool auto;
  final String? style;
  final double styleStrength;
}

/// How one file ended.
enum FileStatus { done, skipped, error }

/// [path] is the file written, when one was and the engine knows where
/// (a computer's folder; `null` for a phone's album): what the page's
/// "Open" opens (0.2 fixing FIX10).
typedef FileResult = ({
  String file,
  FileStatus status,
  String? error,
  String? path,
});

/// What a run hears as it goes (Python's `UWMEDIA_PROGRESS` lines).
abstract interface class ColorBatchListener {
  /// The run's files are known: [total] of them.
  void started(int total);

  /// A file is being worked on now.
  void active(String file);

  /// The [done]th file of [total] ended.
  void finished(int done, int total, FileResult result);

  /// The percent of the encode or render of [file].
  void progress(String file, double percent);

  /// A line worth showing: a warning, a skipped file, a match.
  void message(String line);
}

/// A listener that also hears of each photo a run has written, before it
/// goes to its place (a phone's album, where the working copy is then
/// removed): the page shows the latest one while the run goes on (owner,
/// 2026-12-19; spec §10.232). Read [path] at once: it may be gone after.
abstract interface class RunPictureListener {
  void wrote(String path);
}

/// A listener that also hears of a step of a file after its render, one
/// that can take a while with the bar already full, such as exiftool's
/// copy of the tags into a large video (owner, 2026-12-22; spec §10.256):
/// the page says what it is doing then.
abstract interface class RunStepListener {
  void step(String text);
}

/// The dives of a folder of logs, and a line for each log that could not
/// be read.
typedef LoadedDives = ({List<Dive> dives, List<String> messages});

/// Reads every log of [folder] (not hidden files, not subfolders). A log
/// that cannot be read is a message, not the end of the run.
LoadedDives loadDiveLogs(String folder, TankConfig tanks) {
  final dives = <Dive>[];
  final messages = <String>[];
  final entries = Directory(folder).listSync().whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in entries) {
    final name = p.basename(file.path);
    if (name.startsWith('.')) {
      continue;
    }
    try {
      final found = parseLogFile(
        file.path,
        file.readAsBytesSync(),
        tanks: tanks,
      );
      if (found != null) {
        applyDiveTimes(found, file.path);
        dives.addAll(found);
      }
    } on Object catch (e) {
      messages.add('Warning: $name could not be read ($e)');
    }
  }
  return (dives: dives, messages: messages);
}

/// The dives a run matches its files to: those of the logs kept in the
/// app ([kept], when there are any) and of the logs folder ([folder],
/// when one is set), read on another isolate. Throws a [FormatException]
/// for a folder that is set and not there.
Future<LoadedDives> loadDiveSources(
  TankConfig tanks, {
  String? kept,
  String? folder,
}) async {
  final dives = <Dive>[];
  final messages = <String>[];
  final set = folder != null && folder.trim().isNotEmpty;
  if (set && !FileSystemEntity.isDirectorySync(folder)) {
    throw FormatException('Log directory $folder not found.');
  }
  for (final dir in [
    if (kept != null && FileSystemEntity.isDirectorySync(kept)) kept,
    if (set) folder,
  ]) {
    final loaded = await loadDiveLogsOffThread(dir, tanks);
    dives.addAll(loaded.dives);
    messages.addAll(loaded.messages);
  }
  // Where two computers logged one dive, the log the user wants (spec
  // §10.129), across the kept logs and the folder.
  return (
    dives: kept == null ? dives : chosenDives(dives, diveChoiceIn(kept)),
    messages: messages,
  );
}

/// The dives [loadDiveLogs] gives for [folder], through the app's cache
/// ([diveCache], spec §10.106): a log is parsed (on other isolates) only
/// when it was not read before, or its file or [tanks] changed since. So
/// a run takes the dives its page read to match its files (owner,
/// 2026-11-19), and so does every other page.
Future<LoadedDives> loadDiveLogsOffThread(
  String folder,
  TankConfig tanks,
) async {
  final paths = [
    for (final file in Directory(folder).listSync().whereType<File>())
      if (!p.basename(file.path).startsWith('.')) file.path,
  ]..sort();
  final files = await diveCache.files(paths, tanks);
  return (
    dives: chosenDives([
      for (final file in files) ...?file.dives,
    ], diveChoiceIn(folder)),
    messages: [
      for (final (i, file) in files.indexed)
        if (file.raw != null)
          'Warning: ${p.basename(paths[i])} could not be read (${file.raw})',
    ],
  );
}

/// The media files of a folder, as Python's batch takes them: every file
/// but hidden ones, by name.
List<String> batchFiles(String folder) => [
  for (final entry
      in Directory(folder).listSync().whereType<File>().toList()
        ..sort((a, b) => a.path.compareTo(b.path)))
    if (!p.basename(entry.path).startsWith('.')) entry.path,
];

/// The files picked one by one for a run, in the order they were picked;
/// `null` when none were (the run then takes its source path). Throws a
/// [FormatException] naming a picked file that is gone.
List<String>? pickedSourceFiles(List<String> picked) {
  if (picked.isEmpty) {
    return null;
  }
  for (final file in picked) {
    if (!File(file).existsSync()) {
      throw FormatException("Source file '$file' does not exist.");
    }
  }
  return picked;
}

/// An overlay's layout, with its skin read from beside the layout when
/// its path is relative (Python rewrites the layout file for that; the
/// file is left as it is here).
HudLayerSource overlayLayerSource(OverlayInstance overlay) {
  final layout = loadLayoutFile(
    overlay.layoutPath,
    (path) => File(path).readAsStringSync(),
    context: p.context,
  );
  final skin = layout['hud_skin'];
  final skinPath = skin is Map ? skin['path'] : null;
  Uint8List? bytes;
  if (skinPath is String && skinPath.isNotEmpty) {
    final full = p.isAbsolute(skinPath)
        ? skinPath
        : p.join(p.dirname(overlay.layoutPath), skinPath);
    final file = File(full);
    if (file.existsSync()) {
      bytes = file.readAsBytesSync();
    }
  }
  return HudLayerSource(
    layout,
    skinBytes: bytes,
    placement: (x: overlay.x, y: overlay.y, scale: overlay.scale),
  );
}

/// The parts of [source] the run [settings] writes; `null` for all of
/// it.
VideoParts? partsOf(ColorBatchSettings settings, String source) {
  for (final MapEntry(:key, :value) in settings.parts.entries) {
    if (p.equals(key, source)) {
      return value.parts.isEmpty ? null : value;
    }
  }
  return null;
}

/// The first part of [source] the run [settings] writes (its only one,
/// but for a video of several parts); `null` for all of it.
ClipPart? partOf(ColorBatchSettings settings, String source) =>
    partsOf(settings, source)?.parts.first.clip;

/// What a run says of a video of several parts on a system whose engine
/// cannot join them yet.
const partsNotJoinedMessage =
    'Several parts of one video cannot be written as one video on this '
    'system yet.';

/// How much of a file's progress the joining of its parts is, in percent:
/// a cut copies the picture, a fade encodes it anew.
double joinProgressShare(PartJoin join) => join == PartJoin.fade ? 30 : 4;

class ColorBatch {
  ColorBatch({
    required this.tools,
    required this.renderer,
    required this.painter,
    required this.tempDir,
    this.tanks,
    this.units = UnitSystem.metric,
    this.native,
    this.nativeFrames = true,
    this.nativeFallback = false,
    this.nativeMovingCrop = true,
    this.joinsParts = true,
    this.nativeProRes = true,
    int? workers,
  }) : workers = workers ?? math.min(4, Platform.numberOfProcessors);

  /// The runner's media engine, when the videos are to be written by it
  /// and not by ffmpeg (a Mac, `docs/design/macos-remove-ffmpeg.md`): colour, overlays
  /// and an output size go through [MobileVideoRun] as on a phone, and a
  /// video with nothing to change is copied by it (by ffmpeg when it
  /// cannot). The metadata is still copied by exiftool.
  final MobileMediaEngine? native;

  /// Whether [native] writes a video of pictures the app draws (a photo's
  /// wipe video): the Mac's does, Windows' not, where ffmpeg writes it.
  final bool nativeFrames;

  /// Whether a video [native] cannot write (a format Windows has no
  /// decoder for) goes to ffmpeg, with a line that says so. Only where
  /// ffmpeg is there beside the engine.
  final bool nativeFallback;

  /// Whether [native] writes ProRes (spec §10.169): the Mac's does,
  /// Windows' has no encoder for it, where ffmpeg writes it.
  final bool nativeProRes;

  /// Whether several parts of a video can be joined into one (spec
  /// §10.167): where ffmpeg is there, whichever engine writes the parts.
  final bool joinsParts;

  /// Whether [native] moves a crop window through a video (spec
  /// §10.122). Where it does not and ffmpeg is there ([nativeFallback]),
  /// ffmpeg writes a video whose window moves.
  final bool nativeMovingCrop;

  // The engine writes one video at a time: the files of a folder that
  // run side by side take their turn for it.
  Future<void> _nativeTurn = Future.value();

  final ({FfmpegTools ffmpeg, Exiftool exiftool}) tools;
  final HudRenderer renderer;
  final HudPainter painter;

  /// Makes a fresh working folder (`appTempDir` in the app).
  final Directory Function(String prefix) tempDir;
  final TankConfig? tanks;
  final UnitSystem units;

  /// How many files run at once in a folder.
  final int workers;

  final Set<RunControl> _running = {};
  bool _stopped = false;

  /// Stops the files going and starts no more.
  Future<void> stop() async {
    _stopped = true;
    await Future.wait([
      for (final control in _running.toList()) control.stop(),
    ]);
  }

  /// Runs [settings]; the result of every file, in the order they ended.
  /// Throws a [FormatException] for settings the run cannot start with
  /// (a source that is not there, a log folder that is not one).
  Future<List<FileResult>> run(
    ColorBatchSettings settings,
    ColorBatchListener listener,
  ) async {
    _stopped = false;
    final source = settings.source;
    final picked = pickedSourceFiles(settings.sourceFiles);
    final sourceIsFolder =
        picked != null || FileSystemEntity.isDirectorySync(source);
    if (picked == null) {
      if (!sourceIsFolder && !File(source).existsSync()) {
        throw FormatException("Source path '$source' does not exist.");
      }
      if (samePath(source, settings.output)) {
        throw const FormatException(
          'Source and output paths cannot be the same.',
        );
      }
    }

    // The dives, read on another isolate.
    final loaded = await loadDiveLibrary(
      tanks ?? TankConfig(),
      kept: settings.keptLogsDir,
      folder: settings.logsDir,
    );
    loaded.messages.forEach(listener.message);
    final manager = loaded.dives;
    // An ffmpeg older than 9 shifts the colours of the videos it writes
    // (roadmap v0.2.0 E6): said before the run.
    if (await tools.ffmpeg.ageWarning() case final warning?) {
      listener.message(warning);
    }

    final layers = [
      for (final overlay in settings.overlays) overlayLayerSource(overlay),
      ...settings.watermarks,
    ];

    // The files and where they go.
    final String outputDir;
    String? forcedFilename;
    final List<String> files;
    if (sourceIsFolder) {
      if (File(settings.output).existsSync()) {
        throw const FormatException(
          'Source is a directory but output is a file.',
        );
      }
      outputDir = settings.output;
      // Of a RAW + JPEG pair one file is taken (spec §10.182).
      final settled = settledPairs(picked ?? batchFiles(source));
      files = settled.files;
      for (final left in settled.left) {
        listener.message(pairLeftMessage(left));
      }
    } else {
      final output = settings.output;
      if (p.extension(output).isEmpty ||
          FileSystemEntity.isDirectorySync(output)) {
        outputDir = output;
      } else {
        // A file name given: that name is used as it is.
        outputDir = p.dirname(output);
        forcedFilename = p.basename(output);
      }
      files = [source];
    }
    Directory(outputDir).createSync(recursive: true);
    if (files.any(isVideoPath)) {
      // Which encoder, and why (0.2 fixing FIX13): read from a report.
      // With the system's engine chosen its runs write the videos; the
      // line said FFmpeg's encoder there (the Intel PC, 2026-12-04).
      final ffmpegLine = await tools.ffmpeg.encoderLine(
        hwAccel: settings.hwAccel,
      );
      AppLog.note(
        'Color',
        native == null
            ? ffmpegLine
            : nativeFallback
            ? "Videos: the system's own engine; one it cannot take: "
                  '${ffmpegLine.replaceFirst('Videos: ', '')}'
            : "Videos: the system's own engine",
      );
    }

    final unique = UniquePaths(
      (path) =>
          FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
    );
    final results = <FileResult>[];
    // Set when a file could not be written for want of room: no further
    // file is begun (spec §10.96).
    var diskFull = false;
    listener.started(files.length);

    Future<void> one(String file) async {
      if (_stopped) {
        return;
      }
      listener.active(p.basename(file));
      FileResult result;
      try {
        result = await _processFile(
          file,
          outputDir: outputDir,
          sourceIsFolder: sourceIsFolder,
          forcedFilename: forcedFilename,
          // A photo with a colour of its own is written with it.
          settings: settings.forFile(file),
          manager: manager,
          layers: layers,
          unique: unique,
          listener: listener,
        );
      } on RunStopped {
        return;
      } on Object catch (e) {
        final full = saysDiskFull('$e');
        diskFull = diskFull || full;
        result = (
          file: p.basename(file),
          status: FileStatus.error,
          error: full ? 'the disk is full' : '$e',
          path: null,
        );
      }
      results.add(result);
      final written = result.path;
      if (result.status == FileStatus.done &&
          written != null &&
          isVideoPath(written)) {
        await _noteWritten(file, written);
      }
      listener.finished(results.length, files.length, result);
    }

    if (files.length > 1) {
      var next = 0;
      Future<void> worker() async {
        while (!_stopped && !diskFull && next < files.length) {
          await one(files[next++]);
        }
      }

      await Future.wait([
        for (var i = 0; i < math.min(workers, files.length); i++) worker(),
      ]);
    } else {
      for (final file in files) {
        await one(file);
      }
    }
    if (_stopped) {
      throw const RunStopped();
    }
    if (diskFull) {
      final written = results.where((r) => r.status == FileStatus.done).length;
      throw FormatException(
        'The disk is full: the run ended with $written of ${files.length} '
        'files written. A file that was being written then may be there '
        'in part. Free some space and run the rest again.',
      );
    }
    return results;
  }

  /// Whether [a] is the output [b] (or, when [b] is not there yet, its
  /// folder).
  static bool samePath(String a, String b) {
    try {
      final output =
          FileSystemEntity.typeSync(b) == FileSystemEntityType.notFound
          ? p.dirname(b)
          : b;
      return File(a).resolveSymbolicLinksSync() ==
          File(output).resolveSymbolicLinksSync();
    } on FileSystemException {
      return false;
    }
  }

  // The video written from [source] in the log: its size, length and
  // bit rate beside the source's (owner, 2026-12-04). A value that
  // cannot be read is left out; the run never fails for it.
  Future<void> _noteWritten(String source, String written) async {
    Future<T?> read<T>(Future<T> Function() ask) async {
      try {
        return await ask();
      } on Object {
        return null;
      }
    }

    final bytes = await read(() => File(written).length());
    if (bytes == null) {
      return;
    }
    AppLog.note(
      'Color',
      writtenNote(
        p.basename(written),
        bytes: bytes,
        seconds: await read(() => tools.ffmpeg.duration(written)),
        bitrate: await read(() => tools.ffmpeg.bitrate(written)),
        sourceBitrate: await read(() => tools.ffmpeg.bitrate(source)),
      ),
    );
  }

  Future<FileResult> _processFile(
    String source, {
    required String outputDir,
    required bool sourceIsFolder,
    required String? forcedFilename,
    required ColorBatchSettings settings,
    required DiveLibrary manager,
    required List<HudLayerSource> layers,
    required UniquePaths unique,
    required ColorBatchListener listener,
  }) async {
    final name = p.basename(source);
    final exiftool = tools.exiftool;
    final meta = await exiftool.metadata(source);
    final DateTime creationDate;
    try {
      creationDate = localCreationDate(
        meta,
        fileModified: fileModified(source),
      );
    } on FormatException catch (e) {
      return (
        file: name,
        status: FileStatus.error,
        error: 'Error extracting metadata: ${e.message}',
        path: null,
      );
    }

    final naming = settings.naming;
    var size = isVideoPath(source) ? settings.outputSize : null;
    // A photo keeps its size and takes only the window (spec §10.77).
    // Its own where the Review page gave it one (spec §10.281).
    final photoCut = isVideoPath(source) ? null : settings.photoCutOf(source);
    if (size != null) {
      // A size that leaves this video as it is (a resolution it does not
      // reach) is no size: the file takes the run's usual way.
      try {
        final (w, h) = await tools.ffmpeg.displayDimensions(source);
        if (size.frameFor(w, h) == null) {
          size = null;
        }
      } on EngineException {
        // The run itself says what is wrong with the file.
      }
    }
    // A comparison (spec §10.94) only of a colour correction; a video is
    // always split, a photo split or made a wipe video.
    final compare = settings.colorCorrect ? settings.compare : null;
    final wipe = compare != null && compare.wipe && !isVideoPath(source);
    var filename = outputFilename(
      source: source,
      outputDir: outputDir,
      sourceIsFolder: sourceIsFolder,
      args: naming,
      creationDate: creationDate,
      forcedFilename: forcedFilename,
    );
    // The format the video is written in when it is written anew (a
    // video with nothing to change is copied as it is).
    final format =
        isVideoPath(source) &&
            (settings.colorCorrect ||
                layers.isNotEmpty ||
                size != null ||
                partsOf(settings, source) != null)
        ? settings.videoFormat
        : VideoFormat.hevc;
    if (isRawPath(source)) {
      // A RAW photo is written as a JPEG (spec §10.172).
      filename = p.setExtension(filename, '.jpg');
    }
    if (size != null && size.h264) {
      // A copy for sharing is an MP4 whatever the source is.
      filename = p.setExtension(filename, '.mp4');
    } else if (videoFormatExtension(format) case final ending?) {
      // ProRes goes into a MOV.
      filename = p.setExtension(filename, ending);
    }
    if (compare != null) {
      filename = compareFilename(filename, video: wipe);
    }
    final target = resolveTargetPath(
      target: p.join(outputDir, filename),
      source: source,
      args: naming,
      unique: unique,
      sameFile: (a, b) {
        try {
          return File(a).resolveSymbolicLinksSync() ==
              File(b).resolveSymbolicLinksSync();
        } on FileSystemException {
          return false;
        }
      },
    );
    if (target.skipped) {
      listener.message('Skipping: Target file ${target.path} already exists.');
      return (file: name, status: FileStatus.skipped, error: null, path: null);
    }
    final targetPath = target.path;
    // What a Stop leaves of it is removed (spec §10.157).
    final begun = StoppedOutput(targetPath);
    Directory(p.dirname(targetPath)).createSync(recursive: true);

    final tzOffsetMins = timezoneOffsetMinutes(meta);
    final matchDate = creationDate.add(
      Duration(microseconds: (settings.mediaShiftSeconds * 1e6).round()),
    );
    final dive = await manager.diveAt(matchDate);
    if (manager.isNotEmpty && dive == null) {
      listener.message('Warning: No matching dive log found for $name.');
    }

    final colorCorrect = settings.colorCorrect;
    // A part of the video (spec §10.71, §10.75) is written anew even
    // when nothing else is changed.
    // A comparison is ten seconds of the video at most.
    var ownParts = isVideoPath(source) ? partsOf(settings, source) : null;
    if (ownParts != null && ownParts.parts.length > 1) {
      // Several parts (spec §10.167): in the video's order and inside it.
      try {
        ownParts = ownParts.within(await tools.ffmpeg.duration(source));
      } on EngineException {
        // The run itself says what is wrong with the file.
      }
    }
    final firstPart = ownParts == null || ownParts.parts.isEmpty
        ? null
        : ownParts.parts.first;
    final ownPart = firstPart?.clip;
    final part = compare != null && isVideoPath(source)
        ? compareClipPart(ownPart)
        : ownPart;
    // Written part by part and joined; a comparison is of the first part.
    final several =
        compare == null && ownParts != null && ownParts.parts.length > 1
        ? ownParts
        : null;
    // The size with a part's own way through the picture.
    final runSize = size;
    OutputSize? sizeOf(VideoPart? part) {
      final way = part?.track;
      return runSize == null || way == null
          ? runSize
          : runSize.withWay(way, smoothness: part?.smoothness);
    }

    final drawn = layersToDraw(layers, matched: dive != null);
    final overlays = layers.isNotEmpty;
    final auto = settings.autoColor && colorCorrect;
    if (auto && isVideoPath(source)) {
      listener.message(autoVideoMessage(name));
    }
    // To the log only (owner, 2026-11-28): a line per photo made the
    // page's list long.
    void autoChosen(AutoColor choice) =>
        AppLog.note('Color', autoPhotoMessage(name, choice));
    final control = RunControl();
    _running.add(control);
    // A Stop while the file was looked at: no encode.
    if (_stopped) {
      _running.remove(control);
      throw const RunStopped();
    }
    try {
      void progress(double percent) => listener.progress(name, percent);
      final native = this.native;
      // One video written from the source: all of it or [part], in
      // [size]. As one of several parts ([joined]) the picture alone,
      // which the join gives its sound and its metadata.
      Future<void> writeVideo(
        String targetPath,
        ClipPart? part,
        OutputSize? size,
        void Function(double percent) progress, {
        bool joined = false,
      }) async {
        // Written by the engine; false when it is not asked, or could not
        // and ffmpeg is there to do it ([nativeFallback]).
        var byEngine = false;
        // A window that moves, on an engine that cannot move one: ffmpeg's.
        final movesBeyondEngine =
            !nativeMovingCrop &&
            nativeFallback &&
            isVideoPath(source) &&
            (size?.track?.moves ?? false);
        if (movesBeyondEngine && native != null) {
          listener.message(
            '$name: written by FFmpeg (the engine cannot move the crop '
            'window yet)',
          );
        }
        // ProRes, on an engine that has no encoder for it: ffmpeg's.
        final proresBeyondEngine =
            format == VideoFormat.prores &&
            !(size?.h264 ?? false) &&
            !nativeProRes &&
            nativeFallback;
        if (proresBeyondEngine && native != null) {
          listener.message(
            '$name: written by FFmpeg (the engine does not write ProRes)',
          );
        }
        if (isVideoPath(source) &&
            native != null &&
            !movesBeyondEngine &&
            !proresBeyondEngine &&
            (colorCorrect || overlays || size != null || part != null)) {
          final profile = settings.colorProfile;
          final before = _nativeTurn;
          final turn = Completer<void>();
          _nativeTurn = turn.future;
          try {
            await before;
            if (control.stopped) {
              throw const RunStopped();
            }
            final lines =
                await MobileVideoRun(
                  engine: native,
                  tempDir: tempDir,
                  renderer: renderer,
                  painter: painter,
                  units: units,
                  movingCrop: nativeMovingCrop,
                  sound: joined ? null : tools.ffmpeg,
                  format: format,
                ).process(
                  input: source,
                  output: targetPath,
                  color: !colorCorrect
                      ? null
                      : ColorEngine(profile ?? ColorProfile.fromMap(const {})),
                  layers: drawn,
                  dive: dive,
                  matchDate: matchDate,
                  size: size,
                  part: part,
                  compare: compare,
                  onProgress: progress,
                  control: control,
                );
            for (final line in lines) {
              listener.message('$name: $line');
            }
            byEngine = true;
          } on EngineException catch (e) {
            if (!nativeFallback) {
              rethrow;
            }
            listener.message(
              '$name: written by FFmpeg (the engine could not: ${e.message})',
            );
          } finally {
            turn.complete();
          }
          if (byEngine && !joined) {
            await _copyMetadata(source, targetPath, listener);
          }
        }
        if (byEngine) {
          // Done above.
        } else {
          if (colorCorrect && !overlays && size == null && compare == null) {
            await _colorRun(settings, part, !joined, format).processVideoLut(
              input: source,
              output: targetPath,
              creationDate: creationDate,
              tzOffsetMins: tzOffsetMins,
              onProgress: progress,
              control: control,
            );
          } else if (colorCorrect || overlays || size != null || part != null) {
            await OverlayRun(
              color: _colorRun(settings, part, !joined, format),
              renderer: renderer,
              painter: painter,
              units: units,
            ).processVideo(
              input: source,
              output: targetPath,
              creationDate: creationDate,
              layers: layers,
              dive: dive,
              // The dive is followed from the part's start.
              matchDate: part == null
                  ? matchDate
                  : matchDate.add(
                      Duration(microseconds: (part.start * 1e6).round()),
                    ),
              tzOffsetMins: tzOffsetMins,
              colorCorrect: colorCorrect,
              size: size,
              compare: compare,
              onProgress: progress,
              control: control,
            );
          } else {
            // Nothing to change: the video as it is, by the engine when the
            // videos are its, else (or when it cannot) by ffmpeg.
            var copied = false;
            if (native != null) {
              try {
                await native.copy(source, targetPath);
                for (final line in copyVideoDates(source, targetPath)) {
                  listener.message('$name: $line');
                }
                progress(100);
                copied = true;
              } on EngineException catch (e) {
                listener.message(
                  '$name: copied by FFmpeg (the engine could not: ${e.message})',
                );
              }
            }
            if (!copied) {
              await tools.ffmpeg.processVideo(
                input: source,
                output: targetPath,
                creationDate: creationDate,
                hwAccel: settings.hwAccel,
                tzOffsetMins: tzOffsetMins,
                onProgress: progress,
                onStarted: control.running,
              );
            }
          }
          if (settings.hwAccel &&
              part == null &&
              (colorCorrect || overlays || size != null)) {
            await _warnOfLostFrames(source, targetPath, listener);
          }
          if (!joined) {
            await _copyMetadata(source, targetPath, listener);
          }
        }
      }

      if (isVideoPath(source) && several != null) {
        if (!joinsParts) {
          // No ffmpeg (the Mac's store build): the engine writes the
          // parts and joins them itself.
          if (native == null) {
            throw const EngineException(partsNotJoinedMessage);
          }
          final profile = settings.colorProfile;
          final lines =
              await MobileVideoRun(
                engine: native,
                tempDir: tempDir,
                renderer: renderer,
                painter: painter,
                units: units,
                movingCrop: nativeMovingCrop,
                format: format,
              ).processParts(
                input: source,
                output: targetPath,
                parts: VideoParts([
                  for (final part in several.parts)
                    VideoPart(
                      part.start,
                      part.end,
                      track: part.track ?? runSize?.track,
                      smoothness: part.smoothness,
                    ),
                ], join: several.join),
                color: !colorCorrect
                    ? null
                    : ColorEngine(profile ?? ColorProfile.fromMap(const {})),
                layers: drawn,
                dive: dive,
                matchDate: matchDate,
                size: runSize,
                onProgress: progress,
                control: control,
              );
          for (final line in lines) {
            listener.message('$name: $line');
          }
          await _copyMetadata(source, targetPath, listener);
        } else {
          final work = tempDir('uwmedia_parts_');
          try {
            final whole = several.parts.fold(
              0.0,
              (sum, part) => sum + part.seconds,
            );
            final joinShare = joinProgressShare(several.join);
            final files = <String>[];
            var before = 0.0;
            for (final (i, part) in several.parts.indexed) {
              if (control.stopped) {
                throw const RunStopped();
              }
              final file = p.join(
                work.path,
                'part_$i${p.extension(targetPath)}',
              );
              final share = part.seconds / whole;
              final done = before;
              await writeVideo(
                file,
                part.clip,
                sizeOf(part),
                (percent) => progress(
                  (100 - joinShare) * (done + share * percent / 100),
                ),
                joined: true,
              );
              before += share;
              files.add(file);
            }
            if (control.stopped) {
              throw const RunStopped();
            }
            await _joinParts(
              source: source,
              files: files,
              parts: several,
              output: targetPath,
              creationDate: creationDate,
              tzOffsetMins: tzOffsetMins,
              h264: runSize != null && runSize.h264,
              format: format,
              hwAccel: settings.hwAccel,
              control: control,
              progressFrom: 100 - joinShare,
              onProgress: progress,
            );
          } finally {
            try {
              work.deleteSync(recursive: true);
            } on FileSystemException {
              // The sweep at the next start takes it.
            }
          }
          await _copyMetadata(source, targetPath, listener);
        }
      } else if (isVideoPath(source)) {
        await writeVideo(targetPath, part, sizeOf(firstPart), progress);
      } else if (wipe) {
        // A photo's wipe video: its two pictures, then the frames.
        final pair =
            await PhotoRun(
              renderer: renderer,
              painter: painter,
              engine: ColorEngine(settings.colorProfile!),
              units: units,
              autoColor: auto,
              onAutoColor: autoChosen,
              style: settings.photoStyle,
              styleStrength: settings.colorStyleStrength,
            ).pair(
              await photoBytes(source),
              layers: drawn,
              dive: dive,
              matchDate: matchDate,
              cut: photoCut,
            );
        if (control.stopped) {
          throw const RunStopped();
        }
        Future<void> write() =>
            WipeRun(
              tools: tools.ffmpeg,
              native: nativeFrames ? native : null,
              hwAccel: settings.hwAccel,
            ).write(
              before: pair.before,
              after: pair.after,
              width: pair.width,
              height: pair.height,
              kind: compare.kind,
              output: targetPath,
              box: settings.outputSize?.box,
              onProgress: progress,
              control: control,
            );
        if (native == null || !nativeFrames) {
          await write();
        } else {
          // The engine writes one video at a time: this one in its turn.
          final before = _nativeTurn;
          final turn = Completer<void>();
          _nativeTurn = turn.future;
          try {
            await before;
            if (control.stopped) {
              throw const RunStopped();
            }
            await write();
          } finally {
            turn.complete();
          }
        }
        await _copyMetadata(source, targetPath, listener);
      } else if (colorCorrect ||
          overlays ||
          photoCut != null ||
          isRawPath(source)) {
        // A RAW file is developed whatever else is asked: it is written
        // as a JPEG (spec §10.172).
        final profile = settings.colorProfile;
        try {
          for (final line
              in await PhotoRun(
                renderer: renderer,
                painter: painter,
                engine: profile == null ? null : ColorEngine(profile),
                units: units,
                autoColor: auto,
                onAutoColor: autoChosen,
                style: settings.photoStyle,
                styleStrength: settings.colorStyleStrength,
              ).processFile(
                source,
                targetPath,
                colorCorrect: colorCorrect,
                layers: drawn,
                dive: dive,
                matchDate: matchDate,
                exiftool: exiftool,
                cut: photoCut,
                compare: compare,
              )) {
            listener.message('$name: $line');
          }
        } on EngineException catch (e) {
          if (isRawPath(source)) {
            // A RAW file is never copied under a JPEG's name.
            rethrow;
          }
          // A picture that cannot be read (or written as its type) is
          // copied as it is, as Python does.
          listener.message('Error: Could not process $name ($e); copied.');
          File(source).copySync(targetPath);
          await _copyMetadata(source, targetPath, listener);
        }
      } else {
        File(source).copySync(targetPath);
        await _copyMetadata(source, targetPath, listener);
      }
    } on RunStopped {
      await begun.remove();
      rethrow;
    } finally {
      _running.remove(control);
    }
    if (control.stopped) {
      await begun.remove();
      throw const RunStopped();
    }
    return (file: name, status: FileStatus.done, error: null, path: targetPath);
  }

  // The part [files] (each written by the run's own way, the picture of
  // one of [parts]) joined into [output] (spec §10.167): with a plain cut
  // the pictures are copied, with a fade encoded once more; the sound is
  // made from the source's for each part.
  Future<void> _joinParts({
    required String source,
    required List<String> files,
    required VideoParts parts,
    required String output,
    required DateTime creationDate,
    required int? tzOffsetMins,
    required bool h264,
    required VideoFormat format,
    required bool hwAccel,
    required RunControl control,
    required double progressFrom,
    required void Function(double percent) onProgress,
  }) async {
    final ffmpeg = tools.ffmpeg;
    // A copy for sharing is H.264 whatever the run's format is.
    final written = h264 ? VideoFormat.h264 : format;
    final hevc = written == VideoFormat.hevc;
    final fps = await ffmpeg.fps(files.first);
    final pictures = <String>[];
    final lengths = <double>[];
    for (final file in files) {
      var picture = file;
      if ((await ffmpeg.audioCodec(file)).isNotEmpty) {
        // Written with its sound (the system's own engine): the picture
        // alone is joined.
        picture = '${p.withoutExtension(file)}_picture${p.extension(file)}';
        await ffmpeg.run(
          pictureOnlyArgs(input: file, output: picture, h264: !hevc),
          onStarted: control.running,
        );
        File(file).deleteSync();
      }
      final frames = await ffmpeg.countedFrames(picture);
      lengths.add(
        frames != null && fps > 0
            ? frames / fps
            : await ffmpeg.duration(picture),
      );
      pictures.add(picture);
    }
    final sound = joinSoundArgs(await ffmpeg.audioCodec(source), h264: h264);
    final clips = [for (final part in parts.parts) part.clip];
    if (parts.join == PartJoin.cut) {
      final list = p.join(p.dirname(pictures.first), 'parts.ffconcat');
      File(list).writeAsStringSync(
        partsListText(
          pictures,
          lengths,
          windowsPaths: ffmpeg.os == EngineOs.windows,
        ),
      );
      await ffmpeg.run(
        joinCutArgs(
          listPath: list,
          source: source,
          parts: clips,
          lengths: lengths,
          sound: sound,
          output: output,
          creationDate: creationDate,
          tzOffsetMins: tzOffsetMins,
          h264: !hevc,
        ),
        progress: EncodeProgress(
          duration: lengths.fold<double>(0, (sum, length) => sum + length),
          rangeStart: progressFrom,
        ),
        onProgress: onProgress,
        onStarted: control.running,
      );
      return;
    }
    final fade = fadeFor(lengths);
    final encoder = await ffmpeg.encoder(hwAccel: hwAccel);
    var tenBit = false;
    int? bitrate;
    try {
      tenBit = isTenBit(await ffmpeg.pixFmt(pictures.first));
      bitrate = await ffmpeg.bitrate(pictures.first);
    } on EngineException {
      // Written as 8 bits at the encoder's own rate.
    }
    await ffmpeg.run(
      joinFadeArgs(
        files: pictures,
        source: source,
        parts: clips,
        lengths: lengths,
        fade: fade,
        fps: fps,
        hasSound: sound.isNotEmpty,
        outputArgs: colorOutputArgs(
          output: output,
          creationDate: creationDate,
          encoder: encoderForFormat(written, encoder),
          tenBit: tenBit,
          sourceBitrate: bitrate,
          tzOffsetMins: tzOffsetMins,
          h264: h264,
          format: h264 ? VideoFormat.hevc : format,
          sound: sound.isEmpty ? noSoundArgs : sound,
        ),
      ),
      progress: EncodeProgress(
        duration:
            lengths.fold<double>(0, (sum, length) => sum + length) -
            (lengths.length - 1) * fade,
        rangeStart: progressFrom,
      ),
      onProgress: onProgress,
      onStarted: control.running,
    );
  }

  ColorRun _colorRun(
    ColorBatchSettings settings, [
    ClipPart? part,
    bool sound = true,
    VideoFormat format = VideoFormat.hevc,
  ]) => ColorRun(
    part: part,
    sound: sound,
    format: format,
    tools: tools.ffmpeg,
    engine: ColorEngine(
      settings.colorProfile ?? ColorProfile.fromMap(const {}),
    ),
    tempDir: tempDir,
    hwAccel: settings.hwAccel,
  );

  // A hardware decoder that fails on some pictures loses them without a
  // word (a Sony camera's H.264 on a Mac, spec §10.73): a result with
  // fewer frames than its source is said, so that it is not taken for
  // whole.
  Future<void> _warnOfLostFrames(
    String source,
    String target,
    ColorBatchListener listener,
  ) async {
    try {
      final had = await tools.ffmpeg.countedFrames(source);
      final has = await tools.ffmpeg.countedFrames(target);
      if (had != null && has != null && has < had - 1) {
        listener.message(
          'Warning: ${p.basename(source)} lost ${had - has} of its $had '
          'frames, probably in hardware decoding. Turn "Hardware '
          'acceleration" off and run it again.',
        );
      }
    } on EngineException {
      // Not counted: nothing to say.
    }
  }

  Future<void> _copyMetadata(
    String source,
    String target,
    ColorBatchListener listener,
  ) async {
    try {
      for (final line in await tools.exiftool.copyAll(source, target)) {
        listener.message('${p.basename(source)}: $line');
      }
    } on Exception catch (e) {
      listener.message('Warning: Failed to copy metadata: $e');
    }
  }
}
