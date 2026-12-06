import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

/// Asks before `docker rm` on stopped containers. Warns when some of them
/// belong to the running project. Pops `true` to go ahead.
Future<bool> confirmRemoveContainers(
  BuildContext context, {
  required List<ContainerInfo> containers,
  String? activeProject,
}) async {
  final n = containers.length;
  final ofActive = activeProject == null
      ? const <ContainerInfo>[]
      : containers.where((c) => c.project == activeProject).toList();
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AppDialog(
      title: n == 1 ? 'Remove ${containers.single.name}?' : 'Remove $n stopped containers?',
      width: 520,
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (ofActive.isNotEmpty) ...[
              Container(
                key: const Key('remove.activeWarning'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF2A2212),
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.warning),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${ofActive.length == n ? (n == 1 ? 'It belongs' : 'They belong') : '${ofActive.length} of them belong'}'
                        ' to $activeProject, the running project. Its next start creates them again, '
                        'but their logs and any files written inside them are lost.',
                        style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.warning),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],
            if (n > 1)
              Container(
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.input,
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(color: AppColors.borderStrong),
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final c in containers)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                c.name,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.mono.copyWith(fontSize: 13),
                              ),
                            ),
                            Text(
                              c.state.name,
                              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (n > 1) const SizedBox(height: 14),
            const Text(
              'Volumes are kept, so no database or named data is deleted. '
              'Unused anonymous volumes can be cleaned up later under RAM and storage.',
              style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('remove.confirm'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(context, true),
            child: Text(n == 1 ? 'Remove container' : 'Remove $n containers'),
          ),
        ],
      ),
    ),
  );
  return ok ?? false;
}
