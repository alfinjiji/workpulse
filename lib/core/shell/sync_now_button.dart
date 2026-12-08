import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../features/board/presentation/board_controller.dart';
import '../providers.dart';
import '../theme/app_theme.dart';
import '../widgets/status_dot.dart';

/// "Synced 2m ago ⟳" in the title bar, on every screen: fetches the selected
/// project's board and the pull requests from GitHub now.
class SyncNowButton extends ConsumerStatefulWidget {
  const SyncNowButton({super.key});

  @override
  ConsumerState<SyncNowButton> createState() => _SyncNowButtonState();
}

class _SyncNowButtonState extends ConsumerState<SyncNowButton> {
  bool _syncing = false;
  DateTime? _syncedAt;

  /// The board the selected project shows (a combined project's first repo).
  String? _boardProject() {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    if (projects.isEmpty) return null;
    final selected = ref.watch(selectedProjectProvider);
    return ProjectGroup.find(projects, selected)?.primary.id ?? selected;
  }

  Future<void> _sync(String projectId) async {
    setState(() => _syncing = true);
    final results = await Future.wait([
      ref.read(boardRepoProvider).refresh(projectId),
      ref.read(pullRepoProvider).refresh(),
    ]);
    if (!mounted) return;
    final failure = results.map((r) => r.errorOrNull).nonNulls.firstOrNull;
    setState(() {
      _syncing = false;
      if (failure == null) _syncedAt = DateTime.now();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(failure == null ? 'Synced with GitHub' : "Couldn't sync: ${failure.message}")),
    );
  }

  @override
  Widget build(BuildContext context) {
    final projectId = _boardProject();
    if (projectId == null) return const SizedBox.shrink();
    final boardAt = ref.watch(boardProvider(projectId)).value?.syncedAt;
    final at = switch ((boardAt, _syncedAt)) {
      (final a?, final b?) => a.isAfter(b) ? a : b,
      (final a, final b) => a ?? b,
    };
    final label = _syncing
        ? 'Syncing…'
        : at == null
        ? 'Not synced yet'
        : 'Synced ${formatRelative(at)}';

    return Tooltip(
      message: 'Sync now: fetch the board and pull requests from GitHub',
      child: Semantics(
        button: true,
        label: 'Sync now. $label',
        child: InkWell(
          key: const Key('titlebar.sync'),
          borderRadius: BorderRadius.circular(999),
          onTap: _syncing ? null : () => _sync(projectId),
          child: Container(
            height: 30,
            padding: const EdgeInsets.only(left: 10, right: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AppColors.borderInput),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(at == null ? AppColors.idle : AppColors.success),
                const SizedBox(width: 8),
                Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                const SizedBox(width: 8),
                if (_syncing)
                  const SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  const Icon(Icons.refresh, size: 16, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
