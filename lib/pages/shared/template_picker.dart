/// The overlay picker of the Color page and the Overlay Generator (Python
/// `color_backend.py`'s Add HUD cascade and `overlay_generator_backend.py`'s
/// brand cascade): brand, dive computer, page and tank setup over the
/// template trees, and the picked page's layout copied to a working folder
/// with its skin, so that an overlay does not change when its template
/// does.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/hud_kit.dart';
import 'package:uwmedia_app/core/hud/layouts.dart';
import 'package:uwmedia_app/core/hud/template_tree.dart';

/// The picker's choices: display names to keys.
typedef Choices = Map<String, String>;

/// A picked page made a layout file: its path, the layout, and the
/// manifest and page entry it came from.
typedef PickedLayout = ({
  String layoutPath,
  Map<String, dynamic> layout,
  Map<String, dynamic> manifest,
  Map<String, dynamic> page,
  String brand,
  String computer,
});

/// "dive_computers" as "Dive Computers": Python's `str.title()` of a key
/// with spaces for underscores.
String prettifyKey(String key) => key
    .replaceAll('_', ' ')
    .split(' ')
    .map(
      (w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1).toLowerCase(),
    )
    .join(' ');

class TemplatePicker extends ChangeNotifier {
  TemplatePicker(
    this.templates, {
    required this.tempDir,
    this.templateBytes,
    this.relist,
  });

  TemplateTree templates;

  /// Lists the templates again (the user's may have changed).
  final TemplateTree Function()? relist;

  /// Makes a fresh working folder (`appTempDir` in the app).
  final Directory Function(String prefix) tempDir;

  /// The bytes of a template file (an asset or a file on disk).
  final Future<Uint8List?> Function(String path)? templateBytes;

  String? _brand;
  String? _computer;
  String? _page;
  String? _variant;

  /// Why the last pick gave no layout; empty otherwise.
  String error = '';

  /// The picked page as a list names it, short enough for a phone's
  /// line (owner, 2026-12-22; spec §10.260): the computer's model, the
  /// page, and the tank setup when it is not the one a picker starts on:
  /// "Symbios HUD · CCR Main Screen", "Perdix 2 · Main · Sidemount". A
  /// model that is no name alone ("mk3i") keeps its maker before it.
  String get shortLabel {
    final manifest = _computer == null ? null : _computers[_computer];
    final model = '${manifest?['model'] ?? ''}'.trim();
    final maker = '${manifest?['manufacturer'] ?? ''}'.trim();
    final computer = model.isEmpty
        ? prettifyKey(_computer ?? '')
        : model[0] != model[0].toUpperCase() && maker.isNotEmpty
        ? '$maker $model'
        : model;
    final entry = _pages.where((p) => p['id'] == _page).firstOrNull;
    final variants = [
      for (final v in (entry?['variants'] as List<dynamic>?) ?? const [])
        if (v is String) v,
    ];
    final variant = _variant;
    return [
      computer,
      if (entry != null) pageDisplayName(entry),
      if (variant != null && variant != defaultVariant(variants))
        variantDisplayName(variant),
    ].join(' · ');
  }

  Choices get brandChoices => {
    for (final key in templates.brands.keys.toList()..sort())
      prettifyKey(key): key,
  };

  Map<String, Map<String, dynamic>> get _computers =>
      _brand == null ? const {} : templates.brands[_brand] ?? const {};

  Choices get computerChoices => {
    for (final key in _computers.keys.toList()..sort()) prettifyKey(key): key,
  };

  /// A brand with one computer does not ask which.
  bool get computerVisible => _computers.length > 1;

  List<Map<String, dynamic>> get _pages {
    final manifest = _computer == null ? null : _computers[_computer];
    final pages = manifest?['pages'];
    return pages is List ? pages.cast<Map<String, dynamic>>() : const [];
  }

  Choices get pageChoices => {
    for (final page in _pages) pageDisplayName(page): page['id'] as String,
  };

  List<String> get _variants {
    final entry = _pages.where((p) => p['id'] == _page).firstOrNull;
    final variants = entry?['variants'];
    return variants is List ? variants.cast<String>() : const [];
  }

  /// The page's tank setups (no tank, single tank, sidemount, multi-tank).
  Choices get variantChoices => {
    for (final v in _variants) variantDisplayName(v): v,
  };

  String? get selectedBrand => _brand;
  String? get selectedComputer => _computer;
  String? get selectedPage => _page;
  String? get selectedVariant => _variant;

  void _pickVariant() {
    final variants = _variants;
    if (!variants.contains(_variant)) {
      _variant = defaultVariant(variants);
    }
  }

  void selectBrand(String key) {
    _brand = key;
    _computer = computerChoices.values.firstOrNull;
    _page = pageChoices.values.firstOrNull;
    _pickVariant();
    error = '';
    notifyListeners();
  }

  void selectComputer(String key) {
    _computer = key;
    _page = pageChoices.values.firstOrNull;
    _pickVariant();
    notifyListeners();
  }

  void selectPage(String key) {
    _page = key;
    _pickVariant();
    notifyListeners();
  }

  void selectVariant(String key) {
    _variant = key;
    notifyListeners();
  }

  /// The templates listed again after a save in the Overlay Designer or
  /// a user overlay removed. The picker stays on its choice as far as it
  /// is still there ([restore]; Python's `reloadTemplates` went to the
  /// first brand: roadmap v0.3.0 M1).
  void reload() {
    final kept = choice;
    final list = relist;
    if (list != null) {
      templates = list();
    }
    restore(kept);
  }

  /// The first brand and its first choices.
  void reset() {
    error = '';
    final first = brandChoices.values.firstOrNull;
    if (first != null) {
      selectBrand(first);
    } else {
      notifyListeners();
    }
  }

  /// The choice as it can be kept and given back to [restore].
  Map<String, String> get choice => {
    'brand': ?_brand,
    'computer': ?_computer,
    'page': ?_page,
    'variant': ?_variant,
  };

  /// The choice [kept] by [choice] picked again, as far as it is still
  /// there: a brand, computer, page or tank setup that is gone gives way
  /// to the first of what there is. Nothing kept is [reset].
  void restore(Object? kept) {
    reset();
    kept = keptAfterMoves(kept);
    if (kept is! Map) {
      return;
    }
    final brand = kept['brand'];
    if (!brandChoices.containsValue(brand)) {
      return;
    }
    selectBrand(brand as String);
    final computer = kept['computer'];
    if (!computerChoices.containsValue(computer)) {
      return;
    }
    selectComputer(computer as String);
    final page = kept['page'];
    if (!pageChoices.containsValue(page)) {
      return;
    }
    selectPage(page as String);
    final variant = kept['variant'];
    if (variantChoices.containsValue(variant)) {
      selectVariant(variant as String);
    }
  }

  /// The page [kept] by [choice] made a layout file again in a fresh
  /// working folder ([materialize]), for an overlay kept over a restart
  /// whose working copy is gone. `null` when its brand, computer or page
  /// is no longer among the templates; a tank setup that is gone gives
  /// way to the page's first. This picker's own choice is left as it is.
  Future<PickedLayout?> materializeKept(Object? kept, String tempPrefix) {
    if (kept is! Map) {
      return Future.value();
    }
    final again = TemplatePicker(
      templates,
      tempDir: tempDir,
      templateBytes: templateBytes,
    )..restore(kept);
    final found = again.choice;
    for (final key in const ['brand', 'computer', 'page']) {
      if (found[key] == null || found[key] != kept[key]) {
        return Future.value();
      }
    }
    return again.materialize(tempPrefix);
  }

  /// The choice a working copy named [layoutName] by [materialize]
  /// (`brand[_computer]_page[_variant].json`) was made from, as far as
  /// the templates still tell: `null` when none or more than one of
  /// their pages gives that name.
  Map<String, String>? choiceOfLayoutName(String layoutName) {
    final wanted = p.basenameWithoutExtension(layoutName);
    final found = <Map<String, String>>[];
    for (final MapEntry(key: brand, value: computers)
        in templates.brands.entries) {
      for (final MapEntry(key: computer, value: manifest)
          in computers.entries) {
        final pages = manifest['pages'];
        if (pages is! List) {
          continue;
        }
        for (final page in pages.whereType<Map<String, dynamic>>()) {
          final id = page['id'];
          if (id is! String) {
            continue;
          }
          final variants = page['variants'];
          final setups = variants is List && variants.isNotEmpty
              ? variants.whereType<String>().toList()
              : const <String?>[null];
          for (final variant in setups) {
            final name = [
              brand,
              if (computers.length > 1) computer,
              id,
              ?variant,
            ].join('_');
            if (name == wanted) {
              found.add({
                'brand': brand,
                'computer': computer,
                'page': id,
                'variant': ?variant,
              });
            }
          }
        }
      }
    }
    return found.length == 1 ? found.single : null;
  }

  /// The picked page's layout, its variant markers taken out, written to a
  /// fresh working folder ([tempPrefix]) as `brand[_computer]_page[_variant]
  /// .json` with its skin beside it. `null` with [error] set when there is
  /// no layout for the choice.
  Future<PickedLayout?> materialize(String tempPrefix) async {
    final brand = _brand;
    final computer = _computer;
    final page = _page;
    final manifest = computer == null ? null : _computers[computer];
    final entry = _pages.where((p) => p['id'] == page).firstOrNull;
    final state = brand == null || computer == null || page == null
        ? null
        : templates.resolveState(brand, computer, page, variant: _variant);
    Map<String, dynamic>? layout;
    if (manifest != null && entry != null && state != null) {
      try {
        layout = stripVariantMarkers(
          loadLayoutFile(
            state,
            (path) => templates.readText(path) ?? (throw FormatException(path)),
          ),
        );
      } on Object {
        layout = null;
      }
    }
    if (layout == null) {
      error = 'Could not resolve a layout for that choice.';
      notifyListeners();
      return null;
    }
    final names = [
      brand!,
      if (_computers.length > 1) computer!,
      page!,
      ?_variant,
    ];
    final dir = tempDir(tempPrefix);
    final hudSkin =
        (layout['hud_skin'] ??= <String, dynamic>{}) as Map<String, dynamic>;
    final skinPath = hudSkin['path'];
    if (skinPath is String && skinPath.isNotEmpty) {
      final from = p.isAbsolute(skinPath)
          ? skinPath
          : state!.startsWith('$bundledTemplatesRoot/')
          ? p.posix.join(p.posix.dirname(state), skinPath)
          : p.join(p.dirname(state), skinPath);
      final bytes = await templateBytes?.call(from);
      if (bytes != null) {
        final name = p.basename(skinPath);
        File(p.join(dir.path, name)).writeAsBytesSync(bytes);
        hudSkin['path'] = name;
      }
    }
    final layoutPath = p.join(dir.path, '${names.join('_')}.json');
    File(layoutPath)
        .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(layout));
    return (
      layoutPath: layoutPath,
      layout: layout,
      manifest: manifest!,
      page: entry!,
      brand: brand,
      computer: computer!,
    );
  }
}
