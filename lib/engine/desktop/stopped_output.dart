/// What a stopped run had begun to write (spec §10.157): a video cut
/// short where ffmpeg was ended is no result, and is not left in the
/// output folder under the name of one.
library;

import 'dart:io';

/// The output of one file of a run, looked at before anything is written
/// there, so that [remove] takes away only what the run itself wrote: a
/// file that was there before and was not touched (Stop came before the
/// writing began) stays as it was.
class StoppedOutput {
  StoppedOutput(this.path) : _before = _look(path);

  final String path;
  final (FileSystemEntityType, DateTime, int) _before;

  static (FileSystemEntityType, DateTime, int) _look(String path) {
    final stat = FileStat.statSync(path);
    return (stat.type, stat.modified, stat.size);
  }

  /// Removes what the stopped run wrote at [path]: a file that is new or
  /// was written over, a folder (a sequence of pictures) that is new.
  ///
  /// Tried again for up to [patience] while something holds it: on
  /// Windows a file cannot be removed while a program has it open, and
  /// ffmpeg, ended a moment ago, or a virus scanner may still have (the
  /// Windows runner left the half video behind, 2026-12-25 on).
  Future<void> remove({Duration patience = const Duration(seconds: 5)}) async {
    final watch = Stopwatch()..start();
    while (true) {
      try {
        final now = _look(path);
        if (now.$1 == FileSystemEntityType.file && now != _before) {
          File(path).deleteSync();
        } else if (now.$1 == FileSystemEntityType.directory &&
            _before.$1 == FileSystemEntityType.notFound) {
          Directory(path).deleteSync(recursive: true);
        }
        return;
      } on FileSystemException {
        if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound ||
            watch.elapsed >= patience) {
          // Gone already, or held for good.
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
