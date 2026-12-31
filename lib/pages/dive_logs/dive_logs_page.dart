/// The Dive Logs page (spec §12.3; on the desktop too since §10.57): logs
/// picked with the document picker (a Garmin "Export Original" zip too),
/// or on a computer dropped on the page, kept in the app, their dives
/// listed, a log removed or all of them, the tank sensors named; and how to get the logs off Garmin Connect and
/// Shearwater Cloud.
library;

import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/garmin/garmin_personal.dart';
import 'package:uwmedia_app/core/model/dive_choice.dart';
import 'package:uwmedia_app/core/model/log_source.dart';
import 'package:uwmedia_app/core/pages/display_paths.dart';
import 'package:uwmedia_app/core/pages/log_reading.dart';
import 'package:uwmedia_app/core/units/units.dart' as u;
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/core/util/py_strftime.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/divecomputer/ble_link.dart';
import 'package:uwmedia_app/engine/divecomputer/dive_computer_fetch.dart';
import 'package:uwmedia_app/engine/file_picks.dart' as fs;
import 'package:uwmedia_app/engine/garmin_client.dart';
import 'package:uwmedia_app/engine/garmin_fetch.dart';
import 'package:uwmedia_app/engine/keep_awake.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/engine/subsurface_cloud.dart';
import 'package:uwmedia_app/pages/shared/logs_folder.dart';
import 'package:uwmedia_app/pages/shared/tank_names.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

const _garminUrl = 'https://connect.garmin.com/';

/// What the list says of one kept log: Garmin's name of the dive first
/// when the log was fetched from there, else the file. (No dive number:
/// the computer's own count is not the one Garmin shows, spec §10.128.)
String logTitle(String file, Map<String, String> garminNames) =>
    garminNames[file] ?? file;

const _shearwaterUrl = 'https://shearwater.com/pages/shearwater-cloud';

/// The page's state: the kept logs and their dives.
class DiveLogsController extends ChangeNotifier {
  DiveLogsController({
    required this.store,
    required this.tanks,
    this.onChanged,
    SecretStore? secrets,
    GarminClient? garmin,
    SubsurfaceCloud? cloud,
    this.radio,
    this.download,
    this.jobs,
  }) : secrets = secrets ?? MemorySecretStore(),
       garmin = garmin ?? GarminClient(),
       cloud = cloud ?? SubsurfaceCloud();

  /// Subsurface's cloud (spec §10.170).
  final SubsurfaceCloud cloud;

  /// The radio to the dive computers near; `null` where there is none.
  final DiveComputerRadio? radio;

  /// A test's own download in place of libdivecomputer's.
  final DownloadMaker? download;

  /// Where a download that goes on is said to be, for the app that is
  /// closed meanwhile (spec §10.157).
  final RunningJobs? jobs;

  final SecretStore secrets;
  final GarminClient garmin;

  final LogStore store;
  final TankConfig Function() tanks;

  /// Told when the kept logs changed here (imported, removed).
  final VoidCallback? onChanged;

  List<DiveSummary> dives = [];

  /// Which log counts where two computers logged one dive (spec
  /// §10.129), and what that says of [dives].
  DiveChoice choice = const DiveChoice();
  DiveChoices choices = (others: const [], lost: const {});

  void _choose() {
    choices = chooseDives([
      for (final dive in dives)
        (
          file: dive.file,
          start: dive.start,
          seconds: dive.seconds,
          device: dive.device,
        ),
    ], choice);
  }

  /// The computers of the kept logs in the user's order, those outside
  /// it after it by name.
  List<String> get computers {
    final seen = <String, String>{};
    for (final dive in dives) {
      if (deviceKey(dive.device).isNotEmpty) {
        seen.putIfAbsent(deviceKey(dive.device), () => dive.device);
      }
    }
    final ordered = <String>[];
    for (final device in choice.prefer) {
      final name = seen.remove(deviceKey(device));
      if (name != null) {
        ordered.add(name);
      }
    }
    return [...ordered, ...seen.values.toList()..sort()];
  }

  void _keepChoice(DiveChoice changed, String said) {
    choice = changed;
    try {
      writeDiveChoice(store.folder.path, changed);
      status = said;
    } on FileSystemException catch (e) {
      status = 'The choice could not be kept: ${e.message}';
    }
    AppLog.note('Dive Logs', status);
    _choose();
    onChanged?.call();
    notifyListeners();
  }

  /// [device] moved one place up ([by] -1) or down (1) in the order;
  /// the order as shown is the one in force from then on.
  void moveComputer(String device, int by) {
    final order = computers;
    final at = order.indexOf(device);
    final to = at + by;
    if (at < 0 || to < 0 || to >= order.length) {
      return;
    }
    order
      ..removeAt(at)
      ..insert(to, device);
    _keepChoice(
      choice.withOrder(prefer: order),
      'Where two computers logged a dive, ${order.first} counts first.',
    );
  }

  /// The order dropped: the richer log counts again.
  void clearComputerOrder() => _keepChoice(
    choice.withOrder(prefer: const []),
    'No order among the computers.',
  );

  /// The sources of the kept logs in the user's order, those outside it
  /// after it in [LogSource]'s own order (spec §10.280).
  List<LogSource> get sources {
    final here = {for (final dive in dives) logSourceOf(dive.file)};
    final ordered = <LogSource>[];
    for (final id in choice.sources) {
      final source = LogSource.byId(id);
      if (source != null && here.remove(source)) {
        ordered.add(source);
      }
    }
    return [
      ...ordered,
      for (final source in LogSource.values)
        if (here.contains(source)) source,
    ];
  }

  /// [source] moved [by] places in the order, which is then in force.
  void moveSource(LogSource source, int by) {
    final order = sources;
    final at = order.indexOf(source);
    final to = at + by;
    if (at < 0 || to < 0 || to >= order.length) {
      return;
    }
    order
      ..removeAt(at)
      ..insert(to, source);
    _keepChoice(
      choice.withOrder(sources: [for (final s in order) s.id]),
      'Where a dive came more than one way, ${order.first.label} counts '
      'first.',
    );
  }

  /// The order of the sources dropped.
  void clearSourceOrder() => _keepChoice(
    choice.withOrder(sources: const []),
    'No order among the sources.',
  );

  /// The dive at [index] of [dives] counts, whatever the order says, and
  /// not the same dive's other logs.
  void useDive(int index) {
    final dive = dives[index];
    final use = {...choice.use}
      ..removeAll([
        for (final other in choices.others[index])
          diveChoiceKey(dives[other].file, dives[other].start),
      ])
      ..add(diveChoiceKey(dive.file, dive.start));
    _keepChoice(
      choice.withUse(use),
      'This dive is taken from ${logTitle(dive.file, garminNames)}.',
    );
  }

  /// The dive at [index] starts at [start] (spec §10.153): its log
  /// stays as the computer wrote it, and every page takes the dive at
  /// this time. Its start as logged puts it back.
  Future<void> setDiveStart(int index, DateTime start) async {
    final dive = dives[index];
    store.setDiveTime(dive.file, dive.logged, start.difference(dive.logged));
    status = start == dive.logged
        ? 'The dive starts at the computer\'s time again.'
        : 'The dive now starts at ${pyStrftime(start, '%Y-%m-%d %H:%M')}.';
    AppLog.note('Dive Logs', '${dive.file}: $status');
    onChanged?.call();
    await load();
  }

  /// The choice by hand for the dive at [index] dropped.
  void unuseDive(int index) {
    final dive = dives[index];
    _keepChoice(
      choice.withUse(
        {...choice.use}..remove(diveChoiceKey(dive.file, dive.start)),
      ),
      'The choice by hand is dropped.',
    );
  }

  /// Whether the dive at [index] is one a run takes: not put aside by
  /// the choice, and no copy of a richer log (unless the choice put that
  /// one aside).
  bool counts(int index) {
    if (choices.lost.containsKey(index)) {
      return false;
    }
    final copyOf = dives[index].copyOf;
    return copyOf == null ||
        choices.others[index].any(
          (o) => dives[o].file == copyOf && choices.lost.containsKey(o),
        );
  }

  /// Whether the dive at [index] was chosen by hand.
  bool usedByHand(int index) =>
      choice.use.contains(diveChoiceKey(dives[index].file, dives[index].start));

  /// Garmin's name of each fetched dive, by its log file.
  Map<String, String> garminNames = {};

  /// Whether a Garmin key is kept; `null` until the store has answered.
  bool? garminKeySet;

  /// A fetch from Garmin goes on, and what it is at.
  bool fetching = false;
  String garminStatus = '';
  bool _stopFetch = false;
  List<String> warnings = [];
  String status = '';
  bool busy = false;
  bool _disposed = false;
  int _loads = 0;

  /// How far a first read of new logs is: how many of how many (none
  /// while nothing new is read).
  int readDone = 0;
  int readTotal = 0;
  final Stopwatch _readWatch = Stopwatch();

  /// What the page says of a first read of new logs; `null` when none
  /// goes on (spec §10.132).
  String? get readingText => busy && readTotal > 0
      ? logReadingText(readDone, readTotal, _readWatch.elapsed)
      : null;

  /// How much of it is done, 0 to 1; `null` when none goes on.
  double? get readFraction =>
      busy && readTotal > 0 ? readDone / readTotal : null;

  /// The dives of the kept logs, read off the UI isolate. [quietly]:
  /// what another page changed is taken in with the list as it is until
  /// then, with nothing said of a reading.
  Future<void> load({bool quietly = false}) async {
    final ticket = ++_loads;
    busy = busy || !quietly;
    readDone = 0;
    readTotal = 0;
    notifyListeners();
    final folder = store.folder.path;
    final config = tanks();
    // On other isolates, the logs not yet known several at once.
    final LogSummaries read = await store.summariesOffThread(
      config,
      onProgress: (done, total) {
        if (_disposed || ticket != _loads) {
          return;
        }
        if (readTotal == 0) {
          _readWatch
            ..reset()
            ..start();
        }
        readDone = done;
        readTotal = total;
        notifyListeners();
      },
    );
    _readWatch.stop();
    // A later load (a log opened meanwhile) has the newer list.
    if (_disposed || ticket != _loads) {
      return;
    }
    dives = read.dives..sort((a, b) => b.start.compareTo(a.start));
    garminNames = store.garminNames();
    choice = diveChoiceIn(folder);
    _choose();
    if (read.warnings.join() != warnings.join()) {
      for (final warning in read.warnings) {
        AppLog.note('Dive Logs', warning);
      }
    }
    warnings = read.warnings;
    busy = false;
    notifyListeners();
  }

  /// The dive computers found near, while looking and after.
  List<FoundComputer> nearby = [];

  /// Looking for dive computers, or downloading from one.
  bool looking = false;
  bool downloading = false;
  String computerStatus = '';
  StreamSubscription<FoundComputer>? _scan;
  Timer? _scanEnd;
  DiveComputerFetch? _fetch;

  /// How long a look for dive computers goes on.
  static const lookFor = Duration(seconds: 30);

  /// Looks for dive computers near, for [lookFor] or until
  /// [stopLooking].
  void lookForComputers() {
    final radio = this.radio;
    if (radio == null || looking || downloading) {
      return;
    }
    nearby = [];
    looking = true;
    computerStatus = 'Searching - keep dive computer on and close.';
    notifyListeners();
    _scan = radio.scan().listen(
      (found) {
        if (nearby.every((c) => c.id != found.id)) {
          nearby = [...nearby, found];
          notifyListeners();
        }
      },
      onError: (Object e) {
        _endLook();
        computerStatus = '$e';
        notifyListeners();
      },
    );
    _scanEnd = Timer(lookFor, stopLooking);
  }

  void _endLook() {
    _scanEnd?.cancel();
    _scanEnd = null;
    unawaited(_scan?.cancel());
    _scan = null;
    looking = false;
  }

  /// The look ended.
  void stopLooking() {
    if (!looking) {
      return;
    }
    _endLook();
    computerStatus = nearby.isEmpty
        ? 'No dive computer found. Is it in its Bluetooth mode?'
        : '';
    notifyListeners();
  }

  /// The dives of [computer] that are not here yet downloaded and kept;
  /// every dive it has with [all].
  Future<void> downloadFrom(FoundComputer computer, {bool all = false}) async {
    final radio = this.radio;
    if (radio == null || downloading) {
      return;
    }
    _endLook();
    downloading = true;
    notifyListeners();
    final fetch = _fetch = DiveComputerFetch(
      radio: radio,
      store: store,
      download: download,
    );
    final job = jobs?.begin(
      'Dive computer download',
      stop: () async => stopDownload(),
    );
    // The screen kept on, as for a run: a phone that locks itself stops
    // the download (on an iPhone the app is then put aside).
    final done = await withScreenOn(
      () => fetch.run(
        computer,
        all: all,
        onStatus: (text) {
          computerStatus = text;
          notifyListeners();
        },
        // Into the app's log, for a report of a try that did not work.
        onLog: (line) => AppLog.note('Dive Logs', line),
      ),
      onStop: () async => stopDownload(),
    );
    jobs?.end(job);
    _fetch = null;
    downloading = false;
    computerStatus = done.summary(computer.name);
    AppLog.note('Dive Logs', computerStatus);
    if (done.kept.isNotEmpty) {
      onChanged?.call();
      await load();
    } else {
      notifyListeners();
    }
  }

  /// The download that goes on ended; what came stays.
  void stopDownload() {
    _fetch?.cancel();
    computerStatus = 'Stopping…';
    notifyListeners();
  }

  /// Whether a Garmin key is kept, asked of the system's store.
  Future<void> loadGarminKey() async {
    try {
      garminKeySet = (await secrets.read(garminKeySecret)) != null;
    } on SecretStoreException {
      // Said when a key is to be kept, not on every visit to the page.
      garminKeySet = false;
    }
    notifyListeners();
  }

  /// [key] tried at Garmin and, when it is taken, kept in the system's
  /// store.
  Future<void> saveGarminKey(String key) async {
    if (fetching || key.trim().isEmpty) {
      return;
    }
    fetching = true;
    garminStatus = 'Asking Garmin…';
    notifyListeners();
    try {
      await garmin.token(key);
      await secrets.write(garminKeySecret, key.trim());
      garminKeySet = true;
      garminStatus =
          'Garmin took the key. It is kept in this '
          'system\'s store for secrets, not in the settings.';
      AppLog.note('Dive Logs', 'A Garmin key was set.');
    } on GarminException catch (e) {
      garminStatus = e.message;
    } on SecretStoreException catch (e) {
      garminStatus =
          'Garmin took the key, but it could not be kept: '
          '${e.message}';
    }
    fetching = false;
    notifyListeners();
  }

  /// The kept key forgotten.
  Future<void> forgetGarminKey() async {
    try {
      await secrets.delete(garminKeySecret);
      garminKeySet = false;
      garminStatus =
          'The key is forgotten here. It still works at '
          'Garmin until you delete it there.';
      AppLog.note('Dive Logs', 'The Garmin key was forgotten.');
    } on SecretStoreException catch (e) {
      garminStatus = e.message;
    }
    notifyListeners();
  }

  /// How far back "Fetch from Garmin" goes; the choice is remembered.
  GarminPeriod get garminPeriod => _garminPeriod ??= store.garminPeriod;
  set garminPeriod(GarminPeriod period) {
    _garminPeriod = period;
    store.garminPeriod = period;
    notifyListeners();
  }

  GarminPeriod? _garminPeriod;

  /// The dives Garmin has that are not kept yet (of [garminPeriod]),
  /// fetched and kept.
  Future<void> fetchGarmin() async {
    if (fetching) {
      return;
    }
    fetching = true;
    _stopFetch = false;
    garminStatus = 'Asking Garmin for the list of dives…';
    notifyListeners();
    GarminFetched? done;
    try {
      final key = await secrets.read(garminKeySecret);
      if (key == null) {
        garminKeySet = false;
        garminStatus = 'No Garmin key is set.';
      } else {
        done = await fetchGarminDives(
          client: garmin,
          key: key,
          store: store,
          since: garminPeriod.since(naiveNow()),
          stop: () => _stopFetch || _disposed,
          onProgress: (i, total) {
            garminStatus = 'Fetching dive ${i + 1} of $total…';
            // A fetch of thousands goes on for hours: the list fills in
            // as it goes (spec §10.132).
            if (i > 0 && i % garminListEvery == 0) {
              unawaited(load());
            }
            notifyListeners();
          },
          onWaiting: (i, total, seconds) {
            garminStatus =
                'Garmin asks to wait: going on with dive ${i + 1} of '
                '$total in $seconds s…';
            notifyListeners();
          },
          pause: garminPauseForTests ?? garminPause,
        );
        garminStatus = done.summary;
        AppLog.note('Dive Logs', 'Garmin: ${done.summary}');
      }
    } on SecretStoreException catch (e) {
      garminStatus = e.message;
    }
    fetching = false;
    if (done != null) {
      if (done.kept.isNotEmpty) {
        onChanged?.call();
      }
      // Also when nothing was fetched: the names may have changed.
      await load();
    } else {
      notifyListeners();
    }
  }

  // -- Subsurface's cloud (spec §10.170) ---------------------------------

  /// The mail address of the account of Subsurface's cloud that is kept;
  /// `null` when none is, or until the store has answered.
  String? cloudMail;

  /// What the card says of the last thing asked of the cloud.
  String cloudStatus = '';

  /// The fetch that goes on is the cloud's, which cannot be stopped: the
  /// Garmin button does not turn into Stop for it.
  bool cloudFetching = false;

  /// Whether an account is kept, asked of the system's store.
  Future<void> loadCloudAccount() async {
    try {
      final mail = await secrets.read(subsurfaceCloudMailSecret);
      final password = await secrets.read(subsurfaceCloudPasswordSecret);
      cloudMail = mail != null && password != null ? mail : null;
    } on SecretStoreException {
      cloudMail = null;
    }
    notifyListeners();
  }

  /// The log of Subsurface's cloud as it is there now, kept in the app
  /// in place of the one fetched before. With [mail] and [password] the
  /// account they name is asked and, when the cloud takes them, kept in
  /// the system's store for secrets; without them the account kept is
  /// asked. The app only reads from the cloud.
  Future<void> fetchCloud({String? mail, String? password}) async {
    if (fetching) {
      return;
    }
    fetching = true;
    cloudFetching = true;
    cloudStatus = "Asking Subsurface's cloud…";
    notifyListeners();
    var changed = false;
    try {
      final given = mail != null && password != null;
      final account = given
          ? mail
          : await secrets.read(subsurfaceCloudMailSecret);
      final secret = given
          ? password
          : await secrets.read(subsurfaceCloudPasswordSecret);
      if (account == null || secret == null) {
        cloudMail = null;
        cloudStatus = "No account of Subsurface's cloud is set.";
      } else {
        final log = await cloud.fetch(account, secret);
        if (given) {
          await secrets.write(
            subsurfaceCloudMailSecret,
            subsurfaceCloudAccount(account),
          );
          await secrets.write(subsurfaceCloudPasswordSecret, secret);
          cloudMail = subsurfaceCloudAccount(account);
          AppLog.note('Dive Logs', "An account of Subsurface's cloud was set.");
        }
        store.keepText(subsurfaceCloudLogName, log.ssrf);
        changed = true;
        cloudStatus = log.dives == 0
            ? "Subsurface's cloud has no dives in this account."
            : "${log.dives} ${log.dives == 1 ? 'dive' : 'dives'} from "
                  "Subsurface's cloud, kept as \"$subsurfaceCloudLogName\". "
                  'A dive that is here from another log too is shown once.';
        AppLog.note('Dive Logs', "Subsurface's cloud: ${log.dives} dives.");
      }
    } on SubsurfaceCloudException catch (e) {
      cloudStatus = e.message;
    } on SecretStoreException catch (e) {
      cloudStatus = e.message;
    } on FileSystemException catch (e) {
      cloudStatus = 'The log could not be kept (${e.message}).';
    }
    fetching = false;
    cloudFetching = false;
    if (changed) {
      onChanged?.call();
      await load();
    } else {
      notifyListeners();
    }
  }

  /// The account taken out of the system's store. The log fetched from
  /// it stays until it is removed as any log is.
  Future<void> forgetCloudAccount() async {
    try {
      await secrets.delete(subsurfaceCloudMailSecret);
      await secrets.delete(subsurfaceCloudPasswordSecret);
      cloudMail = null;
      cloudStatus =
          'The account is forgotten here. The dives fetched from it stay '
          'until you remove their log.';
      AppLog.note(
        'Dive Logs',
        "The account of Subsurface's cloud was forgotten.",
      );
    } on SecretStoreException catch (e) {
      cloudStatus = e.message;
    }
    notifyListeners();
  }

  /// The fetch that goes on ended after the dive it is at.
  void stopGarminFetch() {
    _stopFetch = true;
    garminStatus = 'Stopping…';
    notifyListeners();
  }

  /// What was dropped on the page: the files as they are, a folder's
  /// logs (not its subfolders'), then [import].
  Future<void> drop(List<String> paths) async {
    final files = <String>[];
    for (final path in paths) {
      if (FileSystemEntity.isDirectorySync(path)) {
        try {
          files.addAll(logFilesIn(path));
        } on FileSystemException {
          // An unreadable folder gives no logs.
        }
      } else {
        files.add(path);
      }
    }
    if (files.isEmpty) {
      status = 'No dive logs among what was dropped.';
      notifyListeners();
      return;
    }
    await import(files);
  }

  /// The picked files copied in, then the list read again.
  Future<void> import(List<String> paths) async {
    if (paths.isEmpty) {
      return;
    }
    status = importSummary(store.import(paths));
    // Into the app's log (spec §10.76), with the files picked.
    AppLog.note('Dive Logs', '${paths.map(p.basename).join(', ')}: $status');
    onChanged?.call();
    await load();
  }

  /// The log file [name] and its dives removed.
  Future<void> remove(String name) async {
    store.remove(name);
    status = 'Removed $name.';
    AppLog.note('Dive Logs', status);
    onChanged?.call();
    await load();
  }

  /// Every kept log removed (spec §10.139): the settings stay.
  Future<void> removeAll() async {
    try {
      final count = store.removeAll();
      status = count == 1 ? 'Deleted 1 dive log.' : 'Deleted $count dive logs.';
    } on FileSystemException catch (e) {
      status = 'Not every dive log could be deleted: ${e.message}';
    }
    AppLog.note('Dive Logs', status);
    onChanged?.call();
    await load();
  }

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _endLook();
    _fetch?.cancel();
    super.dispose();
  }
}

/// The page's file picker, so that a test can answer for it.
abstract interface class DiveLogsDialogs {
  Future<List<String>> pickLogs();
}

class SystemDiveLogsDialogs implements DiveLogsDialogs {
  const SystemDiveLogsDialogs();

  @override
  Future<List<String>> pickLogs() async => [
    for (final file in await fs.openFiles()) file.path,
  ];
}

class DiveLogsPage extends StatefulWidget {
  const DiveLogsPage({
    super.key,
    required this.services,
    this.dialogs = const SystemDiveLogsDialogs(),
  });

  final AppServices services;
  final DiveLogsDialogs dialogs;

  @override
  State<DiveLogsPage> createState() => _DiveLogsPageState();
}

class _DiveLogsPageState extends State<DiveLogsPage> {
  // Files dragged over the page.
  bool _dragging = false;

  late final controller = DiveLogsController(
    store: widget.services.logStore,
    tanks: () => widget.services.config.tankConfig().tanks,
    onChanged: _changedHere,
    secrets: widget.services.secrets,
    garmin: widget.services.garmin,
    radio: widget.services.diveComputers,
    jobs: widget.services.jobs,
  );

  // The kept logs changed on this page, which lists them again itself.
  bool _changingHere = false;

  void _changedHere() {
    _changingHere = true;
    widget.services.keptLogsRevision.value++;
    _changingHere = false;
  }

  // They changed on another page (a dive fetched from Garmin on the
  // Color page): listed again, with the computers' order (spec §10.245).
  void _changedElsewhere() {
    if (!_changingHere) {
      controller.load(quietly: true);
    }
  }

  final _garminKey = TextEditingController();
  final _cloudMail = TextEditingController();
  final _cloudPassword = TextEditingController();

  /// The tank sensors' names (here since 2026-11-30, from the Settings
  /// and Advanced pages: spec §10.139).
  late final _tanks = TankNamesEditor(config: widget.services.config);

  // The sensors of the dive logs the app keeps (spec §10.104).
  Future<void> _tankNames() async {
    _tanks.open();
    unawaited(_tanks.readKept(widget.services.logStore.folder.path));
    await showDialog<void>(
      context: context,
      builder: (context) => TankNamesDialog(
        editor: _tanks,
        units: u.normalizeUnits(widget.services.config.settings()['units']),
        onSaved: widget.services.tankNamesSaved,
      ),
    );
  }

  Widget _tankSensors() => SectionCard(
    title: 'Tank sensors',
    children: [
      const MutedText(
        'Name your Garmin tank sensors and set their order: an '
        "overlay's primary tank is the first one listed that the dive has.",
        size: 13,
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          onPressed: _tankNames,
          child: const Text('Tank Sensor Names…'),
        ),
      ),
    ],
  );

  // The start of the dive at [index] set by hand: an hour either way (a
  // summer time the computer was not set to), or a date and a time.
  Future<void> _setStart(int index) async {
    final dive = controller.dives[index];
    var start = dive.start;
    String text(DateTime t) => pyStrftime(t, '%Y-%m-%d %H:%M');
    final chosen = await showDialog<DateTime>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          void moveBy(Duration by) => setState(() => start = start.add(by));
          return AlertDialog(
            title: const Text('Start of the dive'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MutedText('The computer logged ${text(dive.logged)}', size: 13),
                const SizedBox(height: 12),
                Text(
                  text(start),
                  key: const ValueKey('dive start'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      key: const ValueKey('dive start earlier'),
                      onPressed: () => moveBy(const Duration(hours: -1)),
                      child: const Text('−1 h'),
                    ),
                    OutlinedButton(
                      key: const ValueKey('dive start later'),
                      onPressed: () => moveBy(const Duration(hours: 1)),
                      child: const Text('+1 h'),
                    ),
                    TextButton(
                      key: const ValueKey('dive start date'),
                      onPressed: () async {
                        final day = await showDatePicker(
                          context: context,
                          initialDate: DateTime(
                            start.year,
                            start.month,
                            start.day,
                          ),
                          firstDate: DateTime(1990),
                          lastDate: DateTime(2100),
                        );
                        if (day != null) {
                          setState(
                            () => start = naive(
                              day.year,
                              day.month,
                              day.day,
                              start.hour,
                              start.minute,
                              start.second,
                            ),
                          );
                        }
                      },
                      child: const Text('Date…'),
                    ),
                    TextButton(
                      key: const ValueKey('dive start time'),
                      onPressed: () async {
                        final time = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(
                            hour: start.hour,
                            minute: start.minute,
                          ),
                        );
                        if (time != null) {
                          setState(
                            () => start = naive(
                              start.year,
                              start.month,
                              start.day,
                              time.hour,
                              time.minute,
                              start.second,
                            ),
                          );
                        }
                      },
                      child: const Text('Time…'),
                    ),
                  ],
                ),
                if (start != dive.logged)
                  TextButton(
                    key: const ValueKey('dive start logged'),
                    onPressed: () => setState(() => start = dive.logged),
                    child: const Text('Back to the computer\'s time'),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                key: const ValueKey('dive start save'),
                onPressed: () => Navigator.pop(context, start),
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    if (chosen != null && chosen != dive.start) {
      await controller.setDiveStart(index, chosen);
    }
  }

  // Every kept log deleted, once the user says so.
  Future<void> _deleteAll() async {
    final count = controller.store.files().length;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete all dive logs?'),
        content: Text(
          'Delete all $count dive log${count == 1 ? '' : 's'} kept in the '
          'app? This cannot be undone. The Garmin key, the tank sensor '
          'names and the order of computers are kept, and the logs can '
          'be fetched or imported again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete all'),
          ),
        ],
      ),
    );
    if (sure ?? false) {
      await controller.removeAll();
    }
  }

  @override
  void initState() {
    super.initState();
    final services = widget.services;
    if (services.logsRevision.value > 0) {
      controller.status = services.logsMessage;
    }
    services.logsRevision.addListener(_opened);
    services.keptLogsRevision.addListener(_changedElsewhere);
    controller.load();
    controller.loadGarminKey();
    controller.loadCloudAccount();
  }

  // Logs opened with UWMedia were kept: listed again, and what was kept
  // said.
  void _opened() {
    controller.status = widget.services.logsMessage;
    controller.load();
  }

  @override
  void dispose() {
    widget.services.logsRevision.removeListener(_opened);
    widget.services.keptLogsRevision.removeListener(_changedElsewhere);
    controller.dispose();
    _garminKey.dispose();
    _cloudMail.dispose();
    _cloudPassword.dispose();
    _tanks.dispose();
    super.dispose();
  }

  // The dive-logs folder a desktop user had set before the logs were
  // kept in the app: its logs imported, or the offer put away.
  Future<void> _importFolder(String folder) async {
    List<String> files;
    try {
      files = logFilesIn(folder);
    } on FileSystemException {
      files = const [];
    }
    if (files.isEmpty) {
      answerLogsFolderOffer(widget.services.config, folder);
      setState(() => controller.status = 'No dive logs found in $folder.');
      return;
    }
    // Answered once the logs are in: an import that fails leaves the
    // offer standing.
    await controller.import(files);
    if (mounted) {
      setState(() => answerLogsFolderOffer(widget.services.config, folder));
    }
  }

  Widget _folderOffer(String folder) => SectionCard(
    title: 'Your dive-logs folder',
    children: [
      Text(
        'The app now reads only the dive logs kept here, not the folder '
        '${contractHomePath(folder, widget.services.home) ?? folder}. '
        'Import that folder\'s logs? They are copied; the folder is left '
        'as it is.',
        style: const TextStyle(fontSize: 13),
      ),
      Wrap(
        spacing: 8,
        children: [
          FilledButton(
            onPressed: () => _importFolder(folder),
            child: const Text('Import its logs'),
          ),
          TextButton(
            onPressed: () => setState(
              () => answerLogsFolderOffer(widget.services.config, folder),
            ),
            child: const Text('Not now'),
          ),
        ],
      ),
    ],
  );

  Future<void> _open(String url) async {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Widget? _offer() {
    final folder = logsFolderToOffer(widget.services.config);
    return folder == null ? null : _folderOffer(folder);
  }

  Widget _recipe(String title, List<String> steps, String url, String link) =>
      SectionCard(
        title: title,
        children: [
          for (final (i, step) in steps.indexed)
            Text('${i + 1}. $step', style: const TextStyle(fontSize: 13)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: () => _open(url), child: Text(link)),
          ),
        ],
      );

  // A dive computer over Bluetooth: a look around, the computers found,
  // a download from one.
  Widget _diveComputers(DiveLogsController c) => SectionCard(
    title: 'From the dive computer, over Bluetooth',
    children: [
      const Text(
        'Shearwater, Heinrichs Weikamp, Suunto, Scubapro, Mares and other '
        'computers with Bluetooth.\nSet the computer in Bluetooth mode.',
        style: TextStyle(fontSize: 13),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (c.downloading)
            OutlinedButton(
              key: const ValueKey('computer stop'),
              onPressed: c.stopDownload,
              child: const Text('Stop'),
            )
          else if (c.looking)
            OutlinedButton(
              key: const ValueKey('computer look stop'),
              onPressed: c.stopLooking,
              child: const Text('Stop looking'),
            )
          else
            FilledButton(
              key: const ValueKey('computer look'),
              onPressed: c.lookForComputers,
              child: const Text('Look for dive computers'),
            ),
        ],
      ),
      if (c.looking || c.downloading) const LinearProgressIndicator(),
      for (final computer in c.nearby)
        Row(
          children: [
            Expanded(
              child: Text(
                '${computer.name} · ${computer.model.vendor}',
                style: const TextStyle(fontSize: 13),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              key: ValueKey('computer all ${computer.id}'),
              onPressed: c.downloading
                  ? null
                  : () => c.downloadFrom(computer, all: true),
              child: const Text('All dives'),
            ),
            FilledButton.tonal(
              key: ValueKey('computer download ${computer.id}'),
              onPressed: c.downloading ? null : () => c.downloadFrom(computer),
              child: const Text('Download'),
            ),
          ],
        ),
      if (c.computerStatus.isNotEmpty) MutedText(c.computerStatus, size: 13),
    ],
  );

  // Garmin's key: its field until one is kept, then a way to forget it.
  // The fetch itself is beside "Import logs…".
  Widget _garmin(DiveLogsController c) => SectionCard(
    title: 'Garmin, fetched by the app',
    children: [
      if (c.garminKeySet ?? false) ...[
        const Text(
          'A key for your Garmin account is kept: "Fetch from Garmin" at '
          'the top fetches the dives that are not here yet, and the names '
          'you gave them there. The app only reads from Garmin.',
          style: TextStyle(fontSize: 13),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('garmin forget'),
            onPressed: c.fetching ? null : c.forgetGarminKey,
            child: const Text('Forget the key'),
          ),
        ),
      ] else ...[
        const Text(
          'With a key of your own from Garmin Connect, the app fetches '
          'your dives itself. Make one there (Settings, Personal API key) '
          'and paste it here. The app only reads from Garmin.',
          style: TextStyle(fontSize: 13),
        ),
        TextField(
          key: const ValueKey('garmin key'),
          controller: _garminKey,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Garmin Personal API key',
            isDense: true,
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              key: const ValueKey('garmin save'),
              onPressed: c.fetching
                  ? null
                  : () async {
                      await c.saveGarminKey(_garminKey.text);
                      if (c.garminKeySet ?? false) {
                        _garminKey.clear();
                      }
                    },
              child: const Text('Use this key'),
            ),
            TextButton(
              onPressed: () => _open(garminPersonalKeyPage),
              child: const Text('Make a key at Garmin'),
            ),
          ],
        ),
        if (c.garminStatus.isNotEmpty) MutedText(c.garminStatus, size: 13),
      ],
    ],
  );

  // Subsurface's cloud (spec §10.170): the account's mail address and
  // password once, then a fetch at a press.
  Widget _subsurfaceCloud(DiveLogsController c) => SectionCard(
    title: "Subsurface's cloud",
    children: [
      if (c.cloudMail case final mail?) ...[
        Text(
          'The account $mail is kept: "Fetch from Subsurface" at the top '
          "brings the log as it is in Subsurface's cloud now, in place of "
          'the one fetched before. The app only reads from the cloud.',
          style: const TextStyle(fontSize: 13),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('subsurface forget'),
            onPressed: c.fetching ? null : c.forgetCloudAccount,
            child: const Text('Forget the account'),
          ),
        ),
      ] else ...[
        const Text(
          'If you keep your log in Subsurface with "Cloud storage", the '
          'app fetches it from there: the mail address and the password '
          'of that account. They are kept in this system\'s store for '
          'secrets, not in the settings. The app only reads from the '
          'cloud.',
          style: TextStyle(fontSize: 13),
        ),
        TextField(
          key: const ValueKey('subsurface mail'),
          controller: _cloudMail,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'Mail address',
            isDense: true,
          ),
        ),
        TextField(
          key: const ValueKey('subsurface password'),
          controller: _cloudPassword,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Password',
            isDense: true,
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const ValueKey('subsurface sign in'),
            onPressed: c.fetching
                ? null
                : () async {
                    await c.fetchCloud(
                      mail: _cloudMail.text,
                      password: _cloudPassword.text,
                    );
                    if (c.cloudMail != null) {
                      _cloudMail.clear();
                      _cloudPassword.clear();
                    }
                  },
            child: const Text('Fetch the log'),
          ),
        ),
      ],
      // With an account kept it is said at the top, by the button.
      if (c.cloudMail == null && c.cloudStatus.isNotEmpty)
        MutedText(
          c.cloudStatus,
          key: const ValueKey('subsurface status'),
          size: 13,
        ),
    ],
  );

  // The order among the computers, where the logs are of more than one.
  Widget _computers(DiveLogsController c) {
    final order = c.computers;
    final inForce = c.choice.prefer.isNotEmpty;
    return SectionCard(
      title: 'Two computers on one dive',
      children: [
        Text(
          inForce
              ? 'Where two computers logged the same dive, the one '
                    'highest here counts. "Use this one" on a dive goes '
                    'before this order.'
              : 'No order yet: the log with more in it counts, and two '
                    'makers\' logs stay two dives. Move a computer to set '
                    'an order; "Use this one" on a dive goes before it.',
          style: const TextStyle(fontSize: 13),
        ),
        for (final (i, device) in order.indexed)
          Row(
            children: [
              Expanded(
                child: Text(
                  '${i + 1}. $device',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              IconButton(
                key: ValueKey('computer up $device'),
                icon: const Icon(Icons.arrow_upward, size: 18),
                tooltip: 'Higher',
                onPressed: i == 0 ? null : () => c.moveComputer(device, -1),
              ),
              IconButton(
                key: ValueKey('computer down $device'),
                icon: const Icon(Icons.arrow_downward, size: 18),
                tooltip: 'Lower',
                onPressed: i == order.length - 1
                    ? null
                    : () => c.moveComputer(device, 1),
              ),
            ],
          ),
        if (inForce)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('computer order clear'),
              onPressed: c.clearComputerOrder,
              child: const Text('No order'),
            ),
          ),
      ],
    );
  }

  // The order among the ways the logs came (owner, 2026-12-27; spec
  // §10.280): grey while every kept log came one way.
  Widget _sources(DiveLogsController c) {
    final order = c.sources;
    final several = order.length > 1;
    final inForce = several && c.choice.sources.isNotEmpty;
    final style = TextStyle(fontSize: 13, color: several ? null : mutedText);
    return SectionCard(
      key: const ValueKey('log sources'),
      title: 'Priority of log sources',
      children: [
        Text(
          !several
              ? 'Every log here comes from one source, so there is '
                    'nothing to order. With logs from more than one (Garmin, '
                    "Subsurface's cloud, a dive computer, imported files), "
                    'set here which counts where they hold the same dive.'
              : inForce
              ? 'Where the same dive came from more than one source, the '
                    'one highest here counts. An order among the computers '
                    'and "Use this one" on a dive go before it.'
              : 'No order yet: where the same dive came from more than '
                    'one source, the log with more in it counts. Move a '
                    'source to set an order.',
          style: style,
        ),
        for (final (i, source) in order.indexed)
          Row(
            children: [
              Expanded(child: Text('${i + 1}. ${source.label}', style: style)),
              IconButton(
                key: ValueKey('source up ${source.id}'),
                icon: const Icon(Icons.arrow_upward, size: 18),
                tooltip: 'Higher',
                onPressed: !several || i == 0
                    ? null
                    : () => c.moveSource(source, -1),
              ),
              IconButton(
                key: ValueKey('source down ${source.id}'),
                icon: const Icon(Icons.arrow_downward, size: 18),
                tooltip: 'Lower',
                onPressed: !several || i == order.length - 1
                    ? null
                    : () => c.moveSource(source, 1),
              ),
            ],
          ),
        if (inForce)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('source order clear'),
              onPressed: c.clearSourceOrder,
              child: const Text('No order'),
            ),
          ),
      ],
    );
  }

  // One dive of a log: what it is, and where it is one of several logs
  // of the same dive, whether it counts and a way to make it count.
  Widget _dive(DiveLogsController c, int index, u.UnitSystem units) {
    final dive = c.dives[index];
    // A start set by hand says so (spec §10.153).
    final when =
        '${pyStrftime(dive.start, '%Y-%m-%d %H:%M')}'
        '${dive.start == dive.logged ? '' : ' (set by hand)'}';
    final shared =
        c.choices.others.length > index && c.choices.others[index].isNotEmpty;
    final lostTo = c.choices.lost[index];
    final copyOf = dive.copyOf;
    final counts = c.counts(index);
    final Widget line;
    if (lostTo != null) {
      line = MutedText(
        '$when · not used: the dive is taken from '
        '${logTitle(c.dives[lostTo].file, c.garminNames)}'
        '${c.dives[lostTo].device.isEmpty ? '' : ' (${c.dives[lostTo].device})'}',
        size: 13,
      );
    } else if (copyOf != null && !counts) {
      line = MutedText('$when · the same dive as in $copyOf', size: 13);
    } else {
      line = Text(
        '$when · ${(dive.seconds / 60).round()} min · '
        '${u.depth(dive.maxDepth, units).toStringAsFixed(1)} '
        '${u.depthLabel(units)}'
        '${dive.device.isEmpty ? '' : ' · ${dive.device}'}',
        style: const TextStyle(fontSize: 13),
      );
    }
    // A log may hold two dives that start at the same second (the same
    // dive read from two computers, kept as two in Subsurface): the later
    // ones are told apart by their place, or the list cannot be drawn
    // (owner's own log from Subsurface's cloud, 2026-12-15).
    var before = 0;
    for (var i = index - 1; i >= 0; i--) {
      final other = c.dives[i];
      if (other.file == dive.file && other.logged == dive.logged) {
        before++;
      }
    }
    final twin = before == 0 ? '' : ' #${before + 1}';
    // A tap sets the dive's start (a computer's clock set wrong).
    final tappable = InkWell(
      key: ValueKey('dive ${dive.file} ${formatNaive(dive.logged)}$twin'),
      onTap: c.fetching ? null : () => _setStart(index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: line,
      ),
    );
    if (!shared) {
      return tappable;
    }
    // Where two logs of the dive both count (two makers' logs, with
    // nothing chosen), either can be chosen.
    final alone = !c.choices.others[index].any(c.counts);
    return Row(
      children: [
        Expanded(child: tappable),
        if (c.usedByHand(index))
          TextButton(
            key: ValueKey('unuse ${dive.file}'),
            onPressed: () => c.unuseDive(index),
            child: const Text('Chosen · undo'),
          )
        else if (!counts || !alone)
          TextButton(
            key: ValueKey('use ${dive.file}'),
            onPressed: () => c.useDive(index),
            child: const Text('Use this one'),
          ),
      ],
    );
  }

  // "3 dives" or, when the files are not one dive each, "5 dives in 2
  // logs". The same dive in a second log is counted once.
  static String _monthCount(List<MapEntry<String, List<DiveSummary>>> files) {
    final dives = files.fold(
      0,
      (n, f) => n + f.value.where((dive) => dive.copyOf == null).length,
    );
    final text = '$dives dive${dives == 1 ? '' : 's'}';
    return dives == files.length
        ? text
        : '$text in ${files.length} log${files.length == 1 ? '' : 's'}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      final desktop = widget.services.capabilities.desktop;
      final units = u.normalizeUnits(
        widget.services.config.settings()['units'],
      );
      final byFile = <String, List<DiveSummary>>{};
      for (final dive in c.dives) {
        (byFile[dive.file] ??= []).add(dive);
      }
      // The files by the month of their newest dive, the newest month
      // first (the dives are sorted so): a long list stays folded.
      final byMonth = <String, List<MapEntry<String, List<DiveSummary>>>>{};
      for (final entry in byFile.entries) {
        final month = pyStrftime(entry.value.first.start, '%B %Y');
        (byMonth[month] ??= []).add(entry);
      }
      final page = PageFrame(
        title: 'Dive Logs',
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                // Also while logs are read: a first read of thousands
                // goes on for minutes (spec §10.132).
                onPressed: () async =>
                    c.import(await widget.dialogs.pickLogs()),
                child: const Text('Import logs…'),
              ),
              if (c.garminKeySet ?? false)
                c.fetching && !c.cloudFetching
                    ? OutlinedButton(
                        key: const ValueKey('garmin stop'),
                        onPressed: c.stopGarminFetch,
                        child: const Text('Stop'),
                      )
                    : OutlinedButton(
                        key: const ValueKey('garmin fetch'),
                        onPressed: c.fetching ? null : c.fetchGarmin,
                        child: const Text('Fetch from Garmin'),
                      ),
              // How far back: a diver's thousands of logs are a lot to
              // keep (owner, 2026-11-30).
              if (c.garminKeySet ?? false)
                DropdownButton<GarminPeriod>(
                  key: const ValueKey('garmin period'),
                  value: c.garminPeriod,
                  onChanged: c.fetching
                      ? null
                      : (period) {
                          if (period != null) {
                            c.garminPeriod = period;
                          }
                        },
                  items: [
                    for (final period in GarminPeriod.values)
                      DropdownMenuItem(
                        value: period,
                        child: Text(period.label),
                      ),
                  ],
                ),
              // Beside them where an account is kept (owner on the Mac,
              // 2026-12-27; spec §10.278).
              if (c.cloudMail != null)
                OutlinedButton(
                  key: const ValueKey('subsurface fetch'),
                  onPressed: c.fetching ? null : c.fetchCloud,
                  child: const Text('Fetch from Subsurface'),
                ),
            ],
          ),
          MutedText(
            'Garmin .fit (or the zip Garmin Connect gives), UDDF, Subsurface '
            'and Shearwater exports. The logs are kept in the app; the Color '
            'page finds the dive for each photo and video in them.'
            '${desktop ? ' The Overlay Generator does too. Logs, a zip or '
                      'a folder can also be dropped on this page.' : ''}',
            size: 13,
          ),
          if (desktop) ?_offer(),
          if (c.busy || c.fetching)
            LinearProgressIndicator(value: c.fetching ? null : c.readFraction),
          if (c.readingText case final reading?)
            MutedText(
              '$reading. Logs can be imported and fetched meanwhile, and '
              'closing the app keeps what is read.',
              size: 13,
            ),
          if ((c.garminKeySet ?? false) && c.garminStatus.isNotEmpty)
            MutedText(c.garminStatus, size: 13),
          if (c.cloudMail != null && c.cloudStatus.isNotEmpty)
            MutedText(
              c.cloudStatus,
              key: const ValueKey('subsurface status'),
              size: 13,
            ),
          if (c.status.isNotEmpty) MutedText(c.status, size: 13),
          if (c.dives.isEmpty && !c.busy)
            const MutedText('No dive logs yet.', size: 13),
          for (final (i, MapEntry(key: month, value: files))
              in byMonth.entries.indexed)
            ExpansionTile(
              key: PageStorageKey(month),
              tilePadding: EdgeInsets.zero,
              initiallyExpanded: i == 0,
              title: Text(month),
              subtitle: MutedText(_monthCount(files), size: 12),
              children: [
                for (final MapEntry(key: file, value: dives) in files)
                  SectionCard(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  logTitle(file, c.garminNames),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (c.garminNames.containsKey(file))
                                  MutedText(file, size: 12),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Remove this log',
                            onPressed: c.fetching ? null : () => c.remove(file),
                          ),
                        ],
                      ),
                      for (final dive in dives)
                        _dive(c, c.dives.indexOf(dive), units),
                    ],
                  ),
              ],
            ),
          for (final warning in c.warnings) MutedText(warning, size: 12),
          if (c.computers.length > 1) _computers(c),
          if (c.dives.isNotEmpty) _sources(c),
          _tankSensors(),
          if (c.dives.isNotEmpty || c.warnings.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('delete all logs'),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('Delete all dive logs'),
                onPressed: c.busy || c.fetching ? null : _deleteAll,
              ),
            ),
          const Text(
            'How to get your logs',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          if (c.radio != null) _diveComputers(c),
          _garmin(c),
          _subsurfaceCloud(c),
          _recipe(
            'Garmin, by hand',
            [
              desktop
                  ? 'Open connect.garmin.com in the browser and sign in.'
                  : 'Open connect.garmin.com in the phone\'s browser and '
                        'sign in (the Garmin Connect app cannot export).',
              'Open the dive, then the gear menu, then "Export Original".',
              desktop
                  ? 'The zip lands in Downloads: import it here as it is.'
                  : 'The zip lands in Files / Downloads: import it here as '
                        'it is.',
            ],
            _garminUrl,
            'Open Garmin Connect',
          ),
          _recipe(
            'Shearwater',
            [
              'In Shearwater Cloud, open the dive and export it as UDDF.',
              desktop
                  ? 'Import the file here.'
                  : 'Share the file to UWMedia, or save it to Files and '
                        'import it here.',
            ],
            _shearwaterUrl,
            'About Shearwater Cloud',
          ),
        ],
      );
      if (!desktop) {
        return page;
      }
      // Only while the page is shown and nothing covers it: the shell
      // keeps the other pages, and a dialog, under it.
      return DropTarget(
        enable:
            Visibility.of(context) &&
            (ModalRoute.of(context)?.isCurrent ?? true),
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (details) {
          setState(() => _dragging = false);
          c.drop([for (final file in details.files) file.path]);
        },
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: _dragging ? Border.all(color: accent, width: 2) : null,
          ),
          child: page,
        ),
      );
    },
  );
}
