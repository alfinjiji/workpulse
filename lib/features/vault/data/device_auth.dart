import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('device_auth');

/// Fingerprint, face or the screen lock, through Android's BiometricPrompt.
class LocalDeviceAuth implements DeviceAuth {
  LocalDeviceAuth([LocalAuthentication? auth]) : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> available() async {
    try {
      return await _auth.isDeviceSupported();
    } on Object catch (e) {
      _log.warning('device auth unavailable: $e');
      return false;
    }
  }

  @override
  Future<DeviceAuthResult> confirm(String reason) async {
    try {
      if (!await _auth.isDeviceSupported()) return DeviceAuthResult.unavailable;
      // The screen lock (PIN, pattern) is allowed too: someone without
      // enrolled biometrics still gets a check, never a silent pass.
      final ok = await _auth.authenticate(localizedReason: reason, persistAcrossBackgrounding: true);
      return ok ? DeviceAuthResult.ok : DeviceAuthResult.cancelled;
    } on PlatformException catch (e) {
      _log.info('device auth: ${e.code} ${e.message}');
      return switch (e.code) {
        'NotAvailable' ||
        'NotEnrolled' ||
        'PasscodeNotSet' ||
        'noCredentialsSet' => DeviceAuthResult.unavailable,
        _ => DeviceAuthResult.cancelled,
      };
    } on Object catch (e) {
      _log.info('device auth failed: $e');
      return DeviceAuthResult.cancelled;
    }
  }
}
