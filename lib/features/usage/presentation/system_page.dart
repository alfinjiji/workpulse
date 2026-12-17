import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import 'cleanup_tab.dart';
import 'cpu_tab.dart';
import 'overview_tab.dart';
import 'power_tab.dart';
import 'storage_tab.dart';
import 'system_widgets.dart';

enum SystemTab {
  overview('Overview'),
  cpu('CPU'),
  storage('Storage'),
  cleanup('Cleanup'),
  power('Power & battery');

  const SystemTab(this.label);
  final String label;
}

/// This machine: CPU, memory, disks, battery and power, with cleanup.
/// Tiles stay on top; tabs below. `/usage?tab=cleanup` opens a tab.
class SystemPage extends ConsumerStatefulWidget {
  const SystemPage({super.key});

  @override
  ConsumerState<SystemPage> createState() => _SystemPageState();
}

class _SystemPageState extends ConsumerState<SystemPage> {
  SystemTab? _tab;

  @override
  Widget build(BuildContext context) {
    final asked = GoRouterState.of(context).uri.queryParameters['tab'];
    final tab = _tab ?? SystemTab.values.where((t) => t.name == asked).firstOrNull ?? SystemTab.overview;
    final snap = ref.watch(resourcesProvider).value;
    final history = ref.watch(resourceHistoryProvider);
    final details = ref.watch(systemDetailsProvider).value;
    // Kept alive across tabs: Overview's banner and Cleanup share it.
    ref.watch(cleanupEstimateProvider);
    void open(SystemTab t) => setState(() => _tab = t);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('System', style: AppText.pageTitle),
              const SizedBox(height: 4),
              const Text(
                'This machine · CPU, memory, disks, battery and cleanup',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
              const SizedBox(height: 14),
              _Tiles(snap: snap, history: history, details: details),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final t in SystemTab.values)
                      _TabButton(label: t.label, selected: t == tab, keyName: t.name, onTap: () => open(t)),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (tab) {
            SystemTab.overview => OverviewTab(onOpen: open),
            SystemTab.cpu => const CpuTab(),
            SystemTab.storage => const StorageTab(),
            SystemTab.cleanup => const CleanupTab(),
            SystemTab.power => const PowerTab(),
          },
        ),
      ],
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({required this.label, required this.selected, required this.keyName, required this.onTap});
  final String label;
  final bool selected;
  final String keyName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      key: Key('system.tab.$keyName'),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: selected ? AppColors.accent : Colors.transparent, width: 2),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? AppColors.text : AppColors.textMuted,
          ),
        ),
      ),
    ),
  );
}

class _Tiles extends StatelessWidget {
  const _Tiles({required this.snap, required this.history, required this.details});
  final ResourceSnapshot? snap;
  final ResourceHistory history;
  final SystemDetails? details;

  @override
  Widget build(BuildContext context) {
    final s = snap;
    final samples = history.samples;
    final cpu = s?.cpuPercent;
    final d = details;
    final cpuDetail = [
      if (d != null && d.cores.isNotEmpty) '${d.cores.length} cores',
      if (d?.mhzAvg != null) '${(d!.mhzAvg! / 1000).toStringAsFixed(1)} GHz',
      if (d?.tempC != null) '${d!.tempC!.round()} °C',
    ].join(' · ');
    final b = s?.battery;
    final p = s?.power;
    return BoxGrid(
      minWidth: 190,
      children: [
        _Tile(
          key: const Key('system.tile.cpu'),
          label: 'CPU',
          value: cpu == null ? '—' : '${cpu.round()}%',
          detail: cpuDetail.isEmpty ? 'Load since the last reading' : cpuDetail,
          spark: [for (final x in samples) x.cpu?.total ?? 0],
          color: loadColor((cpu ?? 0) / 100),
        ),
        _Tile(
          key: const Key('system.tile.memory'),
          label: 'Memory',
          value: s == null ? '—' : formatBytes(s.memUsed),
          detail: s == null
              ? ''
              : 'of ${formatBytes(s.memTotal, decimals: 0)}${s.memDocker > 0 ? ' · Docker ${formatBytes(s.memDocker)}' : ''}',
          spark: [for (final x in samples) x.memTotal == 0 ? 0 : x.memUsed / x.memTotal],
          color: AppColors.purple,
        ),
        _Tile(
          key: const Key('system.tile.disk'),
          label: s == null ? 'Disk' : 'Disk ${s.diskMount}',
          value: s == null ? '—' : '${formatBytes(s.diskTotal - s.diskUsed, decimals: 0)} free',
          detail: s == null
              ? ''
              : '${formatBytes(s.diskUsed, decimals: 0)} of ${formatBytes(s.diskTotal, decimals: 0)} used',
          spark: [for (final x in samples) x.diskTotal == 0 ? 0 : x.diskUsed / x.diskTotal],
          color: loadColor(s == null ? 0 : 1 - s.diskFreeFraction, warn: .85, bad: .95),
        ),
        if (b != null)
          _Tile(
            key: const Key('system.tile.battery'),
            label: 'Battery · power',
            value: '${b.percent}%${p?.watts == null ? '' : ' · ${formatWatts(p!.watts!)}'}',
            detail: batteryLine(b),
            spark: [for (final x in samples) (x.power?.watts ?? 0) / 60],
            color: AppColors.success,
          )
        else
          _Tile(
            key: const Key('system.tile.power'),
            label: 'Power',
            value: p?.watts == null ? 'Not available' : formatWatts(p!.watts!),
            detail: p == null ? '' : powerSourceLabel(p),
            spark: [for (final x in samples) (x.power?.watts ?? 0) / 150],
            color: AppColors.success,
          ),
      ],
    );
  }
}

/// "Discharging · 3 h 10 m left · health 91%".
String batteryLine(BatteryInfo b) {
  final left = b.timeLeft;
  return [
    switch (b.status) {
      BatteryStatus.charging => 'Charging',
      BatteryStatus.discharging => 'On battery',
      BatteryStatus.full => 'Full',
      BatteryStatus.notCharging => 'Plugged in, not charging',
      BatteryStatus.unknown => 'Plugged in',
    },
    if (left != null) '${formatHoursMinutes(left)} ${b.discharging ? 'left' : 'to full'}',
    if (b.healthPercent != null) 'health ${b.healthPercent!.round()}%',
  ].join(' · ');
}

/// Where the headline watts come from, or why there are none.
String powerSourceLabel(PowerReading p) => switch (p.source) {
  PowerSource.battery => 'Whole machine (battery)',
  PowerSource.rapl => 'CPU package (RAPL)',
  PowerSource.none => switch (p.unavailable) {
    PowerUnavailable.onAc => 'Plugged in, no CPU power counter',
    PowerUnavailable.raplLocked => 'CPU power counter needs permission',
    _ => 'No battery or power counter',
  },
};

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.label,
    required this.value,
    required this.detail,
    required this.spark,
    required this.color,
  });
  final String label;
  final String value;
  final String detail;
  final List<double> spark;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(
      color: AppColors.card,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(AppRadii.lg),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        Text(
          detail,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
        ),
        const SizedBox(height: 6),
        Sparkline(spark, color: color),
      ],
    ),
  );
}

/// Each tab's scrolling body with the page's side padding.
class TabBody extends StatelessWidget {
  const TabBody({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 28), children: children);
}
