/// The text of a problem report (spec §10.76): what the app and the
/// machine are, and the last lines of the app's log, for a user to read
/// and send. Nothing is sent by the app itself.
library;

/// How many of the log's last lines a report carries.
const reportLogLines = 400;

/// One line of the log: when, where in the app, what.
String logLine(DateTime at, String source, String text) {
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp =
      '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  // One line each, whatever a tool printed.
  final flat = text.trimRight().replaceAll(RegExp(r'\s*[\r\n]+\s*'), ' | ');
  return shortTrace('$stamp [$source] $flat');
}

/// How many frames of an error's stack trace a log line keeps.
const traceFrames = 8;

final _frame = RegExp(r'^#\d+\s');

/// [line] with an error's stack trace cut to its first [traceFrames]
/// frames, and how many were left out (owner's report of 2026-12-03: one
/// error's hundred frames, some thirty times over, was nearly all of it;
/// the frames that say where it went wrong are the first).
String shortTrace(String line) {
  final parts = line.split(' | ');
  final kept = <String>[];
  var frames = 0;
  for (final part in parts) {
    if (_frame.hasMatch(part)) {
      frames++;
      if (frames > traceFrames) {
        continue;
      }
    }
    kept.add(part);
  }
  return frames > traceFrames
      ? '${kept.join(' | ')} | … ${frames - traceFrames} more frames'
      : line;
}

// A line without its time (`yyyy-mm-dd hh:mm:ss `).
String _said(String line) => line.length > 20 ? line.substring(20) : line;

/// [log] with a line said again right after itself, whatever the time,
/// as one line and how many times more.
List<String> withoutRepeats(List<String> log) {
  final out = <String>[];
  var again = 0;
  void close() {
    if (again > 0) {
      out.add('  … the same $again more ${again == 1 ? 'time' : 'times'}');
      again = 0;
    }
  }

  String? before;
  for (final line in log) {
    final said = _said(line);
    if (said == before) {
      again++;
      continue;
    }
    close();
    out.add(line);
    before = said;
  }
  close();
  return out;
}

/// Where a report is sent by mail (owner, 2026-11-30).
const contactAddress = 'contact@uwmedia.app';

/// The mail a report is pasted into: to [contactAddress], with the app's
/// [version] in its subject. The report itself is not in it (a mail link
/// holds a few thousand characters at most on some systems): it is on the
/// clipboard, and the mail says where to paste it.
Uri reportMailUri(String version) {
  String part(String text) => Uri.encodeComponent(text);
  final subject =
      'UWMedia problem report${version.isEmpty ? '' : ' ($version)'}';
  const body =
      'What I did:\n\n\nWhat I expected:\n\n\n'
      'The report (paste it here; it was copied when this mail opened):\n\n';
  return Uri.parse(
    'mailto:$contactAddress?subject=${part(subject)}&body=${part(body)}',
  );
}

/// What the app writes to its log as it starts (`main.dart`): where a
/// run's lines begin.
const runStartNote = '[App] Started on ';

/// The lines of the run under way: from the last [runStartNote] on. A
/// log with no such line in it is this run's alone (its start is
/// further back than the lines given).
List<String> thisRunLines(List<String> log) {
  final start = log.lastIndexWhere((line) => line.contains(runStartNote));
  return start < 0 ? log : log.sublist(start);
}

/// The report: the [facts] (name and value, in order), then the lines of
/// the [log] written since the app started this time ([thisRunLines];
/// owner, 2026-12-18: the earlier runs' lines were in it too), at most
/// the last [reportLogLines], a stack trace cut short ([shortTrace]) and
/// a line said several times running said once ([withoutRepeats]).
String reportText(Map<String, String> facts, List<String> log) {
  // Lines of a build before the traces were cut are cut here.
  final all = withoutRepeats([
    for (final line in thisRunLines(log)) shortTrace(line),
  ]);
  final lines = all.length > reportLogLines
      ? all.sublist(all.length - reportLogLines)
      : all;
  return [
    'UWMedia problem report',
    for (final MapEntry(:key, :value) in facts.entries) '$key: $value',
    '',
    lines.isEmpty
        ? 'The log is empty.'
        : 'Log of this run (${lines.length} lines):',
    ...lines,
    '',
  ].join('\n');
}
