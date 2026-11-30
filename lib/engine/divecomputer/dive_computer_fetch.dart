/// "Download from a dive computer" (roadmap v0.2.0 B1, spec §10.130): the
/// computer connected to, its dives newer than the last one taken
/// downloaded through libdivecomputer, each written as a UDDF log and
/// kept with the other logs.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:uwmedia_app/core/divecomputer/downloaded_dive.dart';
import 'package:uwmedia_app/engine/divecomputer/ble_link.dart';
import 'package:uwmedia_app/engine/divecomputer/dive_computer_download.dart';
import 'package:uwmedia_app/engine/log_store.dart';

/// What a download did.
class DiveComputerFetched {
  /// The dives the computer gave.
  int came = 0;

  /// The logs kept now.
  final List<String> kept = [];

  /// Dives whose log was kept already.
  int had = 0;

  /// Dives that could not be written as a log.
  int unread = 0;

  /// Why it ended early, `null` when it went through.
  String? stopped;

  /// What to say to the user.
  String summary(String computer) {
    final text = came == 0 && stopped == null
        ? 'No new dives on $computer.'
        : '${kept.length} dive${kept.length == 1 ? '' : 's'} downloaded '
              'from $computer'
              '${had > 0 ? ', $had kept already' : ''}'
              '${unread > 0 ? ', $unread that could not be read' : ''}.';
    return stopped == null ? text : '$text $stopped';
  }
}

Uint8List? _bytesOfHex(String? hex) {
  if (hex == null || hex.isEmpty || hex.length.isOdd) {
    return null;
  }
  final bytes = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    final value = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    if (value == null) {
      return null;
    }
    bytes[i] = value;
  }
  return bytes;
}

/// What libdivecomputer's end means, for the user.
String diveComputerEndWords(DcDone done, String computer) =>
    switch (done.status) {
      -10 => 'Stopped.',
      -7 =>
        '$computer stopped answering. Keep it near and in its Bluetooth '
            'mode, and try again.',
      -6 || -4 => 'The connection to $computer was lost. Try again.',
      -8 || -9 =>
        '$computer answered in a way the app did not expect '
            '(${done.words}). Try again.',
      -1 => 'Downloading from $computer is not supported.',
      _ => 'The download ended with an error (${done.words}).',
    };

/// Makes the download that talks through [write]; the app's is
/// [DiveComputerDownload.new].
typedef DownloadMaker = DiveDownload Function({
  required int model,
  required String name,
  required Future<void> Function(Uint8List) write,
  Uint8List? fingerprint,
});

class DiveComputerFetch {
  DiveComputerFetch({
    required this.radio,
    required this.store,
    DownloadMaker? download,
  }) : _make = download ?? DiveComputerDownload.new;

  final DiveComputerRadio radio;
  final LogStore store;
  final DownloadMaker _make;

  DiveDownload? _running;
  bool _cancelled = false;

  /// Ends the download that runs; what came stays.
  void cancel() {
    _cancelled = true;
    _running?.cancel();
  }

  /// Downloads from [computer]. [onStatus] is told what goes on, in
  /// words, and [onLog] what is worth keeping for a report (what the
  /// computer said it is, the library's own warnings, the end). Every dive ([all]) or only those newer than the last one
  /// taken from this computer.
  Future<DiveComputerFetched> run(
    FoundComputer computer, {
    void Function(String status)? onStatus,
    void Function(String line)? onLog,
    bool all = false,
  }) async {
    final result = DiveComputerFetched();
    _cancelled = false;
    onStatus?.call('Connecting to ${computer.name}…');
    final DiveComputerLink link;
    try {
      link = await radio.connect(computer);
    } on DiveComputerException catch (e) {
      onLog?.call('${computer.name}: ${e.message}');
      return result..stopped = e.message;
    }
    StreamSubscription<Uint8List>? packets;
    try {
      if (_cancelled) {
        return result..stopped = 'Stopped.';
      }
      final mark = all ? null : store.diveComputerMarks()[computer.id];
      final download = _running = _make(
        model: computer.model.index,
        name: computer.name,
        write: link.write,
        fingerprint: _bytesOfHex(mark),
      );
      packets = link.packets.listen(download.received);
      var from = (
        vendor: computer.model.vendor,
        product: computer.model.product,
        serial: null as int?,
        firmware: null as int?,
      );
      String? newest;
      download.events.listen((event) {
        switch (event) {
          case DcDevice(:final model, :final firmware, :final serial):
            onLog?.call(
              '${computer.name} says it is model $model, firmware '
              '$firmware',
            );
            from = (
              vendor: from.vendor,
              product: from.product,
              serial: serial,
              firmware: firmware,
            );
          case DcProgress(:final current, :final maximum):
            if (maximum > 0) {
              onStatus?.call(
                'Downloading from ${computer.name}: '
                '${(current * 100 / maximum).floor()} %'
                '${result.came > 0 ? ', ${result.came} dives so far' : ''}…',
              );
            }
          case DcDive(:final json):
            result.came++;
            // The computer gives its newest dive first.
            newest ??= json['fingerprint'] as String?;
            try {
              final name = downloadedDiveFileName(from, json);
              if (store.has(name)) {
                result.had++;
              } else {
                result.kept.add(
                  store.keepText(name, downloadedDiveUddf(from, json)),
                );
              }
            } on FormatException {
              result.unread++;
            }
          case DcLog(:final text):
            onLog?.call('libdivecomputer: $text');
          case DcDone(:final status, :final dives, :final words):
            onLog?.call(
              'the download from ${computer.name} '
              '(${computer.model.vendor} ${computer.model.product}) ended: '
              '$words ($status), $dives dives',
            );
        }
      });
      onStatus?.call('Asking ${computer.name} for its dives…');
      final done = await download.run();
      if (done.ok) {
        // Only a download that went through moves the mark: one that
        // ended early has not seen the older dives.
        final fingerprint = newest;
        if (fingerprint != null && fingerprint.isNotEmpty) {
          store.setDiveComputerMark(computer.id, fingerprint);
        }
      } else {
        result.stopped = diveComputerEndWords(done, computer.name);
      }
      return result;
    } finally {
      _running = null;
      await packets?.cancel();
      await link.close();
    }
  }
}
