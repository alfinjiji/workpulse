import 'dart:io';

import 'status.dart' show isoUtc;

/// Line logger that masks every registered secret before anything reaches the output.
class Log {
  Log({void Function(String line)? sink}) : _sink = sink ?? stderr.writeln;

  final void Function(String line) _sink;
  final Set<String> _pinned = {};
  final List<String> _recent = [];

  /// Never print [secret]; replaced with `***` wherever it appears. Short-lived secrets
  /// (registration tokens) are remembered for the last 100; [pinned] ones (the PAT) forever.
  void addSecret(String secret, {bool pinned = false}) {
    if (secret.length < 8) return;
    if (pinned) {
      _pinned.add(secret);
      return;
    }
    _recent.add(secret);
    if (_recent.length > 100) _recent.removeAt(0);
  }

  String redact(String s) {
    var out = s;
    for (final secret in [..._pinned, ..._recent]) {
      out = out.replaceAll(secret, '***');
    }
    return out;
  }

  void info(String msg) => _sink(redact('${isoUtc(DateTime.now())} INFO  $msg'));
  void warn(String msg) => _sink(redact('${isoUtc(DateTime.now())} WARN  $msg'));
  void error(String msg) => _sink(redact('${isoUtc(DateTime.now())} ERROR $msg'));
}
