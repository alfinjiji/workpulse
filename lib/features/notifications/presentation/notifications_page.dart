import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/layout/phone_scope.dart';
import '../../../core/widgets/phone_widgets.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../settings/presentation/settings_page.dart';
import 'notification_actions.dart';

enum NotificationFilter {
  all('All', null),
  prs('PRs', NotificationCategory.pullRequests),
  containers('Containers', NotificationCategory.containers),
  board('Board', NotificationCategory.board),
  sync('Sync', NotificationCategory.syncVault),
  pipelines('Pipelines', NotificationCategory.pipelines),
  system('System', NotificationCategory.system);

  const NotificationFilter(this.label, this.category);
  final String label;
  final NotificationCategory? category;
}

(IconData, Color) categoryLook(NotificationCategory c) => switch (c) {
  NotificationCategory.pullRequests => (Icons.merge_outlined, AppColors.purple),
  NotificationCategory.containers => (Icons.inventory_2_outlined, AppColors.danger),
  NotificationCategory.board => (Icons.view_week_outlined, AppColors.accent),
  NotificationCategory.syncVault => (Icons.sync_problem, AppColors.warning),
  NotificationCategory.updates => (Icons.system_update_alt, AppColors.accent),
  NotificationCategory.pipelines => (Icons.rocket_launch_outlined, AppColors.accent),
  NotificationCategory.system => (Icons.monitor_heart_outlined, AppColors.warning),
};

/// The bell: everything WorkPulse told you about, with filters and actions.
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  NotificationFilter _filter = NotificationFilter.all;

  Future<void> _act(AppNotification n, NotificationAction a) => runNotificationAction(context, ref, n, a.id);

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(notificationsProvider).value ?? const <AppNotification>[];
    final unread = all.where((n) => !n.read).length;
    final caps = ref.watch(capabilitiesProvider);
    final pipelines = ref.watch(pipelinesEnabledProvider);
    final filters = NotificationFilter.values.where(
      (f) =>
          (f != NotificationFilter.containers || caps.hasDocker) &&
          (f != NotificationFilter.pipelines || pipelines),
    );
    final shown = all.where((n) => _filter.category == null || n.category == _filter.category).toList();

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String group(DateTime t) {
      final d = DateTime(t.year, t.month, t.day);
      if (d == today) return 'Today';
      if (d == today.subtract(const Duration(days: 1))) return 'Yesterday';
      return 'Earlier';
    }

    final groups = <String, List<AppNotification>>{};
    for (final n in shown) {
      groups.putIfAbsent(group(n.at), () => []).add(n);
    }

    final phone = isPhone(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: phone
                  ? const EdgeInsets.fromLTRB(8, 4, 4, 0)
                  : const EdgeInsets.fromLTRB(24, 18, 24, 12),
              child: Row(
                children: [
                  if (!phone) ...[
                    const Text('Notifications', style: AppText.pageTitle),
                    const SizedBox(width: 12),
                  ],
                  if (unread > 0)
                    StatusPill(label: '$unread new', fg: AppColors.onAccent, bg: AppColors.accent),
                  const Spacer(),
                  TextButton(
                    onPressed: unread == 0 ? null : () => ref.read(notificationCenterProvider).markAllRead(),
                    child: const Text('Mark all read'),
                  ),
                  TextButton(
                    key: const Key('notifications.clearAll'),
                    onPressed: all.isEmpty ? null : () => _clearAll(context, ref, all.length),
                    child: const Text('Clear all'),
                  ),
                  IconButton(
                    tooltip: 'Notification settings',
                    onPressed: () {
                      ref.read(settingsTabProvider.notifier).select(SettingsTab.notifications);
                      context.go(AppRoute.settings.path);
                    },
                    icon: const Icon(Icons.settings_outlined, size: 18),
                  ),
                ],
              ),
            ),
            if (phone)
              PhoneChipBar(
                children: [
                  for (final f in filters)
                    PhoneChip(
                      key: Key('notifications.filter.${f.name}'),
                      label: f.label,
                      selected: _filter == f,
                      count: f.category == null ? null : all.where((n) => n.category == f.category).length,
                      onTap: () => setState(() => _filter = f),
                    ),
                ],
              )
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final f in filters)
                      ToggleChip(
                        key: Key('notifications.filter.${f.name}'),
                        label: f.label,
                        selected: _filter == f,
                        count: f.category == null ? null : all.where((n) => n.category == f.category).length,
                        onTap: () => setState(() => _filter = f),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: shown.isEmpty
                  ? const Center(
                      child: Text(
                        "You're all caught up.",
                        style: TextStyle(fontSize: 13, color: AppColors.textFaint),
                      ),
                    )
                  : ListView(
                      padding: phone
                          ? const EdgeInsets.fromLTRB(16, 0, 16, 24)
                          : const EdgeInsets.fromLTRB(24, 0, 24, 24),
                      children: [
                        for (final g in groups.entries) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 12, bottom: 8),
                            child: Text(g.key.toUpperCase(), style: AppText.overline),
                          ),
                          for (final n in g.value) _item(n),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(AppNotification n) {
    final (icon, color) = categoryLook(n.category);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: n.read ? AppColors.column : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: n.read ? AppColors.border : AppColors.borderStrong),
        ),
        child: InkWell(
          key: Key('notification.${n.id}'),
          borderRadius: BorderRadius.circular(AppRadii.lg),
          onTap: () => ref.read(notificationCenterProvider).markRead(n.id),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 16, color: color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        n.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: n.read ? FontWeight.w400 : FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [if (n.body.isNotEmpty) n.body, formatRelative(n.at)].join(' · '),
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                      if (n.actions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final a in n.actions)
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 30)),
                                onPressed: () => _act(n, a),
                                child: Text(a.label),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (!n.read)
                  Semantics(
                    label: 'Unread',
                    child: Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(top: 6, left: 8),
                      decoration: const BoxDecoration(color: AppColors.accent, shape: BoxShape.circle),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _clearAll(BuildContext context, WidgetRef ref, int count) async {
  final center = ref.read(notificationCenterProvider);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AppDialog(
      width: 440,
      title: 'Clear all notifications?',
      body: Text(
        'Deletes all $count notification${count == 1 ? '' : 's'}. This can\'t be undone.',
        style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('notifications.clearAll.confirm'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    ),
  );
  if (ok ?? false) await center.clearAll();
}
