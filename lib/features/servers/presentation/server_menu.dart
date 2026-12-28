import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../vault/presentation/vault_controller.dart';
import 'add_server_dialog.dart';

/// ⋯ on a server row: Edit, Remove.
class ServerMenu extends ConsumerWidget {
  const ServerMenu(this.server, {super.key});
  final ServerProfile server;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PopupMenuButton<String>(
    key: Key('server.menu.${server.id}'),
    tooltip: 'More for ${server.name}',
    color: AppColors.surface,
    iconSize: 18,
    icon: const Icon(Icons.more_horiz, color: AppColors.textSecondary),
    onSelected: (v) => switch (v) {
      'health' => context.go('${AppRoute.fleet.path}?server=${Uri.encodeQueryComponent(server.id)}'),
      'edit' => showDialog<ServerProfile>(
        context: context,
        builder: (_) => AddServerDialog(projectId: server.projectId, existing: server),
      ),
      _ => removeServer(context, ref, server),
    },
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'health', child: Text('Health & cleanup')),
      PopupMenuItem(value: 'edit', child: Text('Edit…')),
      PopupMenuItem(
        value: 'remove',
        child: Text('Remove…', style: TextStyle(color: AppColors.dangerText)),
      ),
    ],
  );
}

/// Asks, then removes [server] and its key or password from the vault.
Future<void> removeServer(BuildContext context, WidgetRef ref, ServerProfile server) async {
  final vault = ref.read(vaultRepoProvider);
  final unlocked = vault.isUnlocked;
  final what = server.authKind == SshAuthKind.key ? 'SSH key' : 'password';
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AppDialog(
      title: 'Remove ${server.name}?',
      width: 480,
      body: Text(
        unlocked
            ? '${server.address} is removed from ${server.projectId}, and its $what is deleted from the vault. '
                  'Open sessions stay open.'
            : '${server.address} is removed from ${server.projectId}. The vault is locked, so its $what stays '
                  'there; delete it from the Vault page later.',
        style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('server.remove.confirm'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove server'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return;
  final others = (ref.read(serversProvider).value ?? const <ServerProfile>[]).where((s) => s.id != server.id);
  if (unlocked && !others.any((s) => s.vaultRef == server.vaultRef)) {
    // `delete` needs the row loaded; a missing entry is fine (already gone).
    await vault.list(server.projectId);
    await vault.delete(server.vaultRef);
    ref.invalidate(vaultEntriesProvider(server.projectId));
  }
  final r = await ref.read(serverRepoProvider).delete(server.id);
  if (r case Err(:final error) when context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
  }
}
