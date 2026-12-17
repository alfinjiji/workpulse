import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'system_page.dart';
import 'system_widgets.dart';

final _helperSupportProvider = FutureProvider.autoDispose<Set<String>>(
  (ref) => ref.watch(privilegedHelperProvider).supported(),
);

final _raplReadableProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(privilegedHelperProvider).raplReadable(),
);

/// Each battery's charge and health, and the power draw with where it comes
/// from.
class PowerTab extends ConsumerWidget {
  const PowerTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap = ref.watch(resourcesProvider).value;
    final history = ref.watch(resourceHistoryProvider);
    final b = snap?.battery;
    final p = snap?.power;
    return TabBody(
      children: [
        BoxGrid(
          minWidth: 380,
          children: [
            if (b != null) _BatteryBox(b),
            _PowerBox(power: p, history: history, onBattery: b?.discharging ?? false),
          ],
        ),
        if (b == null) const Hint('This machine has no battery.'),
      ],
    );
  }
}

class _BatteryBox extends ConsumerWidget {
  const _BatteryBox(this.b);
  final BatteryInfo b;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alert = ref.watch(appSettingsProvider.select((s) => s.system.batteryAlertPercent));
    final pauseAgents = ref.watch(
      appSettingsProvider.select((s) => s.agentsEnabled && s.agentPauseOnBattery),
    );
    final health = b.healthPercent;
    return SystemBox(
      key: const Key('power.battery'),
      title: b.cells.length > 1 ? 'Batteries' : 'Battery',
      note: [
        for (final c in b.cells) [c.name, ?c.technology, ?c.model].join(' · '),
      ].join('  ·  '),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ChargeRing(percent: b.percent),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  children: [
                    InfoRow('Status', batteryLine(b).split(' · health').first),
                    InfoRow(
                      'Health',
                      '',
                      valueWidget: health == null
                          ? const Text(
                              'Not reported',
                              style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                StatusPill(
                                  label: '${health.round()}%',
                                  fg: health >= 80 ? AppColors.successText : AppColors.warning,
                                  bg: health >= 80 ? AppColors.successBg : const Color(0xFF2A2210),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${b.energyFullWh!.toStringAsFixed(1)} of ${b.energyDesignWh!.toStringAsFixed(1)} Wh',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                    ),
                    InfoRow(
                      'Charge cycles',
                      b.cells.any((c) => c.cycles != null)
                          ? [for (final c in b.cells) c.cycles ?? '—'].join(' / ')
                          : 'Not reported',
                      last: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (b.cells.length > 1) ...[
            const SizedBox(height: 10),
            for (final c in b.cells)
              InfoRow(
                c.name,
                '${c.percent}%${c.healthPercent == null ? '' : ' · health ${c.healthPercent!.round()}%'}',
              ),
          ],
          Hint(
            [
              if (alert > 0) 'Alert below $alert% when unplugged' else 'Low-battery alert is off',
              if (pauseAgents) 'agents pause below 30%',
            ].join(' · '),
          ),
        ],
      ),
    );
  }
}

class _PowerBox extends ConsumerWidget {
  const _PowerBox({required this.power, required this.history, required this.onBattery});
  final PowerReading? power;
  final ResourceHistory history;
  final bool onBattery;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = power;
    final samples = history.samples;
    final watts = [for (final s in samples) s.power?.watts ?? 0.0];
    final peak = watts.fold<double>(10, (a, b) => b > a ? b : a);
    final known = [for (final s in samples) ?s.power?.watts];
    final avg = known.isEmpty ? null : known.reduce((a, b) => a + b) / known.length;
    final since = history.since;
    final supported = ref.watch(_helperSupportProvider).value ?? const <String>{};
    final readable = ref.watch(_raplReadableProvider).value ?? false;
    final canToggleRapl = supported.contains('rapl-readable');

    if (p == null || !p.available) {
      return SystemBox(
        key: const Key('power.none'),
        title: 'Power draw',
        note: 'Not available on this machine',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(switch (p?.unavailable) {
              PowerUnavailable.onAc => 'Plugged in, and there is no CPU power counter to read. On battery, the whole machine\'s draw shows here.',
              PowerUnavailable.raplLocked =>
                'The CPU has a power counter (RAPL), but since 2020 Linux lets only root read it.',
              _ => 'This machine has no battery and no CPU power counter.',
            }, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            if (p?.unavailable == PowerUnavailable.raplLocked) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  key: const Key('power.enableRapl'),
                  onPressed: canToggleRapl ? () => _toggleRapl(context, ref, on: true) : null,
                  child: const Text('Enable CPU power reading…'),
                ),
              ),
              if (!canToggleRapl)
                const Hint('Needs the system helper that comes with the WorkPulse .deb package.'),
            ],
          ],
        ),
      );
    }

    return SystemBox(
      key: const Key('power.draw'),
      title: 'Power draw',
      note: '${formatWatts(p.watts!)} · ${powerSourceLabel(p).toLowerCase()}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Sparkline([for (final w in watts) w / peak], color: AppColors.success, height: 80),
          const SizedBox(height: 8),
          if (p.source == PowerSource.battery && p.cpuWatts != null)
            InfoRow('CPU package (RAPL)', formatWatts(p.cpuWatts!)),
          if (avg != null) InfoRow('Average, last 30 min', formatWatts(avg)),
          if (history.systemWh > 0)
            InfoRow('Energy on battery since WorkPulse started', '${history.systemWh.toStringAsFixed(1)} Wh'),
          if (history.cpuWh > 0)
            InfoRow(
              'CPU energy since WorkPulse started',
              '${history.cpuWh.toStringAsFixed(1)} Wh',
              last: true,
            ),
          Hint(
            [
              if (since != null) 'Counting since ${formatRelative(since)}',
              if (!onBattery && p.source == PowerSource.rapl)
                'On AC the battery can\'t measure the whole machine',
            ].join(' · '),
          ),
          if (readable && canToggleRapl)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('power.disableRapl'),
                onPressed: () => _toggleRapl(context, ref, on: false),
                child: const Text('Make CPU power root-only again'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _toggleRapl(BuildContext context, WidgetRef ref, {required bool on}) async {
    final messenger = ScaffoldMessenger.of(context);
    if (on) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AppDialog(
          title: 'Let WorkPulse read CPU power?',
          width: 560,
          body: const Text(
            'This makes the CPU energy counter readable by every program on this computer, not only root. '
            'Linux made it root-only in 2020 because a program that measures power very precisely can, in '
            'lab conditions, learn something about secrets other programs are working with (CVE-2020-8694, '
            '"Platypus"). On a personal machine the risk is small, but it is your call. You can undo it here.',
            style: TextStyle(fontSize: 13, height: 1.4),
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('power.enableRapl.confirm'),
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Enable (asks for password)'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
    }
    final r = await ref.read(privilegedHelperProvider).run([
      ['rapl-readable', on ? 'on' : 'off'],
    ]);
    ref.invalidate(_raplReadableProvider);
    messenger.showSnackBar(
      SnackBar(
        content: Text(switch (r) {
          Ok() => on ? 'CPU power reading enabled' : 'CPU power is root-only again',
          Err(:final error) => error.message,
        }),
      ),
    );
  }
}
