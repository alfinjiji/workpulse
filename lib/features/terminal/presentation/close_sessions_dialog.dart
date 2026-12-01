import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'terminal_controller.dart';

/// Before the window closes: true when no session is open or the user agrees
/// to end them.
Future<bool> confirmEndSessions(BuildContext context, WidgetRef ref) async {
  final count = ref.read(terminalTabsProvider.notifier).liveCount;
  if (count == 0) return true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AppDialog(
      title: 'End terminal sessions?',
      width: 460,
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          count == 1
              ? '1 terminal session is still open. Closing WorkPulse ends it.'
              : '$count terminal sessions are still open. Closing WorkPulse ends them.',
          style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
        ),
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('end-sessions'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('End sessions and quit'),
          ),
        ],
      ),
    ),
  );
  return ok ?? false;
}
