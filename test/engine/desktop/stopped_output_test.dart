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

  test('a file the run began is removed', () async {
    final path = p.join(tmp.path, 'out.mp4');
    final begun = StoppedOutput(path);
    File(path).writeAsBytesSync([1, 2, 3]);
    await begun.remove();
    expect(File(path).existsSync(), isFalse);
  });

  test('nothing written: nothing removed, no error', () async {
    await StoppedOutput(p.join(tmp.path, 'never.mp4')).remove();
    expect(tmp.listSync(), isEmpty);
  });

  test('a file that was there and was not touched stays', () async {
    final path = p.join(tmp.path, 'earlier.mp4');
    File(path).writeAsBytesSync([1, 2, 3]);
    await StoppedOutput(path).remove();
    expect(File(path).readAsBytesSync(), [1, 2, 3]);
  });

  test('a file that was there and was written over is removed', () async {
    final path = p.join(tmp.path, 'again.mp4');
    File(path).writeAsBytesSync([1, 2, 3]);
    final begun = StoppedOutput(path);
    File(path).writeAsBytesSync([1, 2]);
    await begun.remove();
    expect(File(path).existsSync(), isFalse);
  });

  test('a folder of pictures the run made is removed, one that was there '
      'stays', () async {
    final fresh = p.join(tmp.path, 'sequence');
    final begun = StoppedOutput(fresh);
    Directory(fresh).createSync();
    File(p.join(fresh, '0001.png')).writeAsBytesSync([1]);
    await begun.remove();
    expect(Directory(fresh).existsSync(), isFalse);

    final old = Directory(p.join(tmp.path, 'old'))..createSync();
    File(p.join(old.path, '0001.png')).writeAsBytesSync([1]);
    final again = StoppedOutput(old.path);
    File(p.join(old.path, '0002.png')).writeAsBytesSync([1]);
    await again.remove();
    expect(old.listSync().length, 2);
  });

  test('a file still held when the run stops is removed once it is let go '
      '(Windows refuses while a program has it open)', () async {
    final path = p.join(tmp.path, 'held.mp4');
    final begun = StoppedOutput(path);
    final held = File(path).openSync(mode: FileMode.write)
      ..writeFromSync([1, 2, 3]);
    final let = Future<void>.delayed(
      const Duration(milliseconds: 400),
      held.closeSync,
    );
    await begun.remove();
    await let;
    expect(File(path).existsSync(), isFalse);
  });
}
