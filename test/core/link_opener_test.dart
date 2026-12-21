import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/link_opener.dart';

void main() {
  bool safe(String url, {Set<String> dirs = const {}}) =>
      isSafeExternalLink(Uri.parse(url), isDirectory: dirs.contains);

  test('web links and mail open', () {
    expect(safe('https://github.com/alfinjiji/workpulse/releases'), isTrue);
    expect(safe('http://localhost:3000/'), isTrue);
    expect(safe('mailto:someone@example.com'), isTrue);
  });

  test('other schemes never reach the system', () {
    for (final url in [
      'javascript:alert(1)',
      'data:text/html,<script>alert(1)</script>',
      'ssh://evil.example.com',
      'vscode://file/etc/passwd',
      'smb://10.0.0.1/share',
      'https:///no-host',
    ]) {
      expect(safe(url), isFalse, reason: url);
    }
  });

  test('a file URL opens only for an existing local folder', () {
    expect(safe('file:///home/me/.cache', dirs: {'/home/me/.cache'}), isTrue);
    expect(safe('file:///home/me/Downloads/run.desktop', dirs: {'/home/me/.cache'}), isFalse);
    expect(safe('file://attacker.example/share', dirs: {'/share'}), isFalse);
  });
}
