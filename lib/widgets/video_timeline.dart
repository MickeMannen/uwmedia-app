/// A video's length as one line to work on (owner, 2026-11-29: the two
/// plain sliders under the preview "look simple"; spec §10.126): a ruler
/// of times with where the video stands, and above it the part the run
/// keeps as a band between two handles with its ends' times on it. A
/// touch or a drag on the line goes there; a drag that starts on a handle
/// moves that end of the part.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:uwmedia_app/app/theme.dart';

/// How near a handle (logical pixels) a drag must start to take it.
const videoTimelineReach = 22.0;

/// The line's height.
const videoTimelineHeight = 64.0;

/// The room left of the ruler's start and right of its end: a handle at
/// an end of the video stands whole inside the line, with room to take
/// it from either side (owner on the Mac, 2026-11-29: the end's handle,
/// half off the line's edge, could not be taken).
const videoTimelineInset = 14.0;

/// A time as minutes and seconds ("1:05"), with tenths when asked for
/// ("0:03.4").
String timelineTime(double seconds, {bool tenths = false}) {
  final whole = seconds.floor();
  final text = '${whole ~/ 60}:${(whole % 60).toString().padLeft(2, '0')}';
  return tenths ? '$text.${((seconds - whole) * 10).floor()}' : text;
}

/// The seconds between two named ticks of a ruler [seconds] long and
/// [width] wide: a round step that puts them no closer than [least].
double timelineStep(double seconds, double width, {double least = 64}) {
  const steps = [0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0, 300.0];
  for (final step in steps) {
    if (seconds <= 0 || width <= 0 || step / seconds * width >= least) {
      return step;
    }
  }
  return 600;
}

/// A stretch marked along the ruler's foot (a followed stretch, a
/// doubtful one).
typedef TimelineStretch = ({double start, double end, Color color});

/// A point marked on the ruler (a keyframe, where a subject was chosen).
typedef TimelineMark = ({double seconds, Color color, bool diamond});

class VideoTimeline extends StatefulWidget {
  const VideoTimeline({
    required this.seconds,
    required this.position,
    required this.onSeek,
    this.from = 0,
    this.until,
    this.partStart,
    this.partEnd,
    this.onPart,
    this.onPartEnd,
    this.minPart = 1,
    this.stretches = const [],
    this.marks = const [],
    this.others = const [],
    this.marked,
    this.pictures = const [],
    this.depths = const [],
    this.depthText,
    this.height = videoTimelineHeight,
    this.enabled = true,
    super.key,
  });

  /// The other parts the run keeps beside the one with the handles (spec
  /// §10.167): bands without handles, numbered with it in the video's
  /// order.
  final List<({double start, double end})> others;

  /// A place marked as one end of a part that is not made yet (the
  /// Video page's "Mark", spec §10.186): a line there, and a light band
  /// from it to the mark.
  final double? marked;

  /// Small pictures of the video along the ruler, spread evenly over its
  /// whole length; none for a plain ruler.
  final List<ui.Image> pictures;

  /// The dive's depth through the video (seconds into it, metres), drawn
  /// as a curve over the ruler, deeper lower; none for no curve.
  final List<({double seconds, double depth})> depths;

  /// How a depth in metres is written beside the curve (the user's
  /// units); metres with one decimal when not given.
  final String Function(double metres)? depthText;

  /// The line's height: higher with pictures on the ruler.
  final double height;

  /// The video's length, and where it stands.
  final double seconds;
  final double position;

  /// The stretch of the video the line shows: all of it, or a part of a
  /// long one shown wide.
  final double from;
  final double? until;

  /// A touch or a drag on the line: the time it is at.
  final ValueChanged<double> onSeek;

  /// The part kept; the whole video when both are `null`.
  final double? partStart;
  final double? partEnd;

  /// A handle moved: the part's new ends. `null` shows the part without
  /// handles to move it by.
  final void Function(double start, double end)? onPart;

  /// The finger left a handle.
  final VoidCallback? onPartEnd;

  /// The shortest part the handles leave, in seconds.
  final double minPart;

  final List<TimelineStretch> stretches;
  final List<TimelineMark> marks;
  final bool enabled;

  @override
  State<VideoTimeline> createState() => _VideoTimelineState();
}

class _VideoTimelineState extends State<VideoTimeline> {
  // The handle being dragged: -1 the start's, 1 the end's, 0 none (the
  // drag goes to a time).
  int _held = 0;

  double get _start => widget.partStart ?? 0;
  double get _end => widget.partEnd ?? widget.seconds;
  double get _from => widget.from.clamp(0.0, math.max(0.0, widget.seconds));
  double get _until =>
      (widget.until ?? widget.seconds).clamp(_from, widget.seconds);

  // The ruler lies between the insets.
  double _timeAt(double x, double width) {
    final ruler = width - 2 * videoTimelineInset;
    return ruler <= 0
        ? _from
        : _from +
              ((x - videoTimelineInset) / ruler).clamp(0.0, 1.0) *
                  (_until - _from);
  }

  double _xOf(double time, double width) =>
      videoTimelineInset +
      (_until <= _from
          ? 0
          : (time - _from) /
                (_until - _from) *
                (width - 2 * videoTimelineInset));

  // The finger came down: on a handle or not. (A drag is only told of
  // where the finger is once it has moved some way, so the handle is
  // found here, where it came down.)
  void _down(Offset local, double width) {
    _held = 0;
    if (widget.onPart != null) {
      final toStart = (local.dx - _xOf(_start, width)).abs();
      final toEnd = (local.dx - _xOf(_end, width)).abs();
      if (math.min(toStart, toEnd) <= videoTimelineReach) {
        _held = toStart <= toEnd ? -1 : 1;
      }
    }
  }

  // A touch that did not become a drag: the time it is at, unless it was
  // on a handle.
  void _tapped(Offset local, double width) {
    if (_held == 0) {
      widget.onSeek(_timeAt(local.dx, width));
    }
    _held = 0;
  }

  void _move(Offset local, double width) {
    final time = _timeAt(local.dx, width);
    final least = math.min(widget.minPart, widget.seconds);
    switch (_held) {
      case -1:
        widget.onPart!(time.clamp(0.0, math.max(0.0, _end - least)), _end);
      case 1:
        widget.onPart!(
          _start,
          time.clamp(math.min(widget.seconds, _start + least), widget.seconds),
        );
      default:
        widget.onSeek(time);
    }
  }

  void _up() {
    if (_held != 0) {
      widget.onPartEnd?.call();
    }
    _held = 0;
  }

  // The drag was not one after all (a touch): the handle found when the
  // finger came down is kept for [_tapped] to see.
  void _cancel() {}

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final width = c.maxWidth;
      final on = widget.enabled;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: on ? (d) => _tapped(d.localPosition, width) : null,
        onHorizontalDragDown: on ? (d) => _down(d.localPosition, width) : null,
        onHorizontalDragUpdate: on
            ? (d) => _move(d.localPosition, width)
            : null,
        onHorizontalDragEnd: on ? (_) => _up() : null,
        onHorizontalDragCancel: on ? _cancel : null,
        child: SizedBox(
          height: widget.height,
          child: CustomPaint(
            painter: _TimelinePainter(
              seconds: widget.seconds,
              position: widget.position,
              from: _from,
              until: _until,
              start: _start,
              end: _end,
              trimmed: widget.partStart != null || widget.partEnd != null,
              handles: widget.onPart != null,
              stretches: widget.stretches,
              marks: widget.marks,
              others: widget.others,
              marked: widget.marked,
              pictures: widget.pictures,
              depths: widget.depths,
              depthText: widget.depthText,
              enabled: on,
              textStyle: DefaultTextStyle.of(context).style,
            ),
          ),
        ),
      );
    },
  );
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.seconds,
    required this.position,
    required this.from,
    required this.until,
    required this.start,
    required this.end,
    required this.trimmed,
    required this.handles,
    required this.stretches,
    required this.marks,
    required this.others,
    required this.marked,
    required this.pictures,
    required this.depths,
    required this.depthText,
    required this.enabled,
    required this.textStyle,
  });

  final String Function(double metres)? depthText;

  final List<({double seconds, double depth})> depths;

  final double? marked;
  final List<({double start, double end})> others;
  final List<ui.Image> pictures;

  final double seconds;
  final double position;
  final double from;
  final double until;
  final double start;
  final double end;
  final bool trimmed;
  final bool handles;
  final List<TimelineStretch> stretches;
  final List<TimelineMark> marks;
  final bool enabled;
  final TextStyle textStyle;

  static const _part = Color(0xFFE0B341);
  static const _track = Color(0xFF3A3A3A);

  void _text(
    Canvas canvas,
    String text,
    Offset at, {
    Color color = mutedText,
    double size = 11,
    bool centred = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: textStyle.copyWith(
          color: color,
          fontSize: size,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      Offset(centred ? at.dx - painter.width / 2 : at.dx, at.dy),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final span = until - from;
    const inset = videoTimelineInset;
    final length = math.max(0.0, size.width - 2 * inset);
    double x(double time) =>
        inset +
        (span <= 0 ? 0 : ((time - from) / span).clamp(0.0, 1.0) * length);
    final fade = enabled ? 1.0 : 0.45;
    final part = _part.withValues(alpha: fade);
    final head = Colors.white.withValues(alpha: fade);
    const bandTop = 2.0, bandHeight = 18.0, rulerTop = 30.0;
    final ruler = Rect.fromLTWH(
      inset,
      rulerTop,
      length,
      size.height - rulerTop,
    );
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(ruler, const Radius.circular(6)),
        Paint()..color = cardBackground,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(ruler.deflate(0.5), const Radius.circular(6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = _track,
      );
    // The video's pictures along the ruler, each over its own stretch.
    if (pictures.isNotEmpty && seconds > 0 && length > 0) {
      canvas
        ..save()
        ..clipRRect(
          RRect.fromRectAndRadius(ruler.deflate(1), const Radius.circular(5)),
        );
      final each = seconds / pictures.length;
      final paint = Paint()
        ..filterQuality = FilterQuality.low
        ..color = Colors.white.withValues(alpha: 0.85 * fade);
      for (final (i, picture) in pictures.indexed) {
        if ((i + 1) * each < from || i * each > until) {
          continue;
        }
        final left = inset + (i * each - from) / span * length;
        final right = inset + ((i + 1) * each - from) / span * length;
        final box = Rect.fromLTRB(left, ruler.top, right, ruler.bottom);
        // The middle of the picture, as much as fills its stretch.
        final pw = picture.width.toDouble(), ph = picture.height.toDouble();
        final scale = math.max(box.width / pw, box.height / ph);
        final sw = box.width / scale, sh = box.height / scale;
        canvas.drawImageRect(
          picture,
          Rect.fromLTWH((pw - sw) / 2, (ph - sh) / 2, sw, sh),
          box,
          paint,
        );
      }
      canvas.restore();
    }
    // The ticks: five small ones to a named one.
    final step = timelineStep(span, length);
    final small = step / 5;
    final tick = Paint()
      ..color = pictures.isEmpty
          ? const Color(0xFF6B6B6B)
          : const Color(0xFFD0D0D0)
      ..strokeWidth = 1;
    final first = (from / small).ceil();
    for (var i = first; i * small <= until + 1e-9; i++) {
      final at = x(i * small);
      final major = i % 5 == 0;
      canvas.drawLine(
        Offset(at, ruler.bottom - (major ? 14 : 6)),
        Offset(at, ruler.bottom - 1),
        tick,
      );
      if (major && at < ruler.right - 30) {
        _text(
          canvas,
          timelineTime(i * small, tenths: step < 1),
          Offset(at + 4, ruler.top + 4),
          color: pictures.isEmpty ? mutedText : Colors.white,
        );
      }
    }
    // The dive's depth through the video: the surface at the ruler's
    // top third, the greatest depth shown near its foot.
    final shown = [
      for (final point in depths)
        if (point.seconds >= from && point.seconds <= until) point,
    ];
    if (shown.length > 1) {
      var least = shown.first.depth, most = shown.first.depth;
      for (final point in shown) {
        least = math.min(least, point.depth);
        most = math.max(most, point.depth);
      }
      // A flat stretch is a line in the middle, not one blown up.
      final range = math.max(most - least, 2.0);
      final mid = (most + least) / 2;
      final top = ruler.top + 16, foot = ruler.bottom - 16;
      double y(double depth) =>
          (top + foot) / 2 + (depth - mid) / range * (foot - top);
      final curve = Path()
        ..moveTo(x(shown.first.seconds), y(shown.first.depth));
      for (final point in shown.skip(1)) {
        curve.lineTo(x(point.seconds), y(point.depth));
      }
      canvas
        ..drawPath(
          curve,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = Colors.black.withValues(alpha: 0.55 * fade),
        )
        ..drawPath(
          curve,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = const Color(0xFF7FD4FF).withValues(alpha: fade),
        );
      _text(
        canvas,
        depthText?.call(most) ?? '${most.toStringAsFixed(1)} m',
        Offset(ruler.right - 52, ruler.bottom - 30),
        color: const Color(0xFF7FD4FF),
      );
    }
    // What the run does not keep is dimmed on the ruler.
    final dim = Paint()
      ..color = pictures.isEmpty
          ? const Color(0x99171717)
          : const Color(0xB8171717);
    // Every part, in the video's order; the one with the handles among
    // them.
    final kept = [...others, (start: start, end: end)]
      ..sort((a, b) => a.start.compareTo(b.start));
    var dimFrom = from;
    for (final part in kept) {
      if (part.start > dimFrom) {
        canvas.drawRect(
          Rect.fromLTRB(x(dimFrom), ruler.top, x(part.start), ruler.bottom),
          dim,
        );
      }
      dimFrom = math.max(dimFrom, part.end);
    }
    if (dimFrom < until) {
      canvas.drawRect(
        Rect.fromLTRB(x(dimFrom), ruler.top, ruler.right, ruler.bottom),
        dim,
      );
    }
    // A part being marked: its first end, and what it would keep.
    final waiting = marked;
    if (waiting != null) {
      final a = x(math.min(waiting, position).clamp(from, until));
      final b = x(math.max(waiting, position).clamp(from, until));
      canvas.drawRect(
        Rect.fromLTRB(a, ruler.top, b, ruler.bottom),
        Paint()..color = _part.withValues(alpha: 0.22 * fade),
      );
      if (waiting >= from && waiting <= until) {
        canvas.drawRect(
          Rect.fromLTRB(
            x(waiting) - 1.5,
            ruler.top,
            x(waiting) + 1.5,
            ruler.bottom,
          ),
          Paint()..color = _part.withValues(alpha: fade),
        );
      }
    }
    // Stretches along the ruler's foot, and the marks on it.
    for (final stretch in stretches) {
      if (stretch.end < from || stretch.start > until) {
        continue;
      }
      final left = x(stretch.start);
      canvas.drawRect(
        Rect.fromLTRB(
          left,
          ruler.bottom - 5,
          // Wide enough to be seen.
          math.max(x(stretch.end), left + 3),
          ruler.bottom,
        ),
        Paint()..color = stretch.color.withValues(alpha: fade),
      );
    }
    for (final mark in marks) {
      if (mark.seconds < from || mark.seconds > until) {
        continue;
      }
      final centre = Offset(x(mark.seconds), ruler.center.dy + 4);
      final paint = Paint()..color = mark.color.withValues(alpha: fade);
      if (mark.diamond) {
        canvas.drawPath(
          Path()
            ..moveTo(centre.dx, centre.dy - 6)
            ..lineTo(centre.dx + 6, centre.dy)
            ..lineTo(centre.dx, centre.dy + 6)
            ..lineTo(centre.dx - 6, centre.dy)
            ..close(),
          paint,
        );
      } else {
        canvas.drawRect(
          Rect.fromLTWH(centre.dx - 1.5, ruler.top + 1, 3, ruler.height - 2),
          paint,
        );
      }
    }
    // The other parts' bands, each with its number.
    for (final (i, other) in kept.indexed) {
      if (other.start == start && other.end == end) {
        continue;
      }
      if (other.end < from || other.start > until) {
        continue;
      }
      final box = Rect.fromLTRB(
        x(other.start),
        bandTop + 2,
        math.max(x(other.end), x(other.start) + 3),
        bandTop + bandHeight - 2,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(3)),
        Paint()..color = part.withValues(alpha: 0.5 * fade),
      );
      if (box.width > 14) {
        _text(
          canvas,
          '${i + 1}',
          Offset(box.center.dx, box.top),
          color: const Color(0xFF241A00),
          centred: true,
        );
      }
    }
    // The part's band, a handle at each end, dotted lines down from them.
    final band = Rect.fromLTRB(x(start), bandTop, x(end), bandTop + bandHeight);
    canvas.drawRRect(
      RRect.fromRectAndRadius(band, const Radius.circular(3)),
      Paint()..color = part.withValues(alpha: (trimmed ? 0.9 : 0.35) * fade),
    );
    final dotted = Paint()
      ..color = part
      ..strokeWidth = 1;
    for (final (at, shown) in [
      (x(start), start >= from),
      (x(end), end <= until),
    ]) {
      if (!shown) {
        continue;
      }
      for (var y = band.bottom; y < ruler.bottom; y += 4) {
        canvas.drawLine(Offset(at, y), Offset(at, y + 2), dotted);
      }
      if (handles) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(at, band.center.dy),
              width: 8,
              height: bandHeight + 4,
            ),
            const Radius.circular(2),
          ),
          Paint()..color = const Color(0xFFF2F2F2).withValues(alpha: fade),
        );
      }
    }
    if (band.width > 96) {
      final tenths = end - start < 60;
      final number = others.isEmpty
          ? ''
          : '${kept.indexWhere((p) => p.start == start && p.end == end) + 1}:  ';
      _text(
        canvas,
        '$number${timelineTime(start, tenths: tenths)} – '
        '${timelineTime(end, tenths: tenths)}',
        Offset(band.center.dx, band.top + 2),
        color: const Color(0xFF241A00),
        size: 12,
        centred: true,
      );
    }
    // Where the video stands: a line through the ruler with a head.
    if (position >= from - 1e-9 && position <= until + 1e-9) {
      final at = x(position);
      canvas
        ..drawLine(
          Offset(at, band.bottom + 2),
          Offset(at, ruler.bottom),
          Paint()
            ..color = head
            ..strokeWidth = 2,
        )
        ..drawPath(
          Path()
            ..moveTo(at - 5, band.bottom + 1)
            ..lineTo(at + 5, band.bottom + 1)
            ..lineTo(at, band.bottom + 8)
            ..close(),
          Paint()..color = head,
        );
    }
  }

  // Cheap to draw, and its lists are made anew each time.
  @override
  bool shouldRepaint(_TimelinePainter old) => true;
}
