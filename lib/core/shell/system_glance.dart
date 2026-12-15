import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../app_settings.dart';
import '../providers.dart';
import '../router/routes.dart';
import '../theme/app_theme.dart';

/// `CPU 23% · 78% · 14 W` next to the bell; opens the System page. Amber or
/// red when CPU is busy or the battery is low. The battery part is left out
/// without a battery, and the pill can be hidden in Settings › System.
class SystemGlance extends ConsumerWidget {
  const SystemGlance({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(appSettingsProvider.select((s) => s.system.showTitleGlance));
    if (!show) return const SizedBox.shrink();
    final s = ref.watch(resourcesProvider).value;
    if (s == null) return const SizedBox.shrink();
    final cpu = s.cpuPercent;
    final b = s.battery;
    final w = s.power?.watts;
    Color cpuColor(double v) =>
        v >= 90 ? AppColors.danger : (v >= 70 ? AppColors.warning : AppColors.textBody);
    final batColor = b == null
        ? AppColors.textBody
        : (b.discharging && b.percent <= 15
              ? AppColors.danger
              : (b.discharging && b.percent <= 30 ? AppColors.warning : AppColors.textBody));
    const sep = Text(' · ', style: TextStyle(fontSize: 12, color: AppColors.textFaint));
    final parts = <Widget>[
      Text.rich(
        TextSpan(
          children: [
            const TextSpan(
              text: 'CPU ',
              style: TextStyle(color: AppColors.textMuted),
            ),
            TextSpan(
              text: cpu == null ? '—' : '${cpu.round()}%',
              style: TextStyle(fontWeight: FontWeight.w600, color: cpuColor(cpu ?? 0)),
            ),
          ],
        ),
        style: const TextStyle(fontSize: 12),
      ),
      if (b != null) ...[
        sep,
        Icon(
          b.status == BatteryStatus.charging ? Icons.battery_charging_full : Icons.battery_std,
          size: 14,
          color: batColor,
        ),
        const SizedBox(width: 2),
        Text(
          '${b.percent}%',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: batColor),
        ),
      ],
      if (w != null) ...[
        sep,
        Text(
          formatWatts(w),
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textBody),
        ),
      ],
    ];
    return Tooltip(
      message: 'System: CPU${b == null ? '' : ', battery'}${w == null ? '' : ', power draw'}',
      child: Semantics(
        button: true,
        label: [
          'CPU ${cpu == null ? 'unknown' : '${cpu.round()} percent'}',
          if (b != null) 'battery ${b.percent} percent',
          if (w != null) '${w.toStringAsFixed(1)} watts',
        ].join(', '),
        child: InkWell(
          key: const Key('titlebar.glance'),
          borderRadius: BorderRadius.circular(999),
          onTap: () => context.go(AppRoute.usage.path),
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AppColors.border),
            ),
            child: ExcludeSemantics(
              child: Row(mainAxisSize: MainAxisSize.min, children: parts),
            ),
          ),
        ),
      ),
    );
  }
}
