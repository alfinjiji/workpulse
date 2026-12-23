import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import 'hosted_controller.dart';

class HostedLogView extends ConsumerWidget {
  const HostedLogView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ref.watch(hostedLogProvider);
    return Container(
      height: 180,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: lines.isEmpty
          ? const Text('No output yet', style: TextStyle(fontSize: 12, color: AppColors.textMuted))
          : ListView(
              reverse: true,
              children: [
                for (final line in lines.reversed)
                  Text(line, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
              ],
            ),
    );
  }
}
