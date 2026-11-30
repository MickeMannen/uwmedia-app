// Garmin's Personal API (lib/core/garmin/garmin_personal.dart, spec
// §10.128): the requests, the token read from its answer, and the dives
// of a page of the list.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/garmin/garmin_personal.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';

String jwt(Map<String, Object?> payload) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part(payload)}.signature';
}

void main() {
  test('the requests: the key for a token, the dives, a file', () {
    final exchange = garminTokenRequest('  abc123\n');
    expect(exchange.method, 'POST');
    expect(
      '${exchange.uri}',
      'https://personal.connectapi.garmin.com/personalapitoken-service/'
          'personal-api/personal-api-key/token',
    );
    // The key as it is, without the spaces around it.
    expect(exchange.headers, {
      'Accept': '*/*',
      'Authorization': 'ApiKey abc123',
    });

    final list = garminDivesRequest('tok', start: 100);
    expect(list.method, 'GET');
    expect(
      '${list.uri}',
      'https://personal.connectapi.garmin.com/activitylist-service/'
          'activities/search/activities?start=100&limit=50&activityType=diving',
    );
    expect(list.headers['Authorization'], 'Bearer tok');
    expect(list.headers['Accept'], 'application/json');
    expect(garminDivesRequest('tok', limit: 5).uri.queryParameters, {
      'start': '0',
      'limit': '5',
      'activityType': 'diving',
    });

    final file = garminFileRequest('tok', 12345678901);
    expect(
      '${file.uri}',
      'https://personal.connectapi.garmin.com/download-service/files/'
          'activity/12345678901',
    );
    expect(file.headers['Authorization'], 'Bearer tok');
    expect(file.headers['Accept'], contains('application/zip'));
  });

  test('the token: the answer itself, its end from its own payload', () {
    final token = jwt({'exp': 1795000000, 'sub': 'me'});
    final read = parseGarminToken('$token\n');
    expect(read.token, token);
    expect(
      read.expires,
      DateTime.fromMillisecondsSinceEpoch(1795000000 * 1000, isUtc: true),
    );
    // A token that does not say when it ends, or whose payload cannot be
    // read: the token all the same.
    expect(parseGarminToken(jwt({'sub': 'me'})).expires, isNull);
    expect(parseGarminToken('a.b.c').token, 'a.b.c');
    expect(parseGarminToken('a.b.c').expires, isNull);
    // No token: an error page, nothing, JSON.
    for (final body in ['', '   ', '<html>denied</html>', '{"error":"x"}']) {
      expect(() => parseGarminToken(body), throwsFormatException, reason: body);
    }
  });

  test('the dives of a page: scuba only, as a list or wrapped', () {
    final entries = [
      {
        'activityId': 111,
        'activityName': 'House reef',
        'startTimeLocal': '2026-05-02 11:06:58',
        'activityType': {'typeKey': 'single_gas_diving'},
      },
      // Free diving is listed under diving too: left out.
      {
        'activityId': 112,
        'activityName': 'Apnea',
        'activityType': {'typeKey': 'apnea_diving'},
      },
      // Logged by hand: kept, and said.
      {
        'activityId': 113,
        'activityName': '',
        'startTimeGMT': '2026-05-03 02:00:00',
        'activityType': {'typeKey': 'diving'},
        'manualActivity': true,
      },
      {
        'activityId': '114',
        'name': 'Rebreather',
        'activityTypeDTO': {'typeKey': 'ccr_diving'},
        'metadataDTO': {'manualActivity': false},
      },
      // No number, a number of nothing, no kind, not an entry.
      {
        'activityName': 'x',
        'activityType': {'typeKey': 'diving'},
      },
      {
        'activityId': 0,
        'activityType': {'typeKey': 'diving'},
      },
      {'activityId': 115},
      'text',
    ];
    final page = parseGarminDives(jsonEncode(entries));
    expect(page.count, 8);
    expect([for (final d in page.dives) d.id], [111, 113, 114]);
    final first = page.dives.first;
    expect(first.name, 'House reef');
    expect(first.type, 'single_gas_diving');
    expect(first.startLocal, '2026-05-02 11:06:58');
    expect(first.manual, isFalse);
    expect(page.dives[1].manual, isTrue);
    expect(page.dives[1].name, '');
    expect(page.dives[1].startLocal, '2026-05-03 02:00:00');
    expect(page.dives[2].name, 'Rebreather');
    expect('$first', contains('111'));

    // Wrapped in an object, under either name.
    for (final key in ['activities', 'activityList']) {
      final wrapped = parseGarminDives(jsonEncode({key: entries}));
      expect(wrapped.count, 8);
      expect(wrapped.dives, hasLength(3));
    }
    expect(parseGarminDives('[]').dives, isEmpty);
    expect(parseGarminDives('[]').count, 0);
    // Neither: an error.
    expect(() => parseGarminDives('{"message":"no"}'), throwsFormatException);
    expect(() => parseGarminDives('not json'), throwsFormatException);
  });

  test('the kinds of dive that count', () {
    expect(garminScubaTypes, containsAll(['diving', 'multi_gas_diving']));
    expect(garminScubaTypes, isNot(contains('apnea_diving')));
    expect(garminListPage, 50);
    expect(garminPersonalKeyPage, startsWith('https://connect.garmin.com/'));
  });

  test('a dive\'s length and start, kept and read back', () {
    final page = parseGarminDives(
      jsonEncode([
        {
          'activityId': 7,
          'activityName': 'Koh Bida Nok',
          'activityType': {'typeKey': 'single_gas_diving'},
          'startTimeLocal': '2026-11-09 13:11:04',
          'duration': 2940.0,
          'elapsedDuration': 3225.06,
        },
        {
          'activityId': 8,
          'activityType': {'typeKey': 'diving'},
          'startTimeLocal': 'soon',
          'duration': 1800.4,
          'manualActivity': true,
        },
      ]),
    );
    final [dive, odd] = page.dives;
    // The time from start to end, where it is said.
    expect(dive.seconds, 3225);
    expect(dive.start, naive(2026, 11, 9, 13, 11, 4));
    expect(odd.seconds, 1800);
    expect(odd.start, isNull);
    final back = GarminDive.fromJson(dive.toJson());
    expect(
      (back.id, back.name, back.type, back.startLocal, back.seconds),
      (7, 'Koh Bida Nok', 'single_gas_diving', '2026-11-09 13:11:04', 3225),
    );
    expect(GarminDive.fromJson(odd.toJson()).manual, isTrue);
  });

  test('how far back a fetch goes', () {
    final now = naive(2026, 11, 30, 21, 5);
    expect(GarminPeriod.month.since(now), naive(2026, 10, 30, 21, 5));
    expect(GarminPeriod.threeMonths.since(now), naive(2026, 8, 30, 21, 5));
    expect(GarminPeriod.year.since(now), naive(2025, 11, 30, 21, 5));
    expect(GarminPeriod.twoYears.since(now), naive(2024, 11, 30, 21, 5));
    expect(GarminPeriod.fiveYears.since(now), naive(2021, 11, 30, 21, 5));
    expect(GarminPeriod.named('fiveYears'), GarminPeriod.fiveYears);
    expect(GarminPeriod.all.since(now), isNull);
    // Over a year's end.
    expect(
      GarminPeriod.threeMonths.since(naive(2026, 2, 10)),
      naive(2025, 11, 10),
    );
    expect(GarminPeriod.named('year'), GarminPeriod.year);
    expect(GarminPeriod.named(null), GarminPeriod.threeMonths);
    expect(GarminPeriod.named('week'), GarminPeriod.threeMonths);
  });

  test('the dives photos belong to that have no log here', () {
    GarminDive dive(
      int id,
      String start, {
      int? seconds,
      bool manual = false,
    }) => GarminDive(
      id: id,
      name: '',
      type: 'diving',
      startLocal: start,
      seconds: seconds,
      manual: manual,
    );
    final dives = [
      dive(1, '2026-11-09 13:00:00', seconds: 3000),
      dive(2, '2026-11-09 10:00:00', seconds: 3000),
      dive(3, '2026-11-08 10:00:00', seconds: 3000, manual: true),
      dive(4, '2026-11-07 10:00:00'),
      dive(5, '2026-11-06 10:00:00', seconds: 3000),
    ];
    List<int> at(List<DateTime> times, {Set<int> kept = const {}}) => [
      for (final d in garminDivesAt(
        dives,
        times,
        kept: (d) => kept.contains(d.id),
      ))
        d.id,
    ];
    // Half an hour before the start, to the end.
    expect(at([naive(2026, 11, 9, 12, 30)]), [1]);
    expect(at([naive(2026, 11, 9, 12, 29)]), isEmpty);
    expect(at([naive(2026, 11, 9, 13, 50)]), [1]);
    expect(at([naive(2026, 11, 9, 13, 51)]), isEmpty);
    // Several times, several dives, each once.
    expect(
      at([
        naive(2026, 11, 9, 13, 10),
        naive(2026, 11, 9, 13, 20),
        naive(2026, 11, 9, 10, 5),
      ]),
      [1, 2],
    );
    // Logged by hand: nothing to fetch. Kept: not offered.
    expect(at([naive(2026, 11, 8, 10, 10)]), isEmpty);
    expect(at([naive(2026, 11, 9, 13, 10)], kept: {1}), isEmpty);
    // A length not said: an hour.
    expect(at([naive(2026, 11, 7, 10, 59)]), [4]);
    expect(at([naive(2026, 11, 7, 11, 1)]), isEmpty);
  });
}
