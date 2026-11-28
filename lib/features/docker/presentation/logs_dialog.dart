import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

final _logsProvider = StreamProvider.autoDispose.family<List<String>, String>((ref, id) async* {
  final lines = <String>[];
  await for (final l in ref.watch(dockerEngineProvider).logs(id)) {
    lines.add(l);
    if (lines.length > 2000) lines.removeAt(0);
    yield List.of(lines);
  }
});

class LogsDialog extends ConsumerWidget {
  const LogsDialog({super.key, required this.container});

  final ContainerInfo container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ref.watch(_logsProvider(container.id)).value ?? const <String>[];
    return AppDialog(
      title: 'Logs',
      subtitle: Text(container.name, style: AppText.mono.copyWith(color: AppColors.textMuted)),
      width: 900,
      body: Container(
        height: 420,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF0A0D12),
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: SingleChildScrollView(
          reverse: true,
          child: SelectableText(
            lines.isEmpty ? 'No log lines yet.' : lines.join('\n'),
            style: AppText.mono.copyWith(fontSize: 12.5, height: 1.5, color: AppColors.textBody),
          ),
        ),
      ),
      footer: Align(
        alignment: Alignment.centerRight,
        child: OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
      ),
    );
  }
}
