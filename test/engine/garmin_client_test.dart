// The Garmin client (lib/engine/garmin_client.dart, spec §10.128) against
// a made-up Garmin: the token kept and asked for again, the list page by
// page, a file, and what a refusal says.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/garmin/garmin_personal.dart';
import 'package:uwmedia_app/engine/garmin_client.dart';

String jwt(int exp) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'exp': exp})}.sig$exp';
}

class FakeGarmin {
  final asked = <String>[];
  var now = DateTime.utc(2026, 11, 29, 12);

  /// How many dives the account has.
  int total = 0;
  int tokenStatus = 200;
  int listStatus = 200;
  int fileStatus = 200;
  Uint8List fileBody = Uint8List.fromList([80, 75, 3, 4]);
  int tokens = 0;

  Future<GarminAnswer> send(GarminRequest request) async {
    final path = request.uri.path;
    asked.add(
      '${request.method} ${path.split('/').last}'
      '${request.uri.hasQuery ? '?${request.uri.query}' : ''}',
    );
    GarminAnswer text(int status, String body) =>
        (status: status, body: Uint8List.fromList(utf8.encode(body)));
    if (path.endsWith('/token')) {
      expect(request.headers['Authorization'], startsWith('ApiKey '));
      if (tokenStatus != 200) {
        return text(tokenStatus, 'no');
      }
      tokens++;
      // Good for a day.
      final end = now.add(const Duration(hours: 24));
      return text(200, jwt(end.millisecondsSinceEpoch ~/ 1000));
    }
    expect(request.headers['Authorization'], startsWith('Bearer '));
    if (path.endsWith('/activities')) {
      if (listStatus != 200) {
        return text(listStatus, 'no');
      }
      final start = int.parse(request.uri.queryParameters['start']!);
      final limit = int.parse(request.uri.queryParameters['limit']!);
      return text(
        200,
        jsonEncode([
          for (var i = start; i < total && i < start + limit; i++)
            {
              'activityId': 1000 + i,
              'activityName': 'Dive $i',
              // Every tenth is a free dive.
              'activityType': {
                'typeKey': i % 10 == 9 ? 'apnea_diving' : 'single_gas_diving',
              },
            },
        ]),
      );
    }
    return (
      status: fileStatus,
      body: fileStatus == 200 ? fileBody : Uint8List(0),
    );
  }
}

void main() {
  late FakeGarmin garmin;
  late GarminClient client;

  setUp(() {
    garmin = FakeGarmin();
    client = GarminClient(send: garmin.send, now: () => garmin.now);
  });

  test(
    'the token: kept while it lasts, asked for again near its end',
    () async {
      final first = await client.token(' key ');
      expect(await client.token('key'), first);
      expect(garmin.tokens, 1);
      // Twenty-two hours on it has two left: still good.
      garmin.now = garmin.now.add(const Duration(hours: 22));
      await client.token('key');
      expect(garmin.tokens, 1);
      // Half an hour before its end: a new one.
      garmin.now = garmin.now.add(const Duration(hours: 1, minutes: 30));
      final second = await client.token('key');
      expect(garmin.tokens, 2);
      expect(second, isNot(first));
      // Another key: its own token.
      await client.token('other');
      expect(garmin.tokens, 3);
      // No key at all is not sent.
      await expectLater(
        client.token('  '),
        throwsA(
          isA<GarminException>().having(
            (e) => e.message,
            'message',
            'No Garmin key is set.',
          ),
        ),
      );
      expect(garmin.tokens, 3);
    },
  );

  test('the dives: page by page to the short one, scuba only', () async {
    // 120 activities: three pages (50, 50, 20), 12 of them free dives.
    garmin.total = 120;
    final dives = await client.dives('key');
    expect(dives, hasLength(108));
    expect(dives.first.id, 1000);
    expect(dives.last.id, 1118);
    expect(garmin.asked, [
      'POST token',
      'GET activities?start=0&limit=50&activityType=diving',
      'GET activities?start=50&limit=50&activityType=diving',
      'GET activities?start=100&limit=50&activityType=diving',
    ]);
    // Only the newest five: one page is enough, and the token is in hand.
    garmin.asked.clear();
    expect(await client.dives('key', most: 5), hasLength(5));
    expect(garmin.asked, [
      'GET activities?start=0&limit=50&activityType=diving',
    ]);
    // A full last page: one more is asked for, which is empty.
    garmin
      ..total = 50
      ..asked.clear();
    expect(await client.dives('key'), hasLength(45));
    expect(garmin.asked, hasLength(2));
    // No dives.
    garmin.total = 0;
    expect(await client.dives('key'), isEmpty);
  });

  test('a file: the zip as it comes; an empty one is said', () async {
    final zip = await client.file('key', 1005);
    expect(zip, [80, 75, 3, 4]);
    expect(garmin.asked.last, 'GET 1005');
    garmin.fileBody = Uint8List(0);
    await expectLater(
      client.file('key', 1005),
      throwsA(
        isA<GarminException>().having(
          (e) => e.message,
          'message',
          contains('empty file'),
        ),
      ),
    );
  });

  test('what a refusal says', () async {
    Future<GarminException> refused(Future<Object?> call) async {
      try {
        await call;
      } on GarminException catch (e) {
        return e;
      }
      fail('not refused');
    }

    // The key not taken.
    garmin.tokenStatus = 401;
    var e = await refused(client.token('key'));
    expect(e.status, 401);
    expect(e.message, contains('did not take the key'));
    expect('$e', e.message);
    garmin.tokenStatus = 200;

    // A token Garmin no longer takes: said, and a new one asked for at
    // the next call.
    await client.token('key');
    garmin.listStatus = 401;
    e = await refused(client.dives('key'));
    expect(e.message, contains('no longer takes the key'));
    garmin.listStatus = 200;
    final before = garmin.tokens;
    await client.dives('key');
    expect(garmin.tokens, before + 1);

    // Too many requests, Garmin's own trouble, anything else.
    garmin.fileStatus = 429;
    e = await refused(client.file('key', 1));
    expect(e.status, 429);
    expect(e.message, contains('asks to wait'));
    garmin.fileStatus = 503;
    expect(
      (await refused(client.file('key', 1))).message,
      contains('HTTP 503'),
    );
    garmin.fileStatus = 404;
    expect(
      (await refused(client.file('key', 1))).message,
      'Garmin answered with an error (HTTP 404).',
    );

    // A token answer that is no token, a list that is no list.
    final odd = GarminClient(
      send: (request) async => (
        status: 200,
        body: Uint8List.fromList(utf8.encode('<html>hello</html>')),
      ),
    );
    expect((await refused(odd.token('key'))).message, contains('no token'));
    final text = GarminClient(
      send: (request) async => (
        status: 200,
        body: Uint8List.fromList(
          utf8.encode(request.uri.path.endsWith('/token') ? 'a.b.c' : 'nope'),
        ),
      ),
    );
    expect((await refused(text.dives('key'))).message, contains('cannot read'));
  });
}
