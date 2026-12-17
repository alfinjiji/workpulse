import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'system_page.dart';
import 'system_widgets.dart';

/// Load over 30 minutes, each core, clock speed, temperature and the
/// busiest processes. Read-only.
class CpuTab extends ConsumerStatefulWidget {
  const CpuTab({super.key});

  @override
  ConsumerState<CpuTab> createState() => _CpuTabState();
}

class _CpuTabState extends ConsumerState<CpuTab> {
  ProcessGrouping _group = ProcessGrouping.app;

  @override
  Widget build(BuildContext context) {
    final samples = ref.watch(resourceHistoryProvider).samples;
    final d = ref.watch(systemDetailsProvider).value;
    final hasDocker = ref.watch(capabilitiesProvider).hasDocker;
    final loads = [for (final s in samples) s.cpu ?? const CpuLoad(total: 0)];
    final groups = groupProcesses(d?.processes ?? const [], _group).take(15).toList();
    final stats = [
      if (d?.load1 != null)
        'Load ${d!.load1!.toStringAsFixed(2)} · ${d.load5!.toStringAsFixed(2)} · ${d.load15!.toStringAsFixed(2)}',
      if (d?.uptime != null) 'up ${formatElapsed(d!.uptime!)}',
      if (d?.mhzAvg != null)
        '${(d!.mhzAvg! / 1000).toStringAsFixed(1)} GHz avg${d.mhzMax == null ? '' : ' (max ${(d.mhzMax! / 1000).toStringAsFixed(1)})'}',
      if (d?.tempC != null) 'package ${d!.tempC!.round()} °C',
    ];

    return TabBody(
      children: [
        SystemBox(
          title: 'CPU usage',
          note: 'last 30 min · user / system / waiting for disk',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StackedChart(
                key: const Key('cpu.chart'),
                label: 'CPU usage over the last 30 minutes',
                series: [
                  [for (final l in loads) l.user],
                  [for (final l in loads) l.system],
                  [for (final l in loads) l.iowait],
                ],
                colors: const [AppColors.accent, AppColors.purple, AppColors.warning],
              ),
              if (stats.isNotEmpty) Hint(stats.join(' · ')),
              if (loads.length < 2) const Hint('The chart fills in as readings arrive.'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        BoxGrid(
          children: [
            SystemBox(
              title: 'Per core',
              note: d == null || d.cores.isEmpty ? null : '${d.cores.length} logical',
              child: d == null || d.cores.isEmpty
                  ? const Text('Measuring…', style: TextStyle(fontSize: 13, color: AppColors.textFaint))
                  : Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [for (final (i, c) in d.cores.indexed) _CoreBar(index: i, load: c)],
                    ),
            ),
            SystemBox(
              title: 'Processes',
              note: 'share of the whole machine',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Segmented<ProcessGrouping>(
                    value: _group,
                    options: {
                      ProcessGrouping.app: 'By app',
                      if (hasDocker) ProcessGrouping.project: 'By Docker project',
                      ProcessGrouping.none: 'Each process',
                    },
                    onChanged: (g) => setState(() => _group = g),
                  ),
                  const SizedBox(height: 10),
                  for (final (i, g) in groups.indexed)
                    InfoRow(
                      g.count > 1 ? '${g.label} (${g.count})' : g.label,
                      '',
                      last: i == groups.length - 1,
                      valueWidget: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (g.project != null) ...[const TagChip('Docker'), const SizedBox(width: 8)],
                          Text(
                            '${g.cpuPercent.toStringAsFixed(1)}%',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          SizedBox(
                            width: 76,
                            child: Text(
                              formatBytes(g.rssBytes, decimals: 0),
                              textAlign: TextAlign.right,
                              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CoreBar extends StatelessWidget {
  const _CoreBar({required this.index, required this.load});
  final int index;
  final double load;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Core $index: ${(load * 100).round()}%',
    child: Container(
      key: Key('cpu.core.$index'),
      width: 34,
      height: 52,
      decoration: BoxDecoration(color: const Color(0xFF252D39), borderRadius: BorderRadius.circular(4)),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: load.clamp(0, 1).toDouble(),
              widthFactor: 1,
              child: Container(color: loadColor(load)),
            ),
          ),
          Align(
            alignment: const Alignment(0, -.8),
            child: Text(
              '${(load * 100).round()}',
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    ),
  );
}
