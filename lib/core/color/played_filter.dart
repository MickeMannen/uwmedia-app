/// A playing video's correction held steady (owner on the Galaxy S25,
/// 2026-12-31: the background "changes a lot during the play in the
/// viewer but not after" the run; spec §10.290). The preview analyses a
/// frame about once a second while it plays. Each analysis used as it
/// came, the colours jumped from second to second where the run's do
/// not: the run takes the median of the analyses around each one and
/// goes a share of the way to it ([steadyFilters]), and fades from one
/// table to the next. This does the same with what a playing preview
/// has, the analyses so far. Plain Dart.
library;

import 'dart:typed_data';

import 'package:uwmedia_app/core/color/color_engine.dart';

class PlayedFilter {
  PlayedFilter({
    this.reach = steadyReach,
    this.share = steadyShare,
    this.fadeSeconds = 1.0,
  });

  /// How many analyses before the newest one the median is taken with.
  final int reach;

  /// How far the correction goes towards that median at each analysis.
  final double share;

  /// How long the way from one correction to the next takes.
  final double fadeSeconds;

  final _last = <Float32List>[];
  Float32List? _from;
  Float32List? _to;
  double _since = 0;

  /// An analysis of the frame shown at [seconds].
  void add(double seconds, Float32List filter) {
    _last.add(filter);
    if (_last.length > reach + 1) {
      _last.removeAt(0);
    }
    final now = at(seconds);
    if (now == null || now.length != filter.length) {
      // The first: as it is, the very list (it is not written to).
      _from = _to = filter;
      _since = seconds;
      return;
    }
    final next = Float32List(filter.length);
    for (var k = 0; k < next.length; k++) {
      final values = [
        for (final one in _last)
          if (one.length == filter.length) one[k],
      ]..sort();
      final mid = values.length ~/ 2;
      final median = values.length.isOdd
          ? values[mid]
          : (values[mid - 1] + values[mid]) / 2;
      next[k] = now[k] + (median - now[k]) * share;
    }
    _from = now;
    _to = next;
    _since = seconds;
  }

  /// The correction of the frame at [seconds]; `null` before the first
  /// analysis.
  Float32List? at(double seconds) {
    final from = _from;
    final to = _to;
    if (from == null || to == null) {
      return null;
    }
    final gone = fadeSeconds <= 0
        ? 1.0
        : ((seconds - _since) / fadeSeconds).clamp(0.0, 1.0);
    if (gone >= 1 || identical(from, to)) {
      return to;
    }
    final out = Float32List(to.length);
    for (var k = 0; k < out.length; k++) {
      out[k] = from[k] + (to[k] - from[k]) * gone;
    }
    return out;
  }
}
