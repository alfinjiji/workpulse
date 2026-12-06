import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/secure_storage.dart';

class _BrokenKeyring implements SecureStore {
  @override
  Future<String?> read(String key) => Future.error(Exception('KeyringLocked'));
  @override
  Future<void> write(String key, String value) => Future.error(Exception('KeyringLocked'));
  @override
  Future<void> delete(String key) => Future.error(Exception('KeyringLocked'));
}

void main() {
  late Directory dir;
  late PrivateFileSecretStore file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wp-secrets-');
    file = PrivateFileSecretStore(File('${dir.path}/workpulse/secrets.json'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a working keyring holds the secret; the file keeps none', () async {
    final keyring = MemorySecureStore();
    final s = ResilientSecureStore(keyring: keyring, fallback: file);
    await s.write(SecureKeys.githubToken, 'tok');
    expect(await keyring.read(SecureKeys.githubToken), 'tok');
    expect(await file.read(SecureKeys.githubToken), isNull);
    expect(await s.read(SecureKeys.githubToken), 'tok');
    expect(s.status.backend, SecretBackend.keyring);
  });

  test('a keyring that throws falls back to the private file', () async {
    final s = ResilientSecureStore(keyring: _BrokenKeyring(), fallback: file);
    await s.write(SecureKeys.githubToken, 'tok');
    expect(await s.read(SecureKeys.githubToken), 'tok');
    // A new process (restart) still finds it.
    final again = ResilientSecureStore(keyring: _BrokenKeyring(), fallback: file);
    expect(await again.read(SecureKeys.githubToken), 'tok');
    await again.delete(SecureKeys.githubToken);
    expect(await again.read(SecureKeys.githubToken), isNull);
  });

  test('no D-Bus session: the file is used and the status says why', () async {
    final s = ResilientSecureStore(fallback: file, keyringUnavailable: 'no D-Bus session');
    await s.write(SecureKeys.googleToken, '{"a":1}');
    expect(await s.read(SecureKeys.googleToken), '{"a":1}');
    expect(s.status.backend, SecretBackend.file);
    expect(s.status.reason, 'no D-Bus session');
  });

  test('a keyring that forgets across restarts switches to the file for good', () async {
    final s = ResilientSecureStore(keyring: MemorySecureStore(), fallback: file);
    await s.write(SecureKeys.githubToken, 'tok');
    // Restart: the keyring came back empty (session-only collection).
    final restarted = ResilientSecureStore(keyring: MemorySecureStore(), fallback: file);
    expect(await restarted.read(SecureKeys.githubToken), isNull);
    expect(restarted.status.backend, SecretBackend.file);
    await restarted.write(SecureKeys.githubToken, 'tok2');
    final again = ResilientSecureStore(keyring: MemorySecureStore(), fallback: file);
    expect(await again.read(SecureKeys.githubToken), 'tok2');
    expect(again.status.backend, SecretBackend.file);
  });

  test('the file is readable only by the user', () async {
    await file.write('k', 'v');
    final mode = (await file.file.stat()).mode & 0x1FF;
    expect(mode, 0x180); // 0600
    expect((await file.file.parent.stat()).mode & 0x1FF, 0x1C0); // 0700
  });

  test('D-Bus detection accepts the runtime-dir socket', () {
    expect(hasSessionBus({'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/x'}), isTrue);
    expect(
      hasSessionBus({'XDG_RUNTIME_DIR': '/run/user/1000'}, socketExists: (p) => p == '/run/user/1000/bus'),
      isTrue,
    );
    expect(hasSessionBus({'XDG_RUNTIME_DIR': '/run/user/1000'}, socketExists: (_) => false), isFalse);
    expect(hasSessionBus({}), isFalse);
  });
}
