/// Garmin's Personal API, as far as fetching dives takes (roadmap v0.2.0
/// A1, spec §10.128; `docs/design/garmin-investigate.md`): the requests
/// and what their answers say. Each user has a key of their own, made in
/// Garmin Connect; the app only reads. Pure Dart: no request is sent
/// here.
///
/// The calls are those of Garmin's own open-source client
/// (github.com/garmin/connect-personal-api-python, read 2026-11-29): the
/// key is exchanged for a token (the answer is the token itself, a JWT,
/// not JSON), and the token goes with each call as a bearer.
library;

import 'dart:convert';

import 'package:uwmedia_app/core/util/naive_time.dart';

/// Where the API lives.
const garminPersonalBase = 'https://personal.connectapi.garmin.com';

/// Where a user makes a key, in Garmin Connect.
const garminPersonalKeyPage =
    'https://connect.garmin.com/app/settings/personalApiToken';

/// How many activities a page of the list asks for.
const garminListPage = 50;

/// One request: the method, the address and the headers.
typedef GarminRequest = ({String method, Uri uri, Map<String, String> headers});

/// The exchange of [key] for a token.
GarminRequest garminTokenRequest(String key) => (
  method: 'POST',
  uri: Uri.parse(
    '$garminPersonalBase/personalapitoken-service/personal-api/'
    'personal-api-key/token',
  ),
  headers: {'Accept': '*/*', 'Authorization': 'ApiKey ${key.trim()}'},
);

/// A page of the diving activities, from the newest: [start] of them
/// passed over.
GarminRequest garminDivesRequest(
  String token, {
  int start = 0,
  int limit = garminListPage,
}) => (
  method: 'GET',
  uri:
      Uri.parse(
        '$garminPersonalBase/activitylist-service/activities/search/activities',
      ).replace(
        queryParameters: {
          'start': '$start',
          'limit': '$limit',
          'activityType': 'diving',
        },
      ),
  headers: {'Accept': 'application/json', 'Authorization': 'Bearer $token'},
);

/// The original file of activity [id], as a zip.
GarminRequest garminFileRequest(String token, int id) => (
  method: 'GET',
  uri: Uri.parse('$garminPersonalBase/download-service/files/activity/$id'),
  headers: {
    'Accept':
        'application/zip, application/x-zip-compressed, '
        'application/octet-stream',
    'Authorization': 'Bearer $token',
  },
);

/// The token in the answer to [garminTokenRequest], and when it runs out
/// (from the token's own payload; `null` when it does not say). Throws a
/// [FormatException] when the answer is no token.
({String token, DateTime? expires}) parseGarminToken(String body) {
  final token = body.trim();
  final parts = token.split('.');
  if (token.isEmpty || token.contains(RegExp(r'\s')) || parts.length != 3) {
    throw const FormatException('Garmin gave no token');
  }
  DateTime? expires;
  try {
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
    if (payload case {'exp': final num seconds}) {
      expires = DateTime.fromMillisecondsSinceEpoch(
        (seconds * 1000).round(),
        isUtc: true,
      );
    }
  } on FormatException {
    expires = null;
  }
  return (token: token, expires: expires);
}

/// The kinds of activity that are a dive with a breathing gas: free
/// diving (apnea) is listed under "diving" too and is left out. The bare
/// "diving" is what a dive made by hand or uploaded without a mode gets.
const garminScubaTypes = {
  'diving',
  'single_gas_diving',
  'multi_gas_diving',
  'gauge_diving',
  'ccr_diving',
};

/// A dive as the list has it.
class GarminDive {
  const GarminDive({
    required this.id,
    required this.name,
    required this.type,
    this.startLocal,
    this.seconds,
    this.manual = false,
  });

  factory GarminDive.fromJson(Map<String, dynamic> json) => GarminDive(
    id: json['id'] as int,
    name: json['name'] as String? ?? '',
    type: json['type'] as String? ?? 'diving',
    startLocal: json['start'] as String?,
    seconds: json['seconds'] as int?,
    manual: json['manual'] == true,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    'start': ?startLocal,
    'seconds': ?seconds,
    if (manual) 'manual': true,
  };

  /// The activity's number at Garmin: what its file is asked for by.
  final int id;
  final String name;

  /// The kind of dive ([garminScubaTypes]).
  final String type;

  /// When it began, on the watch's clock, as Garmin writes it
  /// ("2026-05-02 11:06:58").
  final String? startLocal;

  /// How long it lasted, in seconds, as the list says it (the time from
  /// the start to the end, or the time under water); `null` unsaid.
  final int? seconds;

  /// Logged by hand at Garmin: no profile, its file is its summary alone.
  final bool manual;

  /// [startLocal] as a naive timestamp; `null` when it is not said or
  /// cannot be read.
  DateTime? get start {
    final text = startLocal;
    if (text == null) {
      return null;
    }
    try {
      return parseNaive(text.replaceFirst(' ', 'T'));
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() => 'GarminDive($id, $type, $startLocal, $name)';
}

/// The dives of one page of the list ([body], JSON), in its order, and
/// how many activities the page held (fewer than were asked for: the
/// last page). Free dives and what has no number are left out. The page
/// is a list, or an object with the list under "activities" or
/// "activityList". Throws a [FormatException] for anything else.
({List<GarminDive> dives, int count}) parseGarminDives(String body) {
  final decoded = jsonDecode(body);
  final entries = switch (decoded) {
    final List<Object?> list => list,
    {'activities': final List<Object?> list} => list,
    {'activityList': final List<Object?> list} => list,
    _ => throw const FormatException('Garmin gave no list of activities'),
  };
  String? text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
  final dives = <GarminDive>[];
  for (final entry in entries) {
    if (entry is! Map) {
      continue;
    }
    final id = switch (entry['activityId']) {
      final int n => n,
      final num n => n.toInt(),
      final String s => int.tryParse(s),
      _ => null,
    };
    // The kind is under activityType in the list and under
    // activityTypeDTO in an activity asked for by its number.
    String? type;
    for (final field in const ['activityType', 'activityTypeDTO']) {
      if (entry[field] case {'typeKey': final String key}) {
        type ??= key;
      }
    }
    if (id == null || id <= 0 || !garminScubaTypes.contains(type)) {
      continue;
    }
    final manual =
        entry['manualActivity'] == true ||
        (entry['metadataDTO'] is Map &&
            (entry['metadataDTO'] as Map)['manualActivity'] == true);
    dives.add(
      GarminDive(
        id: id,
        name: text(entry['activityName']) ?? text(entry['name']) ?? '',
        type: type!,
        startLocal:
            text(entry['startTimeLocal']) ?? text(entry['startTimeGMT']),
        seconds: switch (entry['elapsedDuration'] ?? entry['duration']) {
          final num n when n > 0 => n.round(),
          _ => null,
        },
        manual: manual,
      ),
    );
  }
  return (dives: dives, count: entries.length);
}

/// How far back "Fetch from Garmin" goes (owner, 2026-11-30: all the
/// logs of a diver of thousands of dives are a lot to keep; the last
/// three months unless the user chooses otherwise).
enum GarminPeriod {
  month('Last month', 1),
  threeMonths('Last 3 months', 3),
  year('Last year', 12),
  twoYears('Last 2 years', 24),
  fiveYears('Last 5 years', 60),
  all('All dives', null);

  const GarminPeriod(this.label, this.months);

  final String label;
  final int? months;

  /// What is chosen when nothing was.
  static const preset = threeMonths;

  /// The period of [name] ([Enum.name]); [preset] for anything else.
  static GarminPeriod named(String? name) =>
      values.where((p) => p.name == name).firstOrNull ?? preset;

  /// The first moment it takes, from [now] (naive); `null` for all.
  DateTime? since(DateTime now) {
    final back = months;
    return back == null
        ? null
        : naive(
            now.year,
            now.month - back,
            now.day,
            now.hour,
            now.minute,
            now.second,
          );
  }
}

/// How long before a dive's start a photo still belongs to it, as the
/// kept logs are matched (`DiveManager`): half an hour.
const garminBeforeDive = Duration(minutes: 30);

/// The dives of [dives] that [times] belong to (each from half an hour
/// before its start to its end), whose log is not [kept] and that have
/// one to fetch (not logged by hand): what is offered when photos match
/// no kept log. A dive whose length is not said is taken as an hour.
List<GarminDive> garminDivesAt(
  List<GarminDive> dives,
  Iterable<DateTime> times, {
  required bool Function(GarminDive dive) kept,
}) {
  final found = <GarminDive>[];
  for (final dive in dives) {
    final start = dive.start;
    if (start == null || dive.manual || kept(dive)) {
      continue;
    }
    final from = start.subtract(garminBeforeDive);
    final to = start.add(Duration(seconds: dive.seconds ?? 3600));
    if (times.any((t) => !t.isBefore(from) && !t.isAfter(to))) {
      found.add(dive);
    }
  }
  return found;
}
