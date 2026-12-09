import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/settings_row.dart';
import '../../deployments/presentation/add_host_dialog.dart';
import '../../deployments/presentation/deployments_providers.dart';
import '../../deployments/presentation/host_actions.dart' show removeHost;
import 'host_settings_dialog.dart';
import 'pipeline_settings_widgets.dart';

/// Settings → Pipelines → Hosts: the machines WorkPulse reads runner status
/// from (over SSH, through a server profile). Add (with a probe), edit their
/// settings (pushed as config.json, with the applied version shown) and
/// remove; their live status is on Deployments → Hosts.
class RunnerHostsSection extends ConsumerWidget {
  const RunnerHostsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hosts = ref.watch(runnerHostsProvider).value ?? const <RunnerHost>[];
    final servers = {for (final s in ref.watch(serversProvider).value ?? const <ServerProfile>[]) s.id: s};
    final now = DateTime.now();
    return SettingsSection(
      title: 'Hosts',
      subtitle: 'Machines that run your CI and deploy jobs, reached over SSH with a server profile',
      action: FilledButton(
        key: const Key('settings.hosts.add'),
        onPressed: () => showDialog<RunnerHost>(context: context, builder: (_) => const AddHostDialog()),
        child: const Text('+ Add host'),
      ),
      children: [
        if (hosts.isEmpty)
          const SettingsRow(
            key: Key('settings.hosts.empty'),
            title: 'No runner hosts',
            subtitle: 'Add a machine from one of your server profiles, e.g. the home server',
            trailing: SizedBox.shrink(),
          ),
        for (final h in hosts)
          SettingsRow(
            key: Key('settings.host.${h.id}'),
            title: h.name,
            subtitle: [
              switch (h.serverId) {
                null => 'this machine',
                final id => servers[id]?.address ?? 'server profile removed',
              },
              if (h.labels.isNotEmpty) h.labels.join(', '),
              if (h.status?.capability ?? _capability(h.probe) case final c? when c.cpus > 0)
                '${c.cpus} cores · ${(c.memoryMb / 1024).round()} GB RAM',
              if (h.probe case final p?)
                'suggested ${p.suggestedSlots} slot${p.suggestedSlots == 1 ? '' : 's'}',
              switch (h.status) {
                null => 'no status yet',
                final s => 'last seen ${formatRelative(s.lastSeen, now: now)}',
              },
            ].join(' · '),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConfigStatusPill(h, key: Key('settings.host.${h.id}.config')),
                const SizedBox(width: 8),
                IconButton(
                  key: Key('settings.host.${h.id}.edit'),
                  tooltip: 'Edit ${h.name} settings',
                  icon: const Icon(Icons.tune, size: 18, color: AppColors.textMuted),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => HostSettingsDialog(host: h),
                  ),
                ),
                if (!h.isLocal)
                  IconButton(
                    key: Key('settings.host.${h.id}.remove'),
                    tooltip: 'Remove ${h.name}',
                    icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.textMuted),
                    onPressed: () => removeHost(context, ref, h),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  static HostCapability? _capability(RunnerHostProbe? p) =>
      p == null ? null : HostCapability(cpus: p.cpus, memoryMb: p.memoryMb);
}
