/// The dive log of Halcyon's Symbios Handset, `LOG00012.CSV` (spec
/// §10.248): `//NAME;value` lines about the dive, a line of column names
/// with their units, one line of values per sample, and `//` lines again
/// for the dive's end. The samples carry no time: the log says how many
/// seconds are between them. Metres, °C, bar and minutes.
///
/// Known from one log (firmware 2.36.12, log version 1.03), a dive on the
/// loop; what it does not show is said where it is read.
library;

import 'package:uwmedia_app/core/deco/deco_pass.dart';
import 'package:uwmedia_app/core/model/dive.dart';
import 'package:uwmedia_app/core/util/py_parse.dart';
import 'package:uwmedia_app/core/util/py_round.dart';

/// Whether [firstLine] starts a Symbios log.
bool isSymbiosLog(String firstLine) =>
    firstLine.startsWith('//MANUFACTURER;Halcyon');

/// The file's lines: the header by name (the first of a repeated name, so
/// the start's and not the end's), and the samples by column name without
/// the unit.
typedef SymbiosTables = ({
  Map<String, String> header,
  List<Map<String, String>> rows,
});

final _unit = RegExp(r'\s*\[[^\]]*\]');

SymbiosTables readSymbiosTables(String text) {
  final header = <String, String>{};
  final rows = <Map<String, String>>[];
  List<String>? columns;
  for (final raw in text.split('\n')) {
    final line = raw.pyStrip();
    if (line.isEmpty) {
      continue;
    }
    if (line.startsWith('//')) {
      final cells = line.substring(2).split(';');
      if (columns == null && cells.first.startsWith('DEPTH')) {
        columns = [for (final c in cells) c.replaceAll(_unit, '').pyStrip()];
      } else if (cells.length > 1) {
        header.putIfAbsent(
          cells.first.pyStrip(),
          () => cells.skip(1).join(';').pyStrip(),
        );
      }
      continue;
    }
    if (columns == null) {
      continue;
    }
    final cells = line.split(';');
    rows.add({
      for (var i = 0; i < columns.length && i < cells.length; i++)
        columns[i]: cells[i].pyStrip(),
    });
  }
  return (header: header, rows: rows);
}

/// A header value that has its unit after it (`5;s`).
double? symbiosNumber(String? value) => pyFloat(value?.split(';').first);

/// The dive of a Symbios log, or none when it has no start, no interval or
/// no samples.
List<Dive> parseSymbios(String text, String path) {
  final (:header, :rows) = readSymbiosTables(text);
  final startTime = pyStrptime(
    '${header['DIVE START DATE']} ${header['DIVE START TIME']}',
    '%Y-%m-%d %H:%M:%S',
  );
  final interval = symbiosNumber(header['LOG INTERVAL']);
  if (startTime == null || interval == null || interval <= 0 || rows.isEmpty) {
    return [];
  }
  final surface = symbiosNumber(header['SURFACE PRESSURE']) ?? 1.0;

  final waypoints = <Waypoint>[];
  final logged = <({double? ceiling, double? surfGf})>[];
  final gases = <(double, double)>{};
  (double, double)? diluent;
  final ccrDive = rows.any((row) => row['MODE'] == '1');
  var currentMaxDepth = 0.0;
  for (final (i, row) in rows.indexed) {
    double? number(String column) => pyFloat(row[column]);
    double? above0(String column) {
      final value = number(column);
      return value != null && value > 0 ? value : null;
    }

    int? seconds(String column) {
      final minutes = number(column);
      return minutes == null ? null : (minutes * 60).toInt();
    }

    final at = pyRound(i * interval);
    final depth = number('DEPTH');
    if (depth != null) {
      currentMaxDepth = pyMax(currentMaxDepth, depth);
    }

    final o2 = above0('FO2') ?? 21.0;
    final he = above0('FHe') ?? 0.0;
    gases.add((o2, he));
    // Seen: 1, on the loop. Any other mode is read as open circuit.
    final onLoop = row['MODE'] == '1';
    if (onLoop) {
      diluent = (o2, he);
    }

    // The cells, and their average as the PO2 breathed. Off the loop they
    // read what nobody breathes: the gas at the depth then.
    final cells = [for (var n = 1; n <= 3; n++) above0('PO2 $n')];
    final read = cells.nonNulls.toList();
    final po2 = !onLoop
        ? (depth == null
              ? null
              : pyRoundTo((surface + depth / 10.0) * o2 / 100.0, 2))
        : read.isEmpty
        ? null
        : pyRoundTo(read.reduce((a, b) => a + b) / read.length, 2);

    // The ceiling is an absolute pressure, 0 without one.
    final ceilingBar = number('CEILING');
    logged.add((
      ceiling: ceilingBar == null
          ? null
          : pyRoundTo(pyMax(0.0, (ceilingBar - surface) * 10.0), 2),
      surfGf: number('GF SURFACE'),
    ));

    TankData tank(double bar, double o2, double he) =>
        TankData(pressureBar: bar, o2Percent: o2, hePercent: he);
    final dilBar = above0('DILUENT TANK PRESSURE');
    final o2Bar = above0('(O2 TANK PRESSURE)');
    final battery = above0('BATTERY');
    // Seen: 1 to 360, north 360.
    final heading = number('HEADING');
    waypoints.add(
      Waypoint(
        timestamp: startTime.add(Duration(seconds: at)),
        timeSinceStart: at,
        diveTime: at,
        depth: depth,
        maxDepth: currentMaxDepth,
        temp: number('TEMPERATURE'),
        // 199 is "more than the computer counts", kept as it shows it.
        ndl: seconds('NDL'),
        tts: seconds('TTS'),
        decoStopDepth: number('STOP'),
        gf: number('GF NOW'),
        po2: po2,
        po2_1: cells[0],
        po2_2: cells[1],
        po2_3: cells[2],
        heading: heading == null ? null : pyRound(heading),
        divemode: onLoop ? 'closedcircuit' : 'opencircuit',
        gasO2Percent: ccrDive ? o2 : null,
        gasHePercent: ccrDive ? he : null,
        diluentO2Percent: diluent?.$1,
        diluentHePercent: diluent?.$2,
        pressureSac: above0('SCR'),
        airRemaining: above0('RGT') == null ? null : seconds('RGT'),
        battery: battery == null ? null : battery / 1000.0,
        tanks: {
          'T1': ?(dilBar == null ? null : tank(dilBar, o2, he)),
          'T2': ?(o2Bar == null ? null : tank(o2Bar, 100, 0)),
        },
      ),
    );
  }

  final fileGf = parseGf(
    symbiosNumber(header['GF LOW']),
    symbiosNumber(header['GF HIGH']),
  );
  // For what the log lacks, the CNS above all: it has that at the dive's
  // start and end only.
  applyDecoAndGas(
    waypoints,
    [
      for (final (o2, he) in gases)
        decoGas('${pyFormatG(o2)}/${pyFormatG(he)}', o2, he),
    ],
    fileGf: fileGf,
    loopPo2FromLog: true,
  );
  for (final (i, wp) in waypoints.indexed) {
    wp
      ..ceiling = logged[i].ceiling ?? wp.ceiling
      ..surfGf = logged[i].surfGf ?? wp.surfGf;
  }

  final endTime = waypoints.last.timestamp;
  return [
    Dive(
      startTime: startTime,
      endTime: endTime,
      waypoints: waypoints,
      device: header['DEVICE'],
      manufactor: header['MANUFACTURER'],
      durationSeconds: endTime.difference(startTime).inSeconds,
      gfLow: fileGf == null ? null : pyRound(fileGf.$1 * 100),
      gfHigh: fileGf == null ? null : pyRound(fileGf.$2 * 100),
      logFilename: pyFileName(path),
      logPath: path,
    ),
  ];
}
