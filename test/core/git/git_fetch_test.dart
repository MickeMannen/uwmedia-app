// The reader of a git repository's newest state (spec §10.170) against
// git itself: a repository made at test time, asked as a server is asked
// (git's own `upload-pack`), and its files read back. Needs git on the
// PATH; without it the tests that ask git skip themselves.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/git/git_fetch.dart';

import '../../helpers/tools.dart';

Future<String> _git(String dir, List<String> args, {List<int>? stdin}) async {
  final process = await Process.start('git', [
    '-c', 'user.name=Test', '-c', 'user.email=test@example.com', //
    '-c', 'commit.gpgsign=false', '-c', 'init.defaultBranch=main',
    ...args,
  ], workingDirectory: dir);
  if (stdin != null) {
    process.stdin.add(stdin);
  }
  await process.stdin.close();
  final out = await process.stdout.transform(latin1.decoder).join();
  final err = await process.stderr.transform(utf8.decoder).join();
  expect(await process.exitCode, 0, reason: '$args: $err');
  return out;
}

Future<Uint8List> _gitBytes(
  String dir,
  List<String> args,
  List<int> stdin,
) async {
  final process = await Process.start('git', args, workingDirectory: dir);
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

  test("the protocol's lines: a length, then the text", () {
    expect(ascii.decode(pktLine('done\n')), '0009done\n');
    final lines = pktLines(
      Uint8List.fromList([...pktLine('a\n'), ...pktFlush, ...pktLine('bc')]),
    );
    expect(lines.map((l) => l == null ? null : ascii.decode(l)), [
      'a\n',
      null,
      'bc',
    ]);
    expect(
      () => pktLines(Uint8List.fromList(ascii.encode('00ffab'))),
      throwsA(isA<GitFormatException>()),
    );
    expect(
      () => pktLines(Uint8List.fromList(ascii.encode('<html>'))),
      throwsA(isA<GitFormatException>()),
    );
  });

  test('what a server has: its branches, and what it can do', () {
    final sha = 'a' * 40;
    final other = 'b' * 40;
    final answer = Uint8List.fromList([
      ...pktLine('# service=git-upload-pack\n'),
      ...pktFlush,
      ...pktLine('$sha HEAD\u0000multi_ack side-band-64k ofs-delta shallow\n'),
      ...pktLine('$other refs/heads/diver@example.com\n'),
      ...pktFlush,
    ]);
    final (:refs, :capabilities) = parseRefs(answer);
    expect(refs, {'HEAD': sha, 'refs/heads/diver@example.com': other});
    expect(
      capabilities,
      containsAll(['side-band-64k', 'ofs-delta', 'shallow']),
    );
  });

  test('the request: the commit, without its history where that can be', () {
    final sha = 'c' * 40;
    expect(
      ascii.decode(uploadPackRequest(sha, {'side-band-64k', 'shallow'})),
      '004ewant $sha side-band-64k agent=uwmedia\n'
      '000ddeepen 1\n'
      '0000'
      '0009done\n',
    );
    // A server that cannot leave the history out is asked for all of it.
    expect(
      ascii.decode(uploadPackRequest(sha, const {})),
      '${ascii.decode(pktLine('want $sha agent=uwmedia\n'))}00000009done\n',
    );
  });

  test("the server's refusal is said in its own words", () {
    expect(
      () => packOf(Uint8List.fromList(pktLine('ERR access denied\n'))),
      throwsA(
        isA<GitFormatException>().having(
          (e) => e.message,
          'message',
          'access denied',
        ),
      ),
    );
    expect(
      () => packOf(Uint8List.fromList(pktLine('NAK\n'))),
      throwsA(isA<GitFormatException>()),
    );
  });

  test('a repository of git, fetched as from a server and read back', () async {
    final tmp = Directory.systemTemp.createTempSync('uwmedia_git_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = tmp.path;
    await _git(repo, ['init', '-q']);
    // Folders, a file with other letters in its name, a large file that
    // changes a little between two commits (stored as a difference
    // once the repository is packed), and an empty one.
    final big = List.generate(4000, (i) => 'line $i of the big file\n').join();
    final files = <String, List<int>>{
      '00-Subsurface': utf8.encode('version 3\n'),
      '2026/12/15-Tue-10=30=00/Dive-12': utf8.encode('duration 42:10 min\n'),
      '2026/12/15-Tue-10=30=00/Divecomputer': utf8.encode(big),
      '01-Divesites/Site-0a1b2c3d': utf8.encode('name "Blå hålet"\n'),
      'empty': const [],
      'bytes.bin': List.generate(70000, (i) => (i * 7) % 256),
    };
    void write(Map<String, List<int>> all) {
      for (final MapEntry(:key, :value) in all.entries) {
        File(p.join(repo, key))
          ..createSync(recursive: true)
          ..writeAsBytesSync(value);
      }
    }

    write(files);
    await _git(repo, ['add', '-A']);
    await _git(repo, ['commit', '-q', '-m', 'first']);
    // The second state: the big file with one line changed, a file
    // gone, one new.
    files['2026/12/15-Tue-10=30=00/Divecomputer'] = utf8.encode(
      big.replaceFirst('line 2000 of', 'line 2000, changed, of'),
    );
    files.remove('empty');
    File(p.join(repo, 'empty')).deleteSync();
    files['2026/12/16-Wed-09=00=00/Dive'] = utf8.encode('notrip\n');
    write(files);
    await _git(repo, ['add', '-A']);
    await _git(repo, ['commit', '-q', '-m', 'second']);
    // Packed hard, so that files are stored as differences.
    await _git(repo, ['repack', '-a', '-d', '-f', '--depth=50', '--window=50']);

    final head = (await _git(repo, ['rev-parse', 'HEAD'])).trim();
    for (final shallow in [true, false]) {
      // What the server says it has.
      final advert = await _gitBytes(repo, [
        'upload-pack', '--stateless-rpc', '--advertise-refs', '.', //
      ], const []);
      final (:refs, :capabilities) = parseRefs(advert);
      expect(refs['refs/heads/main'], head);
      expect(capabilities, contains('side-band-64k'));
      // The request, and what comes back.
      final request = uploadPackRequest(head, {
        for (final c in capabilities)
          if (shallow || c != 'shallow') c,
      });
      final answer = await _gitBytes(repo, [
        'upload-pack', '--stateless-rpc', '.', //
      ], request);
      final objects = readPack(packOf(answer));
      final read = filesOfCommit(objects, head);
      expect(read.keys.toSet(), files.keys.toSet(), reason: 'shallow $shallow');
      for (final MapEntry(:key, :value) in files.entries) {
        expect(read[key], value, reason: '$key, shallow $shallow');
      }
      // Without its history only the one commit comes.
      final commits = objects.values.where((o) => o.type == 'commit').length;
      expect(commits, shallow ? 1 : 2);
      // Every object's name is the one git gives it.
      expect(objects.keys, contains(head));
    }

    // A packed file taken straight from the repository, where git has
    // stored files as differences from others.
    final packFile = Directory(p.join(repo, '.git', 'objects', 'pack'))
        .listSync()
        .whereType<File>()
        .firstWhere((f) => f.path.endsWith('.pack'));
    final verify = await _git(repo, ['verify-pack', '-v', packFile.path]);
    expect(
      RegExp(
        r'^[0-9a-f]{40} \w+ +\d+ \d+ \d+ \d+ [0-9a-f]{40}$',
        multiLine: true,
      ).hasMatch(verify),
      isTrue,
      reason: 'the test wants a pack with differences in it:\n$verify',
    );
    final direct = readPack(packFile.readAsBytesSync());
    final again = filesOfCommit(direct, head);
    for (final MapEntry(:key, :value) in files.entries) {
      expect(again[key], value, reason: '$key, from the pack file');
    }
  }, skip: skip);

  test('what is no packed file is refused', () {
    expect(
      () => readPack(Uint8List.fromList(utf8.encode('<html>Sign in</html>'))),
      throwsA(isA<GitFormatException>()),
    );
    expect(
      () => filesOfCommit(const {}, 'd' * 40),
      throwsA(isA<GitFormatException>()),
    );
  });
}
