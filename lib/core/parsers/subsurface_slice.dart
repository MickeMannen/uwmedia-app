/// One dive cut out of a Subsurface XML log, before it is read.
///
/// A diver's whole log in one file (Subsurface's export, or the fetch
/// from its cloud: 555 dives in 19 MB) takes seconds to read on a
/// computer and a minute on a phone, and a video is matched to one dive
/// of it. Here the file's bytes are searched for the `<dive>` elements,
/// and every one but those that start at the time wanted is left out;
/// the rest of the document (the settings, the dive sites, the trips)
/// stays as it is, so the reader gives the dive exactly as it gives it
/// from the whole file (spec §10.187).
library;

import 'dart:convert';
import 'dart:typed_data';

final _date = RegExp('''\\sdate=["'](\\d{4}-\\d{2}-\\d{2})["']''');
final _time = RegExp('''\\stime=["'](\\d{2}:\\d{2}:\\d{2})["']''');

const _open = [0x3c, 0x64, 0x69, 0x76, 0x65]; // <dive
const _close = [0x3c, 0x2f, 0x64, 0x69, 0x76, 0x65, 0x3e]; // </dive>

int _find(Uint8List bytes, List<int> what, int from) {
  final first = what[0];
  final last = bytes.length - what.length;
  outer:
  for (var i = bytes.indexOf(first, from); i >= 0 && i <= last;) {
    for (var k = 1; k < what.length; k++) {
      if (bytes[i + k] != what[k]) {
        i = bytes.indexOf(first, i + 1);
        continue outer;
      }
    }
    return i;
  }
  return -1;
}

/// [bytes] (a Subsurface XML log) without the dives that do not start
/// at [date] (`2026-12-09`) and [time] (`08:54:20`), as the file writes
/// them; `null` when no dive starts then or the file is not laid out as
/// expected, and the whole file is to be read instead.
Uint8List? subsurfaceWithDive(Uint8List bytes, String date, String time) {
  final out = BytesBuilder(copy: false);
  var kept = 0;
  var copied = 0;
  var at = 0;
  while (true) {
    final start = _find(bytes, _open, at);
    if (start < 0) {
      break;
    }
    final after = start + _open.length;
    if (after >= bytes.length) {
      break;
    }
    final next = bytes[after];
    // `<dive ` or `<dive>`, not `<divesites>` or `<divecomputerid`.
    if (next != 0x20 &&
        next != 0x3e &&
        next != 0x0a &&
        next != 0x0d &&
        next != 0x09) {
      at = after;
      continue;
    }
    final tagEnd = bytes.indexOf(0x3e, after);
    if (tagEnd < 0) {
      return null;
    }
    final tag = latin1.decode(Uint8List.sublistView(bytes, start, tagEnd + 1));
    final int end;
    if (bytes[tagEnd - 1] == 0x2f) {
      end = tagEnd + 1;
    } else {
      final close = _find(bytes, _close, tagEnd);
      if (close < 0) {
        return null;
      }
      end = close + _close.length;
    }
    final wanted =
        _date.firstMatch(tag)?.group(1) == date &&
        _time.firstMatch(tag)?.group(1) == time;
    if (wanted) {
      kept++;
    } else {
      out.add(Uint8List.sublistView(bytes, copied, start));
      copied = end;
    }
    at = end;
  }
  if (kept == 0) {
    return null;
  }
  out.add(Uint8List.sublistView(bytes, copied));
  return out.takeBytes();
}
