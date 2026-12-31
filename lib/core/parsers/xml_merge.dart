/// Merge two dives of one computer that it split in two, in UDDF or in
/// Subsurface XML (spec §10.266; roadmap v0.4.0 Q3), as `fit_merge.dart`
/// does for Garmin FIT: one log that starts with the first dive and ends
/// with the second, in the logs' own format. Pure Dart.
///
/// The first log is the base: what it holds is kept as it was written,
/// and the second dive's samples (and a Subsurface log's events) are added
/// after its own, their times moved on to follow it. A log with several
/// dives gives the merged one alone. The gases and tanks of the second
/// that the first does not have are added; a tank both have keeps the
/// first's start pressure and takes the second's end pressure.
///
/// With [closeGap] false the real times are kept: the second dive's
/// samples are at their own time after the first's start, and the first's
/// last sample is repeated just before the second's first, so the surface
/// interval stays at it (as the FIT merge fills it), and photos of both
/// dives still match. With [closeGap] the second follows the first's last
/// sample at the first's own sample interval.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uwmedia_app/core/parsers/subsurface_text.dart';
import 'package:uwmedia_app/core/parsers/xml_query.dart';
import 'package:uwmedia_app/core/util/py_parse.dart';
import 'package:xml/xml.dart';

/// The two dives to merge: each log's bytes and the dive's start as its
/// parser read it (naive, before a start set by hand).
typedef XmlMergeDive = ({Uint8List bytes, DateTime start});

/// The merged log as text (written as UTF-8).
String mergeXmlDives(
  String format,
  XmlMergeDive first,
  XmlMergeDive second, {
  required bool closeGap,
}) => switch (format) {
  'uddf' => _mergeUddf(first, second, closeGap: closeGap),
  'subsurface_xml' => _mergeSubsurface(first, second, closeGap: closeGap),
  _ => throw FormatException('No merge for $format logs'),
};

/// The formats this merge handles.
const xmlMergeFormats = {'uddf', 'subsurface_xml'};

XmlDocument _document(Uint8List bytes) {
  final document = XmlDocument.parse(decodeXmlBytes(bytes));
  // Written again as UTF-8, whatever the file was.
  final declaration = document.children.whereType<XmlDeclaration>().firstOrNull;
  if (declaration != null && declaration.encoding != null) {
    declaration.encoding = 'UTF-8';
  }
  return document;
}

// The dive of [document] among [dives] that starts at [start].
XmlElement _diveAt(
  Iterable<XmlElement> dives,
  DateTime start,
  DateTime? Function(XmlElement) startOf,
) {
  for (final dive in dives) {
    if (startOf(dive) == start) {
      return dive;
    }
  }
  throw const FormatException('The dive is no longer in its log');
}

// Takes every dive but [keep] out of [document], and what holds them and
// is left empty ([holders]: a UDDF repetition group, a Subsurface trip).
void _onlyDive(
  Iterable<XmlElement> dives,
  XmlElement keep,
  Set<String> holders,
) {
  for (final dive in dives.toList()) {
    if (identical(dive, keep)) {
      continue;
    }
    final parent = dive.parentElement;
    dive.remove();
    if (parent != null &&
        holders.contains(parent.name.local) &&
        parent.childElements.isEmpty) {
      parent.remove();
    }
  }
}

// How far the second dive's times move: its real start after the first's,
// or just after the first's last sample.
int _offset(
  XmlMergeDive first,
  XmlMergeDive second,
  List<num> firstTimes, {
  required bool closeGap,
}) {
  if (!closeGap) {
    final apart = second.start.difference(first.start).inSeconds;
    if (firstTimes.isNotEmpty && apart <= firstTimes.fold<num>(0, math.max)) {
      throw const FormatException(
        'The second dive starts before the first one ends',
      );
    }
    return apart;
  }
  if (firstTimes.isEmpty) {
    return 0;
  }
  // By time: a log may list a stray sample after its last (Subsurface's
  // export of a Garmin dive ends with one at 0:01).
  final sorted = [...firstTimes]..sort();
  final step = sorted.length > 1
      ? math.max(1, sorted.last - sorted[sorted.length - 2])
      : 1;
  return (sorted.last + step).ceil();
}

// The sample at the latest time, wherever it is listed.
XmlElement _latest(List<XmlElement> samples, List<num> times) {
  var at = 0;
  for (var i = 1; i < samples.length && i < times.length; i++) {
    if (times[i] >= times[at]) {
      at = i;
    }
  }
  return samples[at];
}

String _number(num value) =>
    value == value.roundToDouble() ? '${value.round()}' : '$value';

// --- UDDF ---------------------------------------------------------------

DateTime? _uddfStart(XmlElement dive) {
  final text = stringValue(descendantsNamed(dive, 'datetime').firstOrNull);
  return text.isEmpty
      ? null
      : pyFromIsoformatNaive(text.replaceAll('Z', '+00:00'));
}

num? _divetime(XmlElement waypoint) =>
    pyFloat(stringValue(childrenNamed(waypoint, 'divetime').firstOrNull));

String _mergeUddf(
  XmlMergeDive first,
  XmlMergeDive second, {
  required bool closeGap,
}) {
  final document = _document(first.bytes);
  final other = _document(second.bytes);
  final dives = descendantsNamed(document, 'dive').toList();
  final dive = _diveAt(dives, first.start, _uddfStart);
  final next = _diveAt(
    descendantsNamed(other, 'dive'),
    second.start,
    _uddfStart,
  );
  _onlyDive(dives, dive, {'repetitiongroup'});

  final samples = childrenNamed(dive, 'samples').firstOrNull;
  final nextSamples = childrenNamed(next, 'samples').firstOrNull;
  if (samples == null || nextSamples == null) {
    throw const FormatException('A dive without samples cannot be merged');
  }
  final waypoints = [
    for (final w in childrenNamed(samples, 'waypoint'))
      if (_divetime(w) != null) w,
  ];
  final times = [for (final w in waypoints) _divetime(w)!];
  final offset = _offset(first, second, times, closeGap: closeGap);

  // The surface interval at the first dive's last sample.
  if (!closeGap && waypoints.isNotEmpty) {
    final hold = _latest(waypoints, times).copy();
    childrenNamed(hold, 'divetime').firstOrNull?.innerText = _number(
      offset - 1,
    );
    _dropSwitches(hold);
    samples.children.add(hold);
  }
  for (final waypoint in childrenNamed(nextSamples, 'waypoint')) {
    final moved = waypoint.copy();
    final time = childrenNamed(moved, 'divetime').firstOrNull;
    final value = _divetime(waypoint);
    if (time != null && value != null) {
      time.innerText = _number(value + offset);
    }
    samples.children.add(moved);
  }

  _addUddfGases(document, other);
  _joinTanks(
    childrenNamed(dive, 'tankdata').toList(),
    childrenNamed(next, 'tankdata').toList(),
    dive,
  );
  _afterDive(dive, next, times.fold<num>(0, math.max), offset);
  return document.toXmlString();
}

// A repeated sample switches to nothing: the first dive's gas goes on.
void _dropSwitches(XmlElement waypoint) {
  for (final name in const ['switchmix', 'alarm']) {
    for (final element in childrenNamed(waypoint, name).toList()) {
      element.remove();
    }
  }
}

// The second log's gases that the first does not define, by their id.
void _addUddfGases(XmlDocument document, XmlDocument other) {
  final mine = descendantsNamed(document, 'gasdefinitions').firstOrNull;
  final theirs = descendantsNamed(other, 'gasdefinitions').firstOrNull;
  if (theirs == null) {
    return;
  }
  if (mine == null) {
    final root = document.rootElement;
    final profile = childrenNamed(root, 'profiledata').firstOrNull;
    final copy = theirs.copy();
    if (profile != null) {
      root.children.insert(root.children.indexOf(profile), copy);
    } else {
      root.children.add(copy);
    }
    return;
  }
  final known = {
    for (final mix in childrenNamed(mine, 'mix')) mix.getAttribute('id'),
  };
  for (final mix in childrenNamed(theirs, 'mix')) {
    if (!known.contains(mix.getAttribute('id'))) {
      mine.children.add(mix.copy());
    }
  }
}

// A tank both dives have, by its place: the second's end pressure; a tank
// only the second has is added.
void _joinTanks(
  List<XmlElement> mine,
  List<XmlElement> theirs,
  XmlElement dive,
) {
  for (var i = 0; i < theirs.length; i++) {
    if (i >= mine.length) {
      final copy = theirs[i].copy();
      final after = mine.isNotEmpty
          ? mine.last
          : childrenNamed(dive, 'informationbeforedive').firstOrNull;
      if (after != null) {
        final at = dive.children.indexOf(after) + 1;
        dive.children.insert(at, copy);
        mine.add(copy);
      } else {
        dive.children.add(copy);
      }
      continue;
    }
    final end = childrenNamed(theirs[i], 'tankpressureend').firstOrNull;
    final mineEnd = childrenNamed(mine[i], 'tankpressureend').firstOrNull;
    if (end != null && mineEnd != null) {
      mineEnd.innerText = end.innerText;
    } else if (end != null) {
      mine[i].children.add(end.copy());
    }
  }
}

// The summary after the dive: the deepest, the coldest, the length.
void _afterDive(XmlElement dive, XmlElement next, num lastTime, int offset) {
  final after = childrenNamed(dive, 'informationafterdive').firstOrNull;
  final nextAfter = childrenNamed(next, 'informationafterdive').firstOrNull;
  if (after == null) {
    return;
  }
  num? valueOf(XmlElement? parent, String name) => parent == null
      ? null
      : pyFloat(stringValue(childrenNamed(parent, name).firstOrNull));
  void set(String name, num? value) {
    final element = childrenNamed(after, name).firstOrNull;
    if (element != null && value != null) {
      element.innerText = _number(value);
    }
  }

  final deepest = [
    ?valueOf(after, 'greatestdepth'),
    ?valueOf(nextAfter, 'greatestdepth'),
  ];
  if (deepest.isNotEmpty) {
    set('greatestdepth', deepest.reduce(math.max));
  }
  final coldest = [
    ?valueOf(after, 'lowesttemperature'),
    ?valueOf(nextAfter, 'lowesttemperature'),
  ];
  if (coldest.isNotEmpty) {
    set('lowesttemperature', coldest.reduce(math.min));
  }
  final nextLast = descendantsNamed(
    next,
    'waypoint',
  ).map(_divetime).whereType<num>().fold<num>(0, math.max);
  set('diveduration', math.max(lastTime, nextLast + offset));
}

// --- Subsurface XML -----------------------------------------------------

DateTime? _subsurfaceStart(XmlElement dive) {
  final date = dive.getAttribute('date');
  final time = dive.getAttribute('time');
  return date == null || time == null
      ? null
      : pyStrptime('$date $time', '%Y-%m-%d %H:%M:%S');
}

// Subsurface's "m:ss min".
String _clock(num seconds) {
  final whole = seconds.round();
  return '${whole ~/ 60}:${(whole % 60).toString().padLeft(2, '0')} min';
}

String _mergeSubsurface(
  XmlMergeDive first,
  XmlMergeDive second, {
  required bool closeGap,
}) {
  final document = _document(first.bytes);
  final other = _document(second.bytes);
  final dives = descendantsNamed(document, 'dive').toList();
  final dive = _diveAt(dives, first.start, _subsurfaceStart);
  final next = _diveAt(
    descendantsNamed(other, 'dive'),
    second.start,
    _subsurfaceStart,
  );
  _onlyDive(dives, dive, {'trip'});

  final computer = childrenNamed(dive, 'divecomputer').firstOrNull;
  final nextComputer = childrenNamed(next, 'divecomputer').firstOrNull;
  if (computer == null || nextComputer == null) {
    throw const FormatException('A dive without samples cannot be merged');
  }
  final samples = childrenNamed(computer, 'sample').toList();
  final times = [
    for (final s in samples) parseTimeStr(s.getAttribute('time') ?? ''),
  ];
  final offset = _offset(first, second, times, closeGap: closeGap);
  final cylinders = _joinCylinders(dive, next);

  XmlElement moved(XmlElement element) {
    final copy = element.copy();
    final time = element.getAttribute('time');
    if (time != null) {
      copy.setAttribute('time', _clock(parseTimeStr(time) + offset));
    }
    // The second dive's tanks by their place in the merged dive.
    final cylinder = int.tryParse(copy.getAttribute('cylinder') ?? '');
    if (cylinder != null && cylinder < cylinders.length) {
      copy.setAttribute('cylinder', '${cylinders[cylinder]}');
    }
    final pressures = [
      for (final attribute in copy.attributes)
        if (RegExp(r'^pressure\d+$').hasMatch(attribute.name.local))
          (attribute.name.local, attribute.value),
    ];
    for (final (name, _) in pressures) {
      copy.removeAttribute(name);
    }
    for (final (name, value) in pressures) {
      final index = int.parse(name.substring('pressure'.length));
      final to = index < cylinders.length ? cylinders[index] : index;
      copy.setAttribute('pressure$to', value);
    }
    return copy;
  }

  // The second dive's events and samples after the first's, each after
  // the last element of its kind.
  void append(String name, Iterable<XmlElement> elements) {
    final mine = childrenNamed(computer, name).toList();
    var at = mine.isEmpty
        ? computer.children.length
        : computer.children.indexOf(mine.last) + 1;
    for (final element in elements) {
      computer.children.insert(at++, element);
    }
  }

  append('event', [
    for (final event in childrenNamed(nextComputer, 'event')) moved(event),
  ]);
  append('sample', [
    if (!closeGap && samples.isNotEmpty)
      (_latest(samples, times).copy()
        ..setAttribute('time', _clock(offset - 1))),
    for (final sample in childrenNamed(nextComputer, 'sample')) moved(sample),
  ]);

  // The length, the deepest and the mean depth, the coldest water.
  final all = childrenNamed(computer, 'sample').toList();
  final lastTime = all.fold(
    0,
    (latest, s) => math.max(latest, parseTimeStr(s.getAttribute('time') ?? '')),
  );
  dive.setAttribute('duration', _clock(lastTime));
  final depths = [
    for (final s in all)
      (
        parseTimeStr(s.getAttribute('time') ?? ''),
        _metres(s.getAttribute('depth')),
      ),
  ];
  final depth = childrenNamed(computer, 'depth').firstOrNull;
  final known = [
    for (final (t, d) in depths)
      if (d != null) (t, d),
  ];
  if (depth != null && known.isNotEmpty) {
    depth.setAttribute(
      'max',
      '${_number(known.map((s) => s.$2).reduce(math.max))} m',
    );
    var area = 0.0;
    for (var i = 1; i < known.length; i++) {
      area += (known[i].$1 - known[i - 1].$1) * known[i - 1].$2;
    }
    final span = known.last.$1 - known.first.$1;
    if (span > 0 && depth.getAttribute('mean') != null) {
      depth.setAttribute(
        'mean',
        '${(area / span * 1000).roundToDouble() / 1000} m',
      );
    }
  }
  final water = childrenNamed(computer, 'temperature').firstOrNull;
  final nextWater = childrenNamed(nextComputer, 'temperature').firstOrNull;
  final colds = [
    ?_celsius(water?.getAttribute('water')),
    ?_celsius(nextWater?.getAttribute('water')),
  ];
  if (water != null && colds.isNotEmpty) {
    water.setAttribute('water', '${_number(colds.reduce(math.min))} C');
  }
  return document.toXmlString();
}

double? _metres(String? text) =>
    text == null ? null : pyFloat(text.replaceAll('m', '').trim());

double? _celsius(String? text) =>
    text == null ? null : pyFloat(text.replaceAll('C', '').trim());

// The second dive's tanks in the merged dive: a tank of the same size and
// gas as one of the first's is that one, which takes its end pressure;
// another is added. The place in the merged dive of each of the second's.
List<int> _joinCylinders(XmlElement dive, XmlElement next) {
  final mine = childrenNamed(dive, 'cylinder').toList();
  String key(XmlElement c) => [
    for (final name in const ['size', 'workpressure', 'o2', 'he'])
      c.getAttribute(name) ?? '',
  ].join('|');
  final places = <int>[];
  final used = <int>{};
  for (final cylinder in childrenNamed(next, 'cylinder')) {
    var place = -1;
    for (var i = 0; i < mine.length; i++) {
      if (!used.contains(i) && key(mine[i]) == key(cylinder)) {
        place = i;
        break;
      }
    }
    if (place < 0) {
      final copy = cylinder.copy();
      final at = mine.isEmpty ? 0 : dive.children.indexOf(mine.last) + 1;
      dive.children.insert(at, copy);
      mine.add(copy);
      place = mine.length - 1;
    } else if (cylinder.getAttribute('end') case final end?) {
      mine[place].setAttribute('end', end);
    }
    used.add(place);
    places.add(place);
  }
  return places;
}
