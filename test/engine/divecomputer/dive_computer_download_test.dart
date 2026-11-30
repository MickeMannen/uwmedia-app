// A download through libdivecomputer (spec §10.130) with a made-up
// carrier of bytes and no computer at its end: what the library wants
// sent comes out, a computer that does not answer ends it, and so does a
// cancel or a send that fails.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/engine/divecomputer/dive_computer_download.dart';
import 'package:uwmedia_app/engine/divecomputer/uwdc.dart';

void main() {
  final petrel = diveComputerModels().singleWhere(
    (m) => m.vendor == 'Shearwater' && m.product == 'Petrel 3',
  );

  test('the library\'s first words are sent; cancelled, it ends', () async {
    final sent = <Uint8List>[];
    final first = Completer<void>();
    final download = DiveComputerDownload(
      model: petrel.index,
      name: 'Petrel 3',
      write: (bytes) async {
        sent.add(bytes);
        if (!first.isCompleted) {
          first.complete();
        }
      },
    );
    final said = <DcEvent>[];
    download.events.listen(said.add);
    final running = download.run();
    await first.future.timeout(const Duration(seconds: 10));
    // Something was asked of the computer, in Bluetooth-sized packets.
    expect(sent.first, isNotEmpty);
    expect(sent.first.length, lessThanOrEqualTo(512));
    download.cancel();
    final done = await running.timeout(const Duration(seconds: 30));
    expect(done.ok, isFalse);
    expect(done.dives, 0);
    expect(said.whereType<DcDone>().single, same(done));
  });

  test('a send that fails ends it with an error', () async {
    final download = DiveComputerDownload(
      model: petrel.index,
      name: 'Petrel 3',
      write: (bytes) async => throw StateError('not connected'),
    );
    final done = await download.run().timeout(const Duration(seconds: 30));
    expect(done.ok, isFalse);
    expect(done.cancelled, isFalse);
    expect(done.words, isNotEmpty);
  });

  test('packets that are no answer do not confuse it', () async {
    DiveComputerDownload? download;
    var writes = 0;
    download = DiveComputerDownload(
      model: petrel.index,
      name: 'Petrel 3',
      write: (bytes) async {
        writes++;
        // Rubbish back, then nothing more.
        download!.received(Uint8List.fromList([1, 2, 3, 4, 5]));
        if (writes > 20) {
          download.cancel();
        }
      },
    );
    Timer(const Duration(seconds: 8), () => download!.cancel());
    final done = await download.run().timeout(const Duration(seconds: 40));
    expect(done.ok, isFalse);
    expect(writes, greaterThan(0));
  });
}
