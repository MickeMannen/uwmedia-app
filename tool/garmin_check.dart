// A first try of Garmin's Personal API with the owner's own key, before
// the app uses it (roadmap v0.2.0 A1, `docs/design/garmin-investigate.md`
// "First step"): the key is exchanged for a token, the newest dives are
// listed, one is downloaded, and the app's own reader says what is in it.
//
//   dart run tool/garmin_check.dart [key file] [how many to list] [out folder]
//
// The key file holds the key and nothing else: `test_data/garmin_key.txt`
// when none is named (test_data is not in git). The downloaded zip and
// its FIT go to `build/garmin_check` when no folder is named. Nothing is
// sent anywhere but to Garmin, and the key is not printed.
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:uwmedia_app/core/parsers/registry.dart';
import 'package:uwmedia_app/engine/garmin_client.dart';

Future<void> main(List<String> args) async {
  final keyFile = File(args.isNotEmpty ? args[0] : 'test_data/garmin_key.txt');
  final most = args.length > 1 ? int.parse(args[1]) : 5;
  final out = Directory(args.length > 2 ? args[2] : 'build/garmin_check')
    ..createSync(recursive: true);
  if (!keyFile.existsSync()) {
    stderr.writeln(
      'No key file at ${keyFile.path}. Make a key at\n'
      '  https://connect.garmin.com/app/settings/personalApiToken\n'
      'and put it, alone, in that file.',
    );
    exit(2);
  }
  final key = keyFile.readAsStringSync().trim();
  final client = GarminClient();
  try {
    await client.token(key);
    stdout.writeln('The key was taken: a token was given.');
    final dives = await client.dives(key, most: most);
    stdout.writeln('${dives.length} of the newest dives:');
    for (final dive in dives) {
      stdout.writeln(
        '  ${dive.id}  ${dive.startLocal ?? '?'}  ${dive.type}'
        '${dive.manual ? '  (logged by hand)' : ''}  ${dive.name}',
      );
    }
    final withProfile = dives.where((d) => !d.manual).firstOrNull;
    if (withProfile == null) {
      stdout.writeln('None of them has a profile to download.');
      return;
    }
    final zip = await client.file(key, withProfile.id);
    final zipPath = '${out.path}/${withProfile.id}.zip';
    File(zipPath).writeAsBytesSync(zip);
    stdout.writeln(
      '\nDownloaded ${withProfile.id}: ${zip.length} bytes, $zipPath',
    );
    final archive = ZipDecoder().decodeBytes(zip);
    for (final entry in archive.files.where((f) => f.isFile)) {
      final bytes = entry.readBytes()!;
      final path = '${out.path}/${entry.name}';
      File(path).writeAsBytesSync(bytes);
      stdout.writeln('  in it: ${entry.name}, ${bytes.length} bytes');
      final read = parseLogFile(path, bytes);
      if (read == null || read.isEmpty) {
        stdout.writeln('    the app reads no dive from it');
        continue;
      }
      for (final dive in read) {
        final depths = [for (final w in dive.waypoints) ?w.depth];
        final withTanks = dive.waypoints
            .where((w) => w.tanks.isNotEmpty)
            .length;
        final deepest = depths.isEmpty
            ? '?'
            : depths.reduce((a, b) => a > b ? a : b).toStringAsFixed(1);
        stdout.writeln(
          '    a dive of ${dive.startTime}: ${dive.waypoints.length} '
          'samples, deepest $deepest m, $withTanks samples with a tank',
        );
      }
    }
    stdout.writeln(
      '\nTo compare: export the same dive with "Export Original" in Garmin '
      'Connect and compare the two FIT files (cmp, or their sizes).',
    );
  } on GarminException catch (e) {
    stderr.writeln('Garmin: ${e.message}');
    exit(1);
  }
}
