// The Tank Sensor Names saved reach the pages that hold dives read before
// (owner, 2026-12-19: the Color page's overlay kept the sensor's number
// until the app was started again).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/config/config_store.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('uwmedia_tanks_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('saving the names tells the pages to read their logs again', () {
    final services = AppServices(
      capabilities: const Capabilities(desktop: false),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => Directory(p.join(tmp.path, 'data')),
    );
    final before = services.keptLogsRevision.value;
    services.tankNamesSaved();
    expect(services.keptLogsRevision.value, before + 1);
  });
}
