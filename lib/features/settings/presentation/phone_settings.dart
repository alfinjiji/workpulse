import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/shell/phone_shell.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/phone_widgets.dart';
import '../../vault/presentation/vault_controller.dart';
import 'settings_page.dart';

/// Settings on a phone, like the system settings app: an index of grouped
/// rows, each with a one-line status, opening its section full screen.
/// Back (the app bar's or the system's) returns to the index.
class PhoneSettings extends ConsumerWidget {
  const PhoneSettings({super.key, required this.tabs, required this.open, required this.body});

  /// The sections this device shows, in order.
  final List<SettingsTab> tabs;

  /// The section on screen, or null for the index.
  final SettingsTab? open;

  /// The open section's content.
  final Widget body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final section = open;
    return PhoneBackHandler(
      active: section != null,
      onBack: () => ref.read(settingsDetailOpenProvider.notifier).set(false),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        child: section == null
            ? _Index(key: const Key('settings.index'), tabs: tabs)
            : ListView(
                key: Key('settings.section.${section.name}'),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                children: [body],
              ),
      ),
    );
  }
}

/// How each section looks on the index.
extension on SettingsTab {
  IconData get icon => switch (this) {
    SettingsTab.accounts => Icons.person_outline,
    SettingsTab.servers => Icons.dns_outlined,
    SettingsTab.vault => Icons.lock_outline,
    SettingsTab.docker => Icons.view_in_ar_outlined,
    SettingsTab.system => Icons.memory,
    SettingsTab.pipelines => Icons.rocket_launch_outlined,
    SettingsTab.agents => Icons.smart_toy_outlined,
    SettingsTab.notifications => Icons.notifications_none,
    SettingsTab.updates => Icons.system_update_alt,
  };

  Color get tint => switch (this) {
    SettingsTab.accounts ||
    SettingsTab.servers ||
    SettingsTab.docker ||
    SettingsTab.updates => AppColors.accent,
    SettingsTab.vault => AppColors.success,
    SettingsTab.system || SettingsTab.notifications => AppColors.warning,
    SettingsTab.pipelines || SettingsTab.agents => AppColors.purple,
  };
}

const _groups = [
  ('Connections', [SettingsTab.servers, SettingsTab.vault]),
  ('This device', [SettingsTab.docker, SettingsTab.system]),
  ('Automation', [SettingsTab.pipelines, SettingsTab.agents]),
  ('App', [SettingsTab.notifications, SettingsTab.updates]),
];

class _Index extends ConsumerWidget {
  const _Index({super.key, required this.tabs});

  final List<SettingsTab> tabs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(updaterProvider).currentVersion;
    void openTab(SettingsTab t) => ref.read(settingsTabProvider.notifier).select(t);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        if (tabs.contains(SettingsTab.accounts)) _AccountCard(onTap: () => openTab(SettingsTab.accounts)),
        for (final (title, members) in _groups)
          if (members.where(tabs.contains).toList() case final shown when shown.isNotEmpty) ...[
            const SizedBox(height: 8),
            PhoneSectionTitle(title),
            PhoneGroup(
              children: [for (final t in shown) _SectionRow(tab: t, onTap: () => openTab(t))],
            ),
          ],
        const SizedBox(height: 28),
        Text(
          'WorkPulse $current\nChanges save automatically',
          key: const Key('settings.footer'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, height: 1.5, color: AppColors.textFaint),
        ),
      ],
    );
  }
}

/// The signed-in account up top; opens Accounts & projects.
class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider).value;
    final sync = ref.watch(appSettingsProvider.select((s) => s.githubSync));
    final projects = ref.watch(projectsProvider).value?.length ?? 0;
    final detail = [
      'GitHub',
      sync ? 'sync on' : 'sync off',
      projects == 1 ? '1 project' : '$projects projects',
    ].join(' · ');
    return Semantics(
      button: true,
      label: '${account?.login ?? 'Not signed in'}, $detail. Accounts and projects',
      excludeSemantics: true,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xxl),
          side: const BorderSide(color: AppColors.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('settings.tab.accounts'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: AppColors.accentBg,
                  child: Text(
                    account?.initials ?? '?',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.accentSoft,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account?.login ?? 'Not signed in',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Accounts, sync & projects',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: AppColors.accentSoft),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: AppColors.textFaint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A section on the index: tinted icon, title, its status, chevron.
class _SectionRow extends ConsumerWidget {
  const _SectionRow({required this.tab, required this.onTap});

  final SettingsTab tab;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (status, highlight) = _status(ref, tab);
    return InkWell(
      key: Key('settings.tab.${tab.name}'),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tab.tint.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                ),
                child: Icon(tab.icon, size: 20, color: tab.tint),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tab.label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      key: Key('settings.status.${tab.name}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: highlight ? AppColors.accentSoft : AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (highlight) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(color: AppColors.accent, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
              ],
              const Icon(Icons.chevron_right, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }

  /// One line of where the section stands, and whether it wants attention.
  static (String, bool) _status(WidgetRef ref, SettingsTab tab) {
    switch (tab) {
      case SettingsTab.servers:
        final n = ref.watch(serversProvider).value?.length ?? 0;
        final ask = ref.watch(appSettingsProvider.select((s) => s.confirmProd));
        final count = switch (n) {
          0 => 'No servers yet',
          1 => '1 server',
          _ => '$n servers',
        };
        return ([count, if (ask) 'prod asks first'].join(' · '), false);
      case SettingsTab.vault:
        final unlocked = ref.watch(vaultSessionProvider).unlocked;
        final minutes = ref.watch(appSettingsProvider.select((s) => s.autoLockMinutes));
        final lock = minutes >= 60 && minutes % 60 == 0 ? '${minutes ~/ 60} h' : '$minutes min';
        return ('${unlocked ? 'Unlocked' : 'Locked'} · auto-lock after $lock', false);
      case SettingsTab.notifications:
        final settings = ref.watch(appSettingsProvider);
        final on = NotificationCategory.values.where(settings.notifies).length;
        return (
          [
            on == 0 ? 'All alerts off' : '$on of ${NotificationCategory.values.length} alert types on',
            if (settings.dnd) 'do not disturb',
          ].join(' · '),
          false,
        );
      case SettingsTab.updates:
        final latest = ref.watch(latestReleaseProvider).value;
        final current = ref.watch(updaterProvider).currentVersion;
        return latest != null
            ? ('Version ${latest.version} is available', true)
            : ('Version $current · up to date', false);
      case SettingsTab.docker:
        return ('Workspace folders and startup', false);
      case SettingsTab.system:
        return ('Monitoring and clean-up', false);
      case SettingsTab.pipelines:
        return ('Runner hosts, queue and deploy secrets', false);
      case SettingsTab.agents:
        return ('Agent roles and paired phones', false);
      case SettingsTab.accounts:
        return ('Accounts, sync & projects', false);
    }
  }
}
