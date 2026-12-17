// The moving crop window's track (lib/core/crop/crop_track.dart, spec
// §10.121): keyframes kept in order, one at a time, the place between
// them, and the place that centres the window on a point.
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart';

void main() {
  test('keyframes: in order of time, one at a time', () {
    final track = CropTrack(const [
      CropKeyframe(4, 0.8, 0.5),
      CropKeyframe(1, 0.2, 0.5),
    ]);
    expect([for (final k in track.keyframes) k.seconds], [1, 4]);
    expect(track.isNotEmpty, isTrue);
    expect(CropTrack().isEmpty, isTrue);

    // Another time: one more. The same time (within a fiftieth of a
    // second): in its place.
    final more = track.withKeyframe(const CropKeyframe(2, 0.4, 0.1));
    expect([for (final k in more.keyframes) k.seconds], [1, 2, 4]);
    final same = more.withKeyframe(const CropKeyframe(2.01, 0.9, 0.9));
    expect(same.keyframes, hasLength(3));
    expect(same.keyframes[1], const CropKeyframe(2.01, 0.9, 0.9));
    expect(same.indexAt(2.0), 1);
    expect(same.indexAt(2.5), -1);
    // The first track is as it was.
    expect(track.keyframes, hasLength(2));

    expect([for (final k in same.without(0).keyframes) k.seconds], [2.01, 4]);
    expect(same.without(7).keyframes, hasLength(3));
  });

  test('a keyframe says whether it was set by hand', () {
    const hand = CropKeyframe(1, 0.5, 0.5);
    const followed = CropKeyframe(1, 0.5, 0.5, byHand: false);
    expect(hand.byHand, isTrue);
    expect(hand == followed, isFalse);
    expect(hand, const CropKeyframe(1, 0.5, 0.5));
    expect('$followed', contains('followed'));
  });

  test('the place: held before and after, a straight line between', () {
    expect(CropTrack().placeAt(3), isNull);
    final one = CropTrack(const [CropKeyframe(5, 0.3, 0.7)]);
    expect(one.placeAt(0), (0.3, 0.7));
    expect(one.placeAt(5), (0.3, 0.7));
    expect(one.placeAt(99), (0.3, 0.7));

    final track = CropTrack(const [
      CropKeyframe(2, 0.0, 1.0),
      CropKeyframe(6, 1.0, 0.0),
      CropKeyframe(8, 0.5, 0.0),
    ]);
    expect(track.placeAt(1), (0.0, 1.0));
    expect(track.placeAt(2), (0.0, 1.0));
    expect(track.placeAt(3), (0.25, 0.75));
    expect(track.placeAt(4), (0.5, 0.5));
    expect(track.placeAt(6), (1.0, 0.0));
    expect(track.placeAt(7), (0.75, 0.0));
    expect(track.placeAt(8), (0.5, 0.0));
    expect(track.placeAt(9), (0.5, 0.0));
  });

  test('the place with smoothness: gently off and on, the same half way', () {
    final track = CropTrack(const [
      CropKeyframe(0, 0.0, 0.0),
      CropKeyframe(4, 1.0, 1.0),
    ]);
    // A quarter of the way in time: 0.25 in a straight line, 0.15625 by
    // the smoothstep, half way between the two with smoothness 0.5.
    expect(track.placeAt(1)!.$1, 0.25);
    expect(track.placeAt(1, smoothness: 1)!.$1, closeTo(0.15625, 1e-12));
    expect(track.placeAt(1, smoothness: 0.5)!.$1, closeTo(0.203125, 1e-12));
    expect(track.placeAt(2, smoothness: 1), (0.5, 0.5));
    expect(track.placeAt(3, smoothness: 1)!.$1, closeTo(0.84375, 1e-12));
    // Out of range counts as its nearest end; no number as none.
    expect(track.placeAt(1, smoothness: 7), track.placeAt(1, smoothness: 1));
    expect(track.placeAt(1, smoothness: -1), track.placeAt(1));
    expect(track.placeAt(1, smoothness: double.nan), track.placeAt(1));
    // The ends are the keyframes whatever the smoothness.
    expect(track.placeAt(0, smoothness: 1), (0.0, 0.0));
    expect(track.placeAt(4, smoothness: 1), (1.0, 1.0));
  });

  test('two keyframes at one time: no division by nothing', () {
    final track = CropTrack(const [
      CropKeyframe(1, 0.0, 0.0),
      CropKeyframe(1.5, 0.4, 0.4),
      CropKeyframe(1.5, 0.6, 0.6),
      CropKeyframe(3, 1.0, 1.0),
    ]);
    final place = track.placeAt(1.5)!;
    expect(place.$1.isFinite, isTrue);
    expect(track.placeAt(1.25), (0.2, 0.2));
  });

  test('the window centred on a point', () {
    // A window half the picture each way: the point in the middle is the
    // middle, a point a quarter in is the left end.
    expect(cropPlaceCentredOn(0.5, 0.5, 0.5, 0.5), (0.5, 0.5));
    expect(cropPlaceCentredOn(0.25, 0.75, 0.5, 0.5), (0.0, 1.0));
    final (at, atY) = cropPlaceCentredOn(0.4, 0.6, 0.5, 0.5);
    expect(at, closeTo(0.3, 1e-12));
    expect(atY, closeTo(0.7, 1e-12));
    // Near an edge the window stops at the edge.
    expect(cropPlaceCentredOn(0.05, 0.99, 0.5, 0.5), (0.0, 1.0));
    // No room one way (a 9:16 window as high as the picture): the middle.
    final (x, y) = cropPlaceCentredOn(0.7, 0.2, 0.3, 1.0);
    expect(x, closeTo((0.7 - 0.15) / 0.7, 1e-12));
    expect(y, 0.5);
  });
  test('shifted, and whether the window moves at all', () {
    final track = CropTrack(const [
      CropKeyframe(4, 0.2, 0.5),
      CropKeyframe(9, 0.8, 0.5, byHand: false),
    ]);
    final later = track.shifted(-4);
    expect([for (final k in later.keyframes) k.seconds], [0, 5]);
    expect(later.keyframes.last.byHand, isFalse);
    expect(track.moves, isTrue);
    expect(CropTrack().moves, isFalse);
    expect(CropTrack(const [CropKeyframe(1, 0.3, 0.3)]).moves, isFalse);
    expect(
      CropTrack(const [CropKeyframe(1, 0.3, 0.3), CropKeyframe(2, 0.3, 0.3)])
          .moves,
      isFalse,
    );
  });

  group('the motion an engine crops by', () {
    CropMotion motion({double smoothness = 0}) => CropMotion(
      width: 608,
      height: 1080,
      roomX: 1312,
      roomY: 0,
      track: CropTrack(const [
        CropKeyframe(2, 0.0, 0.5),
        CropKeyframe(6, 1.0, 0.5),
      ]),
      smoothness: smoothness,
    );

    test('the corner in pixels', () {
      final m = motion();
      expect(m.cornerAt(0), (0.0, 0.0));
      expect(m.cornerAt(4), (656.0, 0.0));
      expect(m.cornerAt(6), (1312.0, 0.0));
      expect(m.cornerAt(60), (1312.0, 0.0));
      // No keyframes: the middle.
      final still = CropMotion(
        width: 10,
        height: 10,
        roomX: 100,
        roomY: 40,
        track: CropTrack(),
      );
      expect(still.cornerAt(3), (50.0, 20.0));
    });

    test('samples: every step, the end and the keyframes, in order', () {
      final samples = motion().samples(7, step: 1.5);
      expect([for (final (t, _, _) in samples) t], [0, 1.5, 2, 3, 4.5, 6, 7]);
      expect(samples[2], (2.0, 0.0, 0.0));
      expect(samples[3].$2, closeTo(328, 1e-9));
      expect(samples.last, (7.0, 1312.0, 0.0));
      // Going straight from one sample to the next stays near the
      // window's own way, also with the gentle pace.
      final gentle = motion(smoothness: 1);
      final dense = gentle.samples(7);
      for (var t = 0.0; t < 7; t += 0.013) {
        final next = dense.indexWhere((s) => s.$1 >= t);
        final a = dense[next == 0 ? 0 : next - 1];
        final b = dense[next];
        final k = b.$1 == a.$1 ? 0.0 : (t - a.$1) / (b.$1 - a.$1);
        final straight = a.$2 + (b.$2 - a.$2) * k;
        expect(straight, closeTo(gentle.cornerAt(t).$1, 1.5), reason: '$t');
      }
    });

    test('as ffmpeg expressions of t', () {
      final m = motion();
      expect(
        m.ffmpegX,
        'if(lt(t,2.000),0,if(lt(t,6.000),(0+1312.000*((t-2.000)/4.000)),'
        '1312.000))',
      );
      // Nothing to move up and down: a number.
      expect(m.ffmpegY, 'if(lt(t,2.000),0,if(lt(t,6.000),0,0))');
      expect(
        motion(smoothness: 0.5).ffmpegX,
        contains('*(3-2*((t-2.000)/4.000))-((t-2.000)/4.000))*0.500)'),
      );
      // Two keyframes at one time: the later one, and no division by 0.
      final twice = CropMotion(
        width: 10,
        height: 10,
        roomX: 100,
        roomY: 0,
        track: CropTrack(const [
          CropKeyframe(1, 0.0, 0.5),
          CropKeyframe(1, 0.5, 0.5),
          CropKeyframe(3, 1.0, 0.5),
        ]),
      );
      expect(twice.ffmpegX, isNot(contains('/0')));
      expect(twice.ffmpegX, startsWith('if(lt(t,1.000),50.000,'));
    });

    test('the expression says what cornerAt says', () {
      // A small reader of the expressions written: numbers, t, + - * /,
      // brackets, lt and if.
      double eval(String text, double t) {
        var at = 0;
        late double Function() sum;
        double atom() {
          if (text.startsWith('if(', at)) {
            at += 3;
            final cond = sum();
            at++;
            final yes = sum();
            at++;
            final no = sum();
            at++;
            return cond != 0 ? yes : no;
          }
          if (text.startsWith('lt(', at)) {
            at += 3;
            final a = sum();
            at++;
            final b = sum();
            at++;
            return a < b ? 1 : 0;
          }
          if (text[at] == '(') {
            at++;
            final v = sum();
            at++;
            return v;
          }
          if (text[at] == 't') {
            at++;
            return t;
          }
          final start = at;
          if (text[at] == '-') {
            at++;
          }
          while (at < text.length && '0123456789.'.contains(text[at])) {
            at++;
          }
          return double.parse(text.substring(start, at));
        }

        double product() {
          var v = atom();
          while (at < text.length && '*/'.contains(text[at])) {
            final op = text[at++];
            final w = atom();
            v = op == '*' ? v * w : v / w;
          }
          return v;
        }

        sum = () {
          var v = product();
          while (at < text.length && '+-'.contains(text[at])) {
            final op = text[at++];
            final w = product();
            v = op == '+' ? v + w : v - w;
          }
          return v;
        };
        return sum();
      }

      for (final smoothness in [0.0, 0.6, 1.0]) {
        final m = CropMotion(
          width: 608,
          height: 400,
          roomX: 1312,
          roomY: 680,
          track: CropTrack(const [
            CropKeyframe(1, 0.1, 0.9),
            CropKeyframe(3.5, 0.8, 0.2),
            CropKeyframe(4, 0.8, 0.6),
            CropKeyframe(9, 0.0, 0.0),
          ]),
          smoothness: smoothness,
        );
        for (var t = 0.0; t < 10; t += 0.137) {
          final (x, y) = m.cornerAt(t);
          expect(eval(m.ffmpegX, t), closeTo(x, 0.01), reason: 'x at $t');
          expect(eval(m.ffmpegY, t), closeTo(y, 0.01), reason: 'y at $t');
        }
      }
    });
  });

  test('a place kept on its spot of the picture for another window '
      '(spec §10.163)', () {
    // A window 0.4 wide at 0.25 of its room: its middle at 0.35.
    final (at, atY) = cropPlaceKept(
      0.25,
      1,
      oldW: 0.4,
      oldH: 0.5,
      newW: 0.2,
      newH: 0.25,
    );
    expect(0.1 + at * 0.8, closeTo(0.35, 1e-9));
    // Its middle was at 0.75 from the top.
    expect(0.125 + atY * 0.75, closeTo(0.75, 1e-9));
    // No room: the middle. Past the edge: the edge.
    expect(cropPlaceKept(0, 0, oldW: 0.2, oldH: 0.2, newW: 1, newH: 0.9), (
      0.5,
      0.0,
    ));
    // From a window with no room, the middle of the picture.
    expect(cropPlaceKept(0.9, 0.1, oldW: 1, oldH: 1, newW: 0.5, newH: 0.5), (
      0.5,
      0.5,
    ));

    final track = CropTrack(const [
      CropKeyframe(1, 0.25, 1),
      CropKeyframe(2, 0.5, 0.5, byHand: false),
      CropKeyframe(3, 0, 0, correction: true),
    ]);
    expect(
      identical(
        track.keptFor(oldW: 0.4, oldH: 0.5, newW: 0.4, newH: 0.5),
        track,
      ),
      isTrue,
    );
    final kept = track.keptFor(oldW: 0.4, oldH: 0.5, newW: 0.2, newH: 0.25);
    expect(kept.keyframes, hasLength(3));
    expect(kept.keyframes[0].at, at);
    expect(kept.keyframes[0].atY, atY);
    expect(kept.keyframes[1], const CropKeyframe(2, 0.5, 0.5, byHand: false));
    expect(kept.keyframes[2].correction, isTrue);
    expect(kept.keyframes[2].at, closeTo(0.125, 1e-9));
  });

  test('the whole way moved as one, each place as far as it has room '
      '(spec §10.165)', () {
    final track = CropTrack([
      CropKeyframe(0, 0.5, 0.5),
      CropKeyframe(2, 0.1, 0.5, byHand: false),
    ]);
    expect(
      identical(track.movedBy(0, 0, width: 0.5, height: 1), track),
      isTrue,
    );
    // A window half the picture wide: its middle goes from 0.25 to 0.75,
    // so 0.1 of the picture is 0.2 of its room.
    final moved = track.movedBy(-0.1, 0.3, width: 0.5, height: 1);
    expect(moved.keyframes[0].at, closeTo(0.3, 1e-9));
    // Stopped at the edge.
    expect(moved.keyframes[1].at, 0);
    // No room up and down: the middle.
    expect(moved.keyframes[0].atY, 0.5);
    expect(moved.keyframes[1].byHand, isFalse);
    expect(moved.keyframes[1].seconds, 2);
  });
}
