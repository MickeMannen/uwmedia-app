/// Which releases lose their downloads on GitHub
/// (`tool/prune_downloads.sh`). Nothing here reaches GitHub.
@TestOn('!windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final hasJq = Process.runSync('sh', ['-c', 'command -v jq']).exitCode == 0;

  Map<String, Object> release(
    String tag, {
    bool draft = false,
    int files = 1,
  }) => {
    'tag_name': tag,
    'draft': draft,
    'assets': [
      for (var i = 0; i < files; i++) {'id': 100 + i, 'name': '$tag-$i'},
    ],
  };

  /// The tags whose files would go, one entry per file.
  Future<List<String>> removed(
    List<Map<String, Object>> releases, {
    String latest = '',
    String? keep,
  }) async {
    final process = await Process.start('bash', [
      'tool/prune_downloads.sh',
      if (keep != null) ...['--keep', keep],
      '--plan',
      latest,
    ]);
    process.stdin.write(jsonEncode(releases));
    await process.stdin.close();
    final out = await process.stdout.transform(utf8.decoder).join();
    final err = await process.stderr.transform(utf8.decoder).join();
    expect(await process.exitCode, 0, reason: err);
    return [
      for (final line in const LineSplitter().convert(out))
        line.split('\t').first,
    ];
  }

  group('old downloads', skip: hasJq ? false : 'jq is not installed', () {
    test('the active series keeps five, an older one its newest', () async {
      expect(
        await removed([
          for (var i = 0; i <= 6; i++) release('v0.3.$i'),
          for (var i = 0; i <= 2; i++) release('v0.2.$i'),
          release('v0.1.6'),
        ]),
        ['v0.3.1', 'v0.3.0', 'v0.2.1', 'v0.2.0'],
      );
    });

    test(
      'versions are numbers: 0.10 is after 0.9, 0.9.10 after 0.9.9',
      () async {
        expect(
          await removed([
            release('v0.9.9'),
            release('v0.10.0'),
            release('v0.9.10'),
          ]),
          ['v0.9.9'],
        );
      },
    );

    test('every file of a release goes', () async {
      expect(
        await removed([
          release('v0.2.0', files: 3),
          release('v0.2.1'),
          release('v0.3.0'),
        ]),
        ['v0.2.0', 'v0.2.0', 'v0.2.0'],
      );
    });

    test('the tools, drafts, Latest and the one asked for stay', () async {
      expect(
        await removed(
          [
            release('deps-2026.11'),
            release('deps-2026.12'),
            release('v0.3.0'),
            release('v0.2.4'),
            release('v0.2.3'),
            release('v0.2.2'),
            release('v0.2.1', draft: true),
            release('v0.2.0'),
          ],
          latest: 'v0.2.3',
          keep: 'v0.2.2',
        ),
        ['v0.2.0'],
      );
    });

    test('a release without files takes no place', () async {
      expect(
        await removed([
          release('v0.3.0', files: 0),
          release('v0.2.8', files: 0),
          for (var i = 1; i <= 5; i++) release('v0.2.$i'),
        ]),
        isEmpty,
      );
    });
  });
}
