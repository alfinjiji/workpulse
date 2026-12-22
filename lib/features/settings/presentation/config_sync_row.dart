import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/widgets/settings_row.dart';
import '../../update/presentation/update_check.dart';
import '../../vault/presentation/vault_controller.dart';

/// Where config sync stands, with the one thing to do about it.
class ConfigSyncRow extends ConsumerWidget {
  const ConfigSyncRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(configSyncStatusProvider).value ?? const ConfigSyncing();
    Widget button(String label, VoidCallback onPressed) => OutlinedButton(
      key: const Key('settings.configSync.action'),
      onPressed: onPressed,
      child: Text(label),
    );
    Widget syncNow() =>
        button('Sync now', () => unawaited(ref.read(configSyncSchedulerProvider).value?.syncNow()));
    final (String text, Widget action) = switch (status) {
      ConfigSyncOff(:final reason) => (reason, const SizedBox.shrink()),
      ConfigSyncLocked(:final pending) => (
        switch (pending) {
          0 => 'Waiting: unlock the vault once on this device to sync',
          1 => '1 change waiting: unlock the vault once on this device',
          _ => '$pending changes waiting: unlock the vault once on this device',
        },
        button('Open vault', () => context.go(AppRoute.vault.path)),
      ),
      ConfigSyncing() => ('Syncing…', const SizedBox.shrink()),
      ConfigSynced(:final at, :final warning) => (
        'Up to date · ${formatCheckedAt(at.toLocal())}${warning == null ? '' : ' · $warning'}',
        syncNow(),
      ),
      ConfigSyncFailed(:final message, :final last) => (
        last == null ? message : '$message Last synced: ${formatCheckedAt(last.toLocal())}.',
        syncNow(),
      ),
      ConfigSyncStaleKey() when !ref.watch(vaultSessionProvider).unlocked => (
        'Your other devices synced settings this one can\'t open yet: unlock the vault to take them in.',
        button('Open vault', () => context.go(AppRoute.vault.path)),
      ),
      ConfigSyncStaleKey() => (
        'The vault passphrase was changed on another device. Lock the vault, then unlock it with the new one.',
        button('Lock vault', () => ref.read(vaultSessionProvider.notifier).lock()),
      ),
      ConfigSyncOutdated() => (
        'Another device runs a newer WorkPulse. Update this one to sync.',
        button('App update', () => context.go(AppRoute.update.path)),
      ),
    };
    return SettingsRow(
      key: const Key('settings.configSync'),
      title: 'Sync · servers, linked repos, pipeline settings',
      subtitle: text,
      trailing: action,
    );
  }
}
