/// The Log Viewer's two charts (Python `qml/ProfileChart.qml` and
/// `qml/Po2Chart.qml`): the depth profile with the deco ceiling where the
/// log has one, and a rebreather dive's PO2 strip with the setpoint, the
/// three cells and the bailout stretches shaded. Both hide themselves for
/// fewer than two samples and share their left and right margins, so that
/// they line up.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/pages/log_viewer.dart';

const _axis = Color(0xFF444444);
const _ceiling = Color(0xFFF59E0B);
const _po2 = Color(0xFFE5E7EB);
const _setpoint = Color(0xFF22C55E);
const _cells = [Color(0xFF38BDF8), Color(0xFFA78BFA), Color(0xFFF472B6)];
const _bailout = Color(0xFF3A3418);
const _ndl = Color(0xFF22C55E);
const _tanks = [
  Color(0xFFF472B6),
  Color(0xFFA78BFA),
  Color(0xFFFBBF24),
  Color(0xFF2DD4BF),
  Color(0xFFFB923C),
];

Widget _legend(List<(String, Color)> items) => Wrap(
  spacing: 12,
  children: [
    for (final (text, color) in items)
      Text(text, style: TextStyle(color: color, fontSize: 11)),
  ],
);

void _label(Canvas canvas, String text, Offset at) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(color: mutedText, fontSize: 10),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  // [at] is the text's baseline start, as a canvas 2D fillText.
  painter.paint(
    canvas,
    at -
        Offset(
          0,
          painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
        ),
  );
}

// The depth profile's margins round its plot.
const _left = 44.0, _right = 12.0, _top = 10.0, _bottom = 20.0;

/// The sample of the depth profile nearest in time to [dx], a place
/// across a chart [width] wide; `null` where there is nothing to mark.
int? chartSampleAt(List<ChartSample> samples, double dx, double width) {
  final w = width - _left - _right;
  if (samples.length < 2 || w <= 0) {
    return null;
  }
  final t0 = samples.first.time;
  final maxTime = math.max(1, samples.last.time - t0);
  final time = t0 + ((dx - _left) / w).clamp(0.0, 1.0) * maxTime;
  var low = 0, high = samples.length - 1;
  while (high - low > 1) {
    final mid = (low + high) ~/ 2;
    samples[mid].time <= time ? low = mid : high = mid;
  }
  return time - samples[low].time <= samples[high].time - time ? low : high;
}

/// The depth profile. The pointer over it, or a finger on it, marks a
/// sample and shows its readout: the time, the depth, the no-deco limit
/// or the deco stop, the time to the surface and the tanks' pressures
/// (owner, 2026-12-26; spec §10.277). The no-deco limit and each tank's
/// pressure are lines of their own, each on its own scale from 0 at the
/// bottom to its highest value at the top; a click on its name in the
/// legend hides or shows it (owner on the Mac, 2026-12-27; spec §10.278).
class ProfileChart extends StatefulWidget {
  const ProfileChart({
    super.key,
    required this.samples,
    required this.depthUnit,
    required this.showCeiling,
  });

  final List<ChartSample> samples;
  final String depthUnit;
  final bool showCeiling;

  @override
  State<ProfileChart> createState() => _ProfileChartState();
}

class _ProfileChartState extends State<ProfileChart> {
  int? _marked;

  // The lines hidden by a click on their name in the legend: 'NDL', or a
  // tank's name. Kept from dive to dive.
  final _hidden = <String>{};

  // The tanks with a pressure, in the order the dive first names them.
  List<String> _tankNames = const [];
  bool _hasNdl = false;

  void _read() {
    final names = <String>{};
    var ndl = false;
    for (final s in widget.samples) {
      names.addAll(s.pressures.keys);
      ndl = ndl || s.ndl != null;
    }
    _tankNames = names.toList();
    _hasNdl = ndl;
  }

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(ProfileChart old) {
    super.didUpdateWidget(old);
    if (!identical(old.samples, widget.samples)) {
      _marked = null;
      _read();
    }
  }

  // A line's name in the legend: a click hides the line, or shows it.
  Widget _toggle(String name, Color color) {
    final hidden = _hidden.contains(name);
    return InkWell(
      key: ValueKey('legend $name'),
      onTap: () =>
          setState(() => hidden ? _hidden.remove(name) : _hidden.add(name)),
      child: Tooltip(
        message: hidden ? 'Show this line' : 'Hide this line',
        child: Text(
          '● $name',
          style: TextStyle(
            color: hidden ? mutedText : color,
            fontSize: 11,
            decoration: hidden ? TextDecoration.lineThrough : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final samples = widget.samples;
    if (samples.length < 2) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        Wrap(
          spacing: 12,
          children: [
            const Text(
              'Depth profile',
              style: TextStyle(color: mutedText, fontSize: 11),
            ),
            const Text(
              '● depth',
              style: TextStyle(color: accent, fontSize: 11),
            ),
            if (widget.showCeiling)
              const Text(
                '● ceiling',
                style: TextStyle(color: _ceiling, fontSize: 11),
              ),
            if (_hasNdl) _toggle('NDL', _ndl),
            for (final (i, name) in _tankNames.indexed)
              _toggle(name, _tanks[i % _tanks.length]),
          ],
        ),
        SizedBox(
          height: 180,
          child: LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth;
              void mark(Offset at) {
                final i = chartSampleAt(samples, at.dx, width);
                if (i != _marked) {
                  setState(() => _marked = i);
                }
              }

              final marked = switch (_marked) {
                final i? when i < samples.length => i,
                _ => null,
              };
              return MouseRegion(
                onHover: (e) => mark(e.localPosition),
                onExit: (_) => setState(() => _marked = null),
                // A finger: a touch, or a drag along the dive (up and
                // down is the page's to scroll).
                child: GestureDetector(
                  key: const ValueKey('profile chart'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => mark(d.localPosition),
                  onHorizontalDragStart: (d) => mark(d.localPosition),
                  onHorizontalDragUpdate: (d) => mark(d.localPosition),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _ProfilePainter(
                            samples,
                            widget.depthUnit,
                            widget.showCeiling,
                            marked,
                            ndl: _hasNdl && !_hidden.contains('NDL'),
                            tanks: [
                              for (final (i, name) in _tankNames.indexed)
                                if (!_hidden.contains(name))
                                  (name, _tanks[i % _tanks.length]),
                            ],
                          ),
                        ),
                      ),
                      if (marked != null) _readout(samples, marked, width),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // The marked sample's lines, on the side of the mark that has room.
  Widget _readout(List<ChartSample> samples, int marked, double width) {
    final t0 = samples.first.time;
    final maxTime = math.max(1, samples.last.time - t0);
    final x =
        _left +
        (samples[marked].time - t0) / maxTime * (width - _left - _right);
    final leftHalf = x < width / 2;
    return Positioned(
      top: 2,
      left: leftHalf ? x + 10 : null,
      right: leftHalf ? null : width - x + 10,
      child: IgnorePointer(
        child: DecoratedBox(
          key: const ValueKey('profile readout'),
          decoration: BoxDecoration(
            color: const Color(0xE61B1F24),
            border: Border.all(color: _axis),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (name, value) in samples[marked].readout)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$name  ',
                          style: const TextStyle(color: mutedText),
                        ),
                        TextSpan(text: value),
                      ],
                    ),
                    style: const TextStyle(fontSize: 11, height: 1.3),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfilePainter extends CustomPainter {
  _ProfilePainter(
    this.samples,
    this.unit,
    this.showCeiling,
    this.marked, {
    required this.ndl,
    required this.tanks,
  });

  /// Whether the no-deco limit is drawn, and the tanks whose pressure is,
  /// each with its colour.
  final bool ndl;
  final List<(String, Color)> tanks;

  final List<ChartSample> samples;
  final String unit;
  final bool showCeiling;

  /// The sample under the pointer, `null` for none.
  final int? marked;

  @override
  void paint(Canvas canvas, Size size) {
    const left = _left, right = _right, top = _top, bottom = _bottom;
    final w = size.width - left - right;
    final h = size.height - top - bottom;
    if (samples.length < 2 || w <= 0 || h <= 0) {
      return;
    }
    final t0 = samples.first.time;
    var maxTime = (samples.last.time - t0).toDouble();
    var maxDepth = samples.map((s) => s.depth).reduce(math.max);
    if (maxDepth <= 0) {
      maxDepth = 1;
    }
    if (maxTime <= 0) {
      maxTime = 1;
    }
    double x(int t) => left + (t - t0) / maxTime * w;
    double y(double d) => top + d / maxDepth * h;

    canvas.drawPath(
      Path()
        ..moveTo(left, top)
        ..lineTo(left, top + h)
        ..lineTo(left + w, top + h),
      Paint()
        ..color = _axis
        ..style = PaintingStyle.stroke,
    );
    final depth = Path();
    for (var i = 0; i < samples.length; i++) {
      final s = samples[i];
      i == 0
          ? depth.moveTo(x(s.time), y(s.depth))
          : depth.lineTo(x(s.time), y(s.depth));
    }
    canvas.drawPath(
      depth,
      Paint()
        ..color = accent
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke,
    );
    if (showCeiling) {
      // Only where there is one, in separate runs.
      final ceiling = Path();
      var drawing = false;
      for (final s in samples) {
        if (s.ceiling <= 0) {
          drawing = false;
          continue;
        }
        drawing
            ? ceiling.lineTo(x(s.time), y(s.ceiling))
            : ceiling.moveTo(x(s.time), y(s.ceiling));
        drawing = true;
      }
      canvas.drawPath(
        ceiling,
        Paint()
          ..color = _ceiling
          ..strokeWidth = 1.2
          ..style = PaintingStyle.stroke,
      );
    }
    // A line on its own scale: 0 at the bottom, [most] at the top, in
    // separate runs where the samples have no value.
    void scaled(double? Function(ChartSample) value, double most, Color color) {
      if (most <= 0) {
        return;
      }
      final path = Path();
      var drawing = false;
      for (final s in samples) {
        final v = value(s);
        if (v == null) {
          drawing = false;
          continue;
        }
        final at = Offset(x(s.time), top + h - v / most * h);
        drawing ? path.lineTo(at.dx, at.dy) : path.moveTo(at.dx, at.dy);
        drawing = true;
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.8)
          ..strokeWidth = 1
          ..style = PaintingStyle.stroke,
      );
    }

    if (tanks.isNotEmpty) {
      // The tanks share a scale, so that they compare.
      var most = 0.0;
      for (final s in samples) {
        for (final (name, _) in tanks) {
          most = math.max(most, s.pressures[name] ?? 0);
        }
      }
      for (final (name, color) in tanks) {
        scaled((s) => s.pressures[name], most, color);
      }
    }
    if (ndl) {
      var most = 0;
      for (final s in samples) {
        most = math.max(most, s.ndl ?? 0);
      }
      scaled((s) => s.ndl?.toDouble(), most.toDouble(), _ndl);
    }
    if (marked case final i? when i < samples.length) {
      final at = Offset(x(samples[i].time), y(samples[i].depth));
      canvas
        ..drawLine(
          Offset(at.dx, top),
          Offset(at.dx, top + h),
          Paint()..color = const Color(0x80FFFFFF),
        )
        ..drawCircle(at, 3.5, Paint()..color = accent);
    }
    _label(canvas, '0 $unit', const Offset(4, top + 8));
    _label(
      canvas,
      '${maxDepth.toStringAsFixed(unit == 'ft' ? 0 : 1)} $unit',
      Offset(4, top + h),
    );
    _label(
      canvas,
      // JavaScript's Math.round, as the Python page's chart.
      '${(maxTime / 60 + 0.5).floor()} min',
      Offset(left + w - 30, size.height - 4),
    );
  }

  @override
  bool shouldRepaint(_ProfilePainter old) =>
      old.samples != samples ||
      old.unit != unit ||
      old.showCeiling != showCeiling ||
      old.marked != marked ||
      old.ndl != ndl ||
      old.tanks.length != tanks.length ||
      !old.tanks.indexed.every((t) => t.$2 == tanks[t.$1]);
}

/// A rebreather dive's PO2 strip.
class Po2Chart extends StatelessWidget {
  const Po2Chart({super.key, required this.samples});

  final List<Po2Sample> samples;

  @override
  Widget build(BuildContext context) {
    if (samples.length < 2) {
      return const SizedBox.shrink();
    }
    final hasCells = samples.any((s) => s.c1 >= 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        _legend([
          ('PO₂ (bar)', mutedText),
          ('● PO₂', _po2),
          ('● setpoint', _setpoint),
          if (hasCells) ('● cells', _cells.first),
          ('▇ bailout', const Color(0xFF8A7A2A)),
        ]),
        SizedBox(
          height: 110,
          child: CustomPaint(painter: _Po2Painter(samples)),
        ),
      ],
    );
  }
}

class _Po2Painter extends CustomPainter {
  _Po2Painter(this.samples);

  final List<Po2Sample> samples;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 44.0, right = 12.0, top = 6.0, bottom = 14.0;
    final w = size.width - left - right;
    final h = size.height - top - bottom;
    if (samples.length < 2 || w <= 0 || h <= 0) {
      return;
    }
    final t0 = samples.first.time;
    final maxTime = math.max(1, samples.last.time - t0).toDouble();
    var maxPo2 = 1.6;
    for (final s in samples) {
      for (final v in [s.po2, s.setpoint, s.c1, s.c2, s.c3]) {
        maxPo2 = math.max(maxPo2, v);
      }
    }
    double x(int t) => left + (t - t0) / maxTime * w;
    double y(double v) => top + h - v / maxPo2 * h;

    final shade = Paint()..color = _bailout;
    for (var i = 0; i < samples.length - 1; i++) {
      if (samples[i].bailout) {
        final from = x(samples[i].time);
        canvas.drawRect(
          Rect.fromLTWH(
            from,
            top,
            math.max(1, x(samples[i + 1].time) - from),
            h,
          ),
          shade,
        );
      }
    }
    canvas.drawPath(
      Path()
        ..moveTo(left, top)
        ..lineTo(left, top + h)
        ..lineTo(left + w, top + h),
      Paint()
        ..color = _axis
        ..style = PaintingStyle.stroke,
    );
    void series(double Function(Po2Sample) value, Color color, double width) {
      final path = Path();
      var drawing = false;
      for (final s in samples) {
        final v = value(s);
        if (v < 0) {
          drawing = false;
          continue;
        }
        drawing ? path.lineTo(x(s.time), y(v)) : path.moveTo(x(s.time), y(v));
        drawing = true;
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = width
          ..style = PaintingStyle.stroke,
      );
    }

    series((s) => s.c1, _cells[0], 1);
    series((s) => s.c2, _cells[1], 1);
    series((s) => s.c3, _cells[2], 1);
    series((s) => s.setpoint, _setpoint, 1.5);
    series((s) => s.po2, _po2, 1.2);
    _label(canvas, maxPo2.toStringAsFixed(1), const Offset(4, top + 8));
    _label(canvas, '0', Offset(4, top + h));
  }

  @override
  bool shouldRepaint(_Po2Painter old) => old.samples != samples;
}
