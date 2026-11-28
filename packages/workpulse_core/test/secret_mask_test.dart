import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final cases = <String, String>{
    'token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 used': 'ghp_ABCDEFGHIJKLMNOP',
    'pat github_pat_11ABCDEFG0123456789_abcdefghijklmnop': 'github_pat_11ABCDEFG',
    'stripe sk_live_51Habcdefghijklmn': 'sk_live_51Habcdefg',
    'Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig': 'eyJhbGciOiJIUzI1NiJ9',
    '{"password": "hunter2", "user": "root"}': 'hunter2',
    'connect password=hunter2 host=db': 'hunter2',
    'access_token=gho_abcdefghijklmnop1234&scope=repo': 'gho_abcdefghijklmnop1234',
  };

  cases.forEach((input, secret) {
    test('masks "$secret"', () {
      final out = maskSecrets(input);
      expect(out, isNot(contains(secret)));
      expect(out, contains('***'));
    });
  });

  test('keeps ordinary text intact', () {
    const line = 'Moved #58 to In progress on nestofar (user=alfinjiji)';
    expect(maskSecrets(line), line);
  });

  test('keeps the key name so logs stay readable', () {
    expect(maskSecrets('password=hunter2'), 'password=***');
    expect(maskSecrets('{"token":"abc123"}'), '{"token":"***"}');
  });
}
