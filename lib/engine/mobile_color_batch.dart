/// The Color page's batch on a phone: the desktop's [ColorBatch] steps for
/// the photos and videos picked from the library, one file at a time in
/// the foreground (spec §9), each result saved into a new album and its
/// working copy removed. The dives come from the logs kept in the app.
///
/// Videos go through the phone's engine ([MobileVideoRun]); photos through
/// the app's own [PhotoRun] as on the desktop, an HEIC photo written as a
/// JPEG. Without exiftool the metadata carried over is the dates (and for
/// a video make, model and software), by the app's own writers.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/engine/written_note.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/metadata/app_tags.dart';
import 'package:uwmedia_app/core/metadata/jpeg_exif.dart';
import 'package:uwmedia_app/core/metadata/media_dates.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/core/naming/output_naming.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/core/util/py_strftime.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/desktop/color_batch.dart';
import 'package:uwmedia_app/engine/desktop/ffmpeg_tools.dart';
import 'package:uwmedia_app/engine/desktop/process_runner.dart';
import 'package:uwmedia_app/engine/dive_library.dart';
import 'package:uwmedia_app/engine/file_times.dart';
import 'package:uwmedia_app/engine/media_file_dates.dart';
import 'package:uwmedia_app/engine/media_library.dart';
import 'package:uwmedia_app/engine/mobile_engine.dart';
import 'package:uwmedia_app/engine/mobile_video_run.dart';
import 'package:uwmedia_app/engine/photo_run.dart';
import 'package:uwmedia_app/engine/raw_photo.dart';
import 'package:uwmedia_app/engine/result_folder.dart';
import 'package:uwmedia_app/hud/hud_layer_stream.dart';
import 'package:uwmedia_app/hud/hud_painter.dart';

/// The album a phone run saves into, named for when it started.
String runAlbumName(DateTime now) => testAlbum.isNotEmpty
    ? testAlbum
    : 'UWMedia ${pyStrftime(now, '%Y-%m-%d %H.%M')}';

/// One album for every run of a test build
/// (`--dart-define=TEST_ALBUM=test_data_results`), so that test results
/// sit together and can be cleared at once; empty in a normal build.
const testAlbum = String.fromEnvironment('TEST_ALBUM');

/// A file's date tags as the app's own readers give them; `null` when the
/// file cannot be read.
MediaTags? readDatesOrNull(String path) {
  try {
    return readFileDates(path);
  } on Object {
    return null;
  }
}

class MobileColorBatch {
  MobileColorBatch({
    required this.engine,
    required this.library,
    required this.renderer,
    required this.painter,
    required this.tempDir,
    this.tanks,
    this.units = UnitSystem.metric,
    this.saveTo,
    this.movingCrop = true,
    this.keepSingle = false,
    DateTime Function()? now,
  }) : _now = now ?? naiveNow;

  /// Whether a run of one file leaves its working copy where it was
  /// made and says where ([FileResult.path]), for the page's "Open" on a
  /// phone (0.2 fixing FIX10): the saved one is in an album or a folder
  /// the app has no path to. Whoever asks for it removes it.
  final bool keepSingle;

  /// Whether [engine] moves a crop window through a video (spec §10.122).
  final bool movingCrop;

  final MobileMediaEngine engine;
  final MediaLibrary library;

  /// Where the results go instead of a new album of [library] (a folder
  /// of the phone's files).
  final SavePlace? saveTo;
  final HudRenderer renderer;
  final HudPainter painter;

  /// Makes a fresh working folder (`appTempDir` in the app).
  final Directory Function(String prefix) tempDir;
  final TankConfig? tanks;
  final UnitSystem units;
  final DateTime Function() _now;

  RunControl? _control;
  bool _stopped = false;

  /// Stops the file going and starts no more.
  Future<void> stop() async {
    _stopped = true;
    await _control?.stop();
  }

  /// Runs [settings] over the files of its source folder, the outputs
  /// written in its output folder first and then saved into a new album
  /// (or into [saveTo]).
  Future<List<FileResult>> run(
    ColorBatchSettings settings,
    ColorBatchListener listener,
  ) async {
    _stopped = false;
    final source = settings.source;
    if (!FileSystemEntity.isDirectorySync(source)) {
      throw const FormatException('Pick photos or videos first.');
    }
    // The logs kept in the app.
    var manager = DiveLibrary.none();
    final logs = settings.logsDir;
    if (logs != null && FileSystemEntity.isDirectorySync(logs)) {
      final loaded = await loadDiveLibrary(tanks ?? TankConfig(), kept: logs);
      loaded.messages.forEach(listener.message);
      manager = loaded.dives;
    }
    final layers = [
      for (final overlay in settings.overlays) overlayLayerSource(overlay),
      ...settings.watermarks,
    ];
    final outputDir = settings.output;
    Directory(outputDir).createSync(recursive: true);
    // Of a RAW + JPEG pair one file is taken (spec §10.182).
    final settled = settledPairs(batchFiles(source));
    final files = settled.files;
    for (final left in settled.left) {
      listener.message(pairLeftMessage(left));
    }
    final place = saveTo ?? AlbumPlace(library, runAlbumName(_now()));
    final unique = UniquePaths(
      (path) =>
          FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
    );
    final results = <FileResult>[];
    listener.started(files.length);
    for (final file in files) {
      if (_stopped) {
        break;
      }
      final name = p.basename(file);
      listener.active(name);
      FileResult result;
      try {
        final target = await _processFile(
          file,
          outputDir: outputDir,
          // A photo with a colour of its own is written with it.
          settings: settings.forFile(file),
          manager: manager,
          layers: layers,
          unique: unique,
          listener: listener,
        );
        if (isVideoPath(target)) {
          await _noteWritten(file, target);
        } else if (listener is RunPictureListener) {
          (listener as RunPictureListener).wrote(target);
        }
        final keep = keepSingle && files.length == 1;
        var saved = false;
        try {
          await place.save(target);
          saved = true;
        } finally {
          // Saved, or not to be: the working copy goes either way, but
          // the one kept to open.
          if (!(keep && saved)) {
            _remove(target);
          }
        }
        result = (
          file: name,
          status: FileStatus.done,
          error: null,
          path: keep ? target : null,
        );
      } on RunStopped {
        break;
      } on Object catch (e) {
        result = (
          file: name,
          status: FileStatus.error,
          error: '$e',
          path: null,
        );
      }
      results.add(result);
      listener.finished(results.length, files.length, result);
    }
    if (_stopped) {
      throw const RunStopped();
    }
    if (results.any((r) => r.status == FileStatus.done)) {
      listener.message(place.savedText);
    }
    return results;
  }

  // The video written from [source] in the log: its size, length and
  // bit rate beside the source's (owner, 2026-12-04). A value that
  // cannot be read is left out; the run never fails for it.
  Future<void> _noteWritten(String source, String written) async {
    try {
      final bytes = await File(written).length();
      ClipInfo? out;
      ClipInfo? from;
      try {
        out = await engine.probe(written);
        from = await engine.probe(source);
      } on Object {
        // The size alone, then.
      }
      AppLog.note(
        'Color',
        writtenNote(
          p.basename(written),
          bytes: bytes,
          seconds: out?.durationSeconds,
          bitrate: out?.bitrate,
          sourceBitrate: from?.bitrate,
        ),
      );
    } on Object {
      // Nothing to say.
    }
  }

  // The output of [source] in [outputDir]; its path.
  Future<String> _processFile(
    String source, {
    required String outputDir,
    required ColorBatchSettings settings,
    required DiveLibrary manager,
    required List<HudLayerSource> layers,
    required UniquePaths unique,
    required ColorBatchListener listener,
  }) async {
    final name = p.basename(source);
    final meta = readDatesOrNull(source);
    final DateTime creationDate;
    final modified = fileModified(source);
    if ((meta == null || meta.isEmpty) && modified != null) {
      // A photo with no dates in it (one saved from a chat, a screen
      // shot): the file's own time, as a computer's run takes it (spec
      // §10.285). The app's readers give no tags at all for such a file,
      // where exiftool always gives the file's.
      creationDate = modified;
    } else {
      try {
        creationDate = localCreationDate(meta, fileModified: modified);
      } on FormatException catch (e) {
        throw FormatException('Error extracting metadata: ${e.message}');
      }
    }
    var filename = outputFilename(
      source: source,
      outputDir: outputDir,
      sourceIsFolder: true,
      args: settings.naming,
      creationDate: creationDate,
    );
    final video = isVideoPath(source);
    var size = video ? settings.outputSize : null;
    // A photo keeps its size and takes only the window (spec §10.77).
    // Its own where the Review page gave it one (spec §10.281).
    final photoCut = video ? null : settings.photoCutOf(source);
    if (size != null) {
      // A size that leaves this video as it is (a resolution it does not
      // reach) is no size: the file takes the run's usual way.
      try {
        final clip = await engine.probe(source);
        if (size.frameFor(clip.width, clip.height) == null) {
          size = null;
        }
      } on EngineException {
        // The run itself says what is wrong with the file.
      }
    }
    if (size != null && size.h264) {
      // A copy for sharing is an MP4 whatever the source is.
      filename = p.setExtension(filename, '.mp4');
    }
    if (!video && photoFormatOf(filename) == null) {
      // An HEIC photo (the iPhone's) comes out as a JPEG.
      filename = '${p.withoutExtension(filename)}.jpg';
    }
    final target = unique.unique(p.join(outputDir, filename));

    final matchDate = creationDate.add(
      Duration(microseconds: (settings.mediaShiftSeconds * 1e6).round()),
    );
    final dive = await manager.diveAt(matchDate);
    if (manager.isNotEmpty && dive == null) {
      listener.message('Warning: No matching dive log found for $name.');
    }
    final profile = settings.colorProfile;
    final color = profile == null ? null : ColorEngine(profile);
    final control = _control = RunControl();
    final drawn = layersToDraw(layers, matched: dive != null);
    final auto = settings.autoColor && color != null;
    if (auto && video) {
      listener.message(autoVideoMessage(name));
    }
    try {
      void progress(double percent) => listener.progress(name, percent);
      if (video) {
        if (color == null &&
            drawn.isEmpty &&
            size == null &&
            partOf(settings, source) == null) {
          // Nothing to change: the file as it is.
          File(source).copySync(target);
        } else {
          final run = MobileVideoRun(
            engine: engine,
            tempDir: tempDir,
            renderer: renderer,
            painter: painter,
            units: units,
            movingCrop: movingCrop,
          );
          // Several parts (spec §10.167): in the video's order and inside
          // it, each written and the files joined by the engine.
          var parts = partsOf(settings, source);
          if (parts != null && parts.parts.length > 1) {
            try {
              parts = parts.within(
                (await engine.probe(source)).durationSeconds,
              );
            } on EngineException {
              // The run itself says what is wrong with the file.
            }
          }
          final lines = parts != null && parts.parts.length > 1
              ? await run.processParts(
                  input: source,
                  output: target,
                  parts: parts,
                  color: color,
                  layers: drawn,
                  dive: dive,
                  matchDate: matchDate,
                  size: size,
                  onProgress: progress,
                  onRestart: () => listener.message(restartMessage(name)),
                  control: control,
                )
              : await run.process(
                  input: source,
                  output: target,
                  color: color,
                  layers: drawn,
                  dive: dive,
                  matchDate: matchDate,
                  size: size,
                  part: parts?.parts.firstOrNull?.clip,
                  onProgress: progress,
                  onRestart: () => listener.message(restartMessage(name)),
                  control: control,
                );
          for (final line in lines) {
            listener.message('$name: $line');
          }
        }
      } else if (color != null ||
          drawn.isNotEmpty ||
          photoCut != null ||
          isRawPath(source)) {
        final format = photoFormatOf(target)!;
        var bytes =
            await PhotoRun(
              renderer: renderer,
              painter: painter,
              engine: color,
              units: units,
              autoColor: auto,
              style: settings.photoStyle,
              styleStrength: settings.colorStyleStrength,
              // To the log only, as on the desktop.
              onAutoColor: (choice) =>
                  AppLog.note('Color', autoPhotoMessage(name, choice)),
            ).process(
              await _photoBytes(source, name, listener),
              format: format,
              colorCorrect: color != null,
              layers: drawn,
              dive: dive,
              matchDate: matchDate,
              cut: photoCut,
            );
        if (format == PhotoFormat.jpeg) {
          bytes = _withDates(bytes, meta, name, listener);
          // The camera, the lens and the exposure too (spec §10.195).
          try {
            bytes = withJpegCamera(bytes, readFileCamera(source));
          } on Object catch (e) {
            listener.message(
              '$name: Warning: the camera\'s tags could not be written ($e)',
            );
          }
        }
        File(target).writeAsBytesSync(bytes, flush: true);
        progress(100);
      } else {
        File(source).copySync(target);
      }
    } on Object {
      _remove(target);
      rethrow;
    } finally {
      _control = null;
    }
    if (control.stopped) {
      _remove(target);
      throw const RunStopped();
    }
    return target;
  }

  // [jpeg] with the source's EXIF dates and offsets ([meta]).
  static Uint8List _withDates(
    Uint8List jpeg,
    MediaTags? meta,
    String name,
    ColorBatchListener listener,
  ) {
    final tags = {
      for (final MapEntry(:key, :value) in (meta ?? const {}).entries)
        if (jpegDateTags.containsKey(key) && value != null) key: '$value',
      // The app's name as the program that wrote it (0.2 fixing FIX14).
      if (appVersion case final version?)
        jpegSoftwareTag: softwareText(version),
    };
    if (tags.isEmpty) {
      return jpeg;
    }
    try {
      final written = writeJpegDates(jpeg, tags);
      // The app's own tag, in an XMP packet.
      return switch (appVersion) {
        final version? => withJpegXmp(written, appXmpPacket(version)),
        null => written,
      };
    } on Object catch (e) {
      listener.message('$name: Warning: the dates could not be written ($e)');
      return jpeg;
    }
  }

  // The photo's bytes for the reader; of a RAW file read as the camera's
  // JPEG the run says so.
  static Future<Uint8List> _photoBytes(
    String source,
    String name,
    ColorBatchListener listener,
  ) async {
    final (bytes, raw) = await readPhoto(source);
    if (raw == RawSource.cameraJpeg) {
      listener.message(cameraJpegMessage(name));
    }
    return bytes;
  }

  static void _remove(String path) {
    try {
      File(path).deleteSync();
    } on FileSystemException {
      // Not there.
    }
  }
}
