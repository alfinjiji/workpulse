import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:workpulse/features/vault/data/android_google_auth.dart';

void main() {
  test('a missing Android OAuth client gets the setup steps, not the raw error', () {
    const e = GoogleSignInException(
      code: GoogleSignInExceptionCode.unknownError,
      description: 'SDK reported an exception: 8: [8] Unknown error [status=UNREGISTERED_ON_API_CONSOLE].',
    );
    final message = googleSignInError(e);
    expect(message, contains('dev.workpulse.workpulse'));
    expect(message, contains('SHA-1'));
    expect(message, contains('sync through GitHub without it'));
    expect(message, isNot(contains('UNREGISTERED')));
  });

  test('cancelling and other errors', () {
    expect(
      googleSignInError(const GoogleSignInException(code: GoogleSignInExceptionCode.canceled)),
      'Google sign-in was cancelled',
    );
    expect(googleSignInError(StateError('offline')), startsWith('Google sign-in failed: '));
  });
}
