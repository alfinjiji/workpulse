/// Masks secrets in log lines: GitHub tokens, Stripe keys, bearer tokens,
/// and `password` / `token` / `secret` values in key=value or JSON form.
String maskSecrets(String input) {
  var out = input;
  for (final (pattern, keepGroup) in _patterns) {
    out = out.replaceAllMapped(pattern, (m) => keepGroup ? '${m.group(1)}***' : '***');
  }
  return out;
}

final List<(RegExp, bool)> _patterns = [
  // GitHub tokens: ghp_, gho_, ghu_, ghs_, ghr_, github_pat_
  (RegExp(r'\b(?:gh[pousr]_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{20,})'), false),
  // Stripe-style keys
  (RegExp(r'\b(?:sk|rk|pk)_(?:live|test)_[A-Za-z0-9]{8,}'), false),
  // Authorization: Bearer / token
  (RegExp(r'((?:Bearer|token)\s+)[A-Za-z0-9._\-]{8,}', caseSensitive: false), true),
  // JSON "password": "…"
  (
    RegExp(
      r'''("(?:password|passphrase|secret|token|access_token|refresh_token|client_secret)"\s*:\s*")[^"]*''',
      caseSensitive: false,
    ),
    true,
  ),
  // key=value
  (
    RegExp(
      r'''\b((?:password|passphrase|secret|token|access_token|refresh_token|client_secret)\s*[=:]\s*)[^\s&,;"']+''',
      caseSensitive: false,
    ),
    true,
  ),
];

/// Secret values shorter than this aren't masked (masking `1` or `on`
/// would garble the output without hiding anything).
const kMinMaskedLength = 3;

/// Replaces every occurrence of [values] (and of each line of a multi-line
/// value) in [input] with `***`, then applies [maskSecrets]. Longer values
/// are replaced first, so a value containing another is fully hidden.
String maskValues(String input, Iterable<String> values) {
  final parts = <String>{
    for (final v in values) ...[v, ...v.split('\n').map((l) => l.trimRight())],
  }.where((v) => v.trim().length >= kMinMaskedLength).toList()..sort((a, b) => b.length.compareTo(a.length));
  var out = input;
  for (final v in parts) {
    out = out.replaceAll(v, '***');
  }
  return maskSecrets(out);
}

/// Splits a command's output into lines and masks [values] in each, so a
/// secret split across two chunks is still hidden. Line ends (`\n`, `\r\n`)
/// are dropped; a lone `\r` stays inside its line.
class SecretLineMasker {
  SecretLineMasker(Iterable<String> values) : _values = values.toList();

  final List<String> _values;
  final _pending = StringBuffer();

  /// The complete lines in [chunk] (plus what was pending), masked.
  List<String> add(String chunk) {
    _pending.write(chunk);
    final text = _pending.toString();
    final end = text.lastIndexOf('\n');
    if (end < 0) return const [];
    _pending
      ..clear()
      ..write(text.substring(end + 1));
    return [for (final l in text.substring(0, end).split('\n')) _mask(l)];
  }

  /// The last unterminated line, masked; null when there is none.
  String? close() {
    final rest = _pending.toString();
    _pending.clear();
    return rest.isEmpty ? null : _mask(rest);
  }

  String _mask(String line) =>
      maskValues(line.endsWith('\r') ? line.substring(0, line.length - 1) : line, _values);
}
