/// A dive downloaded from a dive computer (roadmap v0.2.0 B1, spec
/// §10.130) written as a UDDF log: the form the app keeps its logs in and
/// already reads, so a downloaded dive is listed, matched and drawn as an
/// imported one, and can be taken to other programs. Pure Dart.
///
/// The dive comes as the app's native layer writes it from
/// libdivecomputer's own reading (`dive_json` in `native/uwdc/uwdc.c`):
/// metres, °C, bar, seconds, the times in milliseconds from the start.
library;

/// What the download knows of the computer.
typedef DownloadedFrom = ({
  String vendor,
  String product,

  /// The computer's own number and its firmware's, as it says them;
  /// `null` before it has.
  int? serial,
  int? firmware,
});

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

// A number as short as it can be said: 12, 12.5, 0.125.
String _number(num value) {
  if (value == value.roundToDouble()) {
    return value.round().toString();
  }
  final text = value.toStringAsFixed(3);
  return text.replaceFirst(RegExp(r'0+$'), '');
}

double? _double(Object? value) => value is num ? value.toDouble() : null;

int? _int(Object? value) => value is num ? value.round() : null;

/// What a mix is called: "Air", "EAN32", "Oxygen", "Tx18/45".
String gasMixName(double o2Percent, double hePercent) {
  final o2 = o2Percent.round();
  final he = hePercent.round();
  if (he > 0) {
    return 'Tx$o2/$he';
  }
  if (o2 == 21) {
    return 'Air';
  }
  return o2 >= 100 ? 'Oxygen' : 'EAN$o2';
}

/// The name of the log file a downloaded dive is kept under:
/// "Shearwater_Perdix_2_1A2B3C4D_2026-11-09_101500.uddf" (the computer's
/// own number in hexadecimal, as it shows it; left out when unknown). The
/// same dive gets the same name, so it is never kept twice.
String downloadedDiveFileName(DownloadedFrom from, Map<String, dynamic> dive) {
  String word(String text) =>
      text.trim().replaceAll(RegExp('[^A-Za-z0-9]+'), '_');
  final when = (dive['datetime'] as String? ?? 'unknown')
      .replaceAll(':', '')
      .replaceFirst('T', '_');
  final serial = from.serial;
  final name = [
    word(from.vendor),
    word(from.product),
    if (serial != null) serial.toRadixString(16).toUpperCase().padLeft(8, '0'),
    when,
  ].where((part) => part.isNotEmpty).join('_');
  return '$name.uddf';
}

/// [dive] as a UDDF file's text. Throws a [FormatException] for a dive
/// without a start or without samples.
String downloadedDiveUddf(DownloadedFrom from, Map<String, dynamic> dive) {
  final start = dive['datetime'];
  final samples = dive['samples'];
  if (start is! String || start.isEmpty) {
    throw const FormatException('the dive has no start time');
  }
  if (samples is! List || samples.isEmpty) {
    throw const FormatException('the dive has no samples');
  }
  final mixes = [
    for (final mix in dive['gasmixes'] as List? ?? const <Object?>[])
      mix is Map
          ? (o2: (_double(mix['o2']) ?? 0.21), he: (_double(mix['he']) ?? 0.0))
          : null,
  ];
  final tanks = [
    for (final tank in dive['tanks'] as List? ?? const <Object?>[])
      tank is Map ? tank : null,
  ];
  // The mode on the loop: libdivecomputer's 3 is a closed circuit, 4 a
  // semi-closed one, anything else breathes from the tank.
  final mode = switch (_int(dive['divemode'])) {
    3 => 'closedcircuit',
    4 => 'semiclosedcircuit',
    _ => 'opencircuit',
  };

  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<uddf version="3.2.0">')
    ..writeln('<generator><name>UWMedia</name>')
    // The app's reader takes a dive's maker from here.
    ..writeln(
      '<manufacturer><name>${_escape(from.vendor)}</name></manufacturer>',
    )
    ..writeln('<type>logbook</type></generator>')
    ..write('<diver><owner><equipment><divecomputer id="dc">')
    ..write('<name>${_escape(from.product)}</name>');
  if (from.serial != null) {
    out.write(
      '<serialnumber>'
      '${from.serial!.toRadixString(16).toUpperCase().padLeft(8, '0')}'
      '</serialnumber>',
    );
  }
  if (from.firmware != null) {
    out.write('<softwareversion>${from.firmware}</softwareversion>');
  }
  out.writeln('</divecomputer></equipment></owner></diver>');

  out.writeln('<gasdefinitions>');
  for (final (i, mix) in mixes.indexed) {
    if (mix == null) {
      continue;
    }
    out.writeln(
      '<mix id="mix$i"><name>'
      '${gasMixName(mix.o2 * 100, mix.he * 100)}</name>'
      '<o2>${_number(mix.o2)}</o2><he>${_number(mix.he)}</he></mix>',
    );
  }
  out.writeln('</gasdefinitions>');

  // The computer's own gradient factors, which the app's deco pass then
  // works with.
  final gfLow = _int(dive['gf_low']);
  final gfHigh = _int(dive['gf_high']);
  if (gfLow != null && gfHigh != null && gfLow > 0 && gfHigh >= gfLow) {
    out.writeln(
      '<decomodel><buehlmann id="zhl16c">'
      '<gradientfactorhigh>$gfHigh</gradientfactorhigh>'
      '<gradientfactorlow>$gfLow</gradientfactorlow>'
      '</buehlmann></decomodel>',
    );
  }

  out
    ..writeln('<profiledata><repetitiongroup id="rg"><dive id="dive">')
    ..write('<informationbeforedive><datetime>$start</datetime>');
  final surface = _double(dive['atmospheric']);
  if (surface != null && surface > 0) {
    out.write(
      '<surfacepressure>${_number(surface * 100000)}</surfacepressure>',
    );
  }
  out.writeln('</informationbeforedive>');

  for (final (i, tank) in tanks.indexed) {
    if (tank == null) {
      continue;
    }
    out.write('<tankdata id="T${i + 1}">');
    final mix = _int(tank['gasmix']);
    if (mix != null && mix >= 0 && mix < mixes.length && mixes[mix] != null) {
      out.write('<link ref="mix$mix"/>');
    }
    final volume = _double(tank['volume']);
    if (volume != null && volume > 0) {
      // UDDF volumes are in cubic metres.
      out.write('<tankvolume>${_number(volume / 1000.0)}</tankvolume>');
    }
    final begin = _double(tank['begin']);
    final end = _double(tank['end']);
    if (begin != null && begin > 0) {
      out.write(
        '<tankpressurebegin>${_number(begin * 100000)}</tankpressurebegin>',
      );
    }
    if (end != null && end > 0) {
      out.write('<tankpressureend>${_number(end * 100000)}</tankpressureend>');
    }
    out.writeln('</tankdata>');
  }

  out.writeln('<samples>');
  var first = true;
  int? lastSecond;
  for (final sample in samples) {
    if (sample is! Map) {
      continue;
    }
    final millis = _int(sample['t']);
    if (millis == null) {
      continue;
    }
    // Whole seconds, as the logs have them; of two samples in one second
    // the first stands.
    final second = (millis / 1000).round();
    if (second == lastSecond) {
      continue;
    }
    lastSecond = second;
    out.write('<waypoint>');
    final depth = _double(sample['d']);
    if (depth != null) {
      out.write('<depth>${_number(depth)}</depth>');
    }
    out.write('<divetime>$second</divetime>');
    final celsius = _double(sample['c']);
    if (celsius != null) {
      out.write('<temperature>${_number(celsius + 273.15)}</temperature>');
    }
    for (final entry in sample.entries) {
      final key = entry.key as String;
      final value = _double(entry.value);
      if (value == null) {
        continue;
      }
      if (key.startsWith('p') && int.tryParse(key.substring(1)) != null) {
        // A tank's pressure, by the tank's place.
        out.write(
          '<tankpressure ref="T${int.parse(key.substring(1)) + 1}">'
          '${_number(value * 100000)}</tankpressure>',
        );
      } else if (key == 'o') {
        out.write('<calculatedpo2>${_number(value)}</calculatedpo2>');
      } else if (key.startsWith('o') &&
          int.tryParse(key.substring(1)) != null) {
        // An oxygen cell's reading.
        out.write(
          '<measuredpo2 ref="o2sensor${key.substring(1)}">'
          '${_number(value)}</measuredpo2>',
        );
      }
    }
    final mix = _int(sample['g']);
    if (mix != null && mix >= 0 && mix < mixes.length && mixes[mix] != null) {
      out.write('<switchmix ref="mix$mix"/>');
    }
    final setpoint = _double(sample['sp']);
    if (setpoint != null) {
      out.write('<setpo2 setby="computer">${_number(setpoint)}</setpo2>');
    }
    final cns = _double(sample['cns']);
    if (cns != null) {
      // A share of the limit there, per cent here.
      out.write('<cns>${(cns * 100).round()}</cns>');
    }
    if (first) {
      out.write('<divemode type="$mode"/>');
      first = false;
    }
    // What the computer itself said of stops: no stop owed (the time
    // left), or the stop it asks for.
    final kind = _int(sample['dk']);
    if (kind != null) {
      final time = _int(sample['ds']) ?? 0;
      if (kind == 0) {
        out.write('<nodecotime>$time</nodecotime>');
      } else {
        out.write(
          '<decostop kind="${kind == 1 ? 'safety' : 'mandatory'}" '
          'decodepth="${_number(_double(sample['dd']) ?? 0)}" '
          'duration="$time"/>',
        );
      }
      final tts = _int(sample['tts']);
      if (tts != null && tts > 0) {
        // The app's own element, which its reader takes before working
        // the time to the surface out.
        out.write('<tts>$tts</tts>');
      }
    }
    out.writeln('</waypoint>');
  }
  out
    ..writeln('</samples>')
    ..writeln('</dive></repetitiongroup></profiledata>')
    ..writeln('</uddf>');
  return out.toString();
}
