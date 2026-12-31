/// The colour of each photo on the Color page (spec §10.261): what the
/// run takes for all, what one photo was given of its own on the Review
/// page, and the small pictures that page shows. Kept for the run of the
/// app only (owner, 2026-12-23: not between starts).
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:uwmedia_app/core/color/color_engine.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';

/// A photo's colour: the look (the page's name for "no correction" or a
/// profile's name, "Auto" among them), the style laid over it (`null`
/// for none) and how strongly.
typedef PhotoChoice = ({String look, String? style, double strength});

/// Whether two choices make the same picture.
/// Without a correction (the look [offLook]) a style has no part in the
/// picture.
bool sameChoice(PhotoChoice a, PhotoChoice b, {required String offLook}) =>
    a.look == b.look &&
    (a.look == offLook ||
        (a.style == b.style &&
            (a.style == null || (a.strength - b.strength).abs() < 0.005)));

/// The small pictures of photos, each as a choice makes it, made on
/// request, [workers] at a time (the newest request first). The pictures made, the
/// photos read and their corrections are kept, the least lately asked
/// for going first past [madeKept], [readKept] and [correctedKept], and
/// all of them until [clear].
class ReviewPictures extends ChangeNotifier {
  ReviewPictures({
    required this.read,
    required this.correct,
    required this.lookOff,
    this.correctPhoto,
    this.variantOf,
    this.workers = 1,
    this.mostMade = madeKept,
    this.mostRead = readKept,
    this.mostCorrected = correctedKept,
  }) : assert(workers > 0, 'one at least');

  /// How many pictures made, photos read and corrections are kept: a
  /// few for large pictures (the Review page's photo shown large).
  final int mostMade;
  final int mostRead;
  final int mostCorrected;

  /// How many pictures are made at the same time.
  final int workers;

  /// The photo at [path], small; `null` when it cannot be read.
  final Future<RgbImage?> Function(String path) read;

  /// [small] corrected as the look [look] makes it (never [lookOff]).
  final Future<RgbImage> Function(RgbImage small, String look) correct;

  /// The look with no correction.
  final String lookOff;

  /// In place of [correct] when given: the photo at [path] corrected, for
  /// a correction that is the photo's own (its adjustments by hand, spec
  /// §10.281). [variantOf] then names what makes it differ: pictures and
  /// corrections are kept by it, so another variant is made anew.
  final Future<RgbImage> Function(RgbImage small, String look, String path)?
  correctPhoto;
  final String Function(String path, String look)? variantOf;

  String _variant(String path, String look) =>
      look == lookOff ? '' : (variantOf?.call(path, look) ?? '');

  /// How many pictures made are kept.
  static const madeKept = 80;

  /// How many photos read are kept.
  static const readKept = 40;

  /// How many corrections of a photo (by photo and look) are kept.
  static const correctedKept = 24;

  // In the order last asked for, the latest last.
  final _read = <String, RgbImage?>{};
  final _corrected = <String, RgbImage>{};
  final _made = <String, ui.Image>{};
  // The photos that could not be read, and the pictures that could not
  // be made.
  final _failed = <String>{};
  final _failedPictures = <String>{};
  // What is asked for, with its key when it was asked.
  final _waiting = <(String, PhotoChoice, String)>[];
  final _asked = <String>{};
  // The reads and the corrections under way, shared by the pictures
  // that need them.
  final _reading = <String, Future<RgbImage?>>{};
  final _correcting = <String, Future<RgbImage>>{};
  int _running = 0;
  bool _disposed = false;
  int _generation = 0;

  String _key(String path, PhotoChoice c) =>
      '$path\u0000${c.look}\u0000${c.style}\u0000'
      '${c.style == null ? '' : c.strength.toStringAsFixed(2)}'
      '\u0000${_variant(path, c.look)}';

  /// The photo at [path] as [choice] makes it; `null` until it is made
  /// (it is then asked for, and the listeners told when it is there).
  ui.Image? picture(String path, PhotoChoice choice) {
    final key = _key(path, choice);
    final made = _made.remove(key);
    if (made != null) {
      // The latest asked for.
      _made[key] = made;
      return made;
    }
    if (_failed.contains(path) || _failedPictures.contains(key)) {
      return null;
    }
    if (_asked.add(key)) {
      _waiting.add((path, choice, key));
    } else {
      // Asked again: to the front.
      final at = _waiting.indexWhere((w) => w.$3 == key);
      if (at >= 0) {
        _waiting.add(_waiting.removeAt(at));
      }
    }
    unawaited(_work());
    return null;
  }

  /// The picture of the photo at [path] made last, whatever choice made
  /// it, while it is kept; `null` when none is. What is shown while the
  /// picture of a new choice is made (a slider moved; spec §10.282).
  ui.Image? latest(String path) => _made[_latest[path]];

  // By photo, the key of its picture made last.
  final _latest = <String, String>{};

  /// The pictures of [path] asked for and not begun are not made, but
  /// the one of [keep]: a slider that moves asks for one at each value,
  /// and only the last is wanted.
  void dropWaiting(String path, {PhotoChoice? keep}) {
    final kept = keep == null ? null : _key(path, keep);
    _waiting.removeWhere((w) {
      if (w.$1 != path || w.$3 == kept) {
        return false;
      }
      _asked.remove(w.$3);
      return true;
    });
    _checkIdle();
  }

  /// Whether the photo at [path] could not be read.
  bool failed(String path) => _failed.contains(path);

  /// Makes the picture of [path] as [choice] makes it the next one,
  /// and [path]'s other pictures after it, before any other asked for.
  void prefer(String path, PhotoChoice choice) {
    _preferPath = path;
    _preferKey = _key(path, choice);
  }

  String? _preferPath;
  String? _preferKey;

  // The next to make: the one preferred, another of its photo, else the
  // newest asked for.
  (String, PhotoChoice, String) _next() {
    var at = _waiting.indexWhere((w) => w.$3 == _preferKey);
    if (at < 0) {
      at = _waiting.lastIndexWhere((w) => w.$1 == _preferPath);
    }
    return at < 0 ? _waiting.removeLast() : _waiting.removeAt(at);
  }

  /// How many pictures asked for are not made yet.
  int get waiting => _asked.length;

  /// Done when no picture asked for is waiting to be made.
  Future<void> idle() {
    if (_asked.isEmpty || _disposed) {
      return Future.value();
    }
    return (_idle ??= Completer<void>()).future;
  }

  Completer<void>? _idle;

  void _checkIdle() {
    if (_asked.isEmpty || _disposed) {
      _idle?.complete();
      _idle = null;
    }
  }

  // Up to [workers] pictures made at once, each worker taking the
  // newest request when it is free.
  Future<void> _work() async {
    if (_running >= workers || _waiting.isEmpty || _disposed) {
      return;
    }
    _running++;
    final generation = _generation;
    try {
      while (_waiting.isNotEmpty && !_disposed && generation == _generation) {
        final (path, choice, key) = _next();
        if (key != _key(path, choice)) {
          // The photo's own correction changed since it was asked for:
          // nobody waits for this one.
          _asked.remove(key);
          _checkIdle();
          continue;
        }
        // Another worker may start meanwhile.
        unawaited(_work());
        ui.Image? image;
        var failed = false;
        try {
          image = await _make(path, choice, generation);
        } on Object {
          failed = true;
        }
        if (_disposed || generation != _generation) {
          // Cleared meanwhile: nothing of the old set is kept.
          image?.dispose();
          break;
        }
        if (key != _key(path, choice)) {
          // Changed while it was made: not the picture of any key.
          if (image != null) {
            _disposeLater([image]);
          }
        } else if (failed) {
          _failedPictures.add(key);
        } else if (image != null) {
          _made[key] = image;
          _latest[path] = key;
          _trimMade();
        }
        _asked.remove(key);
        notifyListeners();
        _checkIdle();
      }
    } finally {
      _running--;
    }
    // What was asked for after a clear, while the old work ended.
    if (!_disposed && _waiting.isNotEmpty) {
      unawaited(_work());
    }
  }

  // [path] as [choice] makes it; `null` when the photo cannot be read or
  // [generation] is over (nothing it made is kept then).
  Future<ui.Image?> _make(
    String path,
    PhotoChoice choice,
    int generation,
  ) async {
    RgbImage? small;
    if (_read.containsKey(path)) {
      small = _read.remove(path);
      _read[path] = small;
    } else {
      final reading = _reading.putIfAbsent(path, () => read(path));
      try {
        small = await reading;
      } finally {
        if (identical(_reading[path], reading)) {
          unawaited(_reading.remove(path));
        }
      }
      if (generation != _generation) {
        return null;
      }
      _read[path] = small;
      _trim(_read, mostRead);
    }
    if (small == null) {
      _failed.add(path);
      return null;
    }
    var base = small;
    if (choice.look != lookOff) {
      final key =
          '$path\u0000${choice.look}\u0000${_variant(path, choice.look)}';
      final kept = _corrected.remove(key);
      if (kept != null) {
        base = _corrected[key] = kept;
      } else {
        final correcting = _correcting.putIfAbsent(
          key,
          () =>
              correctPhoto?.call(small!, choice.look, path) ??
              correct(small!, choice.look),
        );
        try {
          base = await correcting;
        } finally {
          if (identical(_correcting[key], correcting)) {
            unawaited(_correcting.remove(key));
          }
        }
        if (generation != _generation) {
          return null;
        }
        _corrected[key] = base;
        _trim(_corrected, mostCorrected);
      }
    }
    var rgb = base.rgb;
    final style = colorStyleNamed(choice.style);
    if (style != null && choice.look != lookOff) {
      rgb = applyColorStyle(rgb, style, strength: choice.strength);
    }
    return imageOfRgb(RgbImage(base.width, base.height, rgb));
  }

  static void _trim<T>(Map<String, T> kept, int most) {
    while (kept.length > most) {
      kept.remove(kept.keys.first);
    }
  }

  // The pictures past [madeKept], the least lately asked for, let go of
  // after the frame that stops showing them (one is asked for again when
  // it is shown).
  void _trimMade() {
    final old = <ui.Image>[];
    while (_made.length > mostMade) {
      final first = _made.keys.first;
      old.add(_made.remove(first)!);
    }
    _disposeLater(old);
  }

  static void _disposeLater(List<ui.Image> images) {
    if (images.isEmpty) {
      return;
    }
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 500), () {
        for (final image in images) {
          image.dispose();
        }
      }),
    );
  }

  /// Everything made forgotten (another set of photos, profiles changed).
  void clear() {
    _generation++;
    _waiting.clear();
    _asked.clear();
    _reading.clear();
    _correcting.clear();
    _read.clear();
    _corrected.clear();
    _failed.clear();
    _failedPictures.clear();
    _latest.clear();
    final old = [..._made.values];
    _made.clear();
    notifyListeners();
    _checkIdle();
    // After the frame that stops showing them.
    _disposeLater(old);
  }

  @override
  void dispose() {
    _disposed = true;
    _checkIdle();
    for (final image in _made.values) {
      image.dispose();
    }
    _made.clear();
    super.dispose();
  }
}

/// [rgb] as a picture.
Future<ui.Image> imageOfRgb(RgbImage rgb) {
  final rgba = Uint8List(rgb.width * rgb.height * 4);
  for (var i = 0, o = 0; i < rgb.rgb.length; i += 3, o += 4) {
    rgba[o] = rgb.rgb[i];
    rgba[o + 1] = rgb.rgb[i + 1];
    rgba[o + 2] = rgb.rgb[i + 2];
    rgba[o + 3] = 255;
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    rgb.width,
    rgb.height,
    ui.PixelFormat.rgba8888,
    done.complete,
  );
  return done.future;
}
