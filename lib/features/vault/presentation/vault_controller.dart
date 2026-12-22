import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/secure_storage.dart';

/// Whether the vault is unlocked, and when it will lock itself.
@immutable
class VaultSession {
  const VaultSession({this.unlocked = false, this.locksAt, this.viaRecoveryKey = false});
  final bool unlocked;
  final DateTime? locksAt;

  /// Opened with the recovery key by hand: the passphrase is probably
  /// forgotten, so the vault offers to set a new one.
  final bool viaRecoveryKey;
}

class VaultSessionController extends Notifier<VaultSession> {
  Timer? _timer;
  bool _viaRecovery = false;

  AppLifecycleListener? _lifecycle;

  @override
  VaultSession build() {
    final window = ref.read(androidWindowProvider);
    ref.onDispose(() {
      _timer?.cancel();
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    // Phone: lock as soon as the app leaves the screen.
    if (ref.read(deviceAuthProvider) != null) {
      _lifecycle ??= AppLifecycleListener(onHide: lock);
    }
    // No screenshots or recent-apps preview while secrets can show.
    listenSelf((_, next) => unawaited(window.setSecure(next.unlocked)));
    final repo = ref.watch(vaultRepoProvider);
    // Turning "Remember on this device" off forgets the stored key.
    ref.listen(appSettingsProvider.select((s) => s.rememberVault), (_, on) => _remember(on));
    // Turning biometric unlock off forgets the key kept for it.
    ref.listen(appSettingsProvider.select((s) => s.biometricVault), (_, on) {
      if (!on) unawaited(_keyring.delete(SecureKeys.vaultDeviceKey));
    });
    if (!repo.isUnlocked) unawaited(_unlockRemembered());
    return VaultSession(unlocked: repo.isUnlocked);
  }

  VaultRepo get _repo => ref.read(vaultRepoProvider);
  SecureStore get _keyring => ref.read(secureStoreProvider);

  Future<AppFailure?> unlock(String passphrase) {
    _viaRecovery = false;
    return _afterUnlock(_repo.unlock(passphrase));
  }

  Future<AppFailure?> unlockWithRecoveryKey(String key) async {
    final f = await _afterUnlock(_repo.unlockWithRecoveryKey(key));
    if (f == null) {
      _viaRecovery = true;
      touch();
    }
    return f;
  }

  /// Hides the "set a new passphrase" offer.
  void dismissRecoveryNotice() {
    _viaRecovery = false;
    touch();
  }

  /// Sets up a new vault. Returns the recovery key (or the failure); the
  /// session stays locked until [finishSetup], once the key is saved.
  Future<AppResult<String>> create(String passphrase) => _repo.create(passphrase);

  void finishSetup() {
    unawaited(_remember(ref.read(appSettingsProvider).rememberVault));
    unawaited(_keepForDevice());
    touch();
  }

  /// Phone: unlocks with the key kept for biometric unlock, after the
  /// device's own check. Null when there is no such key (passphrase first).
  Future<DeviceAuthResult?> unlockWithDevice() async {
    final auth = ref.read(deviceAuthProvider);
    if (auth == null || !ref.read(appSettingsProvider).biometricVault) return null;
    final key = await _keyring.read(SecureKeys.vaultDeviceKey);
    if (key == null || !ref.mounted) return null;
    final result = await auth.confirm('Unlock the WorkPulse vault');
    if (result != DeviceAuthResult.ok || !ref.mounted) return result;
    final r = await _repo.unlockWithRecoveryKey(key);
    if (!ref.mounted) return result;
    if (r.isOk) {
      _viaRecovery = false;
      touch();
    } else {
      // Stale (passphrase changed on another device): back to the passphrase.
      await _keyring.delete(SecureKeys.vaultDeviceKey);
      return null;
    }
    return result;
  }

  /// Keeps the key for biometric unlock on a phone, while that is on.
  Future<void> _keepForDevice() async {
    if (ref.read(deviceAuthProvider) == null || !ref.read(appSettingsProvider).biometricVault) return;
    if (!_repo.isUnlocked) return;
    final key = (await _repo.recoveryKey()).valueOrNull;
    if (key != null) await _keyring.write(SecureKeys.vaultDeviceKey, key);
  }

  /// Re-encrypts every row; returns the new recovery key.
  Future<AppResult<String>> changePassphrase(String next) async {
    final sync = ref.read(configSyncSchedulerProvider).value;
    final repo = _repo;
    // Take in what other devices synced under the old key before it is gone,
    // without holding the change up on a slow network. Restarting the idle
    // timer keeps the vault from locking during the wait.
    touch();
    await sync?.syncNow().timeout(const Duration(seconds: 15), onTimeout: () {});
    final r = await repo.changePassphrase(next);
    if (!ref.mounted) return r;
    if (r.isOk) {
      // Seal the synced settings with the new key at once.
      unawaited(sync?.syncNow());
      _viaRecovery = false;
      await _remember(ref.read(appSettingsProvider).rememberVault);
      await _keepForDevice();
      touch();
    }
    return r;
  }

  Future<AppFailure?> _afterUnlock(Future<AppResult<void>> unlock) async {
    final r = await unlock;
    if (r case Err(:final error)) return error;
    await _remember(ref.read(appSettingsProvider).rememberVault);
    await _keepForDevice();
    touch();
    return null;
  }

  /// Keeps the derived key (as a recovery key) in the keyring, or forgets it.
  Future<void> _remember(bool on) async {
    // Phones keep the key only behind the device check ([_keepForDevice]).
    if (!on || ref.read(deviceAuthProvider) != null) return _keyring.delete(SecureKeys.vaultKey);
    if (!_repo.isUnlocked) return;
    final key = (await _repo.recoveryKey()).valueOrNull;
    if (key != null) await _keyring.write(SecureKeys.vaultKey, key);
  }

  Future<void> _unlockRemembered() async {
    await ref.read(appSettingsProvider.notifier).restored;
    if (!ref.mounted || !ref.read(appSettingsProvider).rememberVault) return;
    if (ref.read(deviceAuthProvider) != null) return;
    final key = await _keyring.read(SecureKeys.vaultKey);
    if (key == null || !ref.mounted) return;
    final r = await _repo.unlockWithRecoveryKey(key);
    if (!ref.mounted) return;
    if (r.isOk) {
      touch();
    } else {
      await _keyring.delete(SecureKeys.vaultKey); // stale (passphrase changed elsewhere)
    }
  }

  /// Resets the idle timer (any vault interaction counts).
  void touch() {
    _timer?.cancel();
    final idle = ref.read(vaultAutoLockProvider);
    if (!_repo.isUnlocked) return;
    if (idle == null) {
      state = VaultSession(unlocked: true, viaRecoveryKey: _viaRecovery);
      return;
    }
    _timer = Timer(idle, lock);
    state = VaultSession(unlocked: true, locksAt: DateTime.now().add(idle), viaRecoveryKey: _viaRecovery);
  }

  void lock() {
    _timer?.cancel();
    _viaRecovery = false;
    _repo.lock();
    if (ref.mounted) state = const VaultSession();
  }
}

final vaultSessionProvider = NotifierProvider<VaultSessionController, VaultSession>(
  VaultSessionController.new,
);

/// A project's vault rows (metadata only; secrets come from `reveal`).
final vaultEntriesProvider = FutureProvider.family<List<VaultEntry>, String>((ref, projectId) async {
  if (!ref.watch(vaultSessionProvider).unlocked) return const [];
  final r = await ref.read(vaultRepoProvider).list(projectId);
  return switch (r) {
    Ok(:final value) => value,
    Err(:final error) => throw error,
  };
});

/// Copies a secret and clears it from the clipboard after a delay, unless
/// something else was copied meanwhile.
class SecretClipboard {
  SecretClipboard(this._ref);
  final Ref _ref;

  Future<void> copy(String secret) async {
    final links = _ref.read(linkOpenerProvider);
    // Android: marked sensitive, so the clipboard preview hides it.
    if (!await _ref.read(androidWindowProvider).copySensitive(secret)) await links.copy(secret);
    Timer(_ref.read(clipboardClearDelayProvider), () => links.clearIfStill(secret));
  }
}

final secretClipboardProvider = Provider<SecretClipboard>(SecretClipboard.new);

/// Text of the recovery-key file.
String recoveryKeyFile(String key) =>
    '''WorkPulse vault recovery key
============================

$key

This key unlocks your WorkPulse vault without the passphrase.
Keep it somewhere safe and offline. Anyone with this key and access to your
Google account can read every secret in the vault.
Changing the passphrase makes this key stop working: save the new one.
''';

/// Phone: whether the vault can open with fingerprint or face (a key is
/// kept for it); false until the first passphrase unlock.
final vaultDeviceUnlockProvider = FutureProvider<bool>((ref) async {
  ref.watch(vaultSessionProvider);
  if (ref.watch(deviceAuthProvider) == null) return false;
  if (!ref.watch(appSettingsProvider.select((s) => s.biometricVault))) return false;
  return await ref.watch(secureStoreProvider).read(SecureKeys.vaultDeviceKey) != null;
});
