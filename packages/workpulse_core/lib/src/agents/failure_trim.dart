// Turns raw check output into the few lines a fix attempt needs (#92), so a
// failing test run does not fill the prompt.

/// Most lines kept by [trimFailures].
const kMaxFailureLines = 60;

final _errorLine = RegExp(
  r'(error|exception|failed|failure|expected|actual|assert|✗|FAIL|\.dart:\d+|\.ts:\d+|\.py:\d+)',
  caseSensitive: false,
);

final _noise = RegExp(r'^\s*(at |#\d+\s|package:(test_api|matcher|stack_trace)|dart:async)');

/// Keeps error-like lines of [output], drops stack frames from test
/// frameworks and duplicates, and caps the result at [maxLines].
List<String> trimFailures(String output, {int maxLines = kMaxFailureLines}) {
  final seen = <String>{};
  final kept = <String>[];
  for (final raw in output.split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty || _noise.hasMatch(line) || !_errorLine.hasMatch(line)) continue;
    final key = line.trim().replaceAll(RegExp(r'\d+(\.\d+)?s\b'), '');
    if (!seen.add(key)) continue;
    kept.add(line.length > 300 ? '${line.substring(0, 300)}…' : line);
    if (kept.length == maxLines) break;
  }
  return kept;
}
