import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logging/logging.dart';

/// Keys for everything WorkPulse keeps in the system keyring.
abstract final class SecureKeys {
  static const githubToken = 'github_token';
  static const googleToken = 'google_token';

  /// Only present when "Remember on this device" is on.
  static const vaultKey = 'vault_key';
}

/// Tokens and the optional vault key live only here (libsecret on Linux,
/// Keystore on Android) — never in SQLite, logs or the Sheet.
abstract interface class SecureStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class KeyringSecureStore implements SecureStore {
  KeyringSecureStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// For tests and the demo build.
class MemorySecureStore implements SecureStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}

/// The keyring when one can be reached. On Linux without a D-Bus session
/// (headless, some minimal WMs) libsecret aborts the process, so fall back to
/// memory: tokens then last only for this run.
SecureStore defaultSecureStore() {
  if (Platform.isLinux && (Platform.environment['DBUS_SESSION_BUS_ADDRESS'] ?? '').isEmpty) {
    Logger('secure_storage').warning('No D-Bus session: keyring unavailable, tokens kept in memory only');
    return MemorySecureStore();
  }
  return KeyringSecureStore();
}
