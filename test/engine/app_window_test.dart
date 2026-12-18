// The desktop window kept between runs (lib/engine/app_window.dart, spec
// §13.6) on a made-up window: placed from the kept text before it is
// shown, shown also when placing fails, saved a moment after the last
// change and at once on closing, a maximised window keeping the frame it
// had before, a minimised or full-screen one changing nothing.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/window/window_placement.dart';
import 'package:uwmedia_app/engine/app_window.dart';

class FakeHost implements WindowHost {
  List<WindowRect> areas = const [WindowRect(0, 0, 2560, 1392)];
  WindowRect frame = const WindowRect(0, 0, 1280, 800);
  WindowMode current = WindowMode.normal;
  final calls = <String>[];
  WindowState? placed;
  (double, double)? minimum;
  bool failPlacing = false;
  void Function()? changed;
  Future<void> Function()? closing;

  @override
  Future<List<WindowRect>> workAreas() async => areas;

  @override
  Future<WindowRect> bounds() async => frame;

  @override
  Future<WindowMode> mode() async => current;

  @override
  Future<void> place(
    WindowState state,
    double minWidth,
    double minHeight,
  ) async {
    calls.add('place');
    if (failPlacing) {
      throw StateError('no window');
    }
    placed = state;
    minimum = (minWidth, minHeight);
    frame = state.bounds;
  }

  @override
  Future<void> show() async => calls.add('show');

  @override
  Future<void> listen({
    required void Function() changed,
    required Future<void> Function() closing,
  }) async {
    calls.add('listen');
    this.changed = changed;
    this.closing = closing;
  }
}

void main() {
  late FakeHost host;
  String? kept;
  var writes = 0;

  WindowKeeper keeper() => WindowKeeper(
    host: host,
    read: () => kept,
    write: (text) {
      kept = text;
      writes++;
    },
  );

  setUp(() {
    host = FakeHost();
    kept = null;
    writes = 0;
  });

  test('the first launch: placed, then shown', () async {
    await keeper().start();
    expect(host.calls, ['place', 'listen', 'show']);
    expect(host.placed, WindowState(firstBounds(host.areas.first)));
    expect(host.minimum, (minWindowWidth, minWindowHeight));
    expect(writes, 0);
  });

  test('the kept window put back, maximised', () async {
    const state = WindowState(WindowRect(50, 60, 1500, 900), maximized: true);
    kept = encodeWindowState(state);
    await keeper().start();
    expect(host.placed, state);
  });

  test('a damaged file is a first launch', () async {
    kept = '{"x": ';
    await keeper().start();
    expect(host.placed, WindowState(firstBounds(host.areas.first)));
  });

  test('shown and kept even when placing fails', () async {
    host.failPlacing = true;
    await expectLater(keeper().start(), throwsStateError);
    expect(host.calls, ['place', 'listen', 'show']);
  });

  test('no saves after closing', () {
    fakeAsync((async) {
      keeper().start();
      async.flushMicrotasks();
      host.closing!();
      async.flushMicrotasks();
      expect(writes, 1);
      host.changed!();
      async.elapse(const Duration(seconds: 2));
      expect(writes, 1);
    });
  });

  test('saved half a second after the last change', () {
    fakeAsync((async) {
      keeper().start();
      async.flushMicrotasks();
      host.frame = const WindowRect(10, 20, 1300, 850);
      host.changed!();
      async.elapse(const Duration(milliseconds: 300));
      host.frame = const WindowRect(30, 40, 1400, 900);
      host.changed!();
      async.elapse(const Duration(milliseconds: 300));
      expect(writes, 0);
      async.elapse(const Duration(milliseconds: 300));
      expect(writes, 1);
      expect(
        decodeWindowState(kept!),
        const WindowState(WindowRect(30, 40, 1400, 900)),
      );
    });
  });

  test('saved at once on closing, the pending save dropped', () {
    fakeAsync((async) {
      keeper().start();
      async.flushMicrotasks();
      host.frame = const WindowRect(10, 20, 1300, 850);
      host.changed!();
      host.closing!();
      async.flushMicrotasks();
      expect(writes, 1);
      async.elapse(const Duration(seconds: 2));
      expect(writes, 1);
      expect(decodeWindowState(kept!)!.bounds, host.frame);
    });
  });

  test('maximised: the frame of before kept, with the flag', () async {
    await keeper().start();
    host.frame = const WindowRect(100, 100, 1300, 850);
    await host.closing!();
    host.current = WindowMode.maximized;
    host.frame = const WindowRect(0, 0, 2560, 1392);
    await host.closing!();
    expect(
      decodeWindowState(kept!),
      const WindowState(WindowRect(100, 100, 1300, 850), maximized: true),
    );
    // Back to a window: the flag goes.
    host.current = WindowMode.normal;
    host.frame = const WindowRect(100, 100, 1300, 850);
    await host.closing!();
    expect(decodeWindowState(kept!)!.maximized, isFalse);
  });

  test('minimised or full screen: the state of before', () async {
    const state = WindowState(WindowRect(50, 60, 1500, 900), maximized: true);
    kept = encodeWindowState(state);
    await keeper().start();
    for (final mode in [WindowMode.minimized, WindowMode.fullScreen]) {
      host.current = mode;
      host.frame = const WindowRect(-32000, -32000, 160, 28);
      await host.closing!();
      expect(decodeWindowState(kept!), state, reason: '$mode');
    }
  });

  // The close of the app during a run (`CloseGuard`, spec §10.157) on
  // the same made-up window: what the close button and the system's
  // "quit" do, in their order.
  group('closing during a run', () {
    late List<String> did;
    late List<String> running;
    late List<List<String>> asked;
    Completer<bool>? answer;
    late CloseGuard guard;

    Future<void> Function() step(String name) =>
        () async => did.add(name);

    // The close button as the desktop's host presses it: the keeper's
    // save, then the window hidden and destroyed.
    Future<bool> close() => guard.closeWindow(
      save: () async {
        did.add('save');
        await host.closing!();
      },
      hide: step('hide'),
      destroy: step('destroy'),
    );

    Future<bool> quit() => guard.quit(
      save: () async {
        did.add('save');
        await host.closing!();
      },
    );

    setUp(() async {
      did = [];
      running = [];
      asked = [];
      answer = null;
      guard =
          CloseGuard(
              running: () => running,
              stopJobs: step('stop'),
              killTools: step('kill'),
            )
            ..ask = (names) {
              asked.add(names);
              did.add('ask');
              return (answer = Completer<bool>()).future;
            }
            ..toFront = step('front');
      await keeper().start();
    });

    test('a page over the others takes the close button, not a quit '
        '(spec §10.178)', () async {
      var open = true;
      guard.back = () {
        if (!open) {
          return false;
        }
        open = false;
        did.add('back');
        return true;
      };
      expect(await close(), isFalse);
      expect(did, ['back'], reason: 'the app stays, nothing saved or ended');
      // The page is closed: the next close is the app's.
      expect(await close(), isTrue);
      expect(did, ['back', 'save', 'hide', 'stop', 'kill', 'destroy']);
    });

    test('Windows: one click is a close and a quit; with a page over the '
        'others both are the page\'s, and the next click closes the app '
        '(owner on Windows, 2026-12-18; spec §10.219)', () async {
      // The page answers both parts of one click, closing itself once.
      var taken = false;
      guard.back = () {
        if (!taken) {
          taken = true;
          did.add('back');
        }
        return true;
      };
      expect(await close(), isFalse);
      // The quit part, as the desktop's host asks it off a Mac.
      expect(guard.pageTakesClose(), isTrue);
      expect(did, ['back'], reason: 'nothing saved or ended');
      // The page is gone.
      guard.back = null;
      final closing = close();
      expect(guard.pageTakesClose(), isFalse);
      expect(await quit(), isTrue);
      expect(await closing, isTrue);
      expect(did.last, 'destroy');
      expect(did.where((d) => d == 'hide'), hasLength(1));
    });

    test('a quit the system did not end the app with: the close button '
        'still closes it (spec §10.219)', () async {
      expect(await quit(), isTrue);
      expect(did, ['save', 'stop', 'kill']);
      // Before: going already, every click did nothing.
      expect(await close(), isTrue);
      expect(did.last, 'destroy');
      // Once closing, a second click does nothing more.
      did.clear();
      expect(await close(), isFalse);
      expect(did, isEmpty);
    });

    test('quitting the app does not ask the page over the others', () async {
      guard.back = () {
        did.add('back');
        return true;
      };
      expect(await quit(), isTrue);
      expect(did, ['save', 'stop', 'kill']);
    });

    test('nothing running: no question, the window goes at once', () async {
      expect(await close(), isTrue);
      expect(asked, isEmpty);
      expect(did, ['save', 'hide', 'stop', 'kill', 'destroy']);
      expect(writes, 1);
    });

    test('"Keep running": nothing saved, the window kept as before', () {
      fakeAsync((async) {
        running = ['Color', 'Tag Editor'];
        bool? closed;
        close().then((value) => closed = value);
        async.flushMicrotasks();
        expect(asked, [
          ['Color', 'Tag Editor'],
        ]);
        expect(did, ['front', 'ask'], reason: 'asked before anything else');
        answer!.complete(false);
        async.flushMicrotasks();
        expect(closed, isFalse);
        expect(did, ['front', 'ask']);
        expect(writes, 0);
        // The keeper is not closing: a later move is still saved.
        host.frame = const WindowRect(300, 200, 1400, 900);
        host.changed!();
        async.elapse(const Duration(seconds: 1));
        expect(writes, 1);
        expect(
          decodeWindowState(kept!)!.bounds,
          const WindowRect(300, 200, 1400, 900),
        );
      });
    });

    test('"Stop and close": saved, hidden, the jobs stopped, the tools '
        'ended, then destroyed', () async {
      running = ['Resize'];
      final closing = close();
      await pumpEventQueue();
      answer!.complete(true);
      expect(await closing, isTrue);
      expect(did, [
        'front', 'ask', 'save', 'hide', 'stop', 'kill', 'destroy', //
      ]);
      expect(writes, 1);
    });

    test('a second close while the question is open is ignored', () async {
      running = ['Color'];
      final first = close();
      await pumpEventQueue();
      expect(await close(), isFalse);
      expect(await quit(), isFalse);
      expect(asked.length, 1, reason: 'not asked again');
      expect(did, ['front', 'ask']);
      answer!.complete(true);
      expect(await first, isTrue);
      expect(did.last, 'destroy');
      // Going already: the button does nothing more, and the system's
      // question as the app ends (a Mac's) is answered without asking.
      did.clear();
      expect(await close(), isFalse);
      expect(await quit(), isTrue);
      expect(did, isEmpty);
      expect(asked.length, 1);
    });

    test('asked to quit: cancelled by "Keep running", asked again the '
        'next time', () async {
      running = ['Overlay Generator'];
      var quitting = quit();
      await pumpEventQueue();
      answer!.complete(false);
      expect(await quitting, isFalse);
      expect(did, ['front', 'ask']);
      expect(writes, 0);

      quitting = quit();
      await pumpEventQueue();
      expect(asked.length, 2);
      answer!.complete(true);
      expect(await quitting, isTrue);
      expect(did, ['front', 'ask', 'front', 'ask', 'save', 'stop', 'kill']);
    });

    test('asked to quit with nothing running: saved and gone', () async {
      expect(await quit(), isTrue);
      expect(asked, isEmpty);
      expect(did, ['save', 'stop', 'kill']);
    });

    test('nobody to ask, or a Stop that fails: the app still goes', () async {
      running = ['Color'];
      guard = CloseGuard(
        running: () => running,
        stopJobs: () async => throw StateError('no'),
        killTools: () async => throw StateError('no'),
      );
      expect(await close(), isTrue);
      expect(did, ['save', 'hide', 'destroy']);
    });
  });
}
