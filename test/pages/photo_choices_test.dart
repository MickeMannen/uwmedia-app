// The Review page's pictures (lib/pages/color/photo_choices.dart, spec
// §10.261): made on request, kept within bounds, nothing of an old set
// kept after a clear, a picture that fails failing alone.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/pages/color/photo_choices.dart';

RgbImage _grey(int level) =>
    RgbImage(4, 3, Uint8List.fromList(List.filled(4 * 3 * 3, level)));

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  PhotoChoice look(String name) => (look: name, style: null, strength: 1.0);

  test('a photo with a correction of its own: made and kept apart from the '
      'look\'s (spec §10.281)', () async {
    var variant = '';
    final asked = <String>[];
    final pictures = ReviewPictures(
      lookOff: 'Off',
      read: (path) async => _grey(100),
      correct: (small, name) async => _grey(1),
      correctPhoto: (small, name, path) async {
        asked.add('$path $name $variant');
        return _grey(path == '/a.jpg' && variant.isNotEmpty ? 220 : 50);
      },
      variantOf: (path, name) => path == '/a.jpg' ? variant : '',
    );
    addTearDown(pictures.dispose);
    Future<int> level(String path, String name) async {
      await _until(() => pictures.picture(path, look(name)) != null);
      final image = pictures.picture(path, look(name))!;
      return (await image.toByteData())!.buffer.asUint8List()[0];
    }

    expect(await level('/a.jpg', 'punchy'), 50);
    expect(await level('/b.jpg', 'punchy'), 50);
    // The first photo gets adjustments of its own: its picture is made
    // again, the other's is the one kept.
    variant = '0.500';
    expect(pictures.picture('/a.jpg', look('punchy')), isNull);
    expect(pictures.picture('/b.jpg', look('punchy')), isNotNull);
    expect(await level('/a.jpg', 'punchy'), 220);
    // Back to the look's: the picture made first is still there.
    variant = '';
    expect(pictures.picture('/a.jpg', look('punchy')), isNotNull);
    expect(await level('/a.jpg', 'punchy'), 50);
    expect(asked, ['/a.jpg punchy ', '/b.jpg punchy ', '/a.jpg punchy 0.500']);
    // No correction has no variant.
    variant = '0.500';
    expect(await level('/a.jpg', 'Off'), 100);
    variant = '0.900';
    expect(pictures.picture('/a.jpg', look('Off')), isNotNull);
  });

  test('a clear while a picture is made: nothing of it is kept', () async {
    var level = 10;
    final held = Completer<void>();
    var holding = true;
    final pictures = ReviewPictures(
      lookOff: 'Off',
      read: (path) async => _grey(100),
      correct: (small, name) async {
        if (holding) {
          await held.future;
        }
        return _grey(level);
      },
    );
    addTearDown(pictures.dispose);
    expect(pictures.picture('/a.jpg', look('punchy')), isNull);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // The profile's values change meanwhile: the old work is let go.
    pictures.clear();
    level = 200;
    holding = false;
    // Asked for again after the clear, before the old work ends: made
    // without another asking.
    expect(pictures.picture('/a.jpg', look('punchy')), isNull);
    var told = 0;
    pictures.addListener(() => told++);
    held.complete();
    await _until(() => told > 0);
    final image = pictures.picture('/a.jpg', look('punchy'))!;
    final data = (await image.toByteData())!.buffer.asUint8List();
    expect(data[0], 200);
  });

  test('a look that fails fails alone; a photo not read is not read', () async {
    final pictures = ReviewPictures(
      lookOff: 'Off',
      read: (path) async => path == '/bad.jpg' ? null : _grey(100),
      correct: (small, name) async =>
          name == 'vivid' ? throw StateError('no') : _grey(50),
    );
    addTearDown(pictures.dispose);
    pictures
      ..picture('/a.jpg', look('vivid'))
      ..picture('/a.jpg', look('punchy'))
      ..picture('/bad.jpg', look('punchy'));
    await _until(
      () =>
          pictures.picture('/a.jpg', look('punchy')) != null &&
          pictures.failed('/bad.jpg'),
    );
    expect(pictures.picture('/a.jpg', look('punchy')), isNotNull);
    expect(pictures.picture('/a.jpg', look('vivid')), isNull);
    expect(pictures.failed('/a.jpg'), isFalse);
    expect(pictures.failed('/bad.jpg'), isTrue);
  });

  test('the pictures kept are bounded', () async {
    var corrected = 0;
    final pictures = ReviewPictures(
      lookOff: 'Off',
      read: (path) async => _grey(100),
      correct: (small, name) async {
        corrected++;
        return _grey(50);
      },
    );
    addTearDown(pictures.dispose);
    final many = ReviewPictures.madeKept + 10;
    for (var i = 0; i < many; i++) {
      pictures.picture('/p$i.jpg', look('punchy'));
    }
    await _until(() => corrected == many);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    var kept = 0;
    for (var i = 0; i < many; i++) {
      // Asking again only counts what is there now (the rest are made
      // anew, later).
      if (pictures.picture('/p$i.jpg', look('punchy')) != null) {
        kept++;
      }
    }
    expect(kept, ReviewPictures.madeKept);
  });

  test('made four at a time, a photo read once for two looks; idle after '
      '(owner, 2026-12-23: "4 by 4")', () async {
    final reads = <String, int>{};
    var running = 0;
    var most = 0;
    final pictures = ReviewPictures(
      lookOff: 'Off',
      workers: 4,
      read: (path) async {
        reads[path] = (reads[path] ?? 0) + 1;
        running++;
        most = running > most ? running : most;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        running--;
        return _grey(100);
      },
      correct: (small, name) async => _grey(50),
    );
    addTearDown(pictures.dispose);
    var idle = false;
    expect(pictures.idle(), completes);
    for (var i = 0; i < 8; i++) {
      pictures.picture('/$i.jpg', look('punchy'));
    }
    // The same photo with another look while its read is under way.
    pictures.picture('/7.jpg', look('vivid'));
    expect(pictures.waiting, 9);
    unawaited(pictures.idle().then((_) => idle = true));
    await _until(() => idle);
    expect(idle, isTrue);
    expect(pictures.waiting, 0);
    expect(most, 4);
    expect(reads.values.every((n) => n == 1), isTrue, reason: '$reads');
    expect(pictures.picture('/7.jpg', look('vivid')), isNotNull);
    expect(pictures.picture('/0.jpg', look('punchy')), isNotNull);
  });

  test('the photo chosen is made next, its card first (owner, '
      '2026-12-23)', () async {
    // Each photo read as a grey of its number; each correction says
    // which photo and look it made.
    final made = <String>[];
    final pictures = ReviewPictures(
      lookOff: 'Off',
      read: (path) async => _grey(int.parse(path.substring(1, 2))),
      correct: (small, name) async {
        made.add('${small.rgb[0]} $name');
        return _grey(50);
      },
    );
    addTearDown(pictures.dispose);
    for (var i = 0; i < 6; i++) {
      pictures.picture('/$i.jpg', look('punchy'));
    }
    pictures
      ..prefer('/2.jpg', look('punchy'))
      // Its other look and another photo asked for after: the chosen
      // photo's card still first, then its other look.
      ..picture('/2.jpg', look('vivid'))
      ..picture('/5.jpg', look('punchy'));
    await pictures.idle();
    // /0.jpg was under way already when /2.jpg was chosen.
    expect(made.take(3), ['0 punchy', '2 punchy', '2 vivid']);
    expect(made, hasLength(7));
  });

  test('a slider that moves: the picture made last is shown meanwhile, and '
      'the values passed are not made (spec §10.282)', () async {
    var variant = '0.100';
    final gate = Completer<void>();
    final corrected = <String>[];
    final pictures = ReviewPictures(
      lookOff: 'Off',
      read: (path) async => _grey(100),
      correct: (small, name) async => _grey(1),
      correctPhoto: (small, name, path) async {
        final now = variant;
        corrected.add(now);
        if (now != '0.100') {
          await gate.future;
        }
        return _grey(50);
      },
      variantOf: (path, name) => variant,
    );
    addTearDown(pictures.dispose);
    expect(pictures.latest('/a.jpg'), isNull);
    await _until(() => pictures.picture('/a.jpg', look('punchy')) != null);
    final first = pictures.picture('/a.jpg', look('punchy'));
    expect(pictures.latest('/a.jpg'), same(first));
    // The slider moves over three values: the first is under way, the
    // second is dropped, the third is made.
    for (final value in ['0.200', '0.300', '0.400']) {
      variant = value;
      expect(pictures.picture('/a.jpg', look('punchy')), isNull);
      pictures.dropWaiting('/a.jpg', keep: look('punchy'));
      // What was made last is still there to show.
      expect(pictures.latest('/a.jpg'), same(first));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    gate.complete();
    await pictures.idle();
    expect(corrected, ['0.100', '0.200', '0.400']);
    expect(pictures.latest('/a.jpg'), isNot(same(first)));
    expect(
      pictures.latest('/a.jpg'),
      same(pictures.picture('/a.jpg', look('punchy'))),
    );
    // Another photo's requests are left alone, and a clear forgets.
    pictures.clear();
    expect(pictures.latest('/a.jpg'), isNull);
  });
}
