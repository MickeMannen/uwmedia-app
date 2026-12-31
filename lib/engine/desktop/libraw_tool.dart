/// Cameras' RAW files developed by the LibRaw library, through the small
/// tool `uwraw` that ships beside ffmpeg in the downloads (spec §10.183;
/// `tool/libraw/`): for the systems with no decoder of their own
/// (Windows, Linux). The RAW file is only read.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/app_paths.dart';
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart' show EngineOs;
import 'package:uwmedia_app/engine/desktop/process_runner.dart';
import 'package:uwmedia_app/engine/raw_photo.dart';

/// The tool's file name on [os].
String libRawToolName(EngineOs os) =>
    os == EngineOs.windows ? 'uwraw.exe' : 'uwraw';

/// The tool in the folder of the tools the app ships with; `null` when
/// that folder has none (a build without it, the Apple stores' builds).
String? libRawToolIn(String? bundledBinDir, EngineOs os) {
  if (bundledBinDir == null) {
    return null;
  }
  final tool = p.join(bundledBinDir, libRawToolName(os));
  return File(tool).existsSync() ? tool : null;
}

/// What the tool is asked for a picture of [input] written to [output]:
/// at half the size, and with the camera's white balance times [gains]
/// (red, green, blue) when given.
List<String> libRawArgs(
  String input,
  String output, {
  bool half = false,
  List<double>? gains,
}) => [
  if (half) '--half',
  if (gains != null) ...[
    '--gains',
    for (final gain in gains) gain.toStringAsFixed(5),
  ],
  input,
  output,
];

/// A developer of RAW files on the tool at [tool]: the picture as a BMP
/// (nothing lost on the way to the colour correction), with the colour
/// engine's own white balance when [rawBalance] is on (spec §10.175: the
/// file is first developed at half size with the camera's balance, the
/// engine looks at that, and its gains are set on the RAW data). `null`
/// for a file the tool cannot develop: the camera's JPEG inside it is
/// read then. [workDir] makes the working folder (the app's temporary
/// one when not given). With [small] the picture is developed at half
/// the size, for a preview: about a fifth of the time, and still wider
/// than the preview (owner on Windows, 2026-12-18: "very slow"; spec
/// §10.221).
RawDeveloper libRawDeveloper(
  String tool, {
  Directory Function()? workDir,
  bool small = false,
}) => (path) async {
  final work = (workDir ?? () => appTempDir('uwmedia_raw_'))();
  Future<Uint8List?> develop({bool half = false, List<double>? gains}) async {
    final output = p.join(work.path, half ? 'small.bmp' : 'picture.bmp');
    final ToolRun run;
    try {
      run = await ToolRun.start(
        tool,
        libRawArgs(path, output, half: half, gains: gains),
      );
    } on ProcessException {
      return null;
    }
    // What it says is not shown: a file it cannot develop is read
    // as its camera's JPEG.
    await run.lines.drain<void>();
    if (await run.exitCode != 0) {
      return null;
    }
    final file = File(output);
    return file.existsSync() ? file.readAsBytes() : null;
  }

  try {
    List<double>? gains;
    if (rawBalance) {
      // The balance of a file looked at before is kept (the Review
      // page's large picture after its small one, the run after the
      // preview): one development in place of two (spec §10.282).
      final stamp = _stampOf(path);
      final kept = stamp == null ? null : _gainsKept[path];
      if (kept != null && kept.$1 == stamp) {
        gains = kept.$2;
      } else {
        final looked = await develop(half: true);
        if (looked == null) {
          return null;
        }
        gains = await balanceGainsOfPicture(looked);
        if (stamp != null) {
          _gainsKept.remove(path);
          _gainsKept[path] = (stamp, gains);
          while (_gainsKept.length > _gainsKeptMost) {
            _gainsKept.remove(_gainsKept.keys.first);
          }
        }
        // No gains to set: the half-size picture is the preview's.
        if (small && gains == null) {
          return looked;
        }
      }
    }
    return await develop(half: small, gains: gains);
  } on FileSystemException {
    return null;
  } finally {
    try {
      work.deleteSync(recursive: true);
    } on FileSystemException {
      // The sweep at the next start takes it.
    }
  }
};

// The balance's gains by file, with the file's size and time when they
// were looked at (`null` gains: the camera's balance is kept).
final _gainsKept = <String, (String, List<double>?)>{};
const _gainsKeptMost = 2000;

String? _stampOf(String path) {
  try {
    final stat = File(path).statSync();
    return stat.type == FileSystemEntityType.notFound
        ? null
        : '${stat.size} ${stat.modified.microsecondsSinceEpoch}';
  } on FileSystemException {
    return null;
  }
}

/// The kept balances forgotten (a test's own files).
void libRawGainsForget() => _gainsKept.clear();
