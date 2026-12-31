// The logs a merged log stands for (spec §10.264): kept in the folder,
// left out of every list of its logs while the merged one is there.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/config/tank_config.dart';
import 'package:uwmedia_app/engine/log_files.dart';
import 'package:uwmedia_app/engine/log_index.dart';

void main() {
  final sources =
      (jsonDecode(
            utf8.decode(
              gzip.decode(
                File(
                  'test/fixtures/python_reference/dives/fit_edit_cases.json.gz',
                ).readAsBytesSync(),
              ),
            ),
          ) as Map<String, dynamic>)['sources']
          as Map<String, dynamic>;

  late Directory dir;

  void write(String name, String source) =>
      File(p.join(dir.path, name))
          .writeAsBytesSync(base64.decode(sources[source] as String));

  List<String> names(List<String> paths) => [
    for (final path in paths) p.basename(path),
  ];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('uwmedia_merged_');
    write('a.fit', 'air');
    write('b.fit', 'nitrox_30_min_later');
    write('a (merged).fit', 'air');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('the two logs are left out while the merged one is there', () async {
    expect(mergedAwayIn(dir.path), isEmpty);
    recordMerged(dir.path, 'a (merged).fit', ['a.fit', 'b.fit']);
    expect(mergedAwayIn(dir.path), {'a.fit', 'b.fit'});
    expect(names(logFilesIn(dir.path)), ['a (merged).fit']);
    // The folder's index, which the Dive Logs page and the Color page's
    // matching read, the same.
    final indexed = await indexFolder(
      dir.path,
      TankConfig(),
      LogIndex.inFolder(dir.path),
    );
    expect(names(indexed.paths), ['a (merged).fit']);
    expect(File(p.join(dir.path, 'a.fit')).existsSync(), isTrue);

    // The merged log deleted: its two are listed again, and the record
    // of it goes with the next merge.
    File(p.join(dir.path, 'a (merged).fit')).deleteSync();
    expect(names(logFilesIn(dir.path)), ['a.fit', 'b.fit']);
    write('c.fit', 'air');
    recordMerged(dir.path, 'c.fit', ['b.fit']);
    final kept = jsonDecode(
      File(p.join(dir.path, mergedLogsFile)).readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(kept.keys, ['c.fit']);
  });

  test('a record that cannot be read hides nothing', () {
    File(p.join(dir.path, mergedLogsFile)).writeAsStringSync('{not json');
    expect(mergedAwayIn(dir.path), isEmpty);
    expect(logFilesIn(dir.path), hasLength(3));
  });
}
