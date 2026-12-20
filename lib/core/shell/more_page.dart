import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/settings/presentation/settings_page.dart'
    show SettingsTab, settingsDetailOpenProvider, settingsTabProvider;
import '../../features/update/presentation/update_tile.dart';
import '../providers.dart';
import '../router/routes.dart';
import '../theme/app_theme.dart';
import '../widgets/phone_widgets.dart';

/// One row on the More screen.
class _MoreItem {
  const _MoreItem(this.key, this.label, this.icon, this.location, {this.badge = 0});
  final String key;
  final String label;
  final IconData icon;
  final String location;
  final int badge;
}

/// The phone's More tab: every screen that is not on the bottom bar, the
/// update card and the signed-in account.
class MorePage extends ConsumerWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider).value;
    final unread = ref.watch(unreadCountProvider);
    final caps = ref.watch(capabilitiesProvider);
    final pipelines = ref.watch(phoneDeploymentsProvider);
    final chats = ref.watch(phoneChatsProvider);

    final work = [
      _MoreItem('projects', 'Projects', Icons.folder_outlined, AppRoute.projects.path),
      _MoreItem('notes', 'Notes', Icons.description_outlined, '${AppRoute.notes.path}?view=notes'),
      _MoreItem('todos', 'Todos', Icons.check_circle_outline, '${AppRoute.notes.path}?view=todos'),
      _MoreItem('stickies', 'Stickies', Icons.sticky_note_2_outlined, '${AppRoute.notes.path}?view=sticky'),
      if (chats) _MoreItem('chats', 'Chats', Icons.forum_outlined, AppRoute.chats.path),
      if (pipelines)
        _MoreItem('deployments', 'Deployments', Icons.rocket_launch_outlined, AppRoute.deployments.path),
    ];
    final app = [
      _MoreItem(
        'notifications',
        'Notifications',
        Icons.notifications_none,
        AppRoute.notifications.path,
        badge: unread,
      ),
      if (caps.hasPty) _MoreItem('terminal', 'Terminal', Icons.terminal, AppRoute.terminal.path),
      _MoreItem('settings', 'Settings', Icons.settings_outlined, AppRoute.settings.path),
    ];

    Widget row(_MoreItem i) => ListTile(
      key: Key('more.${i.key}'),
      minTileHeight: 56,
      leading: Icon(i.icon, color: AppColors.textSecondary),
      title: Text(i.label, style: const TextStyle(fontWeight: FontWeight.w500)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (i.badge > 0) Badge(label: Text('${i.badge}'), backgroundColor: AppColors.danger),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right, color: AppColors.textFaint),
        ],
      ),
      onTap: () {
        // Settings opens on its index, not on whichever section was last open.
        if (i.key == 'settings') ref.read(settingsDetailOpenProvider.notifier).set(false);
        context.go(i.location);
      },
    );

    return ListView(
      key: const Key('more.list'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        const UpdateTile(),
        const PhoneSectionTitle('Work'),
        PhoneGroup(children: [for (final i in work) row(i)]),
        const PhoneSectionTitle('App'),
        PhoneGroup(children: [for (final i in app) row(i)]),
        const SizedBox(height: 20),
        PhoneGroup(
          children: [
            ListTile(
              key: const Key('more.account'),
              minTileHeight: 60,
              leading: CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.avatar,
                child: Text(
                  account?.initials ?? '?',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFCFD7E3)),
                ),
              ),
              title: Text(
                account?.login ?? 'Not signed in',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text('GitHub', style: TextStyle(color: AppColors.textMuted)),
              onTap: () {
                ref.read(settingsTabProvider.notifier).select(SettingsTab.accounts);
                context.go(AppRoute.settings.path);
              },
            ),
          ],
        ),
      ],
    );
  }
}
