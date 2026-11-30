/// A download from a dive computer through libdivecomputer (roadmap
/// v0.2.0 B1, spec §10.130). The library's download blocks, so it runs on
/// an isolate of its own; its bytes travel through the caller: what it
/// wants sent is handed to [DiveComputerDownload.write], and what the
/// computer answers is given to [DiveComputerDownload.received], one
/// Bluetooth packet a call. What carries the bytes (Bluetooth LE on each
/// system, a made-up computer in a test) is not this file's business.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:uwmedia_app/engine/divecomputer/uwdc.dart';

/// What a download says on its way.
sealed class DcEvent {
  const DcEvent();
}

/// How far it is: [current] of [maximum], in the library's own steps.
class DcProgress extends DcEvent {
  const DcProgress(this.current, this.maximum);
  final int current;
  final int maximum;
}

/// What the computer says it is.
class DcDevice extends DcEvent {
  const DcDevice(this.model, this.firmware, this.serial);
  final int model;
  final int firmware;
  final int serial;
}

/// A dive, as the native layer writes it (`dive_json` in uwdc.c).
class DcDive extends DcEvent {
  const DcDive(this.json);
  final Map<String, dynamic> json;
}

/// A warning or an error of the library's own.
class DcLog extends DcEvent {
  const DcLog(this.text);
  final String text;
}

/// The end: libdivecomputer's [status] (0 for success) in [words], and
/// how many dives came.
class DcDone extends DcEvent {
  const DcDone(this.status, this.dives, this.words);
  final int status;
  final int dives;
  final String words;

  bool get ok => status == 0;
  bool get cancelled => status == -10;
}

// The library's blocking download on an isolate of its own. A function of
// its own, so that the isolate is sent these numbers and nothing else.
Future<int> _onItsOwn(int session, int model, int mark, int markSize) =>
    Isolate.run(
      () => uwdcDownload(
        Pointer.fromAddress(session),
        model,
        Pointer.fromAddress(mark),
        markSize,
      ),
    );

/// A download as its user sees it; the app's is [DiveComputerDownload],
/// a test has a made-up one.
abstract interface class DiveDownload {
  /// What the download says, as it goes.
  Stream<DcEvent> get events;

  /// A packet that came from the computer.
  void received(Uint8List packet);

  /// Ends the download as soon as the library asks.
  void cancel();

  /// Downloads; completes with the end. To be called once.
  Future<DcDone> run();
}

class DiveComputerDownload implements DiveDownload {
  DiveComputerDownload({
    required this.model,
    required this.name,
    required this.write,
    this.fingerprint,
  });

  /// The computer's place in the library's list
  /// ([DiveComputerModel.index]).
  final int model;

  /// Its Bluetooth name, which some computers' protocols ask for.
  final String name;

  /// Sends bytes to the computer; throws when it cannot.
  final Future<void> Function(Uint8List bytes) write;

  /// The newest dive the app has from this computer: only newer ones are
  /// downloaded. `null` for all of them.
  final Uint8List? fingerprint;

  final _events = StreamController<DcEvent>.broadcast();
  Pointer<UwdcSession> _session = nullptr;
  bool _draining = false;
  bool _again = false;
  DcDone? _done;

  @override
  Stream<DcEvent> get events => _events.stream;

  @override
  void received(Uint8List packet) {
    if (_session == nullptr || packet.isEmpty) {
      return;
    }
    final copy = malloc<Uint8>(packet.length);
    copy.asTypedList(packet.length).setAll(0, packet);
    uwdcSessionPush(_session, copy, packet.length);
    malloc.free(copy);
  }

  @override
  void cancel() {
    if (_session != nullptr) {
      uwdcSessionCancel(_session);
    }
  }

  @override
  Future<DcDone> run() async {
    assert(_session == nullptr, 'a download runs once');
    final wake = NativeCallable<Void Function()>.listener(_drain);
    _session = uwdcSessionNew(wake.nativeFunction);
    final text = name.toNativeUtf8();
    uwdcSessionSetName(_session, text);
    malloc.free(text);
    final mark = fingerprint;
    final markCopy = mark == null || mark.isEmpty
        ? nullptr
        : malloc<Uint8>(mark.length);
    if (mark != null && markCopy != nullptr) {
      markCopy.asTypedList(mark.length).setAll(0, mark);
    }
    final session = _session.address;
    final markAddress = markCopy.address;
    final markSize = markCopy == nullptr ? 0 : mark!.length;
    final index = model;
    int status;
    try {
      status = await _onItsOwn(session, index, markAddress, markSize);
      // What it said last, the end among it.
      await _drain();
      while (_draining) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    } finally {
      wake.close();
      if (markCopy != nullptr) {
        malloc.free(markCopy);
      }
      final ended = _session;
      _session = nullptr;
      uwdcSessionFree(ended);
    }
    final done =
        _done ?? DcDone(status, 0, 'the download ended without a word');
    await _events.close();
    return done;
  }

  // Takes what the session has to say, in order; a write is sent before
  // the next thing is looked at.
  Future<void> _drain() async {
    if (_draining) {
      _again = true;
      return;
    }
    _draining = true;
    final data = malloc<Pointer<Uint8>>();
    final size = malloc<Size>();
    try {
      do {
        _again = false;
        while (_session != nullptr) {
          final kind = uwdcSessionEvent(_session, data, size);
          if (kind == UwdcEvent.none) {
            break;
          }
          final bytes = Uint8List.fromList(data.value.asTypedList(size.value));
          uwdcSessionPop(_session);
          if (kind == UwdcEvent.write) {
            var sent = true;
            try {
              await write(bytes);
            } on Object {
              sent = false;
            }
            if (_session != nullptr) {
              uwdcSessionWritten(_session, sent ? 1 : 0);
            }
          } else {
            _say(kind, utf8.decode(bytes, allowMalformed: true));
          }
        }
      } while (_again);
    } finally {
      malloc
        ..free(data)
        ..free(size);
      _draining = false;
    }
  }

  void _say(int kind, String text) {
    List<int> numbers() => [
      for (final part in text.split(RegExp('[,/]'))) int.tryParse(part) ?? 0,
    ];
    final DcEvent? event;
    switch (kind) {
      case UwdcEvent.progress:
        final n = numbers();
        event = DcProgress(n[0], n.length > 1 ? n[1] : 0);
      case UwdcEvent.device:
        final n = numbers();
        event = n.length < 3 ? null : DcDevice(n[0], n[1], n[2]);
      case UwdcEvent.dive:
        Object? json;
        try {
          json = jsonDecode(text);
        } on FormatException {
          json = null;
        }
        event = json is Map<String, dynamic>
            ? DcDive(json)
            : const DcLog('a dive came in a form the app cannot read');
      case UwdcEvent.log:
        event = DcLog(text);
      case UwdcEvent.done:
        final parts = text.split(',');
        event = _done = DcDone(
          int.tryParse(parts[0]) ?? -6,
          parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0,
          parts.length > 2 ? parts.sublist(2).join(',') : text,
        );
      default:
        event = null;
    }
    if (event != null && !_events.isClosed) {
      _events.add(event);
    }
  }
}
