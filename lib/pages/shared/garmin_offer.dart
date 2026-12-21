/// The dives a page's photos and videos belong to that Garmin has and the
/// app does not keep yet, offered to be fetched one by one (owner,
/// 2026-11-30: fetching every log of a diver of thousands of dives is a
/// lot to keep; the missing one is fetched when a photo needs it; spec
/// §10.133).
///
/// It is told from Garmin's list as the last "Fetch from Garmin" kept it
/// (each dive's start and length): nothing is asked of Garmin until the
/// button is pressed, and then only those dives' logs. The pages that
/// match read the kept logs again by themselves
/// ([AppServices.keptLogsRevision]).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/garmin/garmin_personal.dart';
import 'package:uwmedia_app/core/pages/dive_matches.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/garmin_client.dart';
import 'package:uwmedia_app/engine/garmin_fetch.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

/// "Fetch 2 dives from Garmin".
String garminOfferLabel(int dives) =>
    'Fetch $dives dive${dives == 1 ? '' : 's'} from Garmin';

/// The button that asks Garmin for its list when the kept one has no
/// dive at the files' times (spec §10.151).
const garminLookLabel = 'Look for the dive at Garmin';

/// What is said when Garmin has none there either.
const garminNoneText = 'Garmin has no dive at that time.';

/// What is said when the files looked for have no time of their own.
const garminNoTimeText =
    'No time could be read from the file, so its dive cannot be looked for.';

/// What the line above the button says.
String garminOfferText(int dives) => dives == 1
    ? 'Garmin has a dive at that time that is not here yet.'
    : 'Garmin has $dives dives at those times that are not here yet.';

class GarminMissingOffer extends StatefulWidget {
  const GarminMissingOffer({
    super.key,
    required this.services,
    required this.matches,
    this.enabled = true,
    this.onKey,
    this.ask = false,
    this.onAsked,
  });

  /// The page was asked for the dives (a press on "No dive matched to
  /// this file"): they are looked for as if the button here had been
  /// pressed, as soon as the key and the files' times are read. [onAsked]
  /// is told when that is taken up, or when there is nothing to do.
  final bool ask;
  final VoidCallback? onAsked;

  /// Told whether a Garmin key is kept, when it is known and when it
  /// changes: the page then reads its files' times though no log is
  /// kept.
  final ValueChanged<bool>? onKey;

  final AppServices services;

  /// The page's files and their dives; `null` while there are none.
  final DiveMatches? matches;

  /// False while the page runs.
  final bool enabled;

  @override
  State<GarminMissingOffer> createState() => _GarminMissingOfferState();
}

class _GarminMissingOfferState extends State<GarminMissingOffer> {
  // Garmin's list as kept, read again when its file changes.
  List<GarminDive> _list = const [];
  DateTime? _listRead;
  bool _fetching = false;
  String _status = '';

  LogStore get _store => widget.services.logStore;

  List<GarminDive> _garminList() {
    final file = File(p.join(_store.folder.path, garminListFile));
    DateTime? modified;
    try {
      modified = file.statSync().modified;
    } on FileSystemException {
      modified = null;
    }
    if (modified != _listRead) {
      _listRead = modified;
      _list = modified == null ? const [] : _store.garminList();
    }
    return _list;
  }

  // Whether a Garmin key is kept: only then is Garmin asked anything.
  bool _keySet = false;
  bool _keyRead = false;

  // The files' times Garmin's list was last read anew for.
  String? _lookedFor;

  @override
  void initState() {
    super.initState();
    _readKey();
    widget.services.keptLogsRevision.addListener(_readKey);
  }

  @override
  void dispose() {
    widget.services.keptLogsRevision.removeListener(_readKey);
    super.dispose();
  }

  Future<void> _readKey() async {
    bool set;
    try {
      set = await widget.services.secrets.read(garminKeySecret) != null;
    } on SecretStoreException {
      set = false;
    }
    if (!mounted) {
      return;
    }
    widget.onKey?.call(set);
    if (set != _keySet || !_keyRead) {
      setState(() {
        _keySet = set;
        _keyRead = true;
      });
    }
  }

  // What the page asked for ([GarminMissingOffer.ask]), once the key and
  // the files' times are known; until then the next build tries again.
  void _answer() {
    final matches = widget.matches;
    if (!mounted || !widget.ask || !_keyRead) {
      return;
    }
    if (_keySet && !_fetching && matches == null) {
      return;
    }
    widget.onAsked?.call();
    if (!_keySet || _fetching || !widget.enabled || matches!.unmatched == 0) {
      return;
    }
    final times = _times();
    if (times.isEmpty) {
      setState(() => _status = garminNoTimeText);
      return;
    }
    final missing = _missing();
    unawaited(missing.isEmpty ? _look(times) : _fetch(missing));
  }

  // The times of the files that match no kept log.
  List<DateTime> _times() {
    final matches = widget.matches;
    if (matches == null || matches.unmatched == 0) {
      return const [];
    }
    return [
      for (final row in matches.rows)
        if (row.dive == null) ?row.time,
    ];
  }

  String _signature(List<DateTime> times) =>
      [for (final t in times) t.microsecondsSinceEpoch].join(',');

  // Garmin's list read anew back to the files' day, and the dives found
  // there fetched at once: the button was pressed for the dive.
  Future<void> _look(List<DateTime> times) async {
    setState(() {
      _fetching = true;
      _status = 'Asking Garmin for its list…';
    });
    String? said;
    try {
      final key = await widget.services.secrets.read(garminKeySecret);
      if (key == null) {
        said = 'No Garmin key is set: add it on the Dive Logs page.';
      } else {
        final listed = await lookForGarminDives(
          client: widget.services.garmin,
          key: key,
          store: _store,
          earliest: times.reduce((a, b) => a.isBefore(b) ? a : b),
        );
        AppLog.note(
          'Dive Logs',
          'Garmin, looked for the page\'s files: $listed dives listed',
        );
      }
    } on SecretStoreException catch (e) {
      said = e.message;
    } on GarminException catch (e) {
      said = e.message;
    }
    if (!mounted) {
      return;
    }
    if (said != null) {
      setState(() {
        _fetching = false;
        _status = said!;
      });
      return;
    }
    _lookedFor = _signature(times);
    _listRead = null;
    final found = _missing();
    if (found.isEmpty) {
      setState(() {
        _fetching = false;
        _status = garminNoneText;
      });
      return;
    }
    await _fetch(found);
  }

  /// The dives to offer: those the unmatched files' times belong to.
  List<GarminDive> _missing() {
    final times = _times();
    if (times.isEmpty) {
      return const [];
    }
    return garminDivesAt(
      _garminList(),
      times,
      kept: (dive) => _store.has(garminLogName(dive.id)),
    );
  }

  Future<void> _fetch(List<GarminDive> dives) async {
    setState(() {
      _fetching = true;
      _status = 'Fetching from Garmin…';
    });
    String said;
    try {
      final key = await widget.services.secrets.read(garminKeySecret);
      if (key == null) {
        said = 'No Garmin key is set: add it on the Dive Logs page.';
      } else {
        final done = await fetchGarminIds(
          client: widget.services.garmin,
          key: key,
          store: _store,
          ids: [for (final dive in dives) dive.id],
          pause: garminPauseForTests ?? garminPause,
          onProgress: (i, total) {
            if (mounted) {
              setState(() => _status = 'Fetching dive ${i + 1} of $total…');
            }
          },
          onWaiting: (i, total, seconds) {
            if (mounted) {
              setState(
                () => _status = 'Garmin asks to wait: going on in $seconds s…',
              );
            }
          },
        );
        final n = done.kept.length;
        said =
            done.stopped ?? '$n dive${n == 1 ? '' : 's'} fetched from Garmin.';
        AppLog.note('Dive Logs', 'Garmin, for the page\'s files: $said');
        if (n > 0) {
          // The pages that match read the kept logs again.
          widget.services.keptLogsRevision.value++;
        }
      }
    } on SecretStoreException catch (e) {
      said = e.message;
    }
    if (mounted) {
      setState(() {
        _fetching = false;
        _status = said;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.ask) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _answer());
    }
    // Garmin is offered only where a Garmin key is kept (owner,
    // 2026-12-03).
    final missing = _fetching || !_keySet ? const <GarminDive>[] : _missing();
    // Nothing in the kept list for these files: Garmin can be asked,
    // once for the same files.
    final times = _times();
    final look =
        !_fetching &&
        _keySet &&
        missing.isEmpty &&
        times.isNotEmpty &&
        _lookedFor != _signature(times);
    if (missing.isEmpty && _status.isEmpty && !look) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        if (missing.isNotEmpty) ...[
          MutedText(garminOfferText(missing.length), size: 13),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text(garminOfferLabel(missing.length)),
              onPressed: widget.enabled ? () => _fetch(missing) : null,
            ),
          ),
        ],
        if (look)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('garmin look'),
              icon: const Icon(Icons.travel_explore),
              label: const Text(garminLookLabel),
              onPressed: widget.enabled ? () => _look(times) : null,
            ),
          ),
        if (_status.isNotEmpty) MutedText(_status, size: 13),
      ],
    );
  }
}
