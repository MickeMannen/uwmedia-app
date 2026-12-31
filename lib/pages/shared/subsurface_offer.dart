/// The log of Subsurface's cloud fetched from a page whose photos and
/// videos have no dive, as Garmin's dives are (`garmin_offer.dart`):
/// offered only where an account of the cloud is kept (the Dive Logs
/// page) and a file is without a dive (owner on the Mac, 2026-12-27; spec
/// §10.278).
///
/// The cloud has one log, so the fetch is the Dive Logs page's: the log
/// as it is there now, kept in place of the one fetched before. The pages
/// that match read the kept logs again by themselves
/// ([AppServices.keptLogsRevision]).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/pages/dive_matches.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/engine/subsurface_cloud.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

/// What the button says.
const subsurfaceOfferLabel = 'Fetch from Subsurface';

class SubsurfaceMissingOffer extends StatefulWidget {
  const SubsurfaceMissingOffer({
    super.key,
    required this.services,
    required this.matches,
    this.enabled = true,
    this.cloud,
  });

  final AppServices services;

  /// The page's files and their dives; `null` while there are none.
  final DiveMatches? matches;

  /// False while the page runs.
  final bool enabled;

  /// A test's own cloud.
  final SubsurfaceCloud? cloud;

  @override
  State<SubsurfaceMissingOffer> createState() => _SubsurfaceMissingOfferState();
}

class _SubsurfaceMissingOfferState extends State<SubsurfaceMissingOffer> {
  late final SubsurfaceCloud _cloud = widget.cloud ?? SubsurfaceCloud();

  // Whether an account is kept: only then is the cloud offered.
  bool _account = false;
  bool _fetching = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _readAccount();
    widget.services.keptLogsRevision.addListener(_readAccount);
  }

  @override
  void dispose() {
    widget.services.keptLogsRevision.removeListener(_readAccount);
    super.dispose();
  }

  Future<(String, String)?> _kept() async {
    final secrets = widget.services.secrets;
    final mail = await secrets.read(subsurfaceCloudMailSecret);
    final password = await secrets.read(subsurfaceCloudPasswordSecret);
    return mail == null || password == null ? null : (mail, password);
  }

  Future<void> _readAccount() async {
    bool set;
    try {
      set = await _kept() != null;
    } on SecretStoreException {
      set = false;
    }
    if (mounted && set != _account) {
      setState(() => _account = set);
    }
  }

  Future<void> _fetch() async {
    setState(() {
      _fetching = true;
      _status = "Asking Subsurface's cloud…";
    });
    String said;
    var changed = false;
    try {
      final account = await _kept();
      if (account == null) {
        said =
            "No account of Subsurface's cloud is set: add it on the Dive "
            'Logs page.';
      } else {
        final log = await _cloud.fetch(account.$1, account.$2);
        widget.services.logStore.keepText(subsurfaceCloudLogName, log.ssrf);
        changed = true;
        said = log.dives == 0
            ? "Subsurface's cloud has no dives in this account."
            : "${log.dives} ${log.dives == 1 ? 'dive' : 'dives'} fetched "
                  "from Subsurface's cloud.";
        AppLog.note(
          'Dive Logs',
          "Subsurface's cloud, for the page's files: ${log.dives} dives.",
        );
      }
    } on SubsurfaceCloudException catch (e) {
      said = e.message;
    } on SecretStoreException catch (e) {
      said = e.message;
    } on FileSystemException catch (e) {
      said = 'The log could not be kept (${e.message}).';
    }
    if (changed) {
      // The pages that match read the kept logs again.
      widget.services.keptLogsRevision.value++;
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
    final offer =
        _account && !_fetching && (widget.matches?.unmatched ?? 0) > 0;
    if (!offer && _status.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        if (offer)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('subsurface offer'),
              icon: const Icon(Icons.cloud_download_outlined),
              label: const Text(subsurfaceOfferLabel),
              onPressed: widget.enabled ? _fetch : null,
            ),
          ),
        if (_status.isNotEmpty) MutedText(_status, size: 13),
      ],
    );
  }
}
