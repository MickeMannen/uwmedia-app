// Makes the skins of AP Diving's 2020VISION Colour Display overlay pages
// (assets/overlays/templates/ap_diving/vision2020/<page>/normal.png).
//
//   flutter test tool/overlay_skins/ap_skins.dart
//
// The case is a picture of the handset (in the git-ignored test data;
// only its pixels are taken, scaled to the skin, clear around the case and
// in the two holes between the buttons), with what its screen shows
// painted black. Drawn on the screen: what never changes there, the master
// controller's yellow C1 badge, the line under the top row and the yellow
// box of the diluent (on the dive screen). Everything that changes is an
// element of the page's layout. Without the picture nothing is written.
//
// The places are measured on the picture and scaled to a skin 1000 px
// wide. A layout names them as shares of this size, so change the two
// together.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _out = 'assets/overlays/templates/ap_diving/vision2020';
const _picture = 'test_data/dive_computers/ap_diving/ap_diving_2020Vision.jpg';

const _width = 1000;
const _height = 617;

/// The case in the picture, to the pixel.
const _pictureCase = ui.Rect.fromLTRB(25, 77, 607, 436);

/// The screen on the skin, painted black.
const _screen = ui.Rect.fromLTRB(211, 96, 796, 459);

/// The middles of the two holes between the buttons, on the skin.
const _holes = [(378, 574), (622, 574)];

const _yellow = ui.Color(0xFFFFD400);
const _line = ui.Color(0xFFA8A8A8);

/// What each page has on its screen besides the C1 badge and the line:
/// the diluent's box, on the dive screen.
const _pages = <String, List<ui.Rect>>{
  'dive': [ui.Rect.fromLTRB(380, 292, 622, 347)],
  'oxygen_exposure': [],
};

/// The case at the skin's size, clear around it. Only pixels: the file's
/// own data is not carried over.
Future<ui.Image> _pictureOfCase() async {
  final codec = await ui.instantiateImageCodec(
    File(_picture).readAsBytesSync(),
  );
  final source = (await codec.getNextFrame()).image;
  codec.dispose();
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    source,
    _pictureCase,
    ui.Rect.fromLTWH(0, 0, _width.toDouble(), _height.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final scaled = await recorder.endRecording().toImage(_width, _height);
  source.dispose();
  final rgba = (await scaled.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  ))!.buffer.asUint8List();
  scaled.dispose();
  _clearBackground(rgba);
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

/// Makes the picture's white clear, from the edges and the holes inward as
/// far as it goes: a pixel of the edge is made clear but not gone on from,
/// so the light dots of the buttons' grip stay. The case's edge is a mix of the case and the white: it
/// gets the case's grey, as clear as it was white, so no light rim is left.
void _clearBackground(Uint8List rgba) {
  const edge = 70; // Lighter than the case, whose edge is about 45.
  const background = 150;
  const caseGrey = 45;
  int grey(int at) => (rgba[at * 4] + rgba[at * 4 + 1] + rgba[at * 4 + 2]) ~/ 3;
  final seen = Uint8List(_width * _height);
  final stack = <int>[];
  void visit(int x, int y) {
    if (x < 0 || y < 0 || x >= _width || y >= _height) {
      return;
    }
    final at = y * _width + x;
    if (seen[at] == 0 && grey(at) > edge) {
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
  for (final (x, y) in _holes) {
    visit(x, y);
  }
  while (stack.isNotEmpty) {
    final at = stack.removeLast();
    final light = grey(at);
    final alpha = 255 * (250 - light) / (250 - caseGrey);
    rgba
      ..fillRange(at * 4, at * 4 + 3, caseGrey)
      ..[at * 4 + 3] = math.max(0, math.min(255, alpha.round()));
    if (light < background) {
      continue;
    }
    final (x, y) = (at % _width, at ~/ _width);
    visit(x - 1, y);
    visit(x + 1, y);
    visit(x, y - 1);
    visit(x, y + 1);
  }
}

/// The master controller's badge at the top left of the screen: C1, black
/// on yellow (manual p.17, p.25).
void _badge(ui.Canvas canvas) {
  canvas.drawRRect(
    ui.RRect.fromLTRBR(217, 115, 270, 168, const ui.Radius.circular(7)),
    ui.Paint()..color = _yellow,
  );
  final paragraph =
      (ui.ParagraphBuilder(
              ui.ParagraphStyle(
                fontFamily: 'ApSkinCondensed',
                fontSize: 44,
                fontWeight: ui.FontWeight.w700,
                textAlign: ui.TextAlign.center,
              ),
            )
            ..pushStyle(ui.TextStyle(color: const ui.Color(0xFF000000)))
            ..addText('C1'))
          .build()
        ..layout(const ui.ParagraphConstraints(width: 53));
  canvas.drawParagraph(paragraph, ui.Offset(217, 141.5 - paragraph.height / 2));
}

void main() {
  testWidgets('the AP Diving 2020VISION skins, made', (tester) async {
    if (!File(_picture).existsSync()) {
      fail('No picture at $_picture: the skins are left as they are.');
    }
    await tester.runAsync(() async {
      final loader = FontLoader('ApSkinCondensed')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File('assets/fonts/RobotoCondensed-Bold.ttf').readAsBytesSync(),
            ),
          ),
        );
      await loader.load();
      final photo = await _pictureOfCase();
      for (final MapEntry(key: page, value: boxes) in _pages.entries) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder)
          ..drawImage(photo, ui.Offset.zero, ui.Paint())
          ..drawRect(_screen, ui.Paint()..color = const ui.Color(0xFF000000));
        _badge(canvas);
        canvas.drawLine(
          const ui.Offset(218, 182),
          const ui.Offset(784, 182),
          ui.Paint()
            ..color = _line
            ..strokeWidth = 3,
        );
        for (final box in boxes) {
          canvas.drawRRect(
            ui.RRect.fromRectAndRadius(box, const ui.Radius.circular(8)),
            ui.Paint()..color = _yellow,
          );
        }
        final image = await recorder.endRecording().toImage(_width, _height);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File('$_out/$page/normal.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      }
      photo.dispose();
    });
  });
}
