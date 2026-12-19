import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/phone_widgets.dart';
import 'link_repo_dialog.dart';
import 'project_dialogs.dart';

/// Linked projects: switch, link, rename, recolour, combine or unlink. The
/// phone's way in from More and the project switcher.
class ProjectsPage extends ConsumerWidget {
  const ProjectsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ProjectGroup.of(ref.watch(projectsProvider).value ?? const <Project>[]);
    final selected = ref.watch(selectedProjectProvider);
    final canLink = ref.watch(githubRegistryProvider) != null;

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: canLink
          ? FloatingActionButton.extended(
              key: const Key('projects.link'),
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              onPressed: () => showDialog<bool>(context: context, builder: (_) => const LinkRepoDialog()),
              icon: const Icon(Icons.add_link),
              label: const Text('Link repo'),
            )
          : null,
      body: groups.isEmpty
          ? const _Empty()
          : ListView(
              key: const Key('projects.list'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 8, 4, 12),
                  child: Text(
                    'Tap a project to make it current. Linked repos sync to your other devices.',
                    style: TextStyle(fontSize: 13, color: AppColors.textMuted, height: 1.4),
                  ),
                ),
                PhoneGroup(
                  children: [
                    for (final g in groups)
                      _ProjectTile(group: g, current: g.contains(selected), canCombine: groups.length > 1),
                  ],
                ),
              ],
            ),
    );
  }
}

class _Empty extends ConsumerWidget {
  const _Empty();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.folder_open_outlined, size: 40, color: AppColors.textFaint),
          const SizedBox(height: 12),
          const Text('No projects yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text(
            'Link a GitHub repo to see its board, pull requests and vault here.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textMuted, height: 1.4),
          ),
          const SizedBox(height: 16),
          if (ref.watch(githubRegistryProvider) != null)
            FilledButton.icon(
              onPressed: () => showDialog<bool>(context: context, builder: (_) => const LinkRepoDialog()),
              icon: const Icon(Icons.add_link),
              label: const Text('Link repo'),
            ),
        ],
      ),
    ),
  );
}

class _ProjectTile extends ConsumerWidget {
  const _ProjectTile({required this.group, required this.current, required this.canCombine});

  final ProjectGroup group;
  final bool current;
  final bool canCombine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = group;
    final repos = [for (final m in g.members) m.repo?.fullName ?? m.id].join(' + ');
    return ListTile(
      key: Key('projects.${g.members.first.id}'),
      minTileHeight: 64,
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: ProjectSwatch(g.members.first.id, size: 14),
      title: Row(
        children: [
          Flexible(
            child: Text(
              g.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (current) ...[
            const SizedBox(width: 8),
            const StatusPill(label: 'Current', fg: AppColors.accentSoft, bg: AppColors.accentBg),
          ],
        ],
      ),
      subtitle: Text(
        [repos, 'Board: ${g.primary.boardTitle ?? 'none'}'].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
      onTap: () {
        ref.read(selectedProjectProvider.notifier).select(g.primary.id);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('Switched to ${g.name}')));
      },
      trailing: IconButton(
        key: Key('projects.menu.${g.members.first.id}'),
        tooltip: 'More for ${g.name}',
        icon: const Icon(Icons.more_vert, color: AppColors.textSecondary),
        onPressed: () => unawaited(_actions(context, ref)),
      ),
    );
  }

  Future<void> _actions(BuildContext context, WidgetRef ref) async {
    final g = group;
    final github = ref.read(githubRegistryProvider);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (context) {
        Widget item(String value, IconData icon, String label, {bool danger = false}) => ListTile(
          key: Key('projects.action.$value'),
          minTileHeight: 52,
          leading: Icon(icon, color: danger ? AppColors.dangerText : AppColors.textSecondary),
          title: Text(label, style: TextStyle(color: danger ? AppColors.dangerText : null)),
          onTap: () => Navigator.pop(context, value),
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    g.name,
                    style: AppText.dialogTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                item('rename', Icons.edit_outlined, 'Rename'),
                item('color', Icons.palette_outlined, 'Change colour'),
                if (canCombine) item('combine', Icons.merge_type, 'Combine with other repos…'),
                if (g.isCombined) item('split', Icons.call_split, 'Split into separate projects'),
                if (github != null)
                  for (final m in g.members)
                    if (m.repo != null)
                      item(
                        'unlink:${m.repo!.fullName}',
                        Icons.link_off,
                        'Unlink ${m.repo!.fullName}',
                        danger: true,
                      ),
              ],
            ),
          ),
        );
      },
    );
    if (action == null || !context.mounted) return;
    Future<void> open(Widget dialog) => showDialog<bool>(context: context, builder: (_) => dialog);
    switch (action) {
      case 'rename':
        await open(RenameProjectDialog(group: g));
      case 'color':
        await _pickColor(context, ref);
      case 'combine':
        await open(CombineProjectsDialog(group: g));
      case 'split':
        await ref.read(projectRegistryProvider).setGroup([for (final m in g.members) m.id], null);
      default:
        if (action.startsWith('unlink:')) {
          final repo = action.substring(7);
          final ok = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              backgroundColor: AppColors.surface,
              title: Text('Unlink $repo?'),
              content: const Text(
                'Its board and pull requests leave WorkPulse on every device. '
                'Nothing changes on GitHub, and you can link it again later.',
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                FilledButton(
                  key: const Key('projects.unlink.confirm'),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Unlink'),
                ),
              ],
            ),
          );
          if (ok == true) await github?.unlink(repo);
        }
    }
  }

  Future<void> _pickColor(BuildContext context, WidgetRef ref) async {
    final id = group.members.first.id;
    final picked = ref.read(appSettingsProvider).projectColors[id];
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Colour for ${group.name}', style: AppText.dialogTitle),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _ColorChoice(
                    key: const Key('projects.color.auto'),
                    label: 'Automatic',
                    selected: picked == null,
                    onTap: () => Navigator.pop(context, -1),
                    child: const Icon(Icons.auto_awesome, size: 18, color: AppColors.textMuted),
                  ),
                  for (final (i, c) in AppColors.projectPalette.indexed)
                    _ColorChoice(
                      key: Key('projects.color.$i'),
                      label: AppColors.projectPaletteNames[i],
                      selected: picked == i,
                      color: c,
                      onTap: () => Navigator.pop(context, i),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null) return;
    ref
        .read(appSettingsProvider.notifier)
        .update(
          (s) => s.copyWith(
            projectColors: {...s.projectColors}
              ..remove(id)
              ..addAll({id: ?(choice < 0 ? null : choice)}),
          ),
        );
  }
}

/// A 48 dp colour swatch with its name for screen readers.
class _ColorChoice extends StatelessWidget {
  const _ColorChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.color,
    this.child,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? color;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: color ?? AppColors.card,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          border: Border.all(
            color: selected ? AppColors.textStrong : AppColors.borderInput,
            width: selected ? 2 : 1,
          ),
        ),
        child: Center(
          child: selected && color != null ? const Icon(Icons.check, color: Colors.white) : child,
        ),
      ),
    ),
  );
}
