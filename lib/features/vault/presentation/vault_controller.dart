import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';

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
    return VaultSession(unlocked: repo.isUnlocked);
  }

  VaultRepo get _repo => ref.read(vaultRepoProvider);

  Future<AppFailure?> unlock(String passphrase) async {
    final r = await _repo.unlock(passphrase);
    if (r case Err(:final error)) return error;
    touch();
    return null;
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
