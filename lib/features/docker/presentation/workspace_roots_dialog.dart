import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/app_settings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

/// Edits the folders scanned (to depth 3) for compose projects.
class WorkspaceRootsDialog extends ConsumerStatefulWidget {
  const WorkspaceRootsDialog({super.key});

  @override
  ConsumerState<WorkspaceRootsDialog> createState() => _WorkspaceRootsDialogState();
}

class _WorkspaceRootsDialogState extends ConsumerState<WorkspaceRootsDialog> {
  late final List<String> _roots = [...ref.read(appSettingsProvider).workspaceRoots];
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _add() {
    final v = _input.text.trim().replaceFirst(RegExp(r'/+$'), '');
    if (v.isEmpty || _roots.contains(v)) return;
    setState(() => _roots.add(v));
    _input.clear();
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: 'Workspace roots',
    width: 520,
    subtitle: const Text(
      'Folders scanned (3 levels deep) for compose files.',
      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
    ),
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final r in _roots)
            Row(
              children: [
                Expanded(
                  child: Text(r, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
                ),
                IconButton(
                  tooltip: 'Remove $r',
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => setState(() => _roots.remove(r)),
                ),
              ],
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('workspace-root-input'),
                  controller: _input,
                  decoration: const InputDecoration(hintText: '~/code'),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _add, child: const Text('Add')),
            ],
          ),
        ],
      ),
    ),
    footer: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: () {
            ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(workspaceRoots: [..._roots]));
            Navigator.pop(context);
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
