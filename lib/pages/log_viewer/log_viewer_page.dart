/// The Log Viewer page (Python `qml/LogViewerPage.qml`): open dive logs,
/// see a working list of their dives, and the selected one as UWMedia
/// reads it, with its fields, tanks, charts, events and samples; Adjust
/// time and Merge for Garmin FIT logs save a new file.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/engine/file_picks.dart' as fs;
import 'package:uwmedia_app/pages/log_viewer/dive_view.dart';
import 'package:uwmedia_app/pages/log_viewer/log_viewer_controller.dart';
import 'package:uwmedia_app/pages/shared/place_menu.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

const _textColor = Color(0xFFE0E0E0);
const _warnColor = Color(0xFFF59E0B);
const _errorColor = Color(0xFFEF4444);

/// The samples table's column widths, the last filling the row.
const _columnWidths = <double>[80, 80, 80, 80, 80, 60, 50, 40, 130, 54, 260];

/// The page's file dialogs, so that a test can answer for them.
abstract interface class LogViewerDialogs {
  Future<List<String>> openFiles(String initialDirectory);
  Future<String?> openFolder(String initialDirectory);
  Future<String?> save(String suggested, String title);
}

class SystemLogViewerDialogs implements LogViewerDialogs {
  const SystemLogViewerDialogs();

  static const _logs = fs.XTypeGroup(
    label: 'Dive logs',
    extensions: ['fit', 'uddf', 'ssrf', 'xml', 'csv', 'json'],
  );

  @override
  Future<List<String>> openFiles(String initialDirectory) async => [
    for (final file in await fs.openFiles(
      acceptedTypeGroups: const [_logs],
      initialDirectory: initialDirectory,
    ))
      file.path,
  ];

  @override
  Future<String?> openFolder(String initialDirectory) =>
      fs.getDirectoryPath(initialDirectory: initialDirectory);

  @override
  Future<String?> save(String suggested, String title) async =>
      (await fs.getSaveLocation(
        initialDirectory: p.dirname(suggested),
        suggestedName: p.basename(suggested),
        confirmButtonText: 'Save',
        // The log's own format (spec §10.266).
        acceptedTypeGroups: [
          switch (p.extension(suggested).toLowerCase()) {
            '.uddf' => const fs.XTypeGroup(label: 'UDDF', extensions: ['uddf']),
            '.ssrf' || '.xml' => fs.XTypeGroup(
              label: 'Subsurface',
              extensions: [p.extension(suggested).substring(1)],
            ),
            _ => const fs.XTypeGroup(label: 'Garmin FIT', extensions: ['fit']),
          },
        ],
      ))?.path;
}

/// What the page's one button says.
const openLogsLabel = 'Open dive logs…';

class LogViewerPage extends StatefulWidget {
  const LogViewerPage({
    super.key,
    required this.services,
    this.dialogs = const SystemLogViewerDialogs(),
    this.reader,
  });

  final AppServices services;
  final LogViewerDialogs dialogs;

  /// How the logs are read; by default on another isolate.
  final LogReader? reader;

  @override
  State<LogViewerPage> createState() => _LogViewerPageState();
}

class _LogViewerPageState extends State<LogViewerPage> {
  late final LogViewerController controller = LogViewerController(
    config: widget.services.config,
    home: widget.services.home,
    reader: widget.reader,
  );
  final _listFocus = FocusNode();
  final _filter = TextEditingController();
  bool samplesOpen = false;

  // The list folded by month, as the Dive Logs page's (owner on the Mac,
  // 2026-12-26; spec §10.277): the months opened or closed by hand, and
  // the dive whose month was last opened for it.
  final _monthOpen = <String, bool>{};
  int _openedFor = -1;

  void _unitsChanged() => controller.unitsChanged();

  // The list is the logs kept in the app (the Dive Logs page) until a
  // file or a folder is opened, which is then shown alone (owner on the
  // Mac, 2026-12-27; spec §10.278).
  bool _showsImported = true;

  // The kept logs changed while they are the list: read again.
  void _keptChanged() {
    if (_showsImported) {
      _again = true;
      _readAgain();
    }
  }

  // A read that was asked for while another went on.
  bool _again = false;

  void _readAgain() {
    if (_again && !controller.busy && mounted) {
      _again = false;
      _openImported();
    }
  }

  @override
  void initState() {
    super.initState();
    widget.services.unitsRevision.addListener(_unitsChanged);
    widget.services.keptLogsRevision.addListener(_keptChanged);
    controller.addListener(_readAgain);
    _openImported();
    // The field follows the controller when it resets the filter (another
    // dive selected); while the user types they are the same already.
    controller.addListener(() {
      if (_filter.text != controller.filterText) {
        _filter.text = controller.filterText;
      }
    });
  }

  @override
  void dispose() {
    widget.services.unitsRevision.removeListener(_unitsChanged);
    widget.services.keptLogsRevision.removeListener(_keptChanged);
    controller.dispose();
    _listFocus.dispose();
    _filter.dispose();
    super.dispose();
  }

  Future<void> _openFiles() async {
    final paths = await widget.dialogs.openFiles(controller.dialogFolder);
    if (mounted && paths.isNotEmpty) {
      _showsImported = false;
      await controller.addFiles(paths, only: true);
    }
  }

  Future<void> _openFolder() async {
    final folder = await widget.dialogs.openFolder(controller.dialogFolder);
    if (folder != null && mounted) {
      _showsImported = false;
      await controller.addFolder(folder, only: true);
    }
  }

  // The logs kept in the app (the Dive Logs page).
  Future<void> _openImported() async {
    _showsImported = true;
    final store = widget.services.logStore;
    if (store.files().isEmpty) {
      // None kept (yet, or any more): an empty list, and the page's
      // words on how to get one.
      if (controller.diveCount > 0) {
        controller.clear();
      }
      return;
    }
    await controller.addFolder(store.folder.path, remember: false, only: true);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final c = controller;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        c.select(c.currentRow - 1);
      case LogicalKeyboardKey.arrowDown:
        c.select(c.currentRow + 1);
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        c.removeSelected();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _small(String text, VoidCallback? onPressed, String tip) => Tooltip(
    message: tip,
    child: TextButton(
      onPressed: onPressed,
      child: Text(text, style: const TextStyle(fontSize: 12)),
    ),
  );

  Widget _topCard() {
    final c = controller;
    return SectionCard(
      children: [
        Row(
          spacing: 8,
          children: [
            const Text(
              'DIVE LOGS',
              style: TextStyle(
                color: mutedText,
                fontSize: 12,
                letterSpacing: 1,
              ),
            ),
            // One button, as the other pages' (spec §10.67(g)).
            Tooltip(
              message:
                  'Garmin .fit, UDDF, Subsurface (.ssrf/.xml/.csv) and '
                  'Shearwater Cloud (.xml/.csv) and Suunto app (.json) logs; '
                  'several files at once, every log of a folder, or the '
                  'logs imported on the Dive Logs page. What is opened is '
                  'shown in place of the list.',
              child: PlaceMenuButton(
                label: openLogsLabel,
                icon: Icons.scuba_diving_outlined,
                enabled: !c.busy,
                places: [
                  (
                    icon: Icons.description_outlined,
                    label: filesPlaceLabel,
                    onPressed: _openFiles,
                  ),
                  (
                    icon: Icons.folder_outlined,
                    label: folderPlaceLabel,
                    onPressed: _openFolder,
                  ),
                  (
                    icon: Icons.inventory_2_outlined,
                    label: importedLogsPlaceLabel,
                    onPressed: _openImported,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (c.diveCount == 0 && !c.busy)
          const MutedText(
            'The logs imported on the Dive Logs page are shown here, the way '
            'UWMedia reads them - to check what an overlay will show before '
            'rendering. None is imported yet: import some there, or open a '
            'log file or a folder here, which is then shown alone. The files '
            'themselves are never changed; Adjust time saves a corrected '
            'copy of a Garmin log.',
          ),
        if (c.busy) const LinearProgressIndicator(),
        // Not how many dives a read gave: the list says that (owner on
        // the Mac, 2026-12-27; spec §10.278).
        if (c.message.isNotEmpty && c.message != c.readSummary)
          MutedText(c.message),
        for (final warning in c.warnings)
          Text(
            '⚠ $warning',
            style: const TextStyle(color: _warnColor, fontSize: 11),
          ),
      ],
    );
  }

  Widget _cell(String text, double width, {Color color = _textColor}) =>
      SizedBox(
        width: width,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color, fontSize: 12),
        ),
      );

  Widget _head(String text, double width) =>
      _cell(text, width, color: mutedText);

  Widget _diveList() {
    final c = controller;
    return SizedBox(
      width: 430,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Row(
                children: [
                  Text(
                    'DIVES (${c.diveCount})',
                    style: const TextStyle(
                      color: mutedText,
                      fontSize: 12,
                      letterSpacing: 1,
                    ),
                  ),
                  const Spacer(),
                  _small(
                    'Remove',
                    c.currentRow >= 0 ? c.removeSelected : null,
                    'Takes the selected dive off the list (Delete or '
                        'Backspace does the same); the file is not touched',
                  ),
                  _small(
                    'Clear',
                    c.diveCount > 0 ? c.clear : null,
                    'Empties the list; the files are not touched',
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Row(
                  spacing: 8,
                  children: [
                    _head('Date', 78),
                    _head('Time', 40),
                    _head('Depth', 54),
                    _head('Duration', 70),
                    Expanded(child: _head('File', 100)),
                  ],
                ),
              ),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: cardBorder),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Focus(
                    focusNode: _listFocus,
                    onKeyEvent: _onKey,
                    child: _foldedList(),
                  ),
                ),
              ),
              if (c.diveCount > 0)
                const MutedText(
                  '↑/↓ moves through the list · Delete removes the selected '
                  'dive from it',
                  size: 11,
                ),
            ],
          ),
        ),
      ),
    );
  }

  // The dives under their months, newest first as the list is: the first
  // month open, and the one of the dive selected; the others one line.
  Widget _foldedList() {
    final c = controller;
    final months = <String, List<int>>{};
    for (final (i, row) in c.rows.indexed) {
      (months[row.month] ??= []).add(i);
    }
    // A dive selected (a log opened, an arrow key) has its month opened
    // once; closed by hand after that, it stays closed.
    if (c.currentRow != _openedFor) {
      _openedFor = c.currentRow;
      if (c.currentRow >= 0 && c.currentRow < c.rows.length) {
        _monthOpen[c.rows[c.currentRow].month] = true;
      }
    }
    final first = months.keys.firstOrNull;
    bool open(String month) => _monthOpen[month] ?? month == first;
    // A month's line, or a dive's row in the list.
    final lines = <(String?, int)>[
      for (final MapEntry(key: month, value: dives) in months.entries) ...[
        (month, dives.length),
        if (open(month))
          for (final i in dives) (null, i),
      ],
    ];
    return ListView.builder(
      itemCount: lines.length,
      itemExtent: 28,
      itemBuilder: (context, at) {
        final (month, i) = lines[at];
        if (month != null) {
          return _monthLine(month, i, open: open(month));
        }
        final row = c.rows[i];
        final current = i == c.currentRow;
        return GestureDetector(
          onTap: () {
            _listFocus.requestFocus();
            c.select(i);
          },
          child: ColoredBox(
            color: current
                ? const Color(0x4700A6ED)
                : i.isOdd
                ? const Color(0xFF1A1A1A)
                : const Color(0xFF202020),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                spacing: 8,
                children: [
                  _cell(row.date, 78),
                  _cell(row.time, 40),
                  _cell(row.maxDepth, 54),
                  _cell(row.duration, 70),
                  Expanded(child: _cell(row.file, 100, color: mutedText)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _monthLine(String month, int dives, {required bool open}) =>
      GestureDetector(
        key: ValueKey('month $month'),
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _monthOpen[month] = !open),
        child: ColoredBox(
          color: const Color(0xFF2A2A2A),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              spacing: 4,
              children: [
                Icon(
                  open ? Icons.expand_more : Icons.chevron_right,
                  size: 18,
                  color: mutedText,
                ),
                Expanded(
                  child: Text(
                    month,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _textColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    '$dives dive${dives == 1 ? '' : 's'}',
                    style: const TextStyle(color: mutedText, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _diveCard() {
    final c = controller;
    final d = c.selected;
    final busy = c.busy;
    return SectionCard(
      children: [
        Row(
          children: [
            const Text(
              'DIVE',
              style: TextStyle(
                color: mutedText,
                fontSize: 12,
                letterSpacing: 1,
              ),
            ),
            const Spacer(),
            if (d != null) ...[
              _small(
                'Adjust time…',
                c.canAdjustTime && !busy ? _adjustTime : null,
                c.canAdjustTime
                    ? 'For a dive computer whose clock was wrong: set this '
                          "dive's real start time and time zone and save a "
                          'corrected copy of the log'
                    : 'Garmin FIT logs only',
              ),
              _small(
                'Merge…',
                c.canMerge && !busy ? _merge : null,
                c.canMerge
                    ? 'For a dive the computer split in two: join this dive '
                          'with the next one in the list into a single log'
                    : 'Garmin FIT, UDDF and Subsurface logs, when a later '
                          'dive of the same computer and format starts within '
                          "2 hours of this one's end in the list",
              ),
            ],
          ],
        ),
        Text(
          d?.title ??
              (c.loadingDive ? 'Reading the dive…' : 'No dive selected'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: _textColor,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
        if (d != null) DiveView(details: d),
      ],
    );
  }

  Widget _row(List<String> cells, {bool head = false}) => Row(
    children: [
      for (var i = 0; i < cells.length; i++)
        if (i == _columnWidths.length - 1)
          Expanded(child: _tableCell(cells[i], head))
        else
          SizedBox(width: _columnWidths[i], child: _tableCell(cells[i], head)),
    ],
  );

  Widget _tableCell(String text, bool head) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: _textColor,
      fontSize: 12,
      fontWeight: head ? FontWeight.bold : FontWeight.normal,
    ),
  );

  Widget _samplesCard() {
    final c = controller;
    final d = c.selected!;
    final rows = samplesOpen ? c.tableRows : const <List<String>>[];
    return SectionCard(
      children: [
        Row(
          children: [
            Text(
              'SAMPLES (${d.sampleCount})',
              style: const TextStyle(
                color: mutedText,
                fontSize: 12,
                letterSpacing: 1,
              ),
            ),
            const Spacer(),
            TextButton(
              onPressed: () => setState(() => samplesOpen = !samplesOpen),
              child: Text(samplesOpen ? 'Hide' : 'Show'),
            ),
          ],
        ),
        if (!samplesOpen)
          const MutedText(
            'Every sample as the overlays read it: time, depth, temperature, '
            "NDL, TTS, gas, PO2, a rebreather's setpoint, cells and circuit, "
            'and tank pressures.',
            size: 11,
          )
        else ...[
          Row(
            spacing: 8,
            children: [
              const Text('Filter:'),
              Expanded(
                child: TextField(
                  controller: _filter,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Type to filter samples...',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (text) => c.filterText = text,
                ),
              ),
              MutedText('${rows.length} shown', size: 11),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: _row(c.tableHeadings, head: true),
          ),
          SizedBox(
            height: 380,
            child: ListView.builder(
              itemCount: rows.length,
              itemExtent: 24,
              itemBuilder: (context, i) => ColoredBox(
                color: i.isEven
                    ? const Color(0xFF1A1A1A)
                    : const Color(0xFF141414),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: _row(rows[i]),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _adjustTime() async {
    final c = controller;
    await showDialog<void>(
      context: context,
      builder: (context) => _AdjustDialog(
        start: c.adjustStartText,
        offset: c.adjustOffsetText,
        save: (start, offset) =>
            c.adjustTime(start, offset, widget.dialogs.save),
      ),
    );
  }

  Future<void> _merge() async {
    final c = controller;
    await showDialog<void>(
      context: context,
      builder: (context) => MergeDialog(
        candidates: c.mergeCandidateLabels,
        garmin: c.mergeFormat == 'fit',
        save: (index, closeGap) =>
            c.mergeDives(index, closeGap, widget.dialogs.save),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          _topCard(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                _diveList(),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        _diveCard(),
                        if (controller.selected != null) _samplesCard(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// The frame of the two tools' dialogs: Save runs [onSave], whose error
/// keeps the dialog open with the error shown.
class _ToolDialog extends StatefulWidget {
  const _ToolDialog({
    required this.title,
    required this.children,
    required this.onSave,
  });

  final String title;
  final List<Widget> children;
  final Future<String> Function() onSave;

  @override
  State<_ToolDialog> createState() => _ToolDialogState();
}

class _ToolDialogState extends State<_ToolDialog> {
  String error = '';
  bool saving = false;

  Future<void> _save() async {
    setState(() => saving = true);
    final result = await widget.onSave();
    if (!mounted) {
      return;
    }
    if (result.isEmpty) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        saving = false;
        error = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            ...widget.children,
            if (error.isNotEmpty)
              Text(error, style: const TextStyle(color: _errorColor)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: saving ? null : _save, child: const Text('Save')),
    ],
  );
}

class _AdjustDialog extends StatefulWidget {
  const _AdjustDialog({
    required this.start,
    required this.offset,
    required this.save,
  });

  final String start;
  final String offset;
  final Future<String> Function(String start, String offset) save;

  @override
  State<_AdjustDialog> createState() => _AdjustDialogState();
}

class _AdjustDialogState extends State<_AdjustDialog> {
  late final start = TextEditingController(text: widget.start);
  late final offset = TextEditingController(text: widget.offset);

  @override
  void dispose() {
    start.dispose();
    offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ToolDialog(
    title: "Adjust the dive's time",
    onSave: () => widget.save(start.text, offset.text),
    children: [
      const Text(
        'For a dive computer whose clock was wrong before the dive. Enter '
        "when the dive really started, in the dive site's local time, and "
        "that place's time zone. Every sample moves by the same amount; the "
        'corrected log is saved as a new file and added to the list.',
      ),
      TextField(
        controller: start,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Start (local time)',
          hintText: 'YYYY-MM-DD HH:MM:SS',
        ),
      ),
      TextField(
        controller: offset,
        decoration: const InputDecoration(
          labelText: 'Time zone (UTC offset)',
          hintText: 'e.g. +07:00',
        ),
      ),
    ],
  );
}

/// The Merge dialog, the Log Viewer's on a computer and the Dives page's
/// on a phone ([kept]: the merged dive is kept in the app, spec §10.264).
class MergeDialog extends StatefulWidget {
  const MergeDialog({
    super.key,
    required this.candidates,
    required this.save,
    this.kept = false,
    this.garmin = true,
  });

  final List<String> candidates;
  final bool kept;

  /// A Garmin FIT log: what Garmin Connect makes of it is said.
  final bool garmin;
  final Future<String> Function(int candidate, bool closeGap) save;

  @override
  State<MergeDialog> createState() => MergeDialogState();
}

class MergeDialogState extends State<MergeDialog> {
  int candidate = 0;
  bool closeGap = false;

  @override
  Widget build(BuildContext context) => _ToolDialog(
    title: 'Merge two dives into one',
    onSave: () => widget.save(candidate, closeGap),
    children: [
      Text(
        'For a dive your computer split in two (a short surface stop ended '
        'one log and started another). The selected dive and the one chosen '
        'below are saved as a single ${widget.garmin ? 'Garmin log' : 'log in their format'} that starts with the first '
        'and ends with the second, with the gases and tank readings of both; '
        '${widget.kept ? 'it is listed in their place. The two logs are kept '
                  'in the app and come back if you delete the merged one.' : 'the original files are kept.'}',
      ),
      DropdownButtonFormField<int>(
        initialValue: candidate,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Merge with'),
        items: [
          for (var i = 0; i < widget.candidates.length; i++)
            DropdownMenuItem(value: i, child: Text(widget.candidates[i])),
        ],
        onChanged: (v) => setState(() => candidate = v ?? 0),
      ),
      const MutedText('The time between the dives'),
      RadioGroup<bool>(
        groupValue: closeGap,
        onChanged: (v) => setState(() => closeGap = v ?? false),
        child: const Column(
          children: [
            RadioListTile<bool>(
              value: false,
              title: Text(
                'Keep the real times - the surface interval is filled with the '
                "first dive's last sample, so photos and videos from both "
                'dives still match the log',
              ),
            ),
            RadioListTile<bool>(
              value: true,
              title: Text(
                'Close the gap - the second dive moves back to follow the '
                'first without a break (one continuous dive; its photos and '
                'videos no longer match)',
              ),
            ),
          ],
        ),
      ),
      if (!widget.kept && widget.garmin)
        const MutedText(
          'Garmin Connect takes the merged log for the first dive, so delete '
          'both original dives there before uploading it.',
        ),
    ],
  );
}
