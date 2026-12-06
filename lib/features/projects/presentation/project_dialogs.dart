import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

/// Renames [group] (a lone repo or a combined project). Only the name shown
/// in WorkPulse changes: the repo, its vault tab and its id stay the same.
class RenameProjectDialog extends ConsumerStatefulWidget {
  const RenameProjectDialog({super.key, required this.group});
  final ProjectGroup group;

  @override
  ConsumerState<RenameProjectDialog> createState() => _RenameProjectDialogState();
}

class _RenameProjectDialogState extends ConsumerState<RenameProjectDialog> {
  late final _name = TextEditingController(text: widget.group.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final g = widget.group;
    final registry = ref.read(projectRegistryProvider);
    final name = _name.text.trim();
    if (g.isCombined) {
      if (name.isEmpty) return;
      await registry.setGroup([for (final m in g.members) m.id], name);
    } else {
      await registry.rename(g.members.single.id, name);
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    return AppDialog(
      title: 'Rename project',
      width: 460,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const FieldLabel('Name'),
          TextField(
            key: const Key('rename.name'),
            controller: _name,
            autofocus: true,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(hintText: g.isCombined ? 'Project name' : g.members.single.id),
          ),
          const SizedBox(height: 10),
          Text(
            g.isCombined
                ? 'Repos: ${[for (final m in g.members) m.repo?.fullName ?? m.id].join(', ')}'
                : 'Repo: ${g.members.single.repo?.fullName ?? g.members.single.id}. Leave empty to use the repo name.',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
      footer: Row(
        children: [
          const Expanded(
            child: Text(
              'Only the name in WorkPulse changes: vault tabs and the repo stay as they are.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(key: const Key('rename.save'), onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

/// Adds other linked repos to [group], so they show as one project with one
/// board (the first repo's that has one).
class CombineProjectsDialog extends ConsumerStatefulWidget {
  const CombineProjectsDialog({super.key, required this.group});
  final ProjectGroup group;

  @override
  ConsumerState<CombineProjectsDialog> createState() => _CombineProjectsDialogState();
}

class _CombineProjectsDialogState extends ConsumerState<CombineProjectsDialog> {
  late final _name = TextEditingController(text: widget.group.name);
  final _picked = <String>{};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final others = ProjectGroup.of(projects).where((g) => g.id != widget.group.id).toList();
    final members = [
      ...widget.group.members,
      for (final g in others)
        if (_picked.contains(g.id)) ...g.members,
    ];
    final board = ProjectGroup(id: '', name: '', members: members).primary;
    final otherBoards = {
      for (final m in members)
        if (m.boardId != null && m.boardId != board.boardId) m.boardTitle ?? m.name,
    };
    final name = _name.text.trim();

    return AppDialog(
      title: 'Combine into ${widget.group.name}',
      width: 520,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const FieldLabel('Repos to add'),
          if (others.isEmpty)
            const Text(
              'Link another repository first.',
              style: TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          for (final g in others)
            CheckboxListTile(
              key: Key('combine.pick.${g.members.first.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _picked.contains(g.id),
              onChanged: (v) => setState(() => v == true ? _picked.add(g.id) : _picked.remove(g.id)),
              title: Row(
                children: [
                  ProjectSwatch(g.members.first.id),
                  const SizedBox(width: 8),
                  Flexible(child: Text(g.name, style: const TextStyle(fontSize: 13))),
                ],
              ),
              subtitle: Text(
                [for (final m in g.members) m.repo?.fullName ?? m.id].join(', '),
                style: AppText.mono.copyWith(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          const SizedBox(height: 14),
          const FieldLabel('Project name'),
          TextField(
            key: const Key('combine.name'),
            controller: _name,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(hintText: 'e.g. Nestofar'),
          ),
          const SizedBox(height: 12),
          Text(
            'Board: ${board.boardTitle ?? 'none'} (from ${board.repo?.name ?? board.id}).'
            '${otherBoards.isEmpty ? '' : ' Not shown any more: ${otherBoards.join(', ')}.'}',
            key: const Key('combine.board'),
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
      footer: Row(
        children: [
          const Expanded(
            child: Text(
              'Each repo keeps its own vault tab, PRs and local stack.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(
            key: const Key('combine.save'),
            onPressed: _picked.isEmpty || name.isEmpty
                ? null
                : () async {
                    await ref.read(projectRegistryProvider).setGroup([for (final m in members) m.id], name);
                    if (context.mounted) Navigator.of(context).pop(true);
                  },
            child: const Text('Combine'),
          ),
        ],
      ),
    );
  }
}
