// One picture per dive computer with every page of its overlay in the
// situations that have gone wrong before, for a person to look through
// before a release (owner, 2026-12-21; spec §10.253):
//
//   OVERLAY_SHEETS_VERSION=0.3.6 flutter test tool/overlay_sheets.dart
//
// writes test_data/overlays/<version>/<brand>_<computer>.png (without the
// variable the version of pubspec.yaml, which is the last release's),
// a row for each page and a column for each situation, and `check.txt`
// with the cells to look at first. Those have a red frame: a text is cut
// off at the screen's edge or stands on another one. test_data/ is not in
// git. OVERLAY_SHEETS_OUT names another folder, OVERLAY_SHEETS_ONLY one
// computer ("shearwater/petrel").
//
// It fails on nothing it draws; test/core/hud/overlay_situations_test.dart
// holds every page to the same check. The old sheets are the way to see what a release changed.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/hud/dummy_telemetry.dart';
import 'package:uwmedia_app/core/hud/hud_fonts.dart';
import 'package:uwmedia_app/core/hud/hud_ops.dart';
import 'package:uwmedia_app/core/hud/hud_renderer.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/hud/ttf_font.dart';
import 'package:uwmedia_app/core/rules/hud_rules_engine.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/hud/hud_painter.dart';

import '../test/core/hud/template_tree_test.dart' show bundledFolder;
import '../test/helpers/overlay_situations.dart';

const _assets = 'assets/overlays/templates';

/// The frame the overlays are drawn on, so that a skin is near its own
/// pixels, and a cell of the sheet.
const _frame = (3840, 2160);
const _cellWidth = 460.0;
const _gap = 16.0;
const _rowTitle = 34.0;
const _headHeight = 110.0;

String _version() =>
    Platform.environment['OVERLAY_SHEETS_VERSION'] ??
    RegExp(
      r'^version:\s*([^+\s]+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1)!;

void main() {
  testWidgets('a sheet per dive computer', timeout: Timeout.none, (
    tester,
  ) async {
    final only = Platform.environment['OVERLAY_SHEETS_ONLY'];
    final out = Directory(
      Platform.environment['OVERLAY_SHEETS_OUT'] ??
          'test_data/overlays/${_version()}',
    )..createSync(recursive: true);
    await tester.runAsync(() async {
      for (final family in fontRegistry.values) {
        for (final file in family.values) {
          final loader = FontLoader(fontFamilyOf(file))
            ..addFont(
              Future.value(
                ByteData.sublistView(
                  File('assets/fonts/$file').readAsBytesSync(),
                ),
              ),
            );
          await loader.load();
        }
      }
      final sheets = _Sheets();
      final tree = TemplateTree(bundled: bundledFolder());
      final notes = <String>[];
      for (final MapEntry(key: brand, value: computers)
          in tree.brands.entries) {
        for (final MapEntry(key: computer, value: manifest)
            in computers.entries) {
          if (only != null && only != '$brand/$computer') {
            continue;
          }
          final (png, found) = await sheets.draw(
            tree,
            brand,
            computer,
            manifest,
          );
          File('${out.path}/${brand}_$computer.png').writeAsBytesSync(png);
          notes.addAll(found);
        }
      }
      File('${out.path}/check.txt').writeAsStringSync(
        notes.isEmpty
            ? 'No text cut off or on another.\n'
            : '${notes.join('\n')}\n',
      );
      // ignore: avoid_print
      print('Sheets in ${out.path}; cells to look at first: ${notes.length}');
    });
  });
}

class _Sheets {
  final fonts = TtfFonts(
    (file) => File('assets/fonts/$file').readAsBytesSync(),
    inkTables: InkTables.parse(
      File('assets/fonts/ink_tables.bin').readAsBytesSync(),
    ),
  );
  late final renderer = HudRenderer(
    fonts,
    HudRules(
      jsonDecode(File('assets/hud_rules.json').readAsStringSync())
          as Map<String, dynamic>,
    ),
  );
  late final painter = HudPainter(fonts);

  /// The sheet of one computer as a PNG, and its cells to look at.
  Future<(Uint8List, List<String>)> draw(
    TemplateTree tree,
    String brand,
    String computer,
    Map<String, dynamic> manifest,
  ) async {
    final rows = <(String, String, String?)>[
      for (final page
          in (manifest['pages'] as List<dynamic>).cast<Map<String, dynamic>>())
        for (final variant in switch (page['variants']) {
          final List<dynamic> all when all.isNotEmpty => all.cast<String?>(),
          _ => const <String?>[null],
        })
          ([page['name'], ?variant].join(' · '), page['id'] as String, variant),
    ];
    final columns = [
      for (final s in overlaySituations)
        if (!s.onlyCcr || rows.any((row) => isCcrPage(brand, row.$2))) s,
    ];
    final notes = <String>[];
    final cells = <List<ui.Image?>>[];
    final marked = <(int, int)>{};
    for (final (y, (title, page, variant)) in rows.indexed) {
      final ccr = isCcrPage(brand, page);
      final row = <ui.Image?>[];
      for (final (x, situation) in columns.indexed) {
        if (situation.onlyCcr && !ccr) {
          row.add(null);
          continue;
        }
        final (image, wrong) = await _cell(
          tree.resolveState(brand, computer, page, variant: variant)!,
          variant,
          ccr,
          situation,
        );
        row.add(image);
        if (wrong.isNotEmpty) {
          marked.add((x, y));
          notes.add(
            '$brand/$computer, $title, ${situation.title}: '
            '${wrong.join('; ')}',
          );
        }
      }
      cells.add(row);
    }

    double heightOf(List<ui.Image?> row) => row.nonNulls
        .map((image) => image.height * _cellWidth / image.width)
        .fold(0, math.max);
    final width = _gap + columns.length * (_cellWidth + _gap);
    final height =
        _headHeight +
        cells.fold<double>(
          0,
          (sum, row) => sum + _rowTitle + heightOf(row) + _gap,
        );
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..drawRect(
        ui.Rect.fromLTWH(0, 0, width, height),
        ui.Paint()..color = const ui.Color(0xFF2A5F7A),
      );
    _write(
      canvas,
      '${manifest['manufacturer']} ${manifest['model']} · ${_version()}',
      _gap,
      12,
      34,
    );
    for (final (x, situation) in columns.indexed) {
      _write(canvas, situation.title, _x(x), 70, 24);
    }
    var top = _headHeight;
    for (final (y, row) in cells.indexed) {
      _write(canvas, rows[y].$1, _gap, top, 22);
      top += _rowTitle;
      for (final (x, image) in row.indexed) {
        if (image == null) {
          continue;
        }
        final box = ui.Rect.fromLTWH(
          _x(x),
          top,
          _cellWidth,
          image.height * _cellWidth / image.width,
        );
        canvas.drawImageRect(
          image,
          ui.Rect.fromLTWH(
            0,
            0,
            image.width.toDouble(),
            image.height.toDouble(),
          ),
          box,
          ui.Paint()..filterQuality = ui.FilterQuality.medium,
        );
        if (marked.contains((x, y))) {
          canvas.drawRect(
            box.inflate(3),
            ui.Paint()
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 6
              ..color = const ui.Color(0xFFFF2020),
          );
        }
      }
      top += heightOf(row) + _gap;
    }
    final picture = recorder.endRecording();
    final sheet = await picture.toImage(width.ceil(), height.ceil());
    final png = await sheet.toByteData(format: ui.ImageByteFormat.png);
    sheet.dispose();
    picture.dispose();
    for (final image in cells.expand((row) => row)) {
      image?.dispose();
    }
    return (png!.buffer.asUint8List(), notes);
  }

  double _x(int column) => _gap + column * (_cellWidth + _gap);

  void _write(ui.Canvas canvas, String text, double x, double y, double size) =>
      (TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: fontFamilyOf(fontFile('Roboto Condensed', 'bold')),
            fontSize: size,
            color: const ui.Color(0xFFFFFFFF),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout()).paint(canvas, ui.Offset(x, y));

  final _skins = <String, ui.Image>{};

  /// One page in one situation, cut to its skin, and what is wrong in it.
  Future<(ui.Image, List<String>)> _cell(
    String path,
    String? variant,
    bool ccr,
    OverlaySituation situation,
  ) async {
    final file = path.replaceFirst('bundled/', '$_assets/');
    final layout = stripVariantMarkers(
      loadLayoutFile(file, (f) => File(f).readAsStringSync()),
    );
    final hudSkin = layout['hud_skin'] as Map<String, dynamic>;
    ui.Image? skin;
    if (hudSkin['type'] != 'shape') {
      final from = '${File(file).parent.path}/${hudSkin['path']}';
      skin = _skins[from];
      if (skin == null) {
        final codec = await ui.instantiateImageCodec(
          File(from).readAsBytesSync(),
        );
        skin = _skins[from] = (await codec.getNextFrame()).image;
      }
    }
    final dive = buildDummyDive(variant: variant, ccr: ccr);
    final (waypoint, history) = forcedDive(
      waypointAt(dive, 600),
      situation.state,
    );
    situation.change?.call(waypoint!);
    final ops = renderer.drawHud(
      frameWidth: _frame.$1,
      frameHeight: _frame.$2,
      layout: layout,
      waypoint: waypoint,
      waypoints: history ?? dive.waypoints,
      skinSize: skin == null ? null : (skin.width, skin.height),
      units: situation.imperial ? UnitSystem.imperial : UnitSystem.metric,
    );
    final at = ops.whereType<SkinOp>().single;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..translate(-at.x.toDouble(), -at.y.toDouble());
    painter.paint(
      canvas,
      ops,
      skin: skin,
      skinOpacity: ((hudSkin['opacity'] as num?) ?? 1.0).toDouble(),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(at.width, at.height);
    picture.dispose();
    return (image, wrongTexts(fonts, ops, at, hudSkin['screen']));
  }
}
