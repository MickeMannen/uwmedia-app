/// Where a kept dive log came from (owner, 2026-12-27; spec §10.280):
/// fetched from Garmin, fetched from Subsurface's cloud, downloaded from
/// a dive computer, or a file imported by hand. Told from the name the
/// log is kept under, which each way of getting a log gives its own. The
/// user's order among them says which log counts where the same dive
/// came more than one way (`DiveChoice.sources`). Pure Dart.
library;

enum LogSource {
  garmin('garmin', 'Garmin'),
  subsurfaceCloud('subsurface_cloud', "Subsurface's cloud"),
  computer('computer', 'Downloaded from a dive computer'),
  imported('imported', 'Imported files');

  const LogSource(this.id, this.label);

  /// What the choice's file holds it under.
  final String id;

  /// What the Dive Logs page calls it.
  final String label;

  static LogSource? byId(String id) {
    for (final source in values) {
      if (source.id == id) {
        return source;
      }
    }
    return null;
  }
}

// Garmin's own name of an activity's file ("12345678901_ACTIVITY.fit"):
// what the fetch keeps a dive under, and what the zip Garmin Connect
// gives holds.
final _garminName = RegExp(r'^\d+_ACTIVITY\.fit$', caseSensitive: false);

// A download's name ends with the dive's start
// ("..._2026-11-09_101500.uddf", `downloadedDiveFileName`).
final _downloadName = RegExp(r'_\d{4}-\d{2}-\d{2}_\d{6}\.uddf$');

/// The name the log of Subsurface's cloud is kept under (the same as the
/// engine's `subsurfaceCloudLogName`).
const subsurfaceCloudLogFile = 'Subsurface cloud.ssrf';

/// The source of the log kept as [file] (a name, or a path).
LogSource logSourceOf(String file) {
  final name = file.split(RegExp(r'[/\\]')).last;
  if (_garminName.hasMatch(name)) {
    return LogSource.garmin;
  }
  if (name == subsurfaceCloudLogFile) {
    return LogSource.subsurfaceCloud;
  }
  if (_downloadName.hasMatch(name)) {
    return LogSource.computer;
  }
  return LogSource.imported;
}
