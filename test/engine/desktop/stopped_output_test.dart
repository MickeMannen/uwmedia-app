// What a stopped run had begun to write is removed, and nothing else
// (lib/engine/desktop/stopped_output.dart, spec §10.157).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/engine/desktop/stopped_output.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('uwmedia_stopped_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a file the run began is removed', () {
    final path = p.join(tmp.path, 'out.mp4');
    final begun = StoppedOutput(path);
    File(path).writeAsBytesSync([1, 2, 3]);
    begun.remove();
    expect(File(path).existsSync(), isFalse);
  });

  test('nothing written: nothing removed, no error', () {
    StoppedOutput(p.join(tmp.path, 'never.mp4')).remove();
    expect(tmp.listSync(), isEmpty);
  });

  test('a file that was there and was not touched stays', () {
    final path = p.join(tmp.path, 'earlier.mp4');
    File(path).writeAsBytesSync([1, 2, 3]);
    StoppedOutput(path).remove();
    expect(File(path).readAsBytesSync(), [1, 2, 3]);
  });

  test('a file that was there and was written over is removed', () {
    final path = p.join(tmp.path, 'again.mp4');
    File(path).writeAsBytesSync([1, 2, 3]);
    final begun = StoppedOutput(path);
    File(path).writeAsBytesSync([1, 2]);
    begun.remove();
    expect(File(path).existsSync(), isFalse);
  });

  test('a folder of pictures the run made is removed, one that was there '
      'stays', () {
    final fresh = p.join(tmp.path, 'sequence');
    final begun = StoppedOutput(fresh);
    Directory(fresh).createSync();
    File(p.join(fresh, '0001.png')).writeAsBytesSync([1]);
    begun.remove();
    expect(Directory(fresh).existsSync(), isFalse);

    final old = Directory(p.join(tmp.path, 'old'))..createSync();
    File(p.join(old.path, '0001.png')).writeAsBytesSync([1]);
    final again = StoppedOutput(old.path);
    File(p.join(old.path, '0002.png')).writeAsBytesSync([1]);
    again.remove();
    expect(old.listSync().length, 2);
  });
}
