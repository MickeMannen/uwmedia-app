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
  return '$stamp [$source] $flat';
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

/// The report: the [facts] (name and value, in order), then the [log]'s
/// last [reportLogLines] lines.
String reportText(Map<String, String> facts, List<String> log) {
  final lines = log.length > reportLogLines
      ? log.sublist(log.length - reportLogLines)
      : log;
  return [
    'UWMedia problem report',
    for (final MapEntry(:key, :value) in facts.entries) '$key: $value',
    '',
    lines.isEmpty ? 'The log is empty.' : 'Log (last ${lines.length} lines):',
    ...lines,
    '',
  ].join('\n');
}
