// The tools that are going (`trackTool`, `killAllTools` in
// lib/engine/desktop/process_runner.dart, spec §10.157): a started tool
// is among them until it ends, and the app that closes ends them all,
// with real processes that would run for a minute.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/engine/desktop/process_runner.dart';

// Something on every desktop that runs for a minute and writes little.
Future<Process> sleeper() => Platform.isWindows
    ? Process.start('ping', ['-n', '60', '127.0.0.1'])
    : Process.start('sleep', ['60']);

void main() {
  test('nothing going: nothing to end', () async {
    expect(liveToolCount, 0);
    await killAllTools();
  });

  test('a tool is going until it ends by itself', () async {
    final tool = trackTool(
      Platform.isWindows
          ? await Process.start('cmd', ['/c', 'exit', '0'])
          : await Process.start('true', const []),
    );
    await tool.stdout.drain<void>();
    await tool.exitCode;
    await pumpEventQueue();
    expect(liveToolCount, 0);
  });

  test('a run through the runner is going, and ended on a timeout', () async {
    final run = runCapture(
      Platform.isWindows ? 'ping' : 'sleep',
      Platform.isWindows ? ['-n', '60', '127.0.0.1'] : ['60'],
      timeout: const Duration(milliseconds: 300),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(liveToolCount, 1);
    expect(await run, isNull);
    await pumpEventQueue();
    expect(liveToolCount, 0);
  });

  test('killAllTools ends every tool that is going', () async {
    final first = trackTool(await sleeper());
    final second = trackTool(await sleeper());
    for (final tool in [first, second]) {
      // Not read: an unread pipe must not keep them.
      tool.stdout.drain<void>().ignore();
      tool.stderr.drain<void>().ignore();
    }
    expect(liveToolCount, 2);
    final watch = Stopwatch()..start();
    await killAllTools();
    // Ended, not run to their end.
    expect(await first.exitCode, isNot(0));
    expect(await second.exitCode, isNot(0));
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    await pumpEventQueue();
    expect(liveToolCount, 0);
  });
}
