import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import 'cleanup_tab.dart';
import 'system_page.dart';
import 'system_widgets.dart';

/// Memory with Docker's share, the busiest apps, every disk, and what can be
/// freed safely.
class OverviewTab extends ConsumerWidget {
  const OverviewTab({super.key, required this.onOpen});
  final void Function(SystemTab tab) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap = ref.watch(resourcesProvider).value;
    final details = ref.watch(systemDetailsProvider).value;
    final caps = ref.watch(capabilitiesProvider);
    final state = caps.hasDocker ? ref.watch(switchStateProvider).value : null;
    final stack = state is SwitchActive ? state.stack : const <Project>[];
    final estimates = ref.watch(cleanupEstimateProvider).value;
    final safe = estimates == null ? null : safeTotal(estimates);
    final top = groupProcesses(details?.processes ?? const [], ProcessGrouping.app).take(5).toList();

    return TabBody(
      children: [
        if (safe != null && safe > 0)
          Container(
            key: const Key('system.overview.banner'),
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.accentBg,
              border: Border.all(color: const Color(0xFF23365C)),
              borderRadius: BorderRadius.circular(AppRadii.lg),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${formatBytes(safe)} can be freed safely: caches, Trash and unused Docker data.',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  key: const Key('system.overview.reviewCleanup'),
                  onPressed: () => onOpen(SystemTab.cleanup),
                  child: const Text('Review cleanup'),
                ),
              ],
            ),
          ),
        BoxGrid(
          children: [
            if (snap != null)
              SystemBox(
                title: 'Memory',
                note: '${formatBytes(snap.memUsed)} of ${formatBytes(snap.memTotal, decimals: 0)}',
                child: _MemoryBreakdown(
                  snap: snap,
                  dockerLabel: stack.isEmpty
                      ? 'Docker'
                      : 'Docker (${stack.first.groupName} containers + engine)',
                ),
              ),
            SystemBox(
              title: 'Busiest apps',
              note: 'by CPU',
              action: TextButton(onPressed: () => onOpen(SystemTab.cpu), child: const Text('All')),
              child: top.isEmpty
                  ? const Text('Measuring…', style: TextStyle(fontSize: 13, color: AppColors.textFaint))
                  : Column(
                      children: [
                        for (final (i, g) in top.indexed)
                          InfoRow(
                            g.count > 1 ? '${g.label} (${g.count})' : g.label,
                            '${g.cpuPercent.toStringAsFixed(1)}% · ${formatBytes(g.rssBytes, decimals: 0)}',
                            last: i == top.length - 1,
                          ),
                      ],
                    ),
            ),
            SystemBox(
              title: 'Disks',
              note: details == null ? null : '${details.mounts.length} mounted',
              action: TextButton(onPressed: () => onOpen(SystemTab.storage), child: const Text('Storage')),
              child: Column(
                children: [for (final m in details?.mounts ?? const <MountUsage>[]) MountLine(m)],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// One mounted disk: name, free space and a bar.
class MountLine extends ConsumerWidget {
  const MountLine(this.m, {super.key});
  final MountUsage m;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final warn = ref.watch(appSettingsProvider.select((s) => s.diskWarnPercent));
    final low = m.freeFraction * 100 < warn;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${m.mount} · ${m.fstype} · ${formatBytes(m.total, decimals: 0)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
              ),
              Text(
                '${formatBytes(m.free, decimals: 0)} free',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: low ? AppColors.warning : AppColors.text,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          MeterBar(1 - m.freeFraction, color: low ? AppColors.warning : AppColors.accent),
        ],
      ),
    );
  }
}

class _MemoryBreakdown extends StatelessWidget {
  const _MemoryBreakdown({required this.snap, required this.dockerLabel});
  final ResourceSnapshot snap;
  final String dockerLabel;

  @override
  Widget build(BuildContext context) {
    final total = snap.memTotal < 1 ? 1 : snap.memTotal;
    final docker = snap.memDocker.clamp(0, total);
    final other = (snap.memUsed - snap.memDocker).clamp(0, total);
    final free = (total - docker - other).clamp(0, total);
    Widget legend(Color c, String label, int bytes) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          Text(formatBytes(bytes), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label:
              '$dockerLabel ${formatBytes(docker)}, other ${formatBytes(other)}, free ${formatBytes(free)}',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 12,
              child: Row(
                children: [
                  Expanded(
                    flex: docker.clamp(1, total),
                    child: Container(color: AppColors.accent),
                  ),
                  Expanded(
                    flex: other.clamp(1, total),
                    child: Container(color: AppColors.idle),
                  ),
                  Expanded(
                    flex: free.clamp(1, total),
                    child: Container(color: const Color(0xFF222A36)),
                  ),
                ],
              ),
            ),
          ),
        ),
        legend(AppColors.accent, dockerLabel, docker),
        legend(AppColors.idle, 'Other apps (browser, IDE, system)', other),
        legend(const Color(0xFF222A36), 'Free', free),
      ],
    );
  }
}
