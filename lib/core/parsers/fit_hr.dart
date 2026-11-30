/// A heart-rate strap's stored beats in a FIT file, merged into the
/// records (spec §10.18): a strap that stores and forwards (under water no
/// radio reaches the watch) hands its beats over after the dive, and the
/// watch writes them as `hr` messages (FIT message 132) beside records
/// that have no heart rate, or the wrist's.
///
/// This is the Python FIT SDK's merge (`garmin_fit_sdk/hr_mesg_utils.py`
/// 21.221.0, which `Decoder.read()` runs by default and the Python app so
/// relied on), step for step: the beats' times are worked out from the
/// strap's own clock, a gap is filled with the last beat for up to five
/// seconds, and each record gets the mean of the beats since the record
/// before it. Where the SDK stops with an error the merge stops here too,
/// with the records done so far.
///
/// The `hr` messages are read at the record level (`fit_records.dart`),
/// not through `package:fit_sdk`, whose expansion of the 12-bit event
/// times gives other values than the Python SDK's.
library;

import 'dart:typed_data';

import 'package:uwmedia_app/core/parsers/fit_records.dart';
import 'package:uwmedia_app/core/parsers/garmin.dart' show FitMesg, fitEpochS;

/// The FIT global message number of `hr`.
const int fitHrMesg = 132;

// The fields of `hr` in the FIT profile.
const int _fractionalTimestamp = 0;
const int _time256 = 1;
const int _filteredBpm = 6;
const int _eventTimestamp = 9;
const int _eventTimestamp12 = 10;

// Units per second of fractional_timestamp, time256 and event_timestamp.
const double _fractionScale = 32768;
const double _time256Scale = 256;
const double _eventScale = 1024;

// FIT base types by number (the low five bits of the definition's byte):
// the unsigned ones the profile gives the fields of `hr`, and their size.
const int _byteType = 0x0D;
const Map<int, int> _typeSizes = {0x00: 1, 0x02: 1, 0x04: 2, 0x06: 4, 0x0D: 1};

/// Where the Python SDK raises an error inside its merge.
class _Refused implements Exception {
  const _Refused();
}

/// The values of one field as the Python SDK holds them before scaling:
/// one value, or a list with `null` for an element that is not set;
/// `null` when nothing in the field is set.
Object? _rawField(
  ByteData view,
  int offset,
  FitFieldLayout field,
  Endian endian,
) {
  final type = field.base & 0x1F;
  final size = _typeSizes[type];
  if (size == null || field.size == 0 || field.size % size != 0) {
    return null;
  }
  final invalid = (1 << (8 * size)) - 1;
  int read(int i) => switch (size) {
    1 => view.getUint8(offset + i),
    2 => view.getUint16(offset + 2 * i, endian),
    _ => view.getUint32(offset + 4 * i, endian),
  };
  final count = field.size ~/ size;
  if (count == 1) {
    final value = read(0);
    return value == invalid ? null : value;
  }
  final values = [for (var i = 0; i < count; i++) read(i)];
  if (values.every((v) => v == invalid)) {
    return null;
  }
  // A byte array is kept as it is; of any other array the elements that
  // are not set are empty.
  return type == _byteType
      ? values
      : [for (final v in values) v == invalid ? null : v];
}

Object _scaled(Object raw, double scale) => raw is List<int?>
    ? [for (final v in raw) v == null ? null : v / scale]
    : (raw as int) / scale;

/// The `hr` messages of the FIT file in [bytes] (of every file, when
/// several are chained), in the shape the Python SDK decodes them to:
/// `timestamp` (FIT seconds), `fractional_timestamp` (seconds, also when
/// the file gives it as `time256`), `filtered_bpm` and `event_timestamp`
/// (seconds on the strap's clock, the 12-bit ones of `event_timestamp_12`
/// counted on from the last full one), each a value or a list.
///
/// Throws a [FormatException] where the Python SDK's decoder stops with an
/// error before it gets to merging: a file that is not FIT or is cut
/// short, a message with a compressed timestamp header, a wrong checksum.
List<FitMesg> readHrMessages(Uint8List bytes) {
  final view = ByteData.sublistView(bytes);
  final out = <FitMesg>[];
  // The SDK's accumulator for event_timestamp, in 1/1024 s: the value
  // counted up to, and the value last seen (of which the 12-bit ones are
  // the low bits).
  int? accumulated;
  var last = 0;

  walkFit(bytes, (definition, start, _, compressed) {
    if (compressed) {
      throw const FormatException(
        'FIT compressed timestamp messages are not merged',
      );
    }
    if (definition.mesgNum != fitHrMesg) {
      return;
    }
    final mesg = <String, Object?>{};
    Object? time256;
    Object? event12;
    var offset = start;
    for (final field in definition.fields) {
      final raw = _rawField(view, offset, field, definition.endian);
      offset += field.size;
      if (raw == null) {
        continue;
      }
      switch (field.num) {
        case fitTimestampField:
          if (raw is! int) {
            throw const FormatException('FIT hr message with several times');
          }
          mesg['timestamp'] = raw;
        case _fractionalTimestamp:
          mesg['fractional_timestamp'] = _scaled(raw, _fractionScale);
        case _time256:
          time256 = raw;
        case _filteredBpm:
          mesg['filtered_bpm'] = raw;
        case _eventTimestamp:
          mesg['event_timestamp'] = _scaled(raw, _eventScale);
          for (final value in raw is List<int?> ? raw : [raw as int]) {
            if (value == null) {
              throw const FormatException(
                'FIT hr message with an event time that is not set',
              );
            }
            accumulated = value;
            last = value;
          }
        case _eventTimestamp12:
          event12 = raw;
      }
    }

    // The components: time256 is the fraction of a second, and every 12
    // bits of event_timestamp_12 (lowest first) are the low bits of an
    // event time, counted on from the one before. At most ten a message.
    if (time256 != null) {
      final first = time256 is List<int?> ? time256.first : time256 as int;
      if (first == null) {
        throw const FormatException('FIT hr message with an unset time256');
      }
      mesg['fractional_timestamp'] = first / _time256Scale;
    }
    if (event12 is List<int?>) {
      final events = <double?>[];
      var bits = 0;
      var held = 0;
      for (final byte in event12) {
        if (byte == null) {
          throw const FormatException('FIT hr message with an unset byte');
        }
        if (events.length == 10) {
          break;
        }
        bits |= byte << held;
        held += 8;
        if (held >= 12) {
          final value = bits & 0xFFF;
          bits >>= 12;
          held -= 12;
          var total = accumulated ?? value;
          total += (value - (accumulated == null ? value : last)) & 0xFFF;
          accumulated = total;
          last = value;
          events.add(total == fitInvalidUint32 ? null : total / _eventScale);
        }
      }
      if (events.isNotEmpty) {
        mesg['event_timestamp'] = events.length == 1 ? events.first : events;
      }
    }
    out.add(mesg);
  });

  // Each chained file's checksum, over its header and records: the Python
  // SDK reads a file with a wrong one and reports it, which ends its
  // reading before the merge.
  var pos = 0;
  while (pos < bytes.length) {
    final end = pos + bytes[pos] + view.getUint32(pos + 4, Endian.little);
    if (view.getUint16(end, Endian.little) !=
        fitCrc(Uint8List.sublistView(bytes, pos, end))) {
      throw const FormatException('FIT checksum is wrong');
    }
    pos = end + 2;
  }
  return out;
}

/// A message's timestamp in FIT seconds.
double _seconds(Object? value) => switch (value) {
  final int seconds => seconds.toDouble(),
  final DateTime time => time.microsecondsSinceEpoch / 1e6 - fitEpochS,
  _ => throw const _Refused(),
};

List<Object?> _list(FitMesg mesg, String field) {
  if (!mesg.containsKey(field)) {
    throw const _Refused();
  }
  final value = mesg[field];
  return value is List<Object?> ? value : [value];
}

/// The beats of [hrMesgs] with their times in FIT seconds (the SDK's
/// `expand_heart_rates`): each beat's time is the last timed message's
/// time plus what the strap's clock has moved since, and a gap between two
/// beats is filled with the earlier one every 250 ms, for five seconds at
/// most.
List<(double time, int? bpm)> _expandHeartRates(List<FitMesg> hrMesgs) {
  const gapIncrementMs = 250;
  const gapIncrementS = gapIncrementMs / 1000.0;
  const gapMaxSteps = 5000 / gapIncrementMs;
  // The strap's event time counts 22 bits of seconds before it starts
  // again.
  const rollover = 0x400000;

  double? anchorEvent = 0.0;
  double? anchorTime;
  final heartRates = <(double, int?)>[];

  for (final mesg in hrMesgs) {
    final events = _list(mesg, 'event_timestamp');
    final bpms = _list(mesg, 'filtered_bpm');

    if (mesg['timestamp'] != null) {
      var time = _seconds(mesg['timestamp']);
      if (!mesg.containsKey('fractional_timestamp')) {
        // The SDK reads the field without asking whether it is there.
        throw const _Refused();
      }
      final fraction = mesg['fractional_timestamp'];
      if (fraction != null) {
        if (fraction is! num) {
          throw const _Refused();
        }
        time += fraction;
      }
      anchorTime = time;
      if (events.length != 1) {
        throw const _Refused();
      }
      anchorEvent = (events.first as num?)?.toDouble();
    }

    if (anchorTime == null ||
        anchorEvent == null ||
        events.length != bpms.length) {
      throw const _Refused();
    }

    for (var i = 0; i < events.length; i++) {
      var event = (events[i] as num?)?.toDouble();
      if (event == null) {
        throw const _Refused();
      }
      if (event < anchorEvent) {
        if (anchorEvent - event > rollover) {
          event += rollover;
        } else {
          throw const _Refused();
        }
      }
      final current = (anchorTime + (event - anchorEvent), bpms[i] as int?);

      if (heartRates.isNotEmpty) {
        final previous = heartRates.last;
        var gapMs = (current.$1 - previous.$1).abs() * 1000;
        var step = 1;
        while (gapMs > gapIncrementMs && step <= gapMaxSteps) {
          heartRates.add((previous.$1 + gapIncrementS * step, previous.$2));
          gapMs -= gapIncrementMs;
          step += 1;
        }
      }
      heartRates.add(current);
    }
  }
  return heartRates;
}

/// Sets `heart_rate` on the [recordMesgs] the beats of [hrMesgs] cover
/// (the SDK's `merge_heart_rates`): the mean, to the nearest whole beat
/// with a half up, of the beats after the record before and up to the
/// record itself. A record's own heart rate stays where no beat falls in
/// its time, and on the last record with beats, which the SDK leaves when
/// no beat follows it.
///
/// Nothing is merged when the messages are not what a strap writes (no
/// timed first message, a timed one without a fraction of a second, a beat
/// before the first, beats and event times that do not pair up); a record
/// without a timestamp ends the merge there.
void mergeHeartRates(List<FitMesg> hrMesgs, List<FitMesg> recordMesgs) {
  if (hrMesgs.isEmpty || recordMesgs.isEmpty) {
    return;
  }
  try {
    final heartRates = _expandHeartRates(hrMesgs);
    var index = 0;
    double? rangeStart;

    for (final record in recordMesgs) {
      var sum = 0;
      var count = 0;
      final rangeEnd = _seconds(record['timestamp']);
      rangeStart ??= rangeEnd;
      if (rangeStart == rangeEnd) {
        rangeStart -= 1;
        index = index >= 1 ? index - 1 : 0;
      }

      while (index < heartRates.length) {
        final (time, bpm) = heartRates[index];
        if (time > rangeStart! && time <= rangeEnd) {
          if (bpm == null) {
            throw const _Refused();
          }
          sum += bpm;
          count += 1;
        } else if (time > rangeEnd) {
          if (count > 0) {
            // Python `int(x + .5)`.
            record['heart_rate'] = (sum / count + 0.5).truncate();
          }
          rangeStart = rangeEnd;
          break;
        }
        index += 1;
      }
    }
  } on _Refused {
    // As far as it got.
  }
}

/// Merges the stored beats of a heart-rate strap in the FIT file [bytes]
/// into the `record_mesgs` of [messages], which were decoded from it, and
/// adds the `hr_mesgs` list. A file without `hr` messages, or one the
/// Python SDK does not get to merging (see [readHrMessages]), is left as
/// it is.
void mergeFitHeartRates(Uint8List bytes, Map<String, List<FitMesg>> messages) {
  final List<FitMesg> hrMesgs;
  try {
    hrMesgs = readHrMessages(bytes);
  } on FormatException {
    return;
  }
  if (hrMesgs.isEmpty) {
    return;
  }
  messages['hr_mesgs'] = hrMesgs;
  mergeHeartRates(hrMesgs, messages['record_mesgs'] ?? const []);
}
