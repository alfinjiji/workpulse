import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/app_settings.dart';
import '../../../core/widgets/settings_row.dart';

const _days = {
  1: 'Monday',
  2: 'Tuesday',
  3: 'Wednesday',
  4: 'Thursday',
  5: 'Friday',
  6: 'Saturday',
  7: 'Sunday',
};

/// Settings › System: alerts, the title-bar glance, cleanup and auto-clean.
class SystemSettingsSection extends ConsumerWidget {
  const SystemSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final s = settings.system;
    final controller = ref.read(appSettingsProvider.notifier);
    void set(SystemSettings Function(SystemSettings s) change) =>
        controller.update((a) => a.copyWith(system: change(a.system)));
    String hour(int h) => '${h.toString().padLeft(2, '0')}:00';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'Alerts',
          subtitle:
              'Shown in the bell and as desktop notifications (Notifications › Disk, battery and cleanup)',
          children: [
            SettingsRow(
              title: 'Warn when a disk is low',
              subtitle: 'Every mounted disk; notify when free space drops below this',
              trailing: SettingsSelect<int>(
                label: 'Disk warning',
                value: settings.diskWarnPercent,
                options: {
                  for (final p in {0, 5, 10, 15, 25, settings.diskWarnPercent}) p: p == 0 ? 'Off' : '$p%',
                },
                onChanged: (v) => controller.update((a) => a.copyWith(diskWarnPercent: v)),
              ),
            ),
            SettingsRow(
              title: 'Warn when the battery is low',
              subtitle: 'Only while unplugged',
              trailing: SettingsSelect<int>(
                label: 'Battery warning',
                value: s.batteryAlertPercent,
                options: {
                  for (final p in {0, 10, 15, 20, 30, s.batteryAlertPercent}) p: p == 0 ? 'Off' : '$p%',
                },
                onChanged: (v) => set((x) => x.copyWith(batteryAlertPercent: v)),
              ),
            ),
            SettingsRow(
              title: 'Show CPU, battery and power in the title bar',
              subtitle: 'Next to the bell; click it to open the System page',
              trailing: SettingsSwitch(
                label: 'Title bar glance',
                value: s.showTitleGlance,
                onChanged: (v) => set((x) => x.copyWith(showTitleGlance: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        SettingsSection(
          title: 'Cleanup',
          subtitle: 'Caches are deleted for good and rebuilt when needed; large files go to the Trash',
          children: [
            SettingsRow(
              title: 'Auto-clean every week',
              subtitle:
                  'Runs the Safe items only (caches, Trash, unused Docker data). Never asks for a password. '
                  'A missed run is caught up the next time WorkPulse is open.',
              trailing: SettingsSwitch(
                label: 'Auto-clean',
                value: s.autoClean,
                onChanged: (v) => set((x) => x.copyWith(autoClean: v)),
              ),
            ),
            if (s.autoClean)
              SettingsRow(
                title: 'When',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SettingsSelect<int>(
                      label: 'Auto-clean day',
                      value: s.autoCleanWeekday,
                      options: _days,
                      onChanged: (v) => set((x) => x.copyWith(autoCleanWeekday: v)),
                    ),
                    const SizedBox(width: 8),
                    SettingsSelect<int>(
                      label: 'Auto-clean hour',
                      value: s.autoCleanHour,
                      options: {for (var h = 0; h < 24; h++) h: hour(h)},
                      onChanged: (v) => set((x) => x.copyWith(autoCleanHour: v)),
                    ),
                  ],
                ),
              ),
            SettingsRow(
              title: 'Idle projects',
              subtitle: 'Build folders of workspace repos without a commit for this long can be cleaned',
              trailing: SettingsSelect<int>(
                label: 'Idle projects',
                value: s.staleBuildDays,
                options: {
                  for (final d in {14, 30, 60, 90, s.staleBuildDays}) d: '$d days',
                },
                onChanged: (v) => set((x) => x.copyWith(staleBuildDays: v)),
              ),
            ),
            SettingsRow(
              title: 'Keep system logs up to',
              subtitle: 'Cleaning trims journald to this size (asks for your password)',
              trailing: SettingsSelect<int>(
                label: 'Journal size',
                value: s.journalCapMb,
                options: {
                  for (final m in {100, 200, 500, 1000, s.journalCapMb}) m: '$m MB',
                },
                onChanged: (v) => set((x) => x.copyWith(journalCapMb: v)),
              ),
            ),
            SettingsRow(
              title: 'Large files start at',
              subtitle: 'Default filter of the large-file finder',
              trailing: SettingsSelect<int>(
                label: 'Large file size',
                value: s.largeFileMinMb,
                options: {
                  for (final m in {100, 500, 1024, 5120, s.largeFileMinMb})
                    m: m >= 1024 ? '${m ~/ 1024} GB' : '$m MB',
                },
                onChanged: (v) => set((x) => x.copyWith(largeFileMinMb: v)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
