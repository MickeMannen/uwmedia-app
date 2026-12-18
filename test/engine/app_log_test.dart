// The app's log and the problem report made of it (spec §10.76;
// lib/engine/app_log.dart, lib/core/diagnostics/report.dart).
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/diagnostics/report.dart';
import 'package:uwmedia_app/core/util/naive_time.dart';
import 'package:uwmedia_app/engine/app_log.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('uwmedia_log_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a line: when, where, what, on one line', () {
    expect(
      logLine(naive(2026, 11, 18, 21, 3, 9), 'Color', 'Reef.MP4: failed\n'),
      '2026-11-18 21:03:09 [Color] Reef.MP4: failed',
    );
    // What a tool printed on several lines stays one line of the log.
    expect(
      logLine(naive(2026, 1, 2), 'Error', 'first\r\n  second\n\nthird'),
      '2026-01-02 00:00:00 [Error] first | second | third',
    );
  });

  test('an error\'s stack trace is cut short, a line said again is said '
      'once (owner\'s report, 2026-12-03)', () {
    final trace = [for (var i = 0; i < 103; i++) '#$i      paint (a.dart:$i)'];
    final line = logLine(
      naive(2026, 12, 2, 10, 13),
      'Error',
      'Failed to rasterize a picture.\n${trace.join('\n')}',
    );
    expect(
      line,
      '2026-12-02 10:13:00 [Error] Failed to rasterize a picture. | '
      '${trace.take(traceFrames).join(' | ')} | … 95 more frames',
    );
    // A short one, and a line with no trace, stay as they are.
    final short = logLine(
      naive(2026, 12, 2),
      'Error',
      'no\n#0      a (a.dart)',
    );
    expect(short, '2026-12-02 00:00:00 [Error] no | #0      a (a.dart)');
    expect(shortTrace('a | b | c'), 'a | b | c');

    // In a report: a line of a build before this is cut too, and the
    // same line running is one line and a count, whatever its second.
    final old = '2026-12-02 10:13:01 [Error] Failed. | ${trace.join(' | ')}';
    final cut = shortTrace(old);
    final text = reportText(
      const {'Version': '0.2.3'},
      [
        '2026-12-02 10:12:00 [Color] Finished',
        old,
        old.replaceFirst('10:13:01', '10:13:02'),
        old.replaceFirst('10:13:01', '10:13:02'),
        '2026-12-02 10:16:09 [App] Asked to quit',
        '2026-12-02 10:16:10 [App] Asked to quit',
      ],
    );
    expect(text.split('\n'), [
      'UWMedia problem report',
      'Version: 0.2.3',
      '',
      'Log of this run (5 lines):',
      '2026-12-02 10:12:00 [Color] Finished',
      cut,
      '  … the same 2 more times',
      '2026-12-02 10:16:09 [App] Asked to quit',
      '  … the same 1 more time',
      '',
    ]);
  });

  test(
    'work under way is known while it goes, and slow work is written',
    () async {
      final file = File(p.join(tmp.path, 'cache', appLogFilename));
      final log = AppLog.instance = AppLog(
        file,
        now: () => naive(2026, 11, 26),
      );
      addTearDown(() => AppLog.instance = null);
      expect(AppLog.underWay(), isEmpty);

      final gate = Completer<int>();
      final quick = AppLog.timed('Tools', 'ffmpeg -version', () => gate.future);
      final always = AppLog.timed(
        'App',
        'Finding Pictures',
        () => gate.future,
        slowMs: 0,
      );
      final failing = AppLog.timed<int>(
        'Tools',
        'exiftool -ver',
        () async => throw const FormatException('no'),
        slowMs: 0,
      );
      await expectLater(failing, throwsFormatException);
      // Two still going, each with its time so far; the failed one is done.
      expect(AppLog.underWay(), [
        matches(r'^ffmpeg -version \(\d+ ms\)$'),
        matches(r'^Finding Pictures \(\d+ ms\)$'),
      ]);
      gate.complete(7);
      expect(await quick, 7);
      expect(await always, 7);
      expect(AppLog.underWay(), isEmpty);
      // The quick one is not written; the one always written and the failed
      // one are.
      expect(log.tail(), [
        matches(r'\[Tools\] exiftool -ver failed after \d+ ms$'),
        matches(r'\[App\] Finding Pictures took \d+ ms$'),
      ]);
    },
  );

  test('lines are kept in the file, and read back', () {
    final file = File(p.join(tmp.path, 'cache', appLogFilename));
    var at = naive(2026, 11, 18, 21);
    final log = AppLog(file, now: () => at)
      ..add('App', 'Started')
      ..add('Color', '   ');
    at = naive(2026, 11, 18, 21, 0, 5);
    log.add('Color', 'Finished');
    expect(log.tail(), [
      '2026-11-18 21:00:00 [App] Started',
      '2026-11-18 21:00:05 [Color] Finished',
    ]);
    expect(log.tail(1), ['2026-11-18 21:00:05 [Color] Finished']);
    // Another start goes on in the same file.
    AppLog(file, now: () => at).add('App', 'Started again');
    expect(log.tail(), hasLength(3));
  });

  test('a large log starts anew, the one before kept beside it', () {
    final file = File(p.join(tmp.path, appLogFilename))
      ..writeAsStringSync('${'old line\n' * 9}${'x' * appLogMaxBytes}\n');
    final log = AppLog(file, now: () => naive(2026, 11, 18))..add('App', 'new');
    expect(File('${file.path}.1').existsSync(), isTrue);
    expect(file.readAsLinesSync(), ['2026-11-18 00:00:00 [App] new']);
    // The report reaches back into the one before.
    expect(log.tail(3)[1], startsWith('xxx'));
    expect(log.tail(3).last, endsWith('new'));
  });

  test('a log that cannot be written does not stop the app', () {
    final blocked = File(p.join(tmp.path, 'not_a_folder'))
      ..writeAsStringSync('x');
    final log = AppLog(File(p.join(blocked.path, appLogFilename)))
      ..add('App', 'Started');
    expect(log.tail(), isEmpty);
    // Without a running log a note goes nowhere.
    AppLog.instance = null;
    AppLog.note('Color', 'nothing');
  });

  test('the report: the facts, then the last lines', () {
    expect(
      reportText({'Version': '0.1.0', 'System': 'ios 18.1'}, ['a', 'b']),
      'UWMedia problem report\n'
      'Version: 0.1.0\n'
      'System: ios 18.1\n'
      '\n'
      'Log of this run (2 lines):\n'
      'a\n'
      'b\n',
    );
    expect(reportText(const {}, const []), contains('The log is empty.'));
    final long = [for (var i = 0; i < reportLogLines + 50; i++) 'line $i'];
    final lines = reportText(const {}, long).split('\n');
    expect(lines, contains('Log of this run ($reportLogLines lines):'));
    expect(lines, isNot(contains('line 49')));
    expect(lines, contains('line 50'));
  });

  test('the report carries this run\'s lines only, from its start '
      '(owner, 2026-12-18)', () {
    const log = [
      '2026-12-04 12:23:09 [App] Started on windows 10',
      '2026-12-04 12:28:45 [App] Asked to quit',
      '2026-12-18 09:40:57 [App] Started on windows 10',
      '2026-12-18 09:44:25 [App] Asked to quit',
    ];
    final text = reportText(const {}, log);
    expect(text, contains('Log of this run (2 lines):'));
    expect(text, isNot(contains('2026-12-04')));
    expect(text, contains('2026-12-18 09:40:57 [App] Started on windows 10'));
    // The start further back than the lines given: all of them are this
    // run's.
    expect(thisRunLines(const ['a', 'b']), ['a', 'b']);
  });
}
