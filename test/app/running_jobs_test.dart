// What the app is doing that closing it would cut short
// (`RunningJobs` in lib/app/services.dart, spec §10.157): named while it
// lasts, stopped all at once and waited for (not for ever), and the
// batch gate's page among it.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/app/services.dart';

void main() {
  test('named from begin to end, each name once, in order', () {
    final jobs = RunningJobs();
    expect(jobs.isEmpty, isTrue);
    expect(jobs.names, isEmpty);
    final color = jobs.begin('Color');
    final tags = jobs.begin('Tag Editor');
    final more = jobs.begin('Tag Editor');
    expect(jobs.isEmpty, isFalse);
    expect(jobs.names, ['Color', 'Tag Editor']);
    jobs.end(tags);
    expect(jobs.names, ['Color', 'Tag Editor']);
    jobs.end(more);
    expect(jobs.names, ['Color']);
    jobs
      ..end(color)
      // Over already, and none at all.
      ..end(color)
      ..end(null);
    expect(jobs.isEmpty, isTrue);
  });

  test('during: over when the work is, also when it throws', () async {
    final jobs = RunningJobs();
    final hold = Completer<int>();
    final work = jobs.during('Saving', () => hold.future);
    expect(jobs.names, ['Saving']);
    hold.complete(3);
    expect(await work, 3);
    expect(jobs.isEmpty, isTrue);

    await expectLater(
      jobs.during<void>('Saving', () async => throw StateError('no')),
      throwsStateError,
    );
    expect(jobs.isEmpty, isTrue);
  });

  test('watch: a job while the watched thing says so', () {
    final jobs = RunningJobs();
    final following = ValueNotifier(false);
    final unwatch = jobs.watch(following, () => following.value, 'Following');
    expect(jobs.isEmpty, isTrue);
    following.value = true;
    expect(jobs.names, ['Following']);
    following.value = false;
    expect(jobs.isEmpty, isTrue);
    following.value = true;
    unwatch();
    expect(jobs.isEmpty, isTrue, reason: 'the watch ended, the job with it');
    following.value = false;
    following.value = true;
    expect(jobs.isEmpty, isTrue);
  });

  test('stopAll: every Stop called, waited for until all are over', () async {
    final jobs = RunningJobs();
    final stopped = <String>[];
    late final Object color;
    late final Object download;
    color = jobs.begin(
      'Color',
      stop: () async {
        stopped.add('Color');
        // The run ends a moment after its Stop.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        jobs.end(color);
      },
    );
    download = jobs.begin(
      'Download',
      stop: () async {
        stopped.add('Download');
        jobs.end(download);
      },
    );
    // No Stop of its own: short, and waited for.
    final tags = jobs.begin('Tag Editor');
    Timer(const Duration(milliseconds: 40), () => jobs.end(tags));

    await jobs.stopAll();
    expect(stopped, ['Color', 'Download']);
    expect(jobs.isEmpty, isTrue);
    // Nothing left: at once.
    await jobs.stopAll();
  });

  test('stopAll: a Stop that throws or never ends holds up no longer than '
      'the time given', () {
    fakeAsync((async) {
      final jobs = RunningJobs()
        ..begin('Throws', stop: () => throw StateError('no'))
        ..begin('Throws later', stop: () async => throw StateError('no'))
        ..begin('Hangs', stop: () => Completer<void>().future)
        ..begin('Tag Editor');
      var done = false;
      jobs.stopAll(within: const Duration(seconds: 3)).then((_) => done = true);
      async.elapse(const Duration(seconds: 2));
      expect(done, isFalse);
      async.elapse(const Duration(seconds: 2));
      expect(done, isTrue);
      expect(jobs.names.length, 4, reason: 'they never ended');
    });
  });

  test('the batch gate: its page is a job while it holds the gate', () async {
    final jobs = RunningJobs();
    final gate = BatchGate(jobs: jobs);
    var stops = 0;
    expect(gate.enter('Color', stop: () async => stops++), isTrue);
    expect(jobs.names, ['Color']);
    // Another page is refused and is no job; the holder again is not a
    // second one.
    expect(gate.enter('Resize'), isFalse);
    expect(gate.enter('Color'), isTrue);
    expect(jobs.names, ['Color']);
    gate.leave('Resize');
    expect(jobs.names, ['Color']);
    unawaited(jobs.stopAll(within: Duration.zero));
    await pumpEventQueue();
    expect(stops, 1);
    gate.leave('Color');
    expect(jobs.isEmpty, isTrue);
    expect(gate.owner, isNull);

    // Without jobs, as before.
    final plain = BatchGate();
    expect(plain.enter('Color'), isTrue);
    plain.leave('Color');
    expect(plain.owner, isNull);
  });
}
