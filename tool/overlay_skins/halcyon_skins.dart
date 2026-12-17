// Draws the skins of the Halcyon Symbios Handset's overlay pages
// (assets/overlays/templates/halcyon/symbios/<page>/normal.png).
//
//   flutter test tool/overlay_skins/halcyon_skins.dart
//
// The case is a picture of the handset (in the git-ignored test data;
// only its pixels are taken, scaled to the skin, clear around the case),
// with what its screen shows painted black. Drawn on it here: the white
// scale at the screen's left and right edge (beside which the pages draw
// the tank pressure and the ascent speed as bars) and the lines that part
// each page's cells. Without the picture the case is a plain drawing: a
// black case with a lighter bezel and screw heads, and the word HALCYON
// reading downward right of the screen.
// Everything that changes is an element of the page's layout.
//
// The places are measured on the figures of the handset's manual (v2.1.26,
// p.19-27) and scaled to a skin 1000 px wide. A layout names them as
// shares of this size, so change the two together.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _out = 'assets/overlays/templates/halcyon/symbios';

const _width = 1000;
const _height = 680;

/// The scales: from the top tick to the bottom one, and the x of each
/// scale's line. The bars are drawn by the layouts between the lines and
/// the cells (x 168 to 176 and 724 to 732).
const _scaleTop = 118.0;
const _scaleBottom = 555.0;
const _leftAxis = 165.0;
const _rightAxis = 735.0;

/// The cells' area between the two bars.
const _cellsLeft = 182.0;
const _cellsRight = 718.0;

const _line = ui.Color(0xFF8C8C8C);
const _white = ui.Color(0xFFFFFFFF);

/// The lines of each page: (x0, y0, x1, y1).
const _pages = <String, List<(double, double, double, double)>>{
  'main': [
    (447, _scaleTop, 447, _scaleBottom),
    (_cellsLeft, 337, _cellsRight, 337),
  ],
  'bottom_timer': [
    (447, _scaleTop, 447, _scaleBottom),
    (_cellsLeft, 337, _cellsRight, 337),
  ],
  'ccr_main': [
    (447, _scaleTop, 447, _scaleBottom),
    (_cellsLeft, 337, _cellsRight, 337),
  ],
  // Four rows: a line under the first and one over the last.
  'ccr_detail': [
    (_cellsLeft, 230, _cellsRight, 230),
    (_cellsLeft, 444, _cellsRight, 444),
  ],
  'detail': [
    (_cellsLeft, 264, _cellsRight, 264),
    (_cellsLeft, 410, _cellsRight, 410),
  ],
  'info': [
    (_cellsLeft, 226, _cellsRight, 226),
    (_cellsLeft, 336, _cellsRight, 336),
    (_cellsLeft, 441, _cellsRight, 441),
  ],
  'depth_chart': [
    (_cellsLeft, 208, _cellsRight, 208),
    (_cellsLeft, 407, _cellsRight, 407),
  ],
};

void _case(ui.Canvas canvas) {
  ui.RRect box(double inset, double radius) => ui.RRect.fromRectAndRadius(
    ui.Rect.fromLTRB(inset, inset, _width - inset, _height - inset),
    ui.Radius.circular(radius),
  );
  canvas
    ..drawRRect(box(0, 130), ui.Paint()..color = const ui.Color(0xFF161617))
    ..drawRRect(box(8, 122), ui.Paint()..color = const ui.Color(0xFF2B2B2D))
    ..drawRRect(box(46, 96), ui.Paint()..color = const ui.Color(0xFF1C1C1E))
    // The screen.
    ..drawRRect(
      ui.RRect.fromRectAndRadius(
        const ui.Rect.fromLTRB(100, 78, 905, 602),
        const ui.Radius.circular(64),
      ),
      ui.Paint()..color = const ui.Color(0xFF000000),
    );
  // The screw heads round the bezel.
  for (final (x, y) in const [
    (200.0, 27.0),
    (500.0, 27.0),
    (800.0, 27.0),
    (200.0, 653.0),
    (500.0, 653.0),
    (800.0, 653.0),
    (27.0, 225.0),
    (27.0, 455.0),
    (973.0, 225.0),
    (973.0, 455.0),
  ]) {
    final centre = ui.Offset(x, y);
    canvas
      ..drawCircle(centre, 15, ui.Paint()..color = const ui.Color(0xFF0C0C0C))
      ..drawCircle(centre, 12, ui.Paint()..color = const ui.Color(0xFF77777A))
      ..drawCircle(centre, 6, ui.Paint()..color = const ui.Color(0xFF3A3A3C));
  }
}

/// A scale: its line at [axis] and thirty-one ticks away from the cells
/// ([direction] -1 to the left, 1 to the right), every fifth one long.
void _scale(ui.Canvas canvas, double axis, double direction) {
  final paint = ui.Paint()
    ..color = _white
    ..strokeWidth = 2;
  canvas.drawLine(
    ui.Offset(axis, _scaleTop - 1),
    ui.Offset(axis, _scaleBottom + 1),
    paint,
  );
  const ticks = 30;
  for (var i = 0; i <= ticks; i++) {
    final y = _scaleTop + (_scaleBottom - _scaleTop) * i / ticks;
    final length = i % 5 == 0 ? 17.0 : 9.0;
    canvas.drawLine(
      ui.Offset(axis, y),
      ui.Offset(axis + direction * length, y),
      paint,
    );
  }
}

/// The maker's name, reading downward right of the screen.
void _name(ui.Canvas canvas) {
  final builder =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(
            fontFamily: 'HalcyonSkinFont',
            fontSize: 46,
            fontWeight: ui.FontWeight.w700,
          ),
        )
        ..pushStyle(
          ui.TextStyle(color: const ui.Color(0xFFD9D9D9), letterSpacing: 7),
        )
        ..addText('HALCYON');
  final paragraph = builder.build()
    ..layout(const ui.ParagraphConstraints(width: 600));
  canvas
    ..save()
    ..translate(815, (_scaleTop + _scaleBottom) / 2)
    ..rotate(math.pi / 2)
    ..drawParagraph(
      paragraph,
      ui.Offset(-paragraph.maxIntrinsicWidth / 2, -paragraph.height / 2),
    )
    ..restore();
}

/// The picture of the handset the case is taken from (owner,
/// 2026-12-16), in the git-ignored test data; without it the case is
/// the drawing of [_case].
const _picture = 'test_data/dive_computers/halcyon/silver1.png';

/// The handset in [_picture], from its left edge to its right and from
/// its top to its bottom, without the buttons that stand out at its
/// right side.
const _pictureCase = ui.Rect.fromLTRB(126, 260, 947, 815);

/// What the picture's screen shows (its own scales and numbers), on the
/// skin: painted black, and the skin's own scales and lines drawn there.
const _shown = ui.Rect.fromLTRB(134, 104, 770, 568);

/// The case of [_picture] at the skin's size, or `null` without the
/// picture: only its pixels (the file's own data is not carried over),
/// clear around the case, the screen's content painted over.
Future<ui.Image?> _pictureOfCase() async {
  final file = File(_picture);
  if (!file.existsSync()) {
    return null;
  }
  final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
  final source = (await codec.getNextFrame()).image;
  codec.dispose();
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawImageRect(
      source,
      _pictureCase,
      ui.Rect.fromLTWH(0, 0, _width.toDouble(), _height.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    )
    ..drawRRect(
      ui.RRect.fromRectAndRadius(_shown, const ui.Radius.circular(36)),
      ui.Paint()..color = const ui.Color(0xFF000000),
    );
  final scaled = await recorder.endRecording().toImage(_width, _height);
  source.dispose();
  final rgba = (await scaled.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  ))!.buffer.asUint8List();
  scaled.dispose();
  // The picture's light background, from the edges inward as far as it
  // goes: made clear. The case is dark, so the flood stops at it.
  bool light(int i) =>
      rgba[i + 3] < 255 || rgba[i] + rgba[i + 1] + rgba[i + 2] > 330;
  final seen = Uint8List(_width * _height);
  final stack = <int>[];
  void visit(int x, int y) {
    if (x < 0 || y < 0 || x >= _width || y >= _height) {
      return;
    }
    final at = y * _width + x;
    if (seen[at] == 0 && light(at * 4)) {
      seen[at] = 1;
      stack.add(at);
    }
  }

  for (var x = 0; x < _width; x++) {
    visit(x, 0);
    visit(x, _height - 1);
  }
  for (var y = 0; y < _height; y++) {
    visit(0, y);
    visit(_width - 1, y);
  }
  while (stack.isNotEmpty) {
    final at = stack.removeLast();
    rgba[at * 4 + 3] = 0;
    final (x, y) = (at % _width, at ~/ _width);
    visit(x - 1, y);
    visit(x + 1, y);
    visit(x, y - 1);
    visit(x, y + 1);
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: _width,
    height: _height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final made = await descriptor.instantiateCodec();
  final image = (await made.getNextFrame()).image;
  made.dispose();
  descriptor.dispose();
  buffer.dispose();
  return image;
}

void main() {
  testWidgets('the Halcyon Symbios skins, drawn', (tester) async {
    await tester.runAsync(() async {
      final loader = FontLoader('HalcyonSkinFont')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File('assets/fonts/Roboto-Bold.ttf').readAsBytesSync(),
            ),
          ),
        );
      await loader.load();
      final photo = await _pictureOfCase();
      for (final MapEntry(key: page, value: lines) in _pages.entries) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        if (photo == null) {
          _case(canvas);
          _name(canvas);
        } else {
          // The picture has the name on it.
          canvas.drawImage(photo, ui.Offset.zero, ui.Paint());
        }
        _scale(canvas, _leftAxis, -1);
        _scale(canvas, _rightAxis, 1);
        final paint = ui.Paint()
          ..color = _line
          ..strokeWidth = 2;
        for (final (x0, y0, x1, y1) in lines) {
          canvas.drawLine(ui.Offset(x0, y0), ui.Offset(x1, y1), paint);
        }
        final image = await recorder.endRecording().toImage(_width, _height);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File('$_out/$page/normal.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
  });
}
