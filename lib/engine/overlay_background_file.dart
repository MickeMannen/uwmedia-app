/// [withOverlayBackground] on a working copy on disk (spec §10.260).
library;

import 'dart:convert';
import 'dart:io';

import 'package:uwmedia_app/core/hud/overlay_background.dart';

/// Writes [background] into the working copy at [layoutPath]. Only a
/// working copy is changed, never a layout file of the user's: the
/// callers pass the copies they made from a template page. Says whether
/// the file was written.
bool setOverlayBackgroundFile(String layoutPath, double background) {
  final file = File(layoutPath);
  if (!file.existsSync()) {
    return false;
  }
  final Object? layout;
  try {
    layout = jsonDecode(file.readAsStringSync());
  } on FormatException {
    return false;
  }
  if (layout is! Map<String, dynamic>) {
    return false;
  }
  file.writeAsStringSync(
    const JsonEncoder.withIndent('  ')
        .convert(withOverlayBackground(layout, background)),
  );
  return true;
}
