// The offer to fetch the log of Subsurface's cloud on a page whose files
// have no dive (lib/pages/shared/subsurface_offer.dart; spec §10.278),
// with a cloud of the test's own. In a file of its own: a widget test
// answers every real HTTP request with 400, which the cloud's own tests
// (test/engine/subsurface_cloud_test.dart) cannot have.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/engine/secret_store.dart';
import 'package:uwmedia_app/engine/subsurface_cloud.dart';
import 'package:uwmedia_app/pages/shared/subsurface_offer.dart';

const _mail = 'diver+test@example.com';
const _password = 'correct horse';

void main() {
  testWidgets('a page whose files have no dive: the cloud is offered where '
      'an account is kept, and its log fetched (spec §10.278)', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('uwmedia_cloud_offer_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final secrets = MemorySecretStore();
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => tmp,
      secrets: secrets,
    );
    final cloud = _FakeCloud();
    Future<void> show(int unmatched) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SubsurfaceMissingOffer(
            services: services,
            cloud: cloud,
            matches: (
              rows: const [],
              dives: const [],
              files: 2,
              unmatched: unmatched,
            ),
          ),
        ),
      ),
    );
    // No account: nothing is offered.
    await tester.runAsync(() => show(1));
    await tester.pumpAndSettle();
    expect(find.text(subsurfaceOfferLabel), findsNothing);

    // An account, and a file without a dive: the button.
    await secrets.write(subsurfaceCloudMailSecret, _mail);
    await secrets.write(subsurfaceCloudPasswordSecret, _password);
    services.keptLogsRevision.value++;
    await tester.pumpAndSettle();
    expect(find.text(subsurfaceOfferLabel), findsOneWidget);
    // Every file with its dive: none.
    await show(0);
    await tester.pumpAndSettle();
    expect(find.text(subsurfaceOfferLabel), findsNothing);

    await show(1);
    await tester.pumpAndSettle();
    final before = services.keptLogsRevision.value;
    await tester.runAsync(() async {
      await tester.tap(find.text(subsurfaceOfferLabel));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(cloud.asked.single, (_mail, _password));
    expect(
      File(p.join(services.logStore.folder.path, subsurfaceCloudLogName))
          .existsSync(),
      isTrue,
    );
    expect(services.keptLogsRevision.value, before + 1);
    expect(find.textContaining('1 dive fetched'), findsOneWidget);
  });
}

class _FakeCloud implements SubsurfaceCloud {
  final asked = <(String, String)>[];

  @override
  List<String> get servers => const [];

  @override
  Future<CloudLog> fetch(String mail, String password) async {
    asked.add((subsurfaceCloudAccount(mail), password));
    return (
      ssrf:
          '<divelog><dives>'
          "<dive date='2026-12-15' time='10:30:05' duration='1:00 min'>"
          "<divecomputer model='A'><sample time='0:00 min' depth='0.0 m'/>"
          "<sample time='1:00 min' depth='5.0 m'/></divecomputer></dive>"
          '</dives></divelog>',
      dives: 1,
    );
  }
}
