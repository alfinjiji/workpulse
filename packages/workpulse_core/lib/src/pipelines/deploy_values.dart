import '../models/vault.dart';

/// `KEY=value` lines of a `.env` file, by key. Skips blank lines, comments
/// and malformed lines; strips `export `, matching quotes and inline
/// comments after unquoted values. The last value of a repeated key wins.
Map<String, String> parseDotEnv(String text) {
  final out = <String, String>{};
  final line = RegExp(r'^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$');
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    if (raw.trimLeft().startsWith('#')) continue;
    final m = line.firstMatch(raw);
    if (m == null) continue;
    var value = m.group(2)!;
    final quote = value.isNotEmpty ? value[0] : '';
    if ((quote == '"' || quote == "'") && value.length >= 2 && value.endsWith(quote)) {
      value = value.substring(1, value.length - 1);
      if (quote == '"') value = value.replaceAll(r'\n', '\n').replaceAll(r'\"', '"');
    } else {
      value = value.replaceFirst(RegExp(r'\s+#.*$'), '');
    }
    out[m.group(1)!] = value;
  }
  return out;
}

/// The vault kind a deploy variable named [envVar] most likely holds; a
/// plain setting is a note.
SecretKind guessSecretKind(String envVar) {
  final n = envVar.toUpperCase();
  bool has(String part) => n.contains(part);
  if ((has('SSH') || has('PRIVATE')) && has('KEY')) return SecretKind.sshKey;
  if (has('PASSWORD') || has('PASSWD') || has('PASS_') || n.endsWith('_PASS')) return SecretKind.password;
  if (has('SECRET') || has('TOKEN') || n.endsWith('_KEY') || has('API_KEY') || has('KEY_ID')) {
    return SecretKind.apiKey;
  }
  if (n.endsWith('_URL') || n.endsWith('_URI') || n.endsWith('ENDPOINT') || n == 'URL') return SecretKind.url;
  return SecretKind.note;
}
