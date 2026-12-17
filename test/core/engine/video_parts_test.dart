// The parts of one video written as one file (spec §10.167): the model,
// the fades' times and the commands that join the part files.
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/crop/crop_track.dart';
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/engine/video_parts.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

void main() {
  group('the parts of a video', () {
    test('one part of 0.2 reads as a list of one, joined with a cut', () {
      final parts = VideoParts.one((start: 2.0, end: 6.0));
      expect(parts.parts.single.clip, (start: 2.0, end: 6.0));
      expect(parts.parts.single.track, isNull);
      expect(parts.join, PartJoin.cut);
      expect(parts.seconds, 4.0);
    });

    test("are written in the video's order, inside the video", () {
      final way = CropTrack(const [CropKeyframe(21, 0.2, 0.5)]);
      final kept = partsWithin([
        VideoPart(20, 30, track: way),
        const VideoPart(-2, 4),
        const VideoPart(55, 70),
      ], 60);
      expect(
        [for (final part in kept) part.clip],
        [
          (start: 0.0, end: 4.0),
          (start: 20.0, end: 30.0),
          (start: 55.0, end: 60.0),
        ],
      );
      // A part keeps its own way.
      expect(kept[1].track, same(way));
      expect(kept[0].track, isNull);
    });

    test('no frame twice: a part starts where the one ahead of it ends', () {
      final kept = partsWithin(const [VideoPart(0, 10), VideoPart(8, 14)], 60);
      expect(
        [for (final part in kept) part.clip],
        [(start: 0.0, end: 10.0), (start: 10.0, end: 14.0)],
      );
    });

    test('a part left shorter than the shortest is not written', () {
      expect(minPartSeconds, 1.0);
      final kept = partsWithin(const [
        VideoPart(0, 10),
        VideoPart(9.5, 10.4),
        VideoPart(12, 12.5),
        VideoPart(59.5, 80),
        VideoPart(20, 21),
      ], 60);
      expect(
        [for (final part in kept) part.clip],
        [(start: 0.0, end: 10.0), (start: 20.0, end: 21.0)],
      );
      expect(partsWithin(const [VideoPart(0, 10)], 0), isEmpty);
    });

    test('the video written is the parts, less a fade at each join', () {
      const parts = [VideoPart(0, 10), VideoPart(20, 24), VideoPart(30, 36)];
      expect(const VideoParts(parts).seconds, 20.0);
      expect(
        const VideoParts(parts, join: PartJoin.fade).seconds,
        20.0 - 2 * partFadeSeconds,
      );
      // One part has no join.
      expect(
        const VideoParts([VideoPart(0, 10)], join: PartJoin.fade).seconds,
        10.0,
      );
    });

    test('a fade is no longer than half the shortest part', () {
      expect(partFadeSeconds, 0.5);
      expect(fadeFor([10, 4, 6]), 0.5);
      expect(fadeFor([10, 0.6, 6]), 0.3);
      expect(fadeFor([10, 0]), 0);
    });

    test('each fade starts a fade before the end of what is written', () {
      // 10 s, then 4 s, then 6 s, half a second each fade: the first at
      // 9.5 s, the second at 10 + 4 - 0.5 - 0.5 = 13 s.
      expect(fadeOffsets([10, 4, 6], 0.5), [9.5, 13.0]);
      expect(fadeOffsets([10], 0.5), isEmpty);
    });
  });

  group('working on the list', () {
    const parts = [VideoPart(10, 20), VideoPart(30, 40)];

    test('the part a time lies in, its ends included', () {
      expect(partAt(parts, 10), 0);
      expect(partAt(parts, 20), 0);
      expect(partAt(parts, 35), 1);
      expect(partAt(parts, 25), isNull);
      expect(partAt(const [], 5), isNull);
    });

    test('a new part: five seconds from the mark, where there is room', () {
      // A part between two places marked, in either order.
      expect(markedPart(const [], 12, 20, 60)!.clip, (start: 12.0, end: 20.0));
      expect(markedPart(const [], 20, 12, 60)!.clip, (start: 12.0, end: 20.0));
      expect(markedPart(const [], 12, 12.5, 60), isNull);
      const there = [VideoPart(10, 20)];
      expect(markedPart(there, 5, 25, 60), isNull, reason: 'a part between');
      expect(markedPart(there, 15, 30, 60), isNull, reason: 'in a part');
      expect(markedPart(there, 22, 30, 60)!.clip, (start: 22.0, end: 30.0));
      expect(markedPart(there, 2, 8, 60)!.clip, (start: 2.0, end: 8.0));
      expect(newPartSeconds, 5.0);
      expect(newPartAt(const [], 12, 60)!.clip, (start: 12.0, end: 17.0));
      // Up to the next part, or the video's end.
      expect(newPartAt(parts, 27, 60)!.clip, (start: 27.0, end: 30.0));
      expect(newPartAt(parts, 58, 60)!.clip, (start: 58.0, end: 60.0));
      // Too near the next one: it starts earlier, a second long.
      expect(newPartAt(parts, 29.6, 60)!.clip, (start: 29.0, end: 30.0));
      expect(newPartAt(parts, 59.5, 60)!.clip, (start: 59.0, end: 60.0));
      // In a part already, or no room for a second between two.
      expect(newPartAt(parts, 15, 60), isNull);
      expect(
        newPartAt(const [VideoPart(10, 20), VideoPart(20.5, 40)], 20.2, 60),
        isNull,
      );
    });

    test("a part goes in at its place in the video's order", () {
      expect(
        [for (final p in withPart(parts, const VideoPart(22, 27))) p.start],
        [10.0, 22.0, 30.0],
      );
    });

    test('a split leaves two parts, each with the way of the one', () {
      final way = CropTrack(const [CropKeyframe(12, 0.2, 0.5)]);
      final list = [VideoPart(10, 20, track: way), const VideoPart(30, 40)];
      expect(canSplitAt(list, 0, 14), isTrue);
      final split = splitAt(list, 0, 14);
      expect(
        [for (final p in split) p.clip],
        [
          (start: 10.0, end: 14.0),
          (start: 14.0, end: 20.0),
          (start: 30.0, end: 40.0),
        ],
      );
      expect(split[0].track, same(way));
      expect(split[1].track, same(way));
      // Not within a second of an end.
      expect(canSplitAt(list, 0, 10.5), isFalse);
      expect(canSplitAt(list, 0, 19.5), isFalse);
      expect(splitAt(list, 0, 19.5), same(list));
    });

    test('a part reaches to its neighbours and no further', () {
      expect(reachOf(parts, 0, 60), (start: 0.0, end: 30.0));
      expect(reachOf(parts, 1, 60), (start: 20.0, end: 60.0));
    });

    test('what a page says of the parts', () {
      expect(partsSummary(null, 370), 'The whole video, 6:10');
      expect(
        partsSummary(VideoParts.one((start: 5.0, end: 15.0)), 370),
        '1 part, 0:10 of 6:10',
      );
      expect(
        partsSummary(
          const VideoParts([
            VideoPart(12, 48),
            VideoPart(125, 151),
            VideoPart(280, 320),
          ]),
          370,
        ),
        '3 parts, 1:42 of 6:10',
      );
    });
  });

  group("a part's own way through the picture", () {
    const cut = PictureCut(shape: ShareShape.squareCropped, at: 0.5, size: 0.8);

    test('goes into the size of that part; the shape and size stay', () {
      final way = CropTrack(const [
        CropKeyframe(1, 0, 0.5),
        CropKeyframe(3, 1, 0.5),
      ]);
      final size = const OutputSize.original(cut, smoothness: 0.4).withWay(way);
      expect(size.track, same(way));
      expect(size.smoothness, 0.4);
      expect(
        (size.cut.shape, size.cut.size, size.cut.at),
        (ShareShape.squareCropped, 0.8, 0.5),
      );
      expect(size.motionFor(640, 360, partStart: 1), isNotNull);

      final named = const OutputSize.resolution(
        '1080p',
        always: true,
        cut: cut,
      ).withWay(way);
      expect((named.resolution, named.always), ('1080p', true));
      expect(named.track, same(way));
    });

    test('a way that stands at one place puts the window there', () {
      final still = CropTrack(const [CropKeyframe(5, 0.9, 0.2)]);
      final size = const OutputSize.original(cut).withWay(still);
      expect((size.cut.at, size.cut.atY, size.cut.size), (0.9, 0.2, 0.8));
      expect(size.motionFor(640, 360), isNull);

      final copy = OutputSize.share(
        ShareCopy(shareInstagram, ShareShape.portraitCropped, cropSize: 0.7),
      ).withWay(still);
      expect(
        (copy.share!.cropAt, copy.share!.cropAtY, copy.share!.cropSize),
        (0.9, 0.2, 0.7),
      );
      expect(copy.h264, isTrue);
    });
  });

  group('the commands that join part files', () {
    final date = naive(2026, 12, 15, 10, 30);
    const parts = [(start: 1.0, end: 3.0), (start: 5.0, end: 8.0)];

    test('the list: each file and how long its picture is', () {
      expect(
        partsListText(["/work/it's/part_0.MP4", '/work/part_1.MP4'], [2, 3]),
        'ffconcat version 1.0\n'
        "file '/work/it'\\''s/part_0.MP4'\n"
        'duration 2.000000\n'
        "file '/work/part_1.MP4'\n"
        'duration 3.000000\n',
      );
      expect(
        partsListText([r'C:\work\part_0.mp4'], [2], windowsPaths: true),
        contains("file 'C:/work/part_0.mp4'"),
      );
    });

    test('the sound: AAC anew, uncompressed as it is, none without', () {
      expect(joinSoundArgs('aac\n'), ['-c:a', 'aac', '-b:a', '192k']);
      expect(joinSoundArgs('pcm_s16be\n'), ['-c:a', 'pcm_s16be']);
      expect(joinSoundArgs('pcm_s16be\n', h264: true), [
        '-c:a',
        'aac',
        '-b:a',
        '128k',
      ]);
      expect(joinSoundArgs(''), isEmpty);
      expect(joinSoundArgs(null), isEmpty);
    });

    test('a cut: the picture copied, the sound of each part in step', () {
      final args = joinCutArgs(
        listPath: '/work/parts.ffconcat',
        source: '/media/Dive.MP4',
        parts: parts,
        lengths: [2, 3],
        sound: joinSoundArgs('aac'),
        output: '/out/Dive.MP4',
        creationDate: date,
        tzOffsetMins: 60,
      );
      expect(args, [
        '-y',
        '-nostats',
        '-loglevel',
        'error',
        '-f',
        'concat',
        '-safe',
        '0',
        '-i',
        '/work/parts.ffconcat',
        '-ss',
        '1.000',
        '-t',
        '2.000000',
        '-vn',
        '-i',
        '/media/Dive.MP4',
        '-ss',
        '5.000',
        '-t',
        '3.000000',
        '-vn',
        '-i',
        '/media/Dive.MP4',
        '-filter_complex',
        '[1:a:0]apad=whole_dur=2.000000,atrim=duration=2.000000,'
            'asetpts=PTS-STARTPTS[pa0];'
            '[2:a:0]apad=whole_dur=3.000000,atrim=duration=3.000000,'
            'asetpts=PTS-STARTPTS[pa1];'
            '[pa0][pa1]concat=n=2:v=0:a=1[pas]',
        '-map',
        '0:v:0',
        '-map',
        '[pas]',
        '-c:v',
        'copy',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-map_metadata',
        '0',
        '-movflags',
        '+faststart+use_metadata_tags',
        '-tag:v',
        'hvc1',
        '-color_primaries',
        '1',
        '-color_trc',
        '1',
        '-colorspace',
        '1',
        '-metadata',
        'creation_time=2026-12-15T10:30:00+0100',
        '/out/Dive.MP4',
      ]);
    });

    test('a cut of a video without sound reads the list alone', () {
      final args = joinCutArgs(
        listPath: '/work/parts.ffconcat',
        source: '/media/Dive.MP4',
        parts: parts,
        lengths: [2, 3],
        sound: const [],
        output: '/out/Dive.mp4',
        creationDate: date,
        h264: true,
      );
      expect(args.where((arg) => arg == '-i'), hasLength(1));
      expect(args, isNot(contains('-filter_complex')));
      expect(args, isNot(contains('hvc1')));
      expect(args, containsAllInOrder(['-map', '0:v:0', '-c:v', 'copy']));
    });

    test('a fade: each picture into the next, and the sound the same', () {
      final args = joinFadeArgs(
        files: ['/work/part_0.MP4', '/work/part_1.MP4', '/work/part_2.MP4'],
        source: '/media/Dive.MP4',
        parts: [...parts, (start: 20.0, end: 26.0)],
        lengths: [2, 3, 6],
        fade: 0.5,
        fps: 30,
        hasSound: true,
        outputArgs: ['-c:v', 'libx265', '/out/Dive.MP4'],
      );
      expect(args.where((arg) => arg == '-i'), hasLength(6));
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(
        graph,
        '[0:v:0]fps=30.000,settb=AVTB,setpts=PTS-STARTPTS[pv0];'
        '[1:v:0]fps=30.000,settb=AVTB,setpts=PTS-STARTPTS[pv1];'
        '[2:v:0]fps=30.000,settb=AVTB,setpts=PTS-STARTPTS[pv2];'
        '[pv0][pv1]xfade=transition=fade:duration=0.500000:'
        'offset=1.500000[pvx1];'
        '[pvx1][pv2]xfade=transition=fade:duration=0.500000:'
        'offset=4.000000[pvs];'
        '[3:a:0]apad=whole_dur=2.000000,atrim=duration=2.000000,'
        'asetpts=PTS-STARTPTS[pa0];'
        '[4:a:0]apad=whole_dur=3.000000,atrim=duration=3.000000,'
        'asetpts=PTS-STARTPTS[pa1];'
        '[5:a:0]apad=whole_dur=6.000000,atrim=duration=6.000000,'
        'asetpts=PTS-STARTPTS[pa2];'
        '[pa0][pa1]acrossfade=d=0.500000:c1=tri:c2=tri[pax1];'
        '[pax1][pa2]acrossfade=d=0.500000:c1=tri:c2=tri[pas]',
      );
      expect(args.sublist(args.indexOf('-filter_complex') + 2), [
        '-map',
        '[pvs]',
        '-map',
        '[pas]',
        '-c:v',
        'libx265',
        '/out/Dive.MP4',
      ]);
    });

    test('a part of several is written without sound', () {
      final args = colorOutputArgs(
        output: '/work/part_0.MP4',
        creationDate: date,
        encoder: 'libx265',
        tenBit: false,
        sound: noSoundArgs,
      );
      expect(args, contains('-an'));
      expect(args, isNot(contains('-acodec')));
      expect(args.last, '/work/part_0.MP4');
    });
  });
}
