import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/secure_storage.dart';

/// Whether the vault is unlocked, and when it will lock itself.
@immutable
class VaultSession {
  const VaultSession({this.unlocked = false, this.locksAt});
  final bool unlocked;
  final DateTime? locksAt;
}

class VaultSessionController extends Notifier<VaultSession> {
  Timer? _timer;

  @override
  VaultSession build() {
    ref.onDispose(() => _timer?.cancel());
    final repo = ref.watch(vaultRepoProvider);
    // Turning "Remember on this device" off forgets the stored key.
    ref.listen(appSettingsProvider.select((s) => s.rememberVault), (_, on) => _remember(on));
    if (!repo.isUnlocked) unawaited(_unlockRemembered());
    return VaultSession(unlocked: repo.isUnlocked);
  }

  VaultRepo get _repo => ref.read(vaultRepoProvider);
  SecureStore get _keyring => ref.read(secureStoreProvider);

  Future<AppFailure?> unlock(String passphrase) => _afterUnlock(_repo.unlock(passphrase));

  Future<AppFailure?> unlockWithRecoveryKey(String key) => _afterUnlock(_repo.unlockWithRecoveryKey(key));

  /// Sets up a new vault. Returns the recovery key (or the failure); the
  /// session stays locked until [finishSetup], once the key is saved.
  Future<AppResult<String>> create(String passphrase) => _repo.create(passphrase);

  void finishSetup() {
    unawaited(_remember(ref.read(appSettingsProvider).rememberVault));
    touch();
  }

  /// Re-encrypts every row; returns the new recovery key.
  Future<AppResult<String>> changePassphrase(String next) async {
    final r = await _repo.changePassphrase(next);
    if (r.isOk) {
      await _remember(ref.read(appSettingsProvider).rememberVault);
      touch();
    }
    return r;
  }

  Future<AppFailure?> _afterUnlock(Future<AppResult<void>> unlock) async {
    final r = await unlock;
    if (r case Err(:final error)) return error;
    await _remember(ref.read(appSettingsProvider).rememberVault);
    touch();
    return null;
  }

  /// Keeps the derived key (as a recovery key) in the keyring, or forgets it.
  Future<void> _remember(bool on) async {
    if (!on) return _keyring.delete(SecureKeys.vaultKey);
    if (!_repo.isUnlocked) return;
    final key = (await _repo.recoveryKey()).valueOrNull;
    if (key != null) await _keyring.write(SecureKeys.vaultKey, key);
  }

  Future<void> _unlockRemembered() async {
    await ref.read(appSettingsProvider.notifier).restored;
    if (!ref.mounted || !ref.read(appSettingsProvider).rememberVault) return;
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
      state = const VaultSession(unlocked: true);
      return;
    }
    _timer = Timer(idle, lock);
    state = VaultSession(unlocked: true, locksAt: DateTime.now().add(idle));
  }

  void lock() {
    _timer?.cancel();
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
    await links.copy(secret);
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
