/// The Dives page of the phones (spec §10.263; roadmap v0.4.0 Q1): every
/// dive of the logs kept in the app, newest first, and a dive tapped
/// opened as the Log Viewer shows it on a computer: its fields, tanks,
/// depth profile, PO2 strip and events.
library;

import 'package:flutter/material.dart';
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/pages/log_viewer/dive_view.dart';
import 'package:uwmedia_app/pages/log_viewer/log_viewer_controller.dart';
import 'package:uwmedia_app/pages/log_viewer/log_viewer_page.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

/// The page's name in the menu.
const divesTitle = 'Dives';

/// The Merge button's tip.
const mergeTooltip = 'Merge with the next dive';

/// What the page says when the app keeps no logs.
const noDivesText =
    'No dives yet. Logs imported on the Dive Logs page are shown here.';

class DivesPage extends StatefulWidget {
  const DivesPage({super.key, required this.services, this.reader});

  final AppServices services;

  /// How the logs are read; by default from the logs' index, a dive in
  /// full when it is opened.
  final LogReader? reader;

  @override
  State<DivesPage> createState() => _DivesPageState();
}

class _DivesPageState extends State<DivesPage> {
  late final LogViewerController controller = LogViewerController(
    config: widget.services.config,
    home: widget.services.home,
    reader: widget.reader,
  );
  // A change to the kept logs while they are read: read again after.
  bool _again = false;
  // The log to show once the list is read again (the merged one).
  String? _show;

  void _unitsChanged() => controller.unitsChanged();

  @override
  void initState() {
    super.initState();
    widget.services.unitsRevision.addListener(_unitsChanged);
    widget.services.keptLogsRevision.addListener(_reload);
    controller.addListener(_readAgain);
    _load();
  }

  @override
  void dispose() {
    widget.services.unitsRevision.removeListener(_unitsChanged);
    widget.services.keptLogsRevision.removeListener(_reload);
    controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final folder = widget.services.logStore.folder;
    if (folder.existsSync()) {
      await controller.addFolder(folder.path, remember: false);
    }
    if (_show case final name?) {
      _show = null;
      controller.showLog(name);
    }
  }

  // Merge (spec §10.264): the merged log kept in the app, listed in the
  // place of its two, and shown.
  Future<String> _merge(int candidate, bool closeGap) async {
    final folder = widget.services.logStore.folder.path;
    final merged = controller.mergeIntoKept(candidate, closeGap, folder);
    if (merged.error.isNotEmpty) {
      return merged.error;
    }
    _show = merged.name;
    widget.services.keptLogsRevision.value++;
    return '';
  }

  // The logs kept changed (imported, fetched, removed): the list is read
  // again from them.
  void _reload() {
    if (controller.busy) {
      _again = true;
      return;
    }
    controller.clear();
    _load();
  }

  void _readAgain() {
    if (_again && !controller.busy) {
      _again = false;
      _reload();
    }
  }

  void _open(int row) {
    controller.select(row);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _DiveScreen(controller: controller, merge: _merge),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final rows = controller.rows;
      if (rows.isEmpty) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: controller.busy
                ? const CircularProgressIndicator()
                : const MutedText(noDivesText, size: 14),
          ),
        );
      }
      // Folded by month, as the Dive Logs page and a computer's Log
      // Viewer (owner on the iPhone, 2026-12-26; spec §10.277 (g)): the
      // newest month open, a long list a line a month.
      final months = <String, List<int>>{};
      for (final (i, row) in rows.indexed) {
        (months[row.month] ??= []).add(i);
      }
      return ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final (at, MapEntry(key: month, value: dives))
              in months.entries.indexed)
            ExpansionTile(
              key: PageStorageKey('month $month'),
              initiallyExpanded: at == 0,
              title: Text(month),
              subtitle: MutedText(
                '${dives.length} dive${dives.length == 1 ? '' : 's'}',
                size: 12,
              ),
              children: [
                for (final i in dives) ...[
                  const Divider(height: 1),
                  ListTile(
                    key: ValueKey('dive $i'),
                    title: Text('${rows[i].date}  ${rows[i].time}'),
                    subtitle: Text(
                      [
                        rows[i].duration,
                        rows[i].maxDepth,
                        rows[i].device,
                      ].where((part) => part.isNotEmpty).join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(i),
                  ),
                ],
              ],
            ),
        ],
      );
    },
  );
}

/// One dive, with arrows to the newer and the older one.
class _DiveScreen extends StatelessWidget {
  const _DiveScreen({required this.controller, required this.merge});

  final LogViewerController controller;
  final Future<String> Function(int candidate, bool closeGap) merge;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final row = controller.currentRow;
      final rows = controller.rows;
      final d = controller.selected;
      return Scaffold(
        appBar: AppBar(
          title: Text(
            row >= 0 && row < rows.length
                ? '${rows[row].date}  ${rows[row].time}'
                : divesTitle,
          ),
          actions: [
            // For a dive the computer split in two (spec §10.264, §10.266).
            if (d != null && controller.canMerge && !controller.busy)
              IconButton(
                tooltip: mergeTooltip,
                icon: const Icon(Icons.merge),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => MergeDialog(
                    candidates: controller.mergeCandidateLabels,
                    save: merge,
                    kept: true,
                    garmin: controller.mergeFormat == 'fit',
                  ),
                ),
              ),
            IconButton(
              tooltip: 'Newer dive',
              icon: const Icon(Icons.keyboard_arrow_up),
              onPressed: row > 0 ? () => controller.select(row - 1) : null,
            ),
            IconButton(
              tooltip: 'Older dive',
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: row >= 0 && row < rows.length - 1
                  ? () => controller.select(row + 1)
                  : null,
            ),
          ],
        ),
        body: d == null
            ? Center(
                child: controller.loadingDive
                    ? const CircularProgressIndicator()
                    : MutedText(
                        controller.message.isEmpty
                            ? 'This dive could not be read.'
                            : controller.message,
                        size: 14,
                      ),
              )
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  SectionCard(
                    children: [
                      Text(
                        d.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      DiveView(details: d),
                    ],
                  ),
                ],
              ),
      );
    },
  );
}
