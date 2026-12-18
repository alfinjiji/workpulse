import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/phone_widgets.dart';
import '../../settings/presentation/config_sync_row.dart';
import '../../terminal/presentation/terminal_controller.dart';
import '../../vault/presentation/vault_ui.dart';
import 'add_server_dialog.dart';
import 'connect_server.dart';
import 'server_menu.dart';

/// Server profiles grouped by project, the selected project first. Tap one
/// to open its shell; servers added on the desktop arrive through config sync.
class ServersPage extends ConsumerWidget {
  const ServersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversProvider);
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final selected = ref.watch(selectedProjectProvider);
    final open = ref.watch(terminalTabsProvider).tabs;

    Future<void> add() => showDialog<ServerProfile>(
      context: context,
      builder: (_) => AddServerDialog(projectId: selected),
    );

    final list = servers.value ?? const <ServerProfile>[];
    final byProject = <String, List<ServerProfile>>{};
    for (final s in list) {
      (byProject[s.projectId] ??= []).add(s);
    }
    final order = byProject.keys.toList()
      ..sort((a, b) {
        if (a == selected) return -1;
        if (b == selected) return 1;
        return _name(projects, a).toLowerCase().compareTo(_name(projects, b).toLowerCase());
      });

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: FloatingActionButton(
        key: const Key('servers.add'),
        tooltip: 'Add server',
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        onPressed: () => unawaited(add()),
        child: const Icon(Icons.add),
      ),
      body: servers.isLoading && !servers.hasValue
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              key: const Key('servers.list'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                if (open.isNotEmpty) ...[
                  const PhoneSectionTitle('Open sessions'),
                  PhoneGroup(
                    children: [
                      for (final t in open)
                        ListTile(
                          minTileHeight: 52,
                          leading: Icon(
                            Icons.terminal,
                            color: t.isProd ? AppColors.danger : AppColors.warning,
                          ),
                          title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: const Icon(Icons.chevron_right, color: AppColors.textFaint),
                          onTap: () {
                            ref.read(terminalTabsProvider.notifier).activate(t.id);
                            context.go(AppRoute.terminal.path);
                          },
                        ),
                    ],
                  ),
                ],
                const Padding(padding: EdgeInsets.only(top: 4), child: ConfigSyncRow()),
                if (list.isEmpty)
                  SizedBox(
                    height: 360,
                    child: PhoneEmpty(
                      icon: Icons.dns_outlined,
                      title: 'No servers yet',
                      text:
                          'Servers you add on the desktop appear here once config sync runs '
                          '(Google connected, vault unlocked). Or add one here.',
                      action: FilledButton.icon(
                        onPressed: () => unawaited(add()),
                        icon: const Icon(Icons.add),
                        label: const Text('Add server'),
                      ),
                    ),
                  ),
                for (final projectId in order) ...[
                  PhoneSectionTitle(_name(projects, projectId), trailing: ProjectSwatch(projectId)),
                  PhoneGroup(
                    children: [
                      for (final s in byProject[projectId]!..sort((a, b) => a.name.compareTo(b.name)))
                        _ServerRow(server: s),
                    ],
                  ),
                ],
              ],
            ),
    );
  }

  static String _name(List<Project> projects, String id) =>
      projects.where((p) => p.id == id).firstOrNull?.name ?? id;
}

class _ServerRow extends ConsumerWidget {
  const _ServerRow({required this.server});

  final ServerProfile server;

  @override
  Widget build(BuildContext context, WidgetRef ref) => InkWell(
    key: Key('servers.row.${server.id}'),
    onTap: () async {
      await connectServer(context, ref, server);
      if (context.mounted && ref.read(terminalTabsProvider).tabs.isNotEmpty) {
        context.go(AppRoute.terminal.path);
      }
    },
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          server.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      EnvPill(server.env),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${server.user}@${server.host}${server.port == 22 ? '' : ':${server.port}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.mono.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            ServerMenu(server),
          ],
        ),
      ),
    ),
  );
}
