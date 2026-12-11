// The question before the desktop app closes during a run
// (`askStopAndClose` in lib/app/shell.dart, spec §10.157): what runs is
// named, "Keep running" is what Enter and Escape say, and the app's
// shell answers the window's close with it.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/app/shell.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/engine/app_window.dart';

void main() {
  Future<Future<bool>> ask(WidgetTester tester, List<String> running) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    final answer = askStopAndClose(context, running);
    await tester.pumpAndSettle();
    return answer;
  }

  testWidgets('one run named; "Stop and close" is yes', (tester) async {
    final answer = await ask(tester, ['Color']);
    expect(find.text('Still running'), findsOneWidget);
    expect(
      find.text(
        'Color is still running. Closing UWMedia now stops it, and the '
        'file being written is not finished.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Stop and close'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
    expect(find.text('Still running'), findsNothing);
  });

  testWidgets('several named; "Keep running" is no', (tester) async {
    final answer = await ask(tester, [
      'Resize',
      'Tag Editor',
      'Saving into Photos',
    ]);
    expect(
      find.textContaining(
        'Resize, Tag Editor and Saving into Photos are still running. '
        'Closing UWMedia now stops them',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Keep running'));
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });

  testWidgets('Enter is "Keep running", the button in focus', (tester) async {
    final answer = await ask(tester, ['Color']);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });

  testWidgets('Escape keeps the app open', (tester) async {
    final answer = await ask(tester, ['Color']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });

  testWidgets('the shell answers the window\'s close while it is shown', (
    tester,
  ) async {
    final tmp = Directory.systemTemp.createTempSync('uwmedia_close_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final jobs = RunningJobs();
    final did = <String>[];
    final closing = CloseGuard(
      running: () => jobs.names,
      stopJobs: () async => did.add('stop'),
      killTools: () async => did.add('kill'),
    );
    final services = AppServices(
      capabilities: const Capabilities(desktop: true),
      config: ConfigStore(() => Directory(p.join(tmp.path, 'config'))),
      home: tmp.path,
      dataDir: () => Directory(p.join(tmp.path, 'data')),
      tempDir: (prefix) => tmp.createTempSync(prefix),
      jobs: jobs,
      closing: closing,
    );
    expect(services.batches.jobs, same(jobs));
    await tester.pumpWidget(
      MaterialApp(
        home: AppShell(
          services: services,
          pages: [
            AppPage(
              title: 'Empty',
              icon: Icons.circle_outlined,
              build: (_) => const SizedBox(),
            ),
          ],
        ),
      ),
    );
    Future<bool> close() => closing.closeWindow(
      save: () async => did.add('save'),
      hide: () async => did.add('hide'),
      destroy: () async => did.add('destroy'),
    );

    // A run of the Color page: asked, and kept.
    expect(services.batches.enter('Color'), isTrue);
    var closed = close();
    await tester.pumpAndSettle();
    expect(find.textContaining('Color is still running'), findsOneWidget);
    await tester.tap(find.text('Keep running'));
    await tester.pumpAndSettle();
    expect(await closed, isFalse);
    expect(did, isEmpty);

    // Again, and closed.
    closed = close();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop and close'));
    await tester.pumpAndSettle();
    expect(await closed, isTrue);
    expect(did, ['save', 'hide', 'stop', 'kill', 'destroy']);

    // Off the screen the shell asks nothing any more.
    await tester.pumpWidget(const SizedBox());
    expect(closing.ask, isNull);
  });
}
