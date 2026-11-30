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

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/garmin/garmin_personal.dart';
import 'package:uwmedia_app/core/pages/dive_matches.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/garmin_fetch.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

/// "Fetch 2 dives from Garmin".
String garminOfferLabel(int dives) =>
    'Fetch $dives dive${dives == 1 ? '' : 's'} from Garmin';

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
  });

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

  /// The dives to offer: those the unmatched files' times belong to.
  List<GarminDive> _missing() {
    final matches = widget.matches;
    if (matches == null || matches.unmatched == 0) {
      return const [];
    }
    final times = [
      for (final row in matches.rows)
        if (row.dive == null) ?row.time,
    ];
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
    final missing = _fetching ? const <GarminDive>[] : _missing();
    if (missing.isEmpty && _status.isEmpty) {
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
        if (_status.isNotEmpty) MutedText(_status, size: 13),
      ],
    );
  }
}
