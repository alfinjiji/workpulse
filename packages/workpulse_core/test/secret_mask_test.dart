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

  group('key material', () {
    test('masks a whole PEM private key block', () {
      const key =
          '-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ\n-----END OPENSSH PRIVATE KEY-----';
      final out = maskSecrets('error parsing key:\n$key\nat line 3');
      expect(out, isNot(contains('b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ')));
      expect(out, 'error parsing key:\n***\nat line 3');
    });

    test('masks a PEM block cut before its END line', () {
      final out = maskSecrets('-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA1234567890');
      expect(out, '***');
    });

    test('keeps public keys and certificates', () {
      const cert = '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----';
      expect(maskSecrets(cert), cert);
    });

    const tokens = {
      'recovery key': 'WPRK1-q8m2Vx0aZt5bN3cK7eR1yU9iO4pL6sD2fG8hJ0kM1nB',
      'Google access token': 'ya29.a0AfB_byC1234567890abcdefghijklmnop',
      'Google refresh token': '1//0gAbCdEfGhIjKlMnOpQrStUvWxYz',
      'AWS key id': 'AKIAIOSFODNN7EXAMPLE',
      'Slack token': 'xoxb-1234567890-abcdefghij',
    };
    tokens.forEach((what, secret) {
      test('masks a $what', () {
        final out = maskSecrets('saw $secret in the output');
        expect(out, 'saw *** in the output');
      });
    });

    test('leaves paths with double slashes alone', () {
      const line = 'opened https://example.com/a and file:///tmp/1//x';
      expect(maskSecrets(line), line);
    });
  });
}
