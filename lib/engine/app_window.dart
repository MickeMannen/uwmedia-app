/// The desktop window's size and place kept between runs (spec §13.6):
/// placed before it is first shown, saved a moment after each move or
/// resize and when it closes. What it asks of the window is behind
/// [WindowHost], so that it can be tested without one; the desktop's
/// host is `lib/engine/desktop/desktop_window.dart`. Phones have no
/// window to place and use none of this.
library;

import 'dart:async';

import 'package:uwmedia_app/core/window/window_placement.dart';

/// What the window is doing besides being a plain window.
enum WindowMode { normal, maximized, minimized, fullScreen }

/// The app's one window, as [WindowKeeper] needs it.
abstract interface class WindowHost {
  /// The work areas of the connected screens, the main screen first.
  Future<List<WindowRect>> workAreas();

  /// The window's frame now.
  Future<WindowRect> bounds();

  Future<WindowMode> mode();

  /// Places the hidden window: the smallest size it may be made, its
  /// frame, maximised or not.
  Future<void> place(WindowState state, double minWidth, double minHeight);

  /// Shows the window and gives it the focus.
  Future<void> show();

  /// Calls [changed] after each move, resize, maximise and the like, and
  /// [closing] before the window closes or the app quits (both wait for
  /// it).
  Future<void> listen({
    required void Function() changed,
    required Future<void> Function() closing,
  });
}

/// Places the window from the kept state and keeps it up to date.
class WindowKeeper {
  WindowKeeper({
    required this.host,
    required this.read,
    required this.write,
    this.delay = const Duration(milliseconds: 500),
  });

  final WindowHost host;

  /// The text of the kept state; `null` when there is none.
  final String? Function() read;

  /// Keeps the text of the state.
  final void Function(String text) write;

  /// How long after the last change the state is saved.
  final Duration delay;

  // The frame of the window when last neither maximised, minimised nor
  // full screen: what a maximised window goes back to.
  WindowRect? _normal;
  bool _maximized = false;
  Timer? _timer;
  bool _closing = false;

  /// Places the window, keeps what becomes of it from then on, and shows
  /// it; it is shown, and kept, also when placing it failed (the error
  /// is passed on after).
  Future<void> start() async {
    try {
      final saved = decodeWindowState(read() ?? '');
      final placed = placeWindow(saved, await host.workAreas());
      _normal = placed.state.bounds;
      _maximized = placed.state.maximized;
      await host.place(placed.state, placed.minWidth, placed.minHeight);
    } finally {
      try {
        await host.listen(changed: _changed, closing: _close);
      } finally {
        await host.show();
      }
    }
  }

  Future<void> _close() async {
    // Nothing more after this save: the window is going.
    _closing = true;
    await save();
  }

  void _changed() {
    if (_closing) {
      return;
    }
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(save()));
  }

  /// Saves the window as it is now (at once; a pending save is dropped).
  /// A minimised or full-screen window keeps the state of before, a
  /// maximised one the frame it had before it was maximised (a move made
  /// less than [delay] before going full screen or minimised is lost when
  /// the app quits in that state).
  Future<void> save() async {
    _timer?.cancel();
    _timer = null;
    switch (await host.mode()) {
      case WindowMode.minimized || WindowMode.fullScreen:
        break;
      case WindowMode.maximized:
        _maximized = true;
      case WindowMode.normal:
        _maximized = false;
        _normal = await host.bounds();
    }
    final normal = _normal;
    if (normal != null) {
      write(encodeWindowState(WindowState(normal, maximized: _maximized)));
    }
  }
}

/// What is asked of the user before the window closes during a run.
typedef CloseQuestion = Future<bool> Function(List<String> running);

/// The close of the desktop app while something runs (spec §10.157): the
/// user is asked first, and "Stop and close" ends what runs and the
/// tools it started before the app goes. With nothing running the window
/// goes at once, as before (spec §10.109). The window and the app's
/// jobs are behind functions, so that this is tested without them; the
/// desktop's host (`lib/engine/desktop/desktop_window.dart`) calls
/// [closeWindow] for the close button and [quit] when the system asks
/// the app to end.
class CloseGuard {
  CloseGuard({
    required this.running,
    required this.stopJobs,
    required this.killTools,
  });

  /// The names of what runs now; empty when nothing does.
  final List<String> Function() running;

  /// Ends what runs as its own Stop does, and waits for it (not for
  /// ever).
  final Future<void> Function() stopJobs;

  /// Ends every tool still going, with what it started (spec §10.2).
  final Future<void> Function() killTools;

  /// Asks the user, given what runs: true for "Stop and close", false to
  /// keep the app open. The app's shell sets it while it is on screen;
  /// without one nothing can be asked and the app closes.
  CloseQuestion? ask;

  /// Brings the window where the question is seen (a minimised window
  /// closed from the taskbar); the window's host sets it.
  Future<void> Function()? toFront;

  /// A page that lies over the app's pages (the Video page, spec
  /// §10.178) sets this while it is open: the window's close button then
  /// closes that page, not the app. True when it took the close. Quitting
  /// the app (Cmd+Q) does not ask it. On Windows one click on the close
  /// button comes as a close and as a quit (spec §10.219): the page takes
  /// both, so it answers true again until it is gone.
  bool Function()? back;

  bool _asking = false;
  bool _going = false;
  bool _destroying = false;

  /// Whether a page over the others takes the close button's click
  /// (spec §10.178): never once the app is going.
  bool pageTakesClose() => !_going && (back?.call() ?? false);

  /// Whether the app may go now. False while the question is on the
  /// screen already: a second close then is not a second question, and
  /// not an answer to the first.
  Future<bool> _agreed() async {
    if (_going) {
      return true;
    }
    if (_asking) {
      return false;
    }
    final names = running();
    final ask = this.ask;
    if (names.isNotEmpty && ask != null) {
      _asking = true;
      try {
        try {
          await toFront?.call();
        } on Object {
          // Asked where the window is.
        }
        if (!await ask(names)) {
          return false;
        }
      } finally {
        _asking = false;
      }
    }
    _going = true;
    return true;
  }

  // What runs is stopped, then the tools that are left: a tool nothing
  // waits for any more (a picture being read) is ended too. Whatever
  // fails, the app still goes.
  Future<void> _end() async {
    try {
      await stopJobs();
    } on Object {
      // The tools are ended below all the same.
    }
    try {
      await killTools();
    } on Object {
      // Nothing more to do about it.
    }
  }

  /// The close button: when the user agrees (asked only during a run),
  /// [save] keeps the window's state, [hide] takes the window off the
  /// screen, what runs is ended and [destroy] ends the app. False when
  /// the app stays open, with nothing saved or changed.
  Future<bool> closeWindow({
    required Future<void> Function() save,
    required Future<void> Function() hide,
    required Future<void> Function() destroy,
  }) async {
    if (pageTakesClose()) {
      // A page over the others took it: the app stays.
      return false;
    }
    // Going already by a quit the system did not end the app with (on
    // Windows the close button asks both; spec §10.219): the window is
    // closed now. Only one close is under way at a time.
    if (_destroying || !await _agreed()) {
      return false;
    }
    _destroying = true;
    await save();
    await hide();
    await _end();
    await destroy();
    return true;
  }

  /// The system asks the app to end (Cmd+Q, the Dock's Quit): whether it
  /// may. When it may, [save] has kept the window's state and what ran
  /// is ended.
  Future<bool> quit({required Future<void> Function() save}) async {
    final first = !_going;
    if (!await _agreed()) {
      return false;
    }
    if (first) {
      await save();
      await _end();
    }
    return true;
  }
}
