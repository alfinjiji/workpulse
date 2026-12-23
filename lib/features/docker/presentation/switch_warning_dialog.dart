import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/shell/title_bar.dart' show formatUptime;
import '../../../core/theme/app_theme.dart';

/// Asks before stopping the running project to start another. Pops `true`
/// to go ahead.
class SwitchWarningDialog extends ConsumerWidget {
  const SwitchWarningDialog({super.key, required this.from, required this.to});

  final Project from;
  final Project to;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Hosted apps keep running through a switch, so they are not listed.
    final containers = [
      for (final n in from.composeProjects.where((n) => !hostedComposeProjects.contains(n)))
        ...?ref.watch(containersProvider(n)).value,
    ];
    final now = DateTime.now();

    Widget step(int n, InlineSpan text, String command) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: AppColors.navActive, shape: BoxShape.circle),
            child: Text(
              '$n',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.accentSoft),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(text, style: const TextStyle(fontSize: 14)),
                if (command.isNotEmpty)
                  Text(command, style: AppText.mono.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
    TextSpan b(String s) => TextSpan(
      text: s,
      style: const TextStyle(fontWeight: FontWeight.w700),
    );

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          namesRoute: true,
          label: 'Switch to ${to.name}?',
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2A2212),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.swap_horiz, color: AppColors.warning, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Switch to ${to.name}?',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text.rich(
                  TextSpan(
                    children: [
                      b(from.name),
                      const TextSpan(
                        text: ' is running. Only one project can run at a time, so WorkPulse will stop it first.',
                      ),
                    ],
                  ),
                  style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 18),
                step(
                  1,
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Stop and down '),
                      b(from.name),
                    ],
                  ),
                  'docker compose down',
                ),
                step(
                  2,
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Start '),
                      b(to.name),
                    ],
                  ),
                  'docker compose up -d',
                ),
                step(3, const TextSpan(text: 'Wait until every container is running, up to 90 s'), ''),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.input,
                    borderRadius: BorderRadius.circular(AppRadii.lg),
                    border: Border.all(color: AppColors.borderStrong),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('WILL BE STOPPED', style: AppText.overline),
                      const SizedBox(height: 8),
                      for (final c in containers)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Expanded(child: Text(c.name, style: AppText.mono.copyWith(fontSize: 13))),
                              Text(
                                c.startedAt == null
                                    ? c.state.name
                                    : 'up ${formatUptime(now.difference(c.startedAt!))}',
                                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Named volumes are kept, so the ${from.name} database is still there next time.',
                  style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      autofocus: true,
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text('Stop ${from.name} & start ${to.name}'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
