import 'package:flutter/services.dart';

/// Android window and clipboard extras (no-ops elsewhere): keeps the vault
/// out of screenshots and the recent-apps preview, and marks copied secrets
/// sensitive so the system's clipboard preview hides them.
class AndroidWindow {
  const AndroidWindow({this.enabled = false});

  final bool enabled;
  static const _channel = MethodChannel('workpulse/window');

  /// FLAG_SECURE on or off.
  Future<void> setSecure(bool on) async {
    if (!enabled) return;
    try {
      await _channel.invokeMethod<void>('setSecure', {'on': on});
    } on PlatformException {
      // Older build of the activity: nothing to protect with.
    } on MissingPluginException {
      // Not running on the Android activity (tests).
    }
  }

  /// Copies [text] with the clip marked sensitive; false when that was not possible.
  Future<bool> copySensitive(String text) async {
    if (!enabled) return false;
    try {
      return await _channel.invokeMethod<bool>('copySensitive', {'text': text}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
