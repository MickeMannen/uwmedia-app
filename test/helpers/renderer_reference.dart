import 'dart:convert';
import 'dart:io';

import 'package:uwmedia_app/core/hud/hud_fonts.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';
import 'package:uwmedia_app/core/model/dive.dart';

/// The renderer fixture made by tool/python_reference/renderer_fixture.py:
/// the drawing operations of the Python renderer per case, the dives and
/// histories they were drawn for, and every text measurement Pillow gave.
class RendererReference {
  RendererReference._(this.data) {
    final dumps = data['dives'] as Map<String, dynamic>;
    for (final name in dumps.keys) {
      dives[name] = Dive.fromJson(dumps[name] as Map<String, dynamic>);
    }
  }

  factory RendererReference.load() => RendererReference._(
    jsonDecode(
      utf8.decode(
        gzip.decode(
          File(
            'test/fixtures/python_reference/renderer/'
            'renderer_cases.json.gz',
          ).readAsBytesSync(),
        ),
      ),
    ) as Map<String, dynamic>,
  );

  final Map<String, dynamic> data;
  final Map<String, Dive> dives = {};
  final Map<String, List<Waypoint>> _forced = {};
  final Map<String, Map<String, dynamic>> _layouts = {};

  List<Map<String, dynamic>> get cases => [
    for (final c in data['cases'] as List<dynamic>) c as Map<String, dynamic>,
  ];

  late final ReplayFonts fonts = ReplayFonts(
    data['measures'] as Map<String, dynamic>,
    metrics: data['metrics'] as Map<String, dynamic>? ?? const {},
    glyphs: data['glyphs'] as Map<String, dynamic>? ?? const {},
  );

  /// (waypoint, history) of a case: a moment of a dummy dive, or the last
  /// waypoint of a forced state's short history (which has none when the
  /// state is made from one waypoint alone).
  (Waypoint, List<Waypoint>?) situation(Map<String, dynamic> c) {
    final key = c['history'] as String;
    final index = c['index'] as int;
    final dive = dives[key];
    if (dive != null) {
      return (dive.waypoints[index], dive.waypoints);
    }
    final stored =
        (data['histories'] as Map<String, dynamic>)[key]
            as Map<String, dynamic>;
    final waypoints = _forced.putIfAbsent(key, () {
      final of = dives[stored['dive']]!;
      return [
        for (final w in stored['waypoints'] as List<dynamic>)
          Waypoint.fromJson(w as Map<String, dynamic>)..dive = of,
      ];
    });
    return (waypoints[index], stored['alone'] == true ? null : waypoints);
  }

  static String templatePath(List<dynamic> template) =>
      'assets/overlays/templates/'
      '${templateAfterMoves(template.whereType<String>().toList()).join('/')}'
      '/normal.json';

  /// The bundled template of a case, loaded by the port's own loader, as
  /// the Python app has it: what the port's template changes on purpose
  /// ([templateDifferences]) is put back, so that the renderer is compared
  /// on the template Python drew.
  Map<String, dynamic> layout(List<dynamic> template) => _layouts.putIfAbsent(
    template.whereType<String>().join('/'),
    () => asPython(
      template.whereType<String>().join('/'),
      stripVariantMarkers(loadLayoutFile(templatePath(template), readAsPython)),
    ),
  );

  /// The skin image's size, as Python read it from the file.
  (int, int)? skinSize(List<dynamic> template) {
    final size =
        (data['skins'] as Map<String, dynamic>)[template
            .whereType<String>()
            .join('/')];
    return size is List<dynamic> ? (size[0] as int, size[1] as int) : null;
  }
}

/// Where a bundled template differs from the Python app's on purpose
/// (spec §10): per template, per element id, the port's values and
/// Python's.
const templateDifferences = <String, Map<String, Map<String, (num, num)>>>{
  // §10.83: the Descent X50i's tank icons stand on the pressure digits'
  // foot.
  'garmin/x50i/main/single_tank': {
    'primary_tank_pressure_icon': {'rel_y': (0.3092, 0.31409)},
  },
  'garmin/x50i/main/sidemount': {
    'primary_tank_pressure_icon': {'rel_y': (0.3092, 0.31409)},
    'secondary_tank_pressure_icon': {'rel_y': (0.3092, 0.31409)},
  },
  // §10.102: the Perdix 2's and Perdix 3's Main with tanks, where texts
  // stood on each other or too close.
  'shearwater/perdix_2/main/sidemount': {
    'label_gtr': {'rel_x': (0.3878, 0.3748)},
    'label_sm': {'rel_x': (0.3878, 0.3748)},
    'label_sac': {'rel_x': (0.3878, 0.3748)},
    'primary_tank_pressure': {'font_size': (118, 128), 'box_pad': (0.02, 0.04)},
    'secondary_tank_pressure': {
      'font_size': (118, 128),
      'box_pad': (0.02, 0.04),
    },
  },
  'shearwater/perdix_3/main/sidemount': {
    'label_max': {'rel_y': (0.4603, 0.4471), 'font_size': (60, 70)},
    'label_gtr': {'rel_x': (0.3746, 0.3638)},
    'label_sm': {'rel_x': (0.3746, 0.3638)},
    'label_sac': {'rel_x': (0.3746, 0.3638)},
    'gtr': {'rel_x': (0.5318, 0.5447)},
    'sac': {'rel_x': (0.5318, 0.5447), 'max_width': (62, 80)},
  },
  'shearwater/perdix_3/main/single_tank': {
    'label_slot_t1': {'rel_y': (0.4603, 0.4471), 'font_size': (60, 70)},
  },
};

/// The `max_width`s that this app's templates have and Python's do not, for
/// a dive time and a TTS over 99 minutes (§10.251): by the template's
/// folder, whose variants have them too, and the element's field.
const ownMaxWidths = <String, Map<String, int>>{
  'garmin/x50i/cc': {'dive_time': 194, 'tts': 188},
  'garmin/x50i/dynamic_depth': {'dive_time': 194},
  'garmin/x50i/dynamic_depth_cc': {'dive_time': 194},
  'garmin/x50i/gases': {'dive_time': 194},
  'garmin/x50i/main': {'dive_time': 194, 'tts': 188},
  'shearwater/perdix_2/cc': {'dive_time': 127, 'tts': 132},
  'shearwater/perdix_2/info_ai': {'dive_time': 216},
  'shearwater/perdix_2/info_battery': {'dive_time': 216},
  'shearwater/perdix_2/info_date': {'dive_time': 216},
  'shearwater/perdix_2/info_gf': {'dive_time': 216},
  'shearwater/perdix_2/info_mod': {'dive_time': 216},
  'shearwater/perdix_2/info_pressure': {'dive_time': 216},
  'shearwater/perdix_2/info_temp': {'dive_time': 216},
  'shearwater/perdix_2/main': {'dive_time': 216},
  'shearwater/perdix_2/tec': {'dive_time': 127, 'tts': 132},
  'shearwater/perdix_3/cc': {'dive_time': 121, 'tts': 148},
  'shearwater/perdix_3/tec': {'dive_time': 121, 'tts': 148},
  'shearwater/peregrine/info_ai': {'dive_time': 196},
  'shearwater/peregrine/info_battery': {'dive_time': 196},
  'shearwater/peregrine/info_date': {'dive_time': 196},
  'shearwater/peregrine/info_gf': {'dive_time': 196},
  'shearwater/peregrine/info_mod': {'dive_time': 196},
  'shearwater/peregrine/info_pressure': {'dive_time': 196},
  'shearwater/peregrine/info_temp': {'dive_time': 196},
  'shearwater/peregrine/main': {'dive_time': 196},
  'shearwater/peregrine/main_ai': {'dive_time': 196},
  'shearwater/peregrine/mini': {'dive_time': 196},
  'shearwater/petrel/cc': {'dive_time': 133},
  'shearwater/petrel/cc_cells': {'dive_time': 133},
  'shearwater/petrel/info_ai': {'dive_time': 213},
  'shearwater/petrel/info_battery': {'dive_time': 213},
  'shearwater/petrel/info_date': {'dive_time': 213},
  'shearwater/petrel/info_gf': {'dive_time': 213},
  'shearwater/petrel/info_mod': {'dive_time': 213},
  'shearwater/petrel/info_pressure': {'dive_time': 213},
  'shearwater/petrel/info_temp': {'dive_time': 213},
  'shearwater/petrel/main': {'dive_time': 213},
  'shearwater/petrel/tec': {'dive_time': 133},
  'suunto/nautic/ndl_tts': {'tts': 59},
};

/// A path in the Python app's template tree ([pythonPath], with `/`) at its
/// place in this app's (§10.241): the Deco page of Dive Profile was the page
/// of Dive Profile Deco.
String ownTemplatePath(String pythonPath) => pythonPath.replaceFirst(
  'generic/dive_profile_deco/main/',
  'generic/dive_profile/deco/',
);

/// The Python app's layouts of the pages that this app made anew (§10.254:
/// Garmin's rebreather pages, which have no tank pressure here), by their
/// place in the templates' folder. The renderer and the designer are still
/// compared with Python on them.
const pythonLayouts = 'test/fixtures/python_layouts';

/// [path] with `/` and without its `..`, which the system does not look up
/// in a folder that is not there (a tank setup only Python has).
String withoutParents(String path) {
  final parts = <String>[];
  for (final part in path.replaceAll(r'\', '/').split('/')) {
    part == '..' ? parts.removeLast() : parts.add(part);
  }
  return parts.join('/');
}

/// The kept Python file for a path in the bundled templates, if any.
File? pythonLayoutOf(String path) {
  final at = withoutParents(path);
  const root = 'assets/overlays/templates/';
  final start = at.indexOf(root);
  if (start < 0) {
    return null;
  }
  final file = File('$pythonLayouts/${at.substring(start + root.length)}');
  return file.existsSync() ? file : null;
}

/// The text of a bundled template file, or of Python's where it is kept.
String readAsPython(String path) =>
    (pythonLayoutOf(path) ?? File(path)).readAsStringSync();

/// [layout] of the bundled [template] with Python's values in the places
/// of [templateDifferences]. A difference the template no longer has
/// throws: the list is then out of date.
Map<String, dynamic> asPython(String template, Map<String, dynamic> layout) {
  if (pythonLayoutOf('assets/overlays/templates/$template/normal.json') !=
      null) {
    return layout;
  }
  final differences = templateDifferences[template] ?? const {};
  final widths =
      ownMaxWidths.entries
          .where(
            (e) =>
                '$template/'.startsWith('${e.key}/') &&
                pythonLayoutOf(
                      'assets/overlays/templates/${e.key}/normal.json',
                    ) ==
                    null,
          )
          .firstOrNull
          ?.value ??
      const {};
  if (differences.isEmpty && widths.isEmpty) {
    return layout;
  }
  final copy = jsonDecode(jsonEncode(layout)) as Map<String, dynamic>;
  final elements =
      (copy['hud_skin'] as Map<String, dynamic>)['linked_elements']
          as List<dynamic>;
  for (final MapEntry(key: field, value: width) in widths.entries) {
    final elem = elements.cast<Map<String, dynamic>>().singleWhere(
      (e) => e['field'] == field && !e.containsKey('type'),
    );
    if (elem.remove('max_width') != width) {
      throw StateError('$template: $field has no max_width of $width');
    }
  }
  for (final MapEntry(key: id, value: values) in differences.entries) {
    final elem = elements.singleWhere(
      (e) => (e as Map<String, dynamic>)['id'] == id,
    ) as Map<String, dynamic>;
    for (final MapEntry(key: name, value: (port, python)) in values.entries) {
      if (elem[name] != port) {
        throw StateError('$template: $id.$name is ${elem[name]}, not $port');
      }
      elem[name] = python;
    }
  }
  return copy;
}

/// The text of the bundled template file [path] with Python's values in
/// the places of [templateDifferences], for the tests that read the file
/// itself. A difference the file no longer has throws.
String asPythonText(String path, String text) {
  final kept = pythonLayoutOf(path);
  if (kept != null) {
    return kept.readAsStringSync();
  }
  final at = path.replaceAll(r'\', '/');
  // The Deco page of Dive Profile was Python's Dive Profile Deco
  // (§10.241); its layout named that model.
  if (at.endsWith('/templates/generic/dive_profile/deco/normal.json')) {
    text = text.replaceFirst(
      '"model": "Dive Profile"',
      '"model": "Dive Profile Deco"',
    );
  }
  for (final MapEntry(key: template, value: widths) in ownMaxWidths.entries) {
    if (!at.endsWith('/templates/$template/normal.json')) {
      continue;
    }
    for (final width in widths.values) {
      // With the comma after it, or as an element's last key before it.
      final place = RegExp(
        '"max_width": $width,\\s*|,\\s*"max_width": $width(?!\\d)',
      );
      if (place.allMatches(text).length != 1) {
        throw StateError('$template: not one max_width of $width');
      }
      text = text.replaceFirst(place, '');
    }
  }
  for (final MapEntry(key: template, value: differences)
      in templateDifferences.entries) {
    if (!at.endsWith('/templates/$template/normal.json')) {
      continue;
    }
    // An id's place in the text is not looked for: the same value of
    // several elements is put back once for all of them.
    final values = {
      for (final of in differences.values)
        for (final MapEntry(key: name, value: (port, python)) in of.entries)
          (name, port, python),
    };
    for (final (name, port, python) in values) {
      // The value as a whole: followed by the next key or the element's
      // end.
      final place = RegExp('"$name": ${RegExp.escape('$port')}(?=[,}\\s])');
      if (!place.hasMatch(text)) {
        throw StateError('$template: no $name of $port');
      }
      text = text.replaceAll(place, '"$name": $python');
    }
  }
  return text;
}

/// The changed copies of a layout the fixture renders too: the same change
/// to every element as `changed()` in the generator makes.
Map<String, dynamic> changedLayout(Map<String, dynamic> layout, String name) {
  final copy = jsonDecode(jsonEncode(layout)) as Map<String, dynamic>;
  final elements =
      (copy['hud_skin'] as Map<String, dynamic>)['linked_elements']
          as List<dynamic>? ??
      const [];
  for (var i = 0; i < elements.length; i++) {
    final elem = elements[i] as Map<String, dynamic>;
    final isText = !elem.containsKey('type');
    switch (name) {
      case 'outline':
        elem['outline'] = true;
      case 'turned':
        if (isText) {
          elem['orientation'] = const ['stacked', 'up', 'down'][i % 3];
          if (i.isOdd) {
            elem['unit_orientation'] = const ['up', 'down', 'stacked'][i % 3];
          }
        }
      case 'aligned':
        elem['align'] = const ['left', 'center', 'right'][i % 3];
        elem['valign'] = const ['middle', 'bottom', 'top'][(i ~/ 3) % 3];
        if (isText && i % 4 == 0) {
          elem['unit_suffix'] = true;
          elem.remove('unit_position');
        }
        if (isText && i % 5 == 0) {
          elem['max_width'] = 40;
        }
      case 'scaled':
        elem['scale'] = const [0.5, 1.3, 2.0][i % 3];
        if (elem['type'] == 'badge') {
          elem['value_align'] = 'center';
          elem['title_box'] = i.isEven;
        }
        if (elem['type'] == 'graph') {
          elem['marker_style'] = const ['cross', 'bold_cross', 'dot'][i % 3];
          elem['stop_label'] = true;
          elem['reveal_profile'] = !(elem['reveal_profile'] == true);
        }
    }
  }
  return copy;
}

/// Fonts that answer with Pillow's own measurements from the fixture, so
/// the renderer's geometry can be compared with Python's exactly. A text
/// Python never measured is a difference in the port and throws.
class ReplayFonts implements HudFonts {
  ReplayFonts(this.measures, {this.metrics = const {}, this.glyphs = const {}});

  final Map<String, dynamic> measures;

  /// Pillow's `getmetrics()` per `<file>@<size>`.
  final Map<String, dynamic> metrics;

  /// Per font file, per character: whether Python found the glyph missing.
  final Map<String, dynamic> glyphs;

  @override
  HudFont font(int size, String file) => _ReplayFont(
    file,
    size,
    measures['$file@$size'] as Map<String, dynamic>? ?? const {},
    metrics['$file@$size'] as List<dynamic>?,
    glyphs[file] as Map<String, dynamic>? ?? const {},
  );
}

class _ReplayFont implements HudFont {
  _ReplayFont(this.file, this.size, this.texts, this.metrics, this.lacks);

  @override
  final String file;
  @override
  final int size;
  final Map<String, dynamic> texts;
  final List<dynamic>? metrics;
  final Map<String, dynamic> lacks;

  @override
  int get ascent {
    final m = metrics;
    if (m == null) {
      throw StateError(
        'Python did not ask for the metrics of $file at $size px',
      );
    }
    return m[0] as int;
  }

  @override
  bool hasGlyph(String char) {
    final missing = lacks[char];
    if (missing == null) {
      throw StateError('Python did not check "$char" in $file');
    }
    return missing != true;
  }

  Object _measure(String text, int slot) {
    final entry = texts[text] as List<dynamic>?;
    final value = entry?[slot];
    if (value == null) {
      throw StateError(
        'Python did not ask for the ${slot == 0 ? 'ink box' : 'length'} of '
        '"$text" in $file at $size px',
      );
    }
    return value as Object;
  }

  @override
  (int, int, int, int) getbbox(String text) {
    final box = _measure(text, 0) as List<dynamic>;
    return (box[0] as int, box[1] as int, box[2] as int, box[3] as int);
  }

  @override
  double getlength(String text) => (_measure(text, 1) as num).toDouble();
}

/// The first difference between two operation lists, or `null`.
String? firstOpDifference(List<dynamic> got, List<dynamic> expected) {
  for (var i = 0; i < got.length && i < expected.length; i++) {
    if (!_same(got[i], expected[i])) {
      return 'operation $i:\n  port:   ${jsonEncode(got[i])}\n'
          '  Python: ${jsonEncode(expected[i])}';
    }
  }
  if (got.length != expected.length) {
    final longer = got.length > expected.length ? got : expected;
    final shorter = got.length > expected.length ? expected : got;
    return '${got.length} operations, Python has ${expected.length}; the '
        'first one only ${got.length > expected.length ? 'the port' : 'Python'}'
        ' has:\n  ${jsonEncode(longer[shorter.length])}';
  }
  return null;
}

bool _same(Object? a, Object? b) {
  if (a is num && b is num) {
    return (a - b).abs() <= 1e-6;
  }
  if (a is List<dynamic> && b is List<dynamic>) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

/// Fonts with made-up, regular measurements (half the size per letter),
/// for tests that only need some geometry, not Pillow's.
class FakeFonts implements HudFonts {
  const FakeFonts();

  @override
  HudFont font(int size, String file) => _FakeFont(file, size);
}

class _FakeFont implements HudFont {
  const _FakeFont(this.file, this.size);

  @override
  final String file;
  @override
  final int size;

  @override
  (int, int, int, int) getbbox(String text) =>
      (0, size ~/ 5, getlength(text).round(), size);

  @override
  double getlength(String text) => text.runes.length * size / 2;

  @override
  int get ascent => size * 4 ~/ 5;

  @override
  bool hasGlyph(String char) => true;
}
