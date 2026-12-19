import 'dart:async';

import '../crypto/crypto_box.dart';
import '../failures.dart';
import '../fakes/value_stream.dart';
import '../ports/ports.dart';
import '../result.dart';

/// Where a device keeps its sync key (the phone's secure storage, the
/// desktop keyring).
abstract interface class SyncKeyStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

class MemorySyncKeyStore implements SyncKeyStore {
  MemorySyncKeyStore([this.value]);
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> delete() async => value = null;
}

/// Seals synced notes and settings with the vault's sync key
/// ([VaultKey.syncKey]), which the device keeps after the vault was unlocked
/// once. Sync then runs while the vault is locked (a phone locks it whenever
/// the app leaves the screen); the vault's secrets still need the passphrase
/// or the fingerprint, since the sync key opens none of them.
///
/// Files sealed with the vault key itself (WorkPulse 0.26) open while the
/// vault is unlocked, and are sealed with the sync key on their next write.
class DeviceSyncKey implements SyncSealer {
  DeviceSyncKey(this._vault, this._store) {
    _sub = _vault.watchUnlocked().where((u) => u).listen((_) => unawaited(adoptFromVault()));
    _loading = _load();
  }

  final VaultRepo _vault;
  final SyncKeyStore _store;
  late final StreamSubscription<bool> _sub;
  late final Future<void> _loading;
  final _unlocked = ValueStream<bool>(false);
  VaultKey? _key;
  String? _fingerprint;

  /// Done once the stored key (if any) is loaded.
  Future<void> get ready => _loading;

  Future<void> _load() async {
    final String? stored;
    try {
      stored = await _store.read();
    } on Object {
      return; // An unreadable keyring: wait for the vault to unlock.
    }
    final key = stored == null ? null : VaultKey.fromRecoveryKey(stored);
    if (key != null && _key == null) await _use(key);
    if (_vault.isUnlocked) await adoptFromVault();
  }

  Future<void> _use(VaultKey key) async {
    _key = key;
    _fingerprint = await key.fingerprint();
    if (!_unlocked.value) _unlocked.value = true;
  }

  Future<void>? _adopting;

  /// Takes the sync key of the unlocked vault and keeps it on this device.
  /// Replaces a stale one (the passphrase changed on another device).
  Future<void> adoptFromVault() => _adopting ??= _adopt().whenComplete(() => _adopting = null);

  /// The stored key loaded, and the vault's taken while it is unlocked, so
  /// nothing is judged with a key about to be replaced.
  Future<void> _settle() async {
    await _loading;
    if (_vault.isUnlocked) await adoptFromVault();
  }

  Future<void> _adopt() async {
    if (!_vault.isUnlocked) return;
    final r = await _vault.recoveryKey();
    final vaultKey = r.isOk ? VaultKey.fromRecoveryKey(r.valueOrNull!) : null;
    if (vaultKey == null) return;
    final key = await vaultKey.syncKey();
    final fp = await key.fingerprint();
    if (fp == _fingerprint) return;
    await _use(key);
    try {
      await _store.write(key.recoveryKey);
    } on Object {
      // Kept for this run only.
    }
  }

  /// Forgets the key (signing out, another vault).
  Future<void> forget() async {
    _key = null;
    _fingerprint = null;
    if (_unlocked.value) _unlocked.value = false;
    await _store.delete();
  }

  void dispose() {
    unawaited(_sub.cancel());
    unawaited(_unlocked.close());
  }

  @override
  bool get isUnlocked => _key != null;

  @override
  Stream<bool> watchUnlocked() => _unlocked.stream;

  @override
  Future<AppResult<String>> keyFingerprint() async {
    await _settle();
    final fp = _fingerprint;
    return fp == null ? const Err(VaultFailure(_locked)) : Ok(fp);
  }

  @override
  Future<bool> canOpen(String fingerprint) async {
    await _settle();
    if (fingerprint == _fingerprint) return true;
    return _vault.isUnlocked && await _vault.canOpen(fingerprint);
  }

  @override
  Future<AppResult<SealedBlob>> sealBlob(String plaintext, {required String context}) async {
    await _settle();
    final key = _key;
    if (key == null) return const Err(VaultFailure(_locked));
    return Ok(SealedBlob(await key.seal(plaintext, VaultKey.blobAad(context)), _fingerprint!));
  }

  @override
  Future<AppResult<String>> openBlob(SealedBlob blob, {required String context}) async {
    await _settle();
    final key = _key;
    if (key != null && blob.keyFingerprint == _fingerprint) {
      try {
        return Ok(await key.open(blob.sealed, VaultKey.blobAad(context)));
      } on DecryptFailure {
        return const Err(VaultFailure('That file was changed or sealed with another key'));
      }
    }
    // A file sealed with the vault key itself (an older WorkPulse).
    if (_vault.isUnlocked) return _vault.openBlob(blob, context: context);
    return const Err(VaultFailure(_locked));
  }

  /// While the vault is locked a stale key can't be told from a current
  /// one, so nothing sealed with another key is replaced.
  @override
  Future<AppResult<bool>> keyIsCurrent() async {
    await _settle();
    if (!_vault.isUnlocked) return const Ok(false);
    return _vault.keyIsCurrent();
  }

  static const _locked = 'Unlock the vault once on this device to sync';
}
