/// The parts of one video that a run writes as one file (spec §10.167):
/// a list in the video's order, each part with its start and end and its
/// own crop track or none, joined with a plain cut or a short fade.
///
/// One part is what 0.2 had (spec §10.71, §10.75) and is written as it
/// was there; no part at all is the whole video.
library;

import 'dart:math' as math;

import 'package:uwmedia_app/core/crop/crop_track.dart';

/// How two parts meet in the video written.
enum PartJoin {
  /// The last frame of a part, then the first of the next.
  cut,

  /// The end of a part fades into the start of the next, picture and
  /// sound, over [partFadeSeconds]; the video is that much shorter at
  /// each join.
  fade,
}

/// How long a fade between two parts lasts, in seconds.
const partFadeSeconds = 0.5;

/// The shortest part a run writes, in seconds.
const minPartSeconds = 1.0;

/// One part of a video: from [start] to [end] seconds of it, and the way
/// its crop window goes ([track], in the video's own time) or `null` for
/// a window that stands still, or for the one way the run's output size
/// carries (a video of 0.2).
class VideoPart {
  const VideoPart(this.start, this.end, {this.track, this.smoothness});

  final double start;
  final double end;
  final CropTrack? track;

  /// How gently this part's window starts and stops between two
  /// keyframes; `null` for the run's own.
  final double? smoothness;

  double get seconds => end - start;

  /// The part as the engines take one.
  ({double start, double end}) get clip => (start: start, end: end);

  VideoPart between(double start, double end) =>
      VideoPart(start, end, track: track, smoothness: smoothness);

  @override
  bool operator ==(Object other) =>
      other is VideoPart &&
      other.start == start &&
      other.end == end &&
      other.smoothness == smoothness &&
      identical(other.track, track);

  @override
  int get hashCode => Object.hash(start, end, track);

  @override
  String toString() =>
      'VideoPart($start, $end${track == null ? '' : ', followed'})';
}

/// The parts a run writes of one video, and how they are joined.
class VideoParts {
  const VideoParts(this.parts, {this.join = PartJoin.cut});

  /// The one part of a video of 0.2.
  VideoParts.one(({double start, double end}) part)
    : parts = [VideoPart(part.start, part.end)],
      join = PartJoin.cut;

  final List<VideoPart> parts;
  final PartJoin join;

  /// The parts as they lie within a video [seconds] long
  /// ([partsWithin]), joined as these are.
  VideoParts within(double seconds) =>
      VideoParts(partsWithin(parts, seconds), join: join);

  /// How long the video written is: the parts' lengths, less a fade at
  /// each join.
  double get seconds {
    final lengths = [for (final part in parts) part.seconds];
    final whole = lengths.fold(0.0, (sum, length) => sum + length);
    return join == PartJoin.fade && lengths.length > 1
        ? whole - (lengths.length - 1) * fadeFor(lengths)
        : whole;
  }
}

/// [parts] as a run writes them of a video [seconds] long: in the video's
/// order, each held inside the video, one that starts before the part
/// ahead of it ends starting where that one ends, and those left shorter
/// than [minPartSeconds] dropped. Parts are not written out of the
/// video's order, and no frame twice.
List<VideoPart> partsWithin(List<VideoPart> parts, double seconds) {
  if (seconds <= 0) {
    return const [];
  }
  final ordered = [...parts]..sort((a, b) => a.start.compareTo(b.start));
  final kept = <VideoPart>[];
  var from = 0.0;
  for (final part in ordered) {
    final start = part.start.clamp(from, seconds);
    final end = part.end.clamp(start, seconds);
    if (end - start < minPartSeconds) {
      continue;
    }
    kept.add(
      start == part.start && end == part.end ? part : part.between(start, end),
    );
    from = end;
  }
  return kept;
}

/// The fade between parts of these [lengths] (seconds each): [fade], or
/// less where a part is too short to fade in and out within its own
/// length (half the shortest part at most).
double fadeFor(List<double> lengths, [double fade = partFadeSeconds]) {
  var longest = fade;
  for (final length in lengths) {
    if (length / 2 < longest) {
      longest = length / 2;
    }
  }
  return longest < 0 ? 0 : longest;
}

/// When each fade starts in the video written, in seconds: the fade into
/// part n + 1 starts [fade] before the end of what parts 0 to n make.
List<double> fadeOffsets(List<double> lengths, double fade) {
  final offsets = <double>[];
  var written = 0.0;
  for (var i = 0; i < lengths.length - 1; i++) {
    written += lengths[i] - (i == 0 ? 0 : fade);
    offsets.add(written - fade);
  }
  return offsets;
}

// --- Working on the list (the Video page) -----------------------------------

/// How long a part added at the mark is, in seconds, where there is room.
const newPartSeconds = 5.0;

/// The number of the part of [parts] (in the video's order) that
/// [seconds] lies in, its ends included; `null` between two parts.
int? partAt(List<VideoPart> parts, double seconds) {
  for (final (i, part) in parts.indexed) {
    if (seconds >= part.start && seconds <= part.end) {
      return i;
    }
  }
  return null;
}

/// The stretch a part may lie in around [seconds], where no part is:
/// from the end of the part before to the start of the one after, within
/// a video [length] long.
({double start, double end}) roomAt(
  List<VideoPart> parts,
  double seconds,
  double length,
) {
  var start = 0.0;
  var end = length;
  for (final part in parts) {
    if (part.end <= seconds && part.end > start) {
      start = part.end;
    }
    if (part.start >= seconds && part.start < end) {
      end = part.start;
    }
  }
  return (start: start, end: end);
}

/// The part between two places marked one after the other, [first] and
/// [second] in either order (the Video page's "Mark", spec §10.186), in
/// a video [length] long. `null` where one of them lies in a part
/// already, a part lies between them, or they are nearer each other
/// than [minPartSeconds].
VideoPart? markedPart(
  List<VideoPart> parts,
  double first,
  double second,
  double length,
) {
  final start = math.min(first, second).clamp(0.0, length);
  final end = math.max(first, second).clamp(0.0, length);
  if (end - start < minPartSeconds ||
      partAt(parts, start) != null ||
      partAt(parts, end) != null ||
      roomAt(parts, start, length).end < end) {
    return null;
  }
  return VideoPart(start, end);
}

/// The part a new one would be at [seconds] of a video [length] long:
/// [newPartSeconds] from there, less where the next part or the video's
/// end is nearer, and moved earlier where that leaves it shorter than
/// [minPartSeconds]. `null` where [seconds] lies in a part already or
/// the room between its neighbours is under [minPartSeconds].
VideoPart? newPartAt(List<VideoPart> parts, double seconds, double length) {
  if (partAt(parts, seconds) != null) {
    return null;
  }
  final room = roomAt(parts, seconds, length);
  if (room.end - room.start < minPartSeconds) {
    return null;
  }
  var end = seconds + newPartSeconds;
  if (end > room.end) {
    end = room.end;
  }
  var start = seconds;
  if (end - start < minPartSeconds) {
    start = end - minPartSeconds;
  }
  return VideoPart(start, end);
}

/// [parts] with [part] among them, in the video's order.
List<VideoPart> withPart(List<VideoPart> parts, VideoPart part) =>
    [...parts, part]..sort((a, b) => a.start.compareTo(b.start));

/// Whether the part [index] of [parts] can be split at [seconds]: both
/// halves are [minPartSeconds] long at least.
bool canSplitAt(List<VideoPart> parts, int index, double seconds) =>
    seconds - parts[index].start >= minPartSeconds &&
    parts[index].end - seconds >= minPartSeconds;

/// [parts] with the part [index] split in two at [seconds]; both halves
/// keep the part's way. As they are where it cannot be split there.
List<VideoPart> splitAt(List<VideoPart> parts, int index, double seconds) {
  if (!canSplitAt(parts, index, seconds)) {
    return parts;
  }
  final part = parts[index];
  return [
    ...parts.sublist(0, index),
    part.between(part.start, seconds),
    part.between(seconds, part.end),
    ...parts.sublist(index + 1),
  ];
}

/// How far the part [index] of [parts] may reach: from the end of the
/// part before it to the start of the one after, within a video [length]
/// long.
({double start, double end}) reachOf(
  List<VideoPart> parts,
  int index,
  double length,
) => (
  start: index > 0 ? parts[index - 1].end : 0.0,
  end: index < parts.length - 1 ? parts[index + 1].start : length,
);

/// What a page says of [parts] of a video [length] seconds long:
/// "3 parts, 1:42 of 6:10", "1 part, 0:10 of 6:10", "The whole video,
/// 6:10".
String partsSummary(VideoParts? parts, double length) {
  String clock(double seconds) {
    final whole = seconds.round();
    return '${whole ~/ 60}:${(whole % 60).toString().padLeft(2, '0')}';
  }

  if (parts == null || parts.parts.isEmpty) {
    return 'The whole video, ${clock(length)}';
  }
  final n = parts.parts.length;
  return '$n ${n == 1 ? 'part' : 'parts'}, ${clock(parts.seconds)} of '
      '${clock(length)}';
}
