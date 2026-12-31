import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/shell.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/app_paths.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/core/metadata/app_tags.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/core/window/window_placement.dart';
import 'package:uwmedia_app/engine/app_log.dart';
import 'package:uwmedia_app/engine/app_window.dart';
import 'package:uwmedia_app/engine/desktop/desktop_tracker.dart';
import 'package:uwmedia_app/engine/desktop/desktop_window.dart';
import 'package:uwmedia_app/engine/desktop/libraw_tool.dart';
import 'package:uwmedia_app/engine/desktop/process_runner.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/engine/file_picks.dart';
import 'package:uwmedia_app/engine/log_index.dart';
import 'package:uwmedia_app/engine/opened_files.dart';
import 'package:uwmedia_app/engine/raw_photo.dart';
import 'package:uwmedia_app/engine/start_folders.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final clock = Stopwatch()..start();
  final paths = await initAppPaths();
  _startLog();
  // Working folders a run left behind more than a day ago.
  final swept = paths.pruneTempDirs();
  AppLog.note(
    'App',
    'The folders found and $swept old working '
        'folder${swept == 1 ? '' : 's'} removed after '
        '${clock.elapsedMilliseconds} ms',
  );
  // The version the app's outputs are tagged with (0.2 fixing FIX14);
  // not waited for, a run comes long after.
  unawaited(
    PackageInfo.fromPlatform()
        .then<void>((info) => appVersion = info.version)
        .catchError((Object _) {}),
  );
  // Windows and Linux follow a subject where the build has ONNX Runtime
  // and the tracker's model beside ffmpeg (spec §10.283).
  final capabilities = Capabilities.ofPlatform(
    onnxTracker:
        (Platform.isWindows || Platform.isLinux) &&
        desktopTrackerFiles(
              bundledToolsDir(currentEngineOs(), Platform.resolvedExecutable),
              currentEngineOs(),
            ) !=
            null,
  );
  // Apple's own decoder develops cameras' RAW files (spec §10.172);
  // elsewhere the camera's JPEG inside the file is read.
  if (Platform.isMacOS || Platform.isIOS) {
    rawDeveloper = systemRawDeveloper;
    rawThumbDeveloper = systemRawThumb;
    photoThumbReader = systemPhotoThumb;
  }
  // Elsewhere LibRaw develops them, where the build has its tool beside
  // ffmpeg (spec §10.183); without it the camera's JPEG inside is read.
  if (capabilities.desktop && rawDeveloper == null) {
    final os = currentEngineOs();
    final tool = libRawToolIn(
      bundledToolsDir(os, Platform.resolvedExecutable),
      os,
    );
    if (tool != null) {
      rawDeveloper = libRawDeveloper(tool);
      rawPreviewDeveloper = libRawDeveloper(tool, small: true);
    }
  }
  // The colour correction of a RAW file starts from 8 bits (owner,
  // 2026-12-15; spec §10.176): the development at 16 bits
  // (`systemRawDeepDeveloper`, §10.174) is built and tested, and not
  // set here.
  // What runs, and on the desktop the question before the app closes
  // during it (spec §10.157).
  final jobs = RunningJobs();
  final closing = capabilities.desktop
      ? CloseGuard(
          running: () => jobs.names,
          stopJobs: jobs.stopAll,
          killTools: killAllTools,
        )
      : null;
  if (capabilities.desktop) {
    // Hidden until placed where the last run left it (spec §13.6); shown
    // also when that fails.
    unawaited(
      startDesktopWindow(
        File(p.join(userConfigDir().path, windowStateFilename)),
        closing: closing,
      ),
    );
  }
  if (appSandboxed) {
    // In the App Sandbox (the Mac App Store build): the files and folders
    // picked before are opened again (spec §10.74).
    final access = FileAccess.instance = FileAccess(
      File(p.join(userConfigDir().path, bookmarksFilename)),
    );
    await AppLog.timed(
      'App',
      'Opening the folders picked before',
      access.restore,
      slowMs: 0,
    );
  }
  final home = homeFromEnvironment(Platform.environment);
  final services = AppServices(
    capabilities: capabilities,
    config: ConfigStore(
      userConfigDir,
      startFolders: capabilities.desktop
          ? await AppLog.timed(
              'App',
              'Finding Pictures and Downloads',
              () => findStartFolders(home),
              slowMs: 0,
            )
          : const {},
    ),
    home: home,
    jobs: jobs,
    closing: closing,
  );
  // Whose white balance a RAW photo is developed with (spec §10.180).
  try {
    rawBalance = rawBalanceIn(services.config.settings());
  } on Object {
    // The settings not read: the app's own, as without a choice.
  }
  AppLog.note('App', 'Ready to draw after ${clock.elapsedMilliseconds} ms');
  runApp(UwmediaApp(services: services));
}

class UwmediaApp extends StatelessWidget {
  const UwmediaApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'UWMedia',
    debugShowCheckedModeBanner: false,
    theme: appTheme(),
    home: AppShell(
      services: services,
      openedFiles: services.capabilities.desktop ? null : PlatformOpenedFiles(),
    ),
  );
}

// The app's log, and what nothing caught written into it (spec §10.76).
void _startLog() {
  final log = AppLog.instance = AppLog(
    File(p.join(userCacheDir().path, appLogFilename)),
  );
  // What the logs of the user's own logs folder hold is remembered
  // here, not in that folder (spec §10.132).
  logIndexCache = Directory(p.join(userCacheDir().path, 'log_index'));
  log.add(
    'App',
    'Started on ${Platform.operatingSystem} '
        '${Platform.operatingSystemVersion}',
  );
  final shown = FlutterError.onError;
  FlutterError.onError = (details) {
    log.add('Error', '${details.exceptionAsString()}\n${details.stack ?? ''}');
    shown?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log.add('Error', '$error\n$stack');
    // Not handled here: the framework reports it as before.
    return false;
  };
}
