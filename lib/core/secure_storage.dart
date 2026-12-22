import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('secure_storage');

/// Keys for everything WorkPulse keeps in the system keyring.
abstract final class SecureKeys {
  static const githubToken = 'github_token';

  /// JSON `{refresh, expiresAt}` when GitHub issued an expiring token.
  static const githubRefresh = 'github_refresh';
  static const googleToken = 'google_token';

  /// Only present when "Remember on this device" is on.
  static const vaultKey = 'vault_key';

  /// Phone: the vault key, read only after a fingerprint, face or screen-lock check.
  static const vaultDeviceKey = 'vault_key_device';

  /// The sync key (derived from the vault key, opens no secrets), kept after
  /// the vault was unlocked once so notes and settings sync while it is locked.
  static const vaultSyncKey = 'vault_sync_key';

  /// Desktop: the agents relay key (wrapped for each approved phone).
  static const relayKey = 'relay_key';

  /// Phone: its relay key pair (private, then public, base64, `|`-joined).
  static const relayPhoneKey = 'relay_phone_key';

  static const all = [
    githubToken,
    githubRefresh,
    googleToken,
    vaultKey,
    vaultDeviceKey,
    vaultSyncKey,
    relayKey,
    relayPhoneKey,
  ];
}

/// Tokens and the optional vault key live only here (libsecret on Linux,
/// Keystore on Android, or the private fallback file) — never in SQLite,
/// logs or the Sheet.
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

/// Where sign-ins are being kept, for Settings → Accounts.
enum SecretBackend { keyring, file, memory }

class SecretStoreStatus {
  const SecretStoreStatus(this.backend, [this.reason]);
  final SecretBackend backend;

  /// Why the keyring is not used (null when it is).
  final String? reason;
}

/// A JSON file only the user can read (0600 in a 0700 folder), like the
/// GitHub CLI's `hosts.yml`. Used when the system keyring fails.
class PrivateFileSecretStore implements SecureStore {
  PrivateFileSecretStore(this.file);
  final File file;

  /// The whole file: `values` plus bookkeeping for [ResilientSecureStore].
  Map<String, Object?> readAll() {
    try {
      if (!file.existsSync()) return {};
      final j = jsonDecode(file.readAsStringSync());
      return j is Map<String, Object?> ? j : {};
    } on Object catch (e) {
      _log.warning('Secrets file unreadable (${file.path}): $e');
      return {};
    }
  }

  void writeAll(Map<String, Object?> data) {
    final dir = file.parent;
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _chmod('700', dir.path);
    final tmp = File('${file.path}.tmp');
    // Create empty, lock it down, then fill it: the secret is never readable by others.
    tmp.writeAsStringSync('');
    _chmod('600', tmp.path);
    tmp.writeAsStringSync(jsonEncode(data), flush: true);
    tmp.renameSync(file.path);
  }

  Map<String, String> _values(Map<String, Object?> all) => {
    for (final e in ((all['values'] as Map?) ?? const {}).entries)
      if (e.value is String) '${e.key}': e.value as String,
  };

  @override
  Future<String?> read(String key) async => _values(readAll())[key];

  @override
  Future<void> write(String key, String value) async {
    final all = readAll();
    all['values'] = {..._values(all), key: value};
    writeAll(all);
  }

  @override
  Future<void> delete(String key) async {
    final all = readAll();
    final values = _values(all);
    if (values.remove(key) == null) return;
    all['values'] = values;
    writeAll(all);
  }

  static void _chmod(String mode, String path) {
    if (!Platform.isLinux && !Platform.isMacOS) return;
    try {
      Process.runSync('chmod', [mode, path]);
    } on Object catch (e) {
      _log.warning('chmod $mode $path failed: $e');
    }
  }
}

/// The keyring first, the private file when the keyring throws or turns out
/// not to keep secrets across restarts.
///
/// The file also records which keys the keyring took (`keyring`). If one of
/// those is missing at the next start, the keyring is not persistent on this
/// system (no default collection, a session-only collection, a wiped
/// wallet…): from then on everything goes to the file (`mode: file`).
class ResilientSecureStore implements SecureStore {
  ResilientSecureStore({SecureStore? keyring, required this.fallback, String? keyringUnavailable})
    : _keyring = keyringUnavailable == null ? keyring : null,
      _reason = keyringUnavailable {
    if (_keyring == null) {
      _log.warning('Keyring unavailable ($_reason): sign-ins kept in ${fallback.file.path}');
    }
    if (fallback.readAll()['mode'] == 'file' && _keyring != null) {
      _reason = 'the system keyring did not keep sign-ins across restarts';
      _log.warning('Using ${fallback.file.path}: $_reason');
    }
  }

  final SecureStore? _keyring;
  final PrivateFileSecretStore fallback;
  String? _reason;

  bool get _fileMode => _keyring == null || fallback.readAll()['mode'] == 'file';

  SecretStoreStatus get status => _fileMode
      ? SecretStoreStatus(SecretBackend.file, _reason ?? 'the system keyring is unavailable')
      : SecretStoreStatus(SecretBackend.keyring, _reason);

  Set<String> _held(Map<String, Object?> all) => {
    ...((all['keyring'] as List?) ?? const []).whereType<String>(),
  };

  void _setHeld(String key, bool held) {
    final all = fallback.readAll();
    final keys = _held(all);
    if (!(held ? keys.add(key) : keys.remove(key))) return;
    all['keyring'] = keys.toList()..sort();
    fallback.writeAll(all);
  }

  void _switchToFile(String reason) {
    _reason = reason;
    _log.warning('Switching sign-in storage to ${fallback.file.path}: $reason');
    final all = fallback.readAll()..['mode'] = 'file';
    fallback.writeAll(all);
  }

  @override
  Future<String?> read(String key) async {
    final keyring = _keyring;
    if (_fileMode || keyring == null) return fallback.read(key);
    try {
      final v = await keyring.read(key);
      if (v != null) return v;
      if (_held(fallback.readAll()).contains(key)) {
        _switchToFile('the system keyring lost "$key" after a restart');
        _setHeld(key, false);
      }
    } on Object catch (e) {
      _log.warning('Keyring read of "$key" failed: $e');
      _reason = 'the system keyring could not be read ($e)';
    }
    return fallback.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    final keyring = _keyring;
    if (!_fileMode && keyring != null) {
      try {
        await keyring.write(key, value);
        // Read it back: a locked or broken keyring can swallow writes.
        if (await keyring.read(key) == value) {
          await fallback.delete(key);
          _setHeld(key, true);
          return;
        }
        _log.warning('Keyring did not keep "$key"');
        _reason = 'the system keyring did not keep the value';
      } on Object catch (e) {
        _log.warning('Keyring write of "$key" failed: $e');
        _reason = 'the system keyring could not be written ($e)';
      }
    }
    await fallback.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    final keyring = _keyring;
    if (keyring != null) {
      try {
        await keyring.delete(key);
      } on Object catch (e) {
        _log.warning('Keyring delete of "$key" failed: $e');
      }
    }
    _setHeld(key, false);
    await fallback.delete(key);
  }
}

/// Whether a D-Bus session bus can be reached. GLib falls back to
/// `$XDG_RUNTIME_DIR/bus` when `DBUS_SESSION_BUS_ADDRESS` is unset (common
/// for autostart and systemd-launched apps).
bool hasSessionBus(Map<String, String> env, {bool Function(String path)? socketExists}) {
  if ((env['DBUS_SESSION_BUS_ADDRESS'] ?? '').isNotEmpty) return true;
  final runtime = env['XDG_RUNTIME_DIR'] ?? '';
  if (runtime.isEmpty) return false;
  final path = p.join(runtime, 'bus');
  return (socketExists ?? (s) => FileSystemEntity.typeSync(s) != FileSystemEntityType.notFound)(path);
}

/// `~/.local/share/workpulse/secrets.json`.
File defaultSecretsFile() {
  final env = Platform.environment;
  final dataHome = env['XDG_DATA_HOME'] ?? p.join(env['HOME'] ?? '.', '.local', 'share');
  return File(p.join(dataHome, 'workpulse', 'secrets.json'));
}

/// Android: the Keystore only. There is no `$HOME` to put a fallback file in,
/// and secrets must not sit in one (#16).
///
/// Desktop: the keyring when one can be reached, with the private file behind
/// it. Without a D-Bus session libsecret aborts the process, so the keyring is
/// not touched at all then.
SecureStore defaultSecureStore({bool? android}) {
  if (android ?? Platform.isAndroid) return KeyringSecureStore();
  final fallback = PrivateFileSecretStore(defaultSecretsFile());
  if (Platform.isLinux && !hasSessionBus(Platform.environment)) {
    return ResilientSecureStore(fallback: fallback, keyringUnavailable: 'no D-Bus session');
  }
  return ResilientSecureStore(keyring: KeyringSecureStore(), fallback: fallback);
}
