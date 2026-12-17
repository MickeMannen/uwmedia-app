// The fetch from Subsurface's cloud (spec §10.170) against a server made
// at test time: a git repository laid out as the cloud's, served over
// HTTP by git's own `upload-pack` behind a mail address and a password.
// Needs git on the PATH; without it the tests skip themselves.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/core/parsers/subsurface.dart';
import 'package:uwmedia_app/engine/log_store.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/engine/subsurface_cloud.dart';
import 'package:uwmedia_app/pages/dive_logs/dive_logs_page.dart';

import '../helpers/tools.dart';

const _mail = 'diver+test@example.com';
const _password = 'correct horse';

Future<void> _git(String dir, List<String> args) async {
  final result = await Process.run('git', [
    '-c', 'user.name=Test', '-c', 'user.email=test@example.com', //
    '-c', 'commit.gpgsign=false',
    ...args,
  ], workingDirectory: dir);
  expect(result.exitCode, 0, reason: '$args: ${result.stderr}');
}

Future<Uint8List> _uploadPack(
  String dir,
  List<String> args,
  List<int> stdin,
) async {
  final process = await Process.start('git', [
    'upload-pack',
    '--stateless-rpc',
    ...args,
    '.',
  ], workingDirectory: dir);
  process.stdin.add(stdin);
  await process.stdin.close();
  final out = BytesBuilder();
  await process.stdout.forEach(out.add);
  await process.stderr.drain<void>();
  await process.exitCode;
  return out.takeBytes();
}

void main() {
  final skip = hasTool('git') ? null : 'needs git on the PATH';

  test("the account's name: the mail address as Subsurface cleans it", () {
    expect(
      subsurfaceCloudAccount(' Diver+Test@Example.com '),
      'Diver+Test@Example.com',
    );
    expect(subsurfaceCloudAccount('a b<c>@x.org'), 'abc@x.org');
  });

  test('a fetch: the newest state of the log, as a .ssrf document', () async {
    final tmp = Directory.systemTemp.createTempSync('uwmedia_cloud_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = tmp.path;
    await _git(repo, ['init', '-q', '-b', _mail]);
    void write(String path, String text) => File(p.join(repo, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    write('00-Subsurface', 'version 3\n');
    write('01-Divesites/Site-0a1b2c3d', 'name "Reef"\ngps 11.5 -68.25\n');
    write(
      '2026/12/15-Tue-10=30=05/Dive-12',
      'duration 2:00 min\ndivesiteid 0a1b2c3d\n'
          'cylinder vol=11.100l description="AL80" o2=32.0% '
          'start=200.000bar end=150.000bar\n',
    );
    write(
      '2026/12/15-Tue-10=30=05/Divecomputer',
      'model "Shearwater Perdix"\nmaxdepth 12.000m\n'
          '  0:00 0.000m 27.000°C 200.000bar:0\n'
          '  1:00 12.000m 26.000°C 180.000bar:0\n'
          '  2:00 0.000m 150.000bar:0\n',
    );
    await _git(repo, ['add', '-A']);
    await _git(repo, ['commit', '-q', '-m', 'one dive']);
    // A second save: one more dive. Only the newest state is wanted.
    write('2026/12/16-Wed-09=00=00/Dive-13', 'duration 1:00 min\n');
    write(
      '2026/12/16-Wed-09=00=00/Divecomputer',
      'model "Shearwater Perdix"\n  0:00 0.000m\n  1:00 0.000m\n',
    );
    await _git(repo, ['add', '-A']);
    await _git(repo, ['commit', '-q', '-m', 'two dives']);

    // The server: git over HTTP, behind the account.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final asked = <String>[];
    final wanted = 'Basic ${base64.encode(utf8.encode('$_mail:$_password'))}';
    server.listen((request) async {
      asked.add('${request.method} ${request.uri.path}');
      final response = request.response;
      if (request.headers.value('authorization') != wanted) {
        response
          ..statusCode = 401
          ..headers.set(
            'WWW-Authenticate',
            'Basic realm="Subsurface Cloud Storage"',
          );
        await response.close();
        return;
      }
      final path = Uri.decodeComponent(request.uri.path);
      if (path == '/git/$_mail/info/refs') {
        response.headers.contentType = ContentType(
          'application',
          'x-git-upload-pack-advertisement',
        );
        response
          ..add(ascii.encode('001e# service=git-upload-pack\n0000'))
          ..add(await _uploadPack(repo, ['--advertise-refs'], const []));
      } else if (path == '/git/$_mail/git-upload-pack') {
        final body = BytesBuilder();
        await request.forEach(body.add);
        response.add(await _uploadPack(repo, const [], body.takeBytes()));
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    final cloud = SubsurfaceCloud(servers: ['http://127.0.0.1:${server.port}']);

    final log = await cloud.fetch(' $_mail ', _password);
    expect(log.dives, 2);
    final dives = parseSubsurface(
      Uint8List.fromList(utf8.encode(log.ssrf)),
      subsurfaceCloudLogName,
    );
    expect(
      [for (final dive in dives) dive.startTime.toIso8601String()],
      ['2026-12-15T10:30:05.000Z', '2026-12-16T09:00:00.000Z'],
    );
    expect(dives.first.waypoints, hasLength(3));
    expect(dives.first.waypoints[1].depth, 12);
    expect(asked, [
      'GET /git/${Uri.encodeComponent(_mail)}/info/refs',
      'POST /git/${Uri.encodeComponent(_mail)}/git-upload-pack',
    ]);

    // A wrong password: said so, and no second request.
    asked.clear();
    await expectLater(
      cloud.fetch(_mail, 'wrong'),
      throwsA(
        isA<SubsurfaceCloudException>()
            .having((e) => e.status, 'status', 401)
            .having((e) => e.message, 'message', contains('password')),
      ),
    );
    expect(asked, hasLength(1));

    // Another account of the same server: no log for it.
    await expectLater(
      SubsurfaceCloud(
        send: (request) async => (status: 404, body: Uint8List(0)),
      ).fetch('other@example.com', 'x'),
      throwsA(isA<SubsurfaceCloudException>()),
    );
  }, skip: skip);

  test('a server that does not answer: the next one is asked', () async {
    final asked = <String>[];
    final cloud = SubsurfaceCloud(
      servers: const ['https://one.example', 'https://two.example'],
      send: (request) async {
        asked.add(request.uri.host);
        if (request.uri.host == 'one.example') {
          throw const SocketException('no route');
        }
        return (status: 503, body: Uint8List(0));
      },
    );
    await expectLater(
      cloud.fetch(_mail, _password),
      throwsA(
        isA<SubsurfaceCloudException>().having((e) => e.status, 'status', 503),
      ),
    );
    expect(asked, ['one.example', 'two.example']);
  });

  test('what is no answer of git (a sign-in page) is said, not read', () async {
    final cloud = SubsurfaceCloud(
      servers: const ['https://one.example'],
      send: (request) async => (
        status: 200,
        body: Uint8List.fromList(utf8.encode('<html>Please sign in</html>')),
      ),
    );
    await expectLater(
      cloud.fetch(_mail, _password),
      throwsA(isA<SubsurfaceCloudException>()),
    );
  });

  test('no mail address or no password: nothing is asked', () async {
    var asked = 0;
    final cloud = SubsurfaceCloud(
      send: (request) async {
        asked++;
        return (status: 200, body: Uint8List(0));
      },
    );
    await expectLater(
      cloud.fetch('', 'x'),
      throwsA(isA<SubsurfaceCloudException>()),
    );
    await expectLater(
      cloud.fetch(_mail, ''),
      throwsA(isA<SubsurfaceCloudException>()),
    );
    expect(asked, 0);
  });

  test('the Dive Logs page: an account tried and kept, a fetch again, '
      'forgotten', () async {
    final tmp = Directory.systemTemp.createTempSync('uwmedia_cloud_page_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final store = LogStore(Directory(p.join(tmp.path, 'logs')));
    final secrets = MemorySecretStore();
    final cloud = _FakeCloud();
    final changed = <int>[];
    final c = DiveLogsController(
      store: store,
      tanks: TankConfig.new,
      secrets: secrets,
      cloud: cloud,
      onChanged: () => changed.add(1),
    );
    await c.loadCloudAccount();
    expect(c.cloudMail, isNull);

    // An account the cloud does not take is not kept.
    cloud.good = false;
    await c.fetchCloud(mail: _mail, password: 'wrong');
    expect(c.cloudMail, isNull);
    expect(c.cloudStatus, contains('did not take'));
    expect(secrets.held, isEmpty);
    expect(
      store.folder.existsSync() && store.folder.listSync().isNotEmpty,
      isFalse,
    );

    // One it takes: kept in the store for secrets, and the log kept.
    cloud.good = true;
    await c.fetchCloud(mail: ' $_mail ', password: _password);
    expect(c.cloudMail, _mail);
    expect(secrets.held, {
      subsurfaceCloudMailSecret: _mail,
      subsurfaceCloudPasswordSecret: _password,
    });
    final kept = File(p.join(store.folder.path, subsurfaceCloudLogName));
    expect(kept.existsSync(), isTrue);
    expect(c.cloudStatus, contains('1 dive from'));
    expect(changed, hasLength(1));
    expect(c.fetching, isFalse);

    // A fetch again, with the account kept: the log is replaced, not
    // added to.
    cloud.dives = 2;
    await c.fetchCloud();
    expect(cloud.asked.last, (_mail, _password));
    expect(c.cloudStatus, contains('2 dives from'));
    expect(
      store.folder.listSync().whereType<File>().where(
        (f) => f.path.endsWith('.ssrf'),
      ),
      hasLength(1),
    );
    expect(kept.readAsStringSync(), contains("time='09:00:00'"));

    // A page opened anew finds the account.
    final again = DiveLogsController(
      store: store,
      tanks: TankConfig.new,
      secrets: secrets,
      cloud: cloud,
    );
    await again.loadCloudAccount();
    expect(again.cloudMail, _mail);

    // Forgotten: the secrets are gone, the log stays.
    await c.forgetCloudAccount();
    expect(c.cloudMail, isNull);
    expect(secrets.held, isEmpty);
    expect(kept.existsSync(), isTrue);
    await c.fetchCloud();
    expect(c.cloudStatus, contains('No account'));
  });
}

// A cloud that takes one account and has one dive, or two.
class _FakeCloud implements SubsurfaceCloud {
  bool good = true;
  int dives = 1;
  final asked = <(String, String)>[];

  @override
  List<String> get servers => const [];

  @override
  Future<CloudLog> fetch(String mail, String password) async {
    asked.add((subsurfaceCloudAccount(mail), password));
    if (!good) {
      throw const SubsurfaceCloudException(
        "Subsurface's cloud did not take the mail address and the password.",
        status: 401,
      );
    }
    return (
      ssrf:
          '<divelog><dives>'
          "<dive date='2026-12-15' time='10:30:05' duration='1:00 min'>"
          "<divecomputer model='A'><sample time='0:00 min' depth='0.0 m'/>"
          "<sample time='1:00 min' depth='5.0 m'/></divecomputer></dive>"
          "${dives > 1 ? "<dive date='2026-12-16' time='09:00:00' duration='1:00 min'><divecomputer model='A'><sample time='0:00 min' depth='0.0 m'/><sample time='1:00 min' depth='4.0 m'/></divecomputer></dive>" : ''}"
          '</dives></divelog>',
      dives: dives,
    );
  }
}
