/// The situations every overlay page is looked at in, and what is wrong with
/// the texts drawn (spec §10.253): for the pictures of
/// `tool/overlay_sheets.dart` and the test that holds every page to them.
library;

import 'dart:ui' show Rect;

import 'package:uwmedia_app/core/hud/hud_fonts.dart';
import 'package:uwmedia_app/core/hud/hud_ops.dart';
import 'package:uwmedia_app/core/model/dive.dart';

/// A column: its title, the state forced on the sample dive, what is then
/// changed in the sample shown, and the units.
typedef OverlaySituation = ({
  String title,
  String state,
  void Function(Waypoint wp)? change,
  bool imperial,
  bool onlyCcr,
});

/// A dive of three hours to over 100 m: every number at its widest.
void _long(Waypoint wp) => wp
  ..diveTime = 186 * 60 + 28
  ..timeSinceStart = 186 * 60 + 28
  ..depth = 102.8
  ..maxDepth = 124.6
  ..cns = 118;

/// Full tanks of trimix in warm water, breathed fast: the widest pressures,
/// gas, temperature and consumption.
void _full(Waypoint wp) {
  for (final tank in wp.tanks.values) {
    tank
      ..pressureBar = 300
      ..o2Percent = 10
      ..hePercent = 70;
  }
  wp
    ..gasO2Percent = 10
    ..gasHePercent = 70
    ..temp = 31.4
    ..airRemaining = 118 * 60
    ..volumeSac = 45.6
    ..rmv = 45.6
    ..pressureSac = 12.4
    ..battery = 100
    ..gf = 118
    ..surfGf = 188
    ..ascentRate = 18;
}

final List<OverlaySituation> overlaySituations = [
  (
    title: 'First frame, no NDL yet',
    state: 'normal',
    change: (wp) => wp
      ..depth = 0
      ..maxDepth = 0
      ..diveTime = 0
      ..timeSinceStart = 0
      ..ndl = null
      ..tts = null,
    imperial: false,
    onlyCcr: false,
  ),
  (
    title: 'Normal',
    state: 'normal',
    change: null,
    imperial: false,
    onlyCcr: false,
  ),
  (
    title: 'Long and deep, NDL 186',
    state: 'normal',
    change: (wp) {
      _long(wp);
      wp.ndl = 186 * 60;
    },
    imperial: false,
    onlyCcr: false,
  ),
  (title: 'Deco', state: 'deco', change: null, imperial: false, onlyCcr: false),
  (
    title: 'Long and deep, deco, TTS 186',
    state: 'deco',
    change: (wp) {
      _long(wp);
      wp
        ..tts = 186 * 60
        ..decoStopDepth = 48
        ..nextStopDepth = 48
        ..ceiling = 45.7
        ..nextStopTime = 12 * 60;
    },
    imperial: false,
    onlyCcr: false,
  ),
  (
    title: 'The same in feet',
    state: 'deco',
    change: (wp) {
      _long(wp);
      wp
        ..tts = 186 * 60
        ..decoStopDepth = 48
        ..nextStopDepth = 48
        ..ceiling = 45.7
        ..nextStopTime = 12 * 60;
    },
    imperial: true,
    onlyCcr: false,
  ),
  (
    title: 'Safety stop',
    state: 'safety_stop',
    change: null,
    imperial: false,
    onlyCcr: false,
  ),
  (
    title: 'Deco cleared',
    state: 'clear',
    change: null,
    imperial: false,
    onlyCcr: false,
  ),
  (
    title: 'Low gas',
    state: 'low_gas',
    change: null,
    imperial: false,
    onlyCcr: false,
  ),
  (
    title: 'Trimix, full tanks',
    state: 'normal',
    change: _full,
    imperial: false,
    onlyCcr: false,
  ),
  (
    title: 'Full tanks, psi',
    state: 'normal',
    change: _full,
    imperial: true,
    onlyCcr: false,
  ),
  (
    title: 'Bailout, deco',
    state: 'deco',
    change: (wp) => wp
      ..setpoint = null
      ..divemode = 'opencircuit',
    imperial: false,
    onlyCcr: true,
  ),
];

/// Whether a page is a rebreather's.
bool isCcrPage(String brand, String page) =>
    brand == 'ap_diving' || RegExp(r'(^|_)cc(r|_|$)').hasMatch(page);

Iterable<TextOp> textsOf(List<HudOp> ops) sync* {
  for (final op in ops) {
    if (op is TextOp && op.text.trim().isNotEmpty) {
      yield op;
    } else if (op is BlendOp) {
      yield* textsOf(op.ops);
    }
  }
}

Iterable<Rect> _boxesOf(List<HudOp> ops) sync* {
  for (final op in ops) {
    if (op is CvRectOp) {
      yield _box(op.x0, op.y0, op.x1, op.y1);
    } else if (op is CvRoundedRectOp) {
      yield _box(op.x0, op.y0, op.x1, op.y1);
    } else if (op is BlendOp) {
      yield* _boxesOf(op.ops);
    }
  }
}

Rect _box(int x0, int y0, int x1, int y1) =>
    Rect.fromLTRB(x0.toDouble(), y0.toDouble(), x1.toDouble(), y1.toDouble());

/// The texts cut off at the screen's sides or standing on each other.
List<String> wrongTexts(
  HudFonts fonts,
  List<HudOp> ops,
  SkinOp skin,
  Object? screen,
) {
  final texts = [
    for (final op in textsOf(ops))
      (
        op.text,
        switch (fonts.font(op.size, op.fontFile).getbbox(op.text)) {
          (final x0, final y0, final x1, final y1) => Rect.fromLTRB(
            op.x + x0,
            op.y + y0,
            op.x + x1,
            op.y + y1,
          ),
        },
      ),
  ];
  var left = skin.x.toDouble();
  var right = left + skin.width;
  if (screen is Map<String, dynamic>) {
    right = left + skin.width * (screen['x1'] as num);
    left += skin.width * (screen['x0'] as num);
  }
  // On a watch's round screen every corner is held to the circle.
  Rect? round;
  if (screen is Map<String, dynamic> && screen['shape'] == 'ellipse') {
    round = Rect.fromLTRB(
      left,
      skin.y + skin.height * (screen['y0'] as num).toDouble(),
      right,
      skin.y + skin.height * (screen['y1'] as num).toDouble(),
    );
  }
  bool outside(Rect ink) {
    if (ink.left < left - 1 || ink.right > right + 1) {
      return true;
    }
    final circle = round;
    if (circle == null) {
      return false;
    }
    return [ink.topLeft, ink.topRight, ink.bottomLeft, ink.bottomRight].any((
      corner,
    ) {
      final x = (corner.dx - circle.center.dx) / (circle.width / 2);
      final y = (corner.dy - circle.center.dy) / (circle.height / 2);
      return x * x + y * y > 1.02;
    });
  }

  final wrong = <String>{};
  for (final (i, (text, ink)) in texts.indexed) {
    if (outside(ink)) {
      wrong.add('"$text" cut off');
    }
    for (final (other, box) in texts.skip(i + 1)) {
      final both = ink.intersect(box);
      // The same text twice is an outline; a pixel or two is no overlap.
      if (other != text && both.width > 3 && both.height > 3) {
        wrong.add('"$text" on "$other"');
      }
    }
  }
  // A text begun in a drawn box (a badge, a cell, a notice) ends in it. The label
  // of a depth graph follows the line, over the stop's band.
  for (final (text, ink) in texts) {
    if (text.startsWith('STOP ')) {
      continue;
    }
    for (final box in _boxesOf(ops)) {
      if (box.contains(ink.center) &&
          ink.height < box.height &&
          (ink.left < box.left - 2 || ink.right > box.right + 2)) {
        wrong.add('"$text" out of its box');
      }
    }
  }
  return wrong.toList();
}
