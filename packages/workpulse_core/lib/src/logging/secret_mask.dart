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
