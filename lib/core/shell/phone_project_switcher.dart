import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../features/notes/presentation/notes_filter.dart';
import '../../features/projects/presentation/link_repo_dialog.dart';
import '../../features/pulls/presentation/pulls_controller.dart';
import '../project_colors.dart';
import '../providers.dart';
import '../router/routes.dart';
import '../theme/app_theme.dart';

/// Items without a project, in Notes.
const generalProjectId = 'general';

/// What the app bar's project switcher picks on a screen.
enum PhoneProjectScope {
  /// One project at a time (board, vault, deployments).
  single,

  /// One project or all of them (pull requests).
  orAll,

  /// One project, General or all (notes, todos, stickies).
  notes;

  static PhoneProjectScope? of(AppRoute? route) => switch (route) {
    AppRoute.board || AppRoute.vault || AppRoute.deployments => single,
    AppRoute.pulls => orAll,
    AppRoute.notes => notes,
    _ => null,
  };
}

/// A choice in the switcher: a project group, General, or all (null).
sealed class _Pick {
  const _Pick();
}

final class _All extends _Pick {
  const _All();
}

final class _General extends _Pick {
  const _General();
}

final class _Group extends _Pick {
  const _Group(this.group);
  final ProjectGroup group;
}

/// The screen title with the project under it: tap to switch project, link
/// another repo or manage projects.
class PhoneProjectTitle extends ConsumerWidget {
  const PhoneProjectTitle({super.key, required this.title, required this.scope});

  final String title;
  final PhoneProjectScope scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final groups = ProjectGroup.of(projects);
    final current = _current(ref, groups);
    final (String label, String? swatch) = switch (current) {
      _All() => ('All projects', null),
      _General() => ('General', null),
      _Group(:final group) => (group.name, group.members.first.id),
    };

    return Semantics(
      button: true,
      label: '$title, project $label. Switch project',
      child: InkWell(
        key: const Key('phone.project'),
        borderRadius: BorderRadius.circular(AppRadii.lg),
        onTap: () => unawaited(_open(context, ref, groups, current)),
        // Two lines in a 60 dp bar: the system font size counts, up to a point.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.15,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.1),
              ),
              Row(
                children: [
                  if (swatch != null) ...[
                    ProjectSwatch(swatch),
                    const SizedBox(width: 6),
                  ] else ...[
                    Icon(
                      current is _All ? Icons.layers_outlined : Icons.inbox_outlined,
                      size: 12,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      groups.isEmpty && current is! _All ? 'No project yet · link a repo' : label,
                      key: const Key('phone.project.label'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down, size: 18, color: AppColors.textMuted),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  _Pick _current(WidgetRef ref, List<ProjectGroup> groups) {
    _Pick selectedGroup() {
      final selected = ref.watch(selectedProjectProvider);
      final g = groups.where((g) => g.contains(selected)).firstOrNull ?? groups.firstOrNull;
      return g == null ? const _All() : _Group(g);
    }

    Set<String> filter;
    switch (scope) {
      case PhoneProjectScope.single:
        return selectedGroup();
      case PhoneProjectScope.orAll:
        filter = ref.watch(pullsViewProvider).projectIds;
      case PhoneProjectScope.notes:
        filter = ref.watch(notesProjectsProvider);
    }
    if (filter.isEmpty) return const _All();
    if (filter.length == 1 && filter.single == generalProjectId) return const _General();
    final g = groups.where((g) => g.members.every((m) => filter.contains(m.id))).firstOrNull;
    return g == null ? const _All() : _Group(g);
  }

  Future<void> _open(BuildContext context, WidgetRef ref, List<ProjectGroup> groups, _Pick current) async {
    final picked = await showModalBottomSheet<Object>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _ProjectSheet(groups: groups, current: current, scope: scope),
    );
    if (!context.mounted) return;
    switch (picked) {
      case _Pick():
        _apply(ref, picked);
      case _SheetAction.link:
        final linked = await showDialog<bool>(context: context, builder: (_) => const LinkRepoDialog());
        if (linked == true && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Repository linked')));
        }
      case _SheetAction.manage:
        context.go(AppRoute.projects.path);
    }
  }

  void _apply(WidgetRef ref, _Pick pick) {
    final ids = switch (pick) {
      _All() => const <String>{},
      _General() => const {generalProjectId},
      _Group(:final group) => {for (final m in group.members) m.id},
    };
    if (pick case _Group(:final group)) ref.read(selectedProjectProvider.notifier).select(group.primary.id);
    switch (scope) {
      case PhoneProjectScope.single:
        break;
      case PhoneProjectScope.orAll:
        ref.read(pullsViewProvider.notifier).setProjects(ids);
      case PhoneProjectScope.notes:
        ref.read(notesProjectsProvider.notifier).set(ids);
    }
  }
}

enum _SheetAction { link, manage }

/// The switcher's bottom sheet: search, the projects, then link / manage.
class _ProjectSheet extends ConsumerStatefulWidget {
  const _ProjectSheet({required this.groups, required this.current, required this.scope});

  final List<ProjectGroup> groups;
  final _Pick current;
  final PhoneProjectScope scope;

  @override
  ConsumerState<_ProjectSheet> createState() => _ProjectSheetState();
}

class _ProjectSheetState extends ConsumerState<_ProjectSheet> {
  var _query = '';

  bool _isCurrent(_Pick p) => switch ((p, widget.current)) {
    (_All(), _All()) || (_General(), _General()) => true,
    (_Group(group: final a), _Group(group: final b)) => a.primary.id == b.primary.id,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final groups = [
      for (final g in widget.groups)
        if (q.isEmpty ||
            g.name.toLowerCase().contains(q) ||
            g.members.any((m) => (m.repo?.fullName ?? m.id).toLowerCase().contains(q)))
          g,
    ];
    final canLink = ref.watch(githubRegistryProvider) != null;

    Widget tile(_Pick p, {required Widget leading, required String title, String? subtitle, Key? key}) {
      final selected = _isCurrent(p);
      return ListTile(
        key: key,
        minTileHeight: 56,
        leading: SizedBox(width: 24, child: Center(child: leading)),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
        selected: selected,
        selectedTileColor: AppColors.accent.withValues(alpha: 0.10),
        trailing: selected ? const Icon(Icons.check, color: AppColors.accentSoft) : null,
        onTap: () => Navigator.pop(context, p),
      );
    }

    final height = MediaQuery.sizeOf(context).height;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height * 0.8),
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('Project', style: AppText.dialogTitle),
              ),
              if (widget.groups.length > 5)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    key: const Key('phone.project.search'),
                    onChanged: (v) => setState(() => _query = v),
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 20),
                      hintText: 'Search projects',
                    ),
                  ),
                ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (widget.scope != PhoneProjectScope.single && q.isEmpty)
                      tile(
                        const _All(),
                        key: const Key('phone.project.all'),
                        leading: const Icon(Icons.layers_outlined, size: 20, color: AppColors.textSecondary),
                        title: 'All projects',
                      ),
                    for (final g in groups)
                      tile(
                        _Group(g),
                        key: Key('phone.project.${g.members.first.id}'),
                        leading: ProjectSwatch(g.members.first.id, size: 12),
                        title: g.name,
                        subtitle: g.isCombined || g.members.first.repo?.fullName != g.name
                            ? [for (final m in g.members) m.repo?.fullName ?? m.id].join(' + ')
                            : null,
                      ),
                    if (widget.scope == PhoneProjectScope.notes && q.isEmpty)
                      tile(
                        const _General(),
                        key: const Key('phone.project.general'),
                        leading: const Icon(Icons.inbox_outlined, size: 20, color: AppColors.textSecondary),
                        title: 'General',
                        subtitle: 'Not filed under a project',
                      ),
                    if (groups.isEmpty && q.isNotEmpty)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Text('No project matches', style: TextStyle(color: AppColors.textMuted)),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (canLink)
                ListTile(
                  key: const Key('phone.project.link'),
                  minTileHeight: 56,
                  leading: const SizedBox(
                    width: 24,
                    child: Icon(Icons.add_link, color: AppColors.accentSoft),
                  ),
                  title: const Text(
                    'Link another repo',
                    style: TextStyle(color: AppColors.accentSoft, fontWeight: FontWeight.w600),
                  ),
                  onTap: () => Navigator.pop(context, _SheetAction.link),
                ),
              ListTile(
                key: const Key('phone.project.manage'),
                minTileHeight: 56,
                leading: const SizedBox(width: 24, child: Icon(Icons.tune, color: AppColors.textSecondary)),
                title: const Text('Manage projects'),
                trailing: const Icon(Icons.chevron_right, color: AppColors.textFaint),
                onTap: () => Navigator.pop(context, _SheetAction.manage),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
