// Waiting in a widget test for work that takes real time (an isolate
// reading a dive log, a tool): a fixed pause is too short on a slow
// machine (the Windows runner, 2026-11-26) and too long everywhere else.
import 'package:flutter_test/flutter_test.dart';

/// Lets real time pass, a little at a time, until [found] finds
/// something or [timeout] is over; the caller's `expect` then says what
/// is missing.
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder found, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final clock = Stopwatch()..start();
  while (true) {
    await tester.pumpAndSettle();
    if (found.evaluate().isNotEmpty || clock.elapsed >= timeout) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
}

/// The same for a page with a bar that moves while it reads, where
/// `pumpAndSettle` never ends: frames and real time until [done], then
/// the page is let settle. Without [done] in [timeout] it returns as it is,
/// for the caller's `expect` to say what is missing.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final clock = Stopwatch()..start();
  while (true) {
    await tester.pump(const Duration(milliseconds: 50));
    if (done()) {
      await tester.pumpAndSettle();
      return;
    }
    if (clock.elapsed >= timeout) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
}
