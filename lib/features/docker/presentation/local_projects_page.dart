import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/folder_picker.dart';
import '../../../core/link_opener.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/shell/title_bar.dart' show formatUptime;
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/status_dot.dart';
import '../../projects/presentation/project_dialogs.dart';
import '../../terminal/presentation/terminal_controller.dart';
import 'add_project_dialog.dart';
import 'container_role_icon.dart';
import 'local_projects_controller.dart';
import 'logs_dialog.dart';
import 'remove_containers_dialog.dart';
import 'workspace_roots_dialog.dart';

/// Desktop-sized buttons: compact, so a list of projects stays calm.
const _compact = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(0, 32)),
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
  textStyle: WidgetStatePropertyAll(
    TextStyle(fontFamily: AppFonts.sans, fontSize: 13, fontWeight: FontWeight.w500),
  ),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// Tinted, for Start: the page keeps one solid button.
final _tonal = FilledButton.styleFrom(
  backgroundColor: AppColors.accentBg,
  foregroundColor: AppColors.accentSoft,
  side: const BorderSide(color: Color(0xFF2B3D66)),
  minimumSize: const Size(96, 32),
);

/// Local Docker Compose projects, one card each. One runs at a time.
class LocalProjectsPage extends ConsumerWidget {
  const LocalProjectsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(localSnapshotProvider).value ?? const LocalSnapshot();
    final state = ref.watch(switchStateProvider).value ?? const SwitchIdle();
    final focus = switch (state) {
      SwitchActive(:final project) ||
      SwitchStarting(:final project) ||
      SwitchFailed(:final project) => project,
      SwitchStopping(:final from, :final to) => to ?? from,
      SwitchIdle() => null,
    };
    final busy = state is SwitchStopping || state is SwitchStarting;
    final stack = [?focus, ...state.stack.where((p) => p != focus)];
    // The running project is listed even if it was since removed from Local.
    final groups = ProjectGroup.of([
      ...snapshot.visible,
      ...stack.where((p) => !snapshot.visible.contains(p)),
    ]);
    bool runs(ProjectGroup g) => stack.any((p) => g.contains(p.id));
    final ordered = [...groups.where(runs), ...groups.where((g) => !runs(g))];
    final roots = ref.watch(appSettingsProvider.select((s) => s.workspaceRoots));
    final active = [for (final p in stack) ...p.composeProjects];
    final strays = (ref.watch(runningStacksProvider).value ?? const <String>{})
        .where((s) => !active.contains(s) && !hostedComposeProjects.contains(s))
        .toList();
    final folders = snapshot.all.fold(0, (n, p) => n + p.stacks.length);
    final theme = Theme.of(context);

    return Theme(
      data: theme.copyWith(
        filledButtonTheme: FilledButtonThemeData(style: _compact.merge(theme.filledButtonTheme.style)),
        outlinedButtonTheme: OutlinedButtonThemeData(style: _compact.merge(theme.outlinedButtonTheme.style)),
        textButtonTheme: TextButtonThemeData(style: _compact.merge(theme.textButtonTheme.style)),
      ),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.border)),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 12,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Local projects', style: AppText.pageTitle),
                    const SizedBox(height: 4),
                    Text(
                      'One project runs at a time; all its ticked folders start together. '
                      'Roots: ${roots.join(', ')} · $folders compose folders',
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      key: const Key('local.rescan'),
                      onPressed: () => ref.read(localProjectsServiceProvider).rescan(),
                      child: const Text('Rescan'),
                    ),
                    OutlinedButton(
                      key: const Key('local.roots'),
                      onPressed: () =>
                          showDialog<void>(context: context, builder: (_) => const WorkspaceRootsDialog()),
                      child: const Text('Workspace roots'),
                    ),
                    FilledButton.icon(
                      key: const Key('local.add'),
                      onPressed: () => _add(context),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add project'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const _DockerAccessBanner(),
          if (strays.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: _Notice(
                icon: Icons.warning_amber_rounded,
                text: 'Also running outside WorkPulse: ${strays.join(', ')}',
                action: _ProgressButton(
                  key: const Key('local.stopOthers'),
                  label: 'Stop others',
                  busyLabel: 'Stopping…',
                  enabled: !busy,
                  run: () async => switch (await ref.read(projectSwitcherProvider).stopOthers()) {
                    Ok() => 'Stopped ${strays.join(', ')}',
                    Err(:final error) => error.message,
                  },
                ),
              ),
            ),
          if (groups.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Text(
                'No local projects yet. Add a folder, or add a workspace root and rescan.',
                style: TextStyle(fontSize: 14, color: AppColors.textMuted),
              ),
            ),
          for (final g in ordered)
            Padding(
              key: ValueKey('local.group.${g.id}'),
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: runs(g)
                  ? _RunningCard(
                      key: Key('local.active.${g.id}'),
                      group: g,
                      running: [
                        for (final p in stack)
                          if (g.contains(p.id)) p,
                      ],
                      state: state,
                    )
                  : _ProjectCard(group: g, disabled: busy),
            ),
          if (snapshot.others.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 24, 24, 2),
              child: Text('OTHER COMPOSE FOLDERS', style: AppText.overline),
            ),
            for (final f in snapshot.others) _OtherFolder(folder: f, groups: groups),
          ],
          if (snapshot.hidden.isNotEmpty) _HiddenList(entries: snapshot.hidden),
          _StoppedContainers(active: active),
          const _ComposeLogPanel(),
        ],
      ),
    );
  }
}

Future<void> _add(BuildContext context, {String? path, String? projectId}) => showDialog<bool>(
  context: context,
  builder: (_) => AddProjectDialog(initialPath: path, projectId: projectId),
);

void _openTerminal(BuildContext context, WidgetRef ref, Project project, String? dir) {
  ref.read(terminalTabsProvider.notifier).openHost(project, dir: dir);
  context.go(AppRoute.terminal.path);
}

Widget _iconButton({Key? key, required IconData icon, required String tooltip, VoidCallback? onPressed}) =>
    IconButton(
      key: key,
      tooltip: tooltip,
      iconSize: 16,
      color: AppColors.textNav,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      onPressed: onPressed,
      icon: Icon(icon),
    );

/// The folder's name within its project.
String _folderName(ProjectGroup g, Project p, ComposeStack s) {
  final label = s.label.isEmpty ? p.name : s.label;
  if (!g.isCombined) return label;
  return p.stacks.length == 1 ? p.name : '${p.name} · $label';
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.group, required this.pills, required this.actions});

  final ProjectGroup group;
  final List<Widget> pills;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final folders = group.members.fold(0, (n, p) => n + p.stacks.length);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 8,
        spacing: 12,
        children: [
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ProjectSwatch(group.members.first.id, size: 12),
              Text(group.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              if (folders > 0)
                Text(
                  '$folders folder${folders == 1 ? '' : 's'}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ...pills,
            ],
          ),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
        ],
      ),
    );
  }
}

enum _MenuAction { addFolder, rename, remove }

class _ProjectMenu extends ConsumerWidget {
  const _ProjectMenu({required this.group, required this.running});

  final ProjectGroup group;
  final bool running;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final linked = !group.primary.isLocalOnly;
    PopupMenuItem<_MenuAction> item(_MenuAction value, String label, [Color? color]) => PopupMenuItem(
      key: Key('local.menu.${value.name}'),
      value: value,
      height: 36,
      child: Text(label, style: TextStyle(fontSize: 13, color: color)),
    );
    return PopupMenuButton<_MenuAction>(
      key: Key('local.menu.${group.id}'),
      tooltip: 'More actions for ${group.name}',
      color: AppColors.surface,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        minimumSize: const Size(32, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: const Icon(Icons.more_horiz, size: 18, color: AppColors.textNav),
      onSelected: (action) => switch (action) {
        _MenuAction.addFolder => _add(context, projectId: group.primary.id),
        _MenuAction.rename => showDialog<bool>(
          context: context,
          builder: (_) => RenameProjectDialog(group: group),
        ),
        _MenuAction.remove => _remove(context, ref),
      },
      itemBuilder: (_) => [
        if (linked) item(_MenuAction.addFolder, 'Add folder…'),
        if (linked) item(_MenuAction.rename, 'Rename…'),
        if (!running) item(_MenuAction.remove, 'Remove from Local', AppColors.dangerText),
      ],
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final service = ref.read(localProjectsServiceProvider);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        title: 'Remove ${group.name} from Local?',
        width: 480,
        body: const Text(
          'It leaves the Local page only. Board, pull requests and vault stay, and no files, containers '
          'or volumes are deleted. You can restore it under Hidden.',
          style: TextStyle(fontSize: 13, height: 1.5),
        ),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(onPressed: () => Navigator.of(dialog).pop(false), child: const Text('Cancel')),
            const SizedBox(width: 10),
            OutlinedButton(
              key: const Key('local.remove.confirm'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.dangerText,
                side: const BorderSide(color: AppColors.dangerBorder),
              ),
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('Remove from Local'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await service.hideProjects([for (final p in group.members) p.id]);
    messenger.showSnackBar(SnackBar(content: Text('Removed ${group.name} from Local')));
  }
}

/// A project that is not running: one row per folder.
class _ProjectCard extends ConsumerWidget {
  const _ProjectCard({required this.group, required this.disabled});

  final ProjectGroup group;
  final bool disabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final startable = group.members.where((p) => p.hasLocalStack).firstOrNull;
    final folders = group.members.fold(0, (n, p) => n + p.enabledStacks.length);
    return Container(
      key: Key('local.card.${group.id}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            group: group,
            pills: [
              if (startable == null)
                const StatusPill(label: 'needs setup', fg: AppColors.warning, bg: Color(0xFF2A2212)),
            ],
            actions: [
              if (startable != null)
                FilledButton.icon(
                  key: Key('local.start.${startable.id}'),
                  style: _tonal,
                  onPressed: disabled
                      ? null
                      : () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final f = await startProject(context, ref, startable);
                          if (f != null) messenger.showSnackBar(SnackBar(content: Text(f.message)));
                        },
                  icon: const Icon(Icons.play_arrow, size: 15),
                  label: Text(folders > 1 ? 'Start all' : 'Start'),
                ),
              _ProjectMenu(group: group, running: false),
            ],
          ),
          for (final p in group.members)
            if (p.stacks.isEmpty)
              _EmptyRow(project: p)
            else
              for (final s in p.stacks) _FolderRow(group: group, project: p, stack: s, disabled: disabled),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 44),
    padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
    child: Row(children: children),
  );
}

class _FolderRow extends ConsumerWidget {
  const _FolderRow({required this.group, required this.project, required this.stack, required this.disabled});

  final ProjectGroup group;
  final Project project;
  final ComposeStack stack;
  final bool disabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(containersProvider(stack.name)).value?.length ?? 0;
    final name = _folderName(group, project, stack);
    final service = ref.read(localProjectsServiceProvider);
    return _Row(
      key: Key('local.folder.${stack.dir}'),
      children: [
        Checkbox(
          key: Key('local.tick.${stack.dir}'),
          value: stack.enabled,
          semanticLabel: 'Start $name with its project',
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onChanged: disabled ? null : (v) => service.setTicked(stack.dir, v ?? true),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 150,
          child: Text(
            name,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                // Only a stack that ran before has containers to count.
                '${tildePath(stack.dir)}${services > 0 ? ' · $services container${services == 1 ? '' : 's'}' : ''}',
                style: AppText.mono.copyWith(color: AppColors.textMuted),
              ),
              if (stack.name != project.composeProject)
                Tooltip(
                  message: 'Keeps the containers and volumes this folder already uses',
                  child: StatusPill(
                    label: 'compose: ${stack.name}',
                    fg: AppColors.textSecondary,
                    bg: AppColors.navActive,
                  ),
                ),
            ],
          ),
        ),
        const StatusDot(AppColors.idle),
        const SizedBox(width: 8),
        const SizedBox(
          width: 64,
          child: Text('Stopped', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ),
        _iconButton(
          key: Key('local.shell.${stack.dir}'),
          icon: Icons.terminal,
          tooltip: 'Open terminal in $name',
          onPressed: () => _openTerminal(context, ref, project, stack.dir),
        ),
        _iconButton(
          key: Key('local.hide.${stack.dir}'),
          icon: Icons.visibility_off_outlined,
          tooltip: 'Hide the folder $name',
          onPressed: disabled ? null : () => service.hideFolder(stack.dir),
        ),
      ],
    );
  }
}

/// A repo with nothing to start: no folder, or no compose file in it.
class _EmptyRow extends ConsumerWidget {
  const _EmptyRow({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = project.localPath;
    return _Row(
      children: [
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            path == null ? '${project.name}: no local folder' : 'No compose file found in ${tildePath(path)}',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ),
        if (path == null)
          OutlinedButton(
            key: Key('local.setFolder.${project.id}'),
            onPressed: () => _add(context, projectId: project.id),
            child: const Text('Set folder…'),
          )
        else ...[
          OutlinedButton(
            key: Key('local.rescan.${project.id}'),
            onPressed: () => ref.read(localProjectsServiceProvider).rescan(),
            child: const Text('Rescan'),
          ),
          const SizedBox(width: 8),
          _iconButton(
            key: Key('local.shell.${project.id}'),
            icon: Icons.terminal,
            tooltip: 'Open terminal in ${project.name}',
            onPressed: () => _openTerminal(context, ref, project, null),
          ),
        ],
      ],
    );
  }
}

/// A compose folder no project claims.
class _OtherFolder extends ConsumerWidget {
  const _OtherFolder({required this.folder, required this.groups});

  final LocalFolder folder;
  final List<ProjectGroup> groups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // `…/shop/shop-qa` probably belongs to the project called `shop`.
    final parts = folder.path.split('/');
    final parent = parts.length > 2 ? parts[parts.length - 2].toLowerCase() : '';
    final suggested = groups
        .where((g) => g.name.toLowerCase() == parent && !g.primary.isLocalOnly)
        .firstOrNull;
    final service = ref.read(localProjectsServiceProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      child: Container(
        key: Key('local.other.${folder.path}'),
        padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
        decoration: BoxDecoration(
          color: AppColors.column,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        child: Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(folder.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  Text(tildePath(folder.path), style: AppText.mono.copyWith(color: AppColors.textMuted)),
                ],
              ),
            ),
            if (suggested != null) ...[
              FilledButton(
                key: Key('local.suggest.${folder.path}'),
                style: _tonal,
                onPressed: () => service.add(folder.path, projectId: suggested.primary.id),
                child: Text('Add to ${suggested.name}'),
              ),
              const SizedBox(width: 8),
            ],
            OutlinedButton(
              key: Key('local.addOther.${folder.path}'),
              onPressed: () => _add(context, path: folder.path),
              child: Text(folder.repo == null ? 'Add…' : 'Link…'),
            ),
            const SizedBox(width: 8),
            _iconButton(
              icon: Icons.visibility_off_outlined,
              tooltip: 'Hide ${folder.name}',
              onPressed: () => service.hideFolder(folder.path),
            ),
          ],
        ),
      ),
    );
  }
}

class _HiddenList extends ConsumerWidget {
  const _HiddenList({required this.entries});

  final List<HiddenEntry> entries;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
    child: Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: const Key('local.hidden'),
        tilePadding: EdgeInsets.zero,
        title: Text('HIDDEN · ${entries.length}', style: AppText.overline),
        children: [
          for (final h in entries)
            Row(
              children: [
                Expanded(
                  child: Text(
                    tildePath(h.label),
                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ),
                TextButton(
                  key: Key('local.restore.${h.key}'),
                  onPressed: () => ref.read(localProjectsServiceProvider).restore(h.key),
                  child: const Text('Restore'),
                ),
              ],
            ),
        ],
      ),
    ),
  );
}

/// Explains why nothing works when the Docker socket is not usable.
class _DockerAccessBanner extends ConsumerWidget {
  const _DockerAccessBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = switch (ref.watch(dockerAccessProvider).value) {
      DockerAccess.noPermission =>
        'You are not in the docker group. Run: sudo usermod -aG docker \$USER, then log out and back in.',
      DockerAccess.notRunning => 'Docker is not running (no answer on /var/run/docker.sock).',
      _ => null,
    };
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: _Notice(
        icon: Icons.error_outline,
        text: text,
        action: OutlinedButton(
          onPressed: () => ref.invalidate(dockerAccessProvider),
          child: const Text('Check again'),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(AppRadii.lg),
    ),
    child: Row(
      children: [
        Icon(icon, size: 16, color: AppColors.warning),
        const SizedBox(width: 10),
        Expanded(
          child: SelectableText(text, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        ),
        if (action != null) ...[const SizedBox(width: 12), action!],
      ],
    ),
  );
}

/// What `docker compose up` / `down` printed, newest last.
class _ComposeLogPanel extends ConsumerWidget {
  const _ComposeLogPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ref.watch(composeLogProvider);
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('COMPOSE OUTPUT', style: AppText.overline),
          trailing: TextButton(
            onPressed: () => ref.read(composeLogProvider.notifier).clear(),
            child: const Text('Clear'),
          ),
          children: [
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.background,
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              child: SingleChildScrollView(
                reverse: true,
                child: SelectableText(
                  lines.join('\n'),
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The running (starting, failed…) project: its containers, folder by folder.
class _RunningCard extends ConsumerStatefulWidget {
  const _RunningCard({super.key, required this.group, required this.running, required this.state});

  final ProjectGroup group;

  /// The members whose folders are up.
  final List<Project> running;
  final SwitchState state;

  @override
  ConsumerState<_RunningCard> createState() => _RunningCardState();
}

enum _Action { restart, stop, down }

class _RunningCardState extends ConsumerState<_RunningCard> {
  /// The action still running; its button shows a spinner and the others wait.
  _Action? _pending;

  /// Runs [action], then says how it went: [done] on success, else the failure.
  Future<void> _run(_Action which, Future<AppFailure?> Function() action, String done) async {
    // Captured first: after Down this card is gone, but the message must still show.
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _pending = which);
    final AppFailure? f;
    try {
      f = await action();
    } finally {
      if (mounted) setState(() => _pending = null);
    }
    messenger.showSnackBar(SnackBar(content: Text(f == null ? done : f.message)));
  }

  Widget _button(_Action which, String label, String busyLabel, VoidCallback? onPressed, {Key? key}) =>
      _pending == which
      ? OutlinedButton.icon(key: key, onPressed: null, icon: const _Spinner(), label: Text(busyLabel))
      : OutlinedButton(key: key, onPressed: _pending == null ? onPressed : null, child: Text(label));

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final state = widget.state;
    final sections = [
      for (final p in widget.running)
        for (final s in p.enabledStacks)
          (
            project: p,
            stack: s,
            containers: ref.watch(containersProvider(s.name)).value ?? const <ContainerInfo>[],
          ),
    ];
    final containers = [for (final s in sections) ...s.containers];
    final running = containers.where((c) => c.isRunning).length;
    final appUrl = widget.running.map((p) => p.appUrl).nonNulls.firstOrNull ?? _appUrl(containers);
    final active = state is SwitchActive;
    final name = group.name;
    // A repo combined into the project while it was running is not up yet.
    final waiting = group.members.where((p) => p.hasLocalStack && !widget.running.contains(p)).firstOrNull;

    final (badge, badgeFg, badgeBg) = switch (state) {
      SwitchActive() => ('ACTIVE', AppColors.successText, AppColors.successBg),
      SwitchStarting(:final running, :final total) => (
        'STARTING $running/$total',
        AppColors.warning,
        const Color(0xFF2A2212),
      ),
      SwitchStopping(:final from, :final to, :final done, :final total) => (
        to != null
            ? 'STOPPING ${from.name.toUpperCase()}'
            : total > 0
            ? 'STOPPING $done/$total'
            : 'STOPPING',
        AppColors.warning,
        const Color(0xFF2A2212),
      ),
      SwitchFailed() => ('FAILED', AppColors.dangerText, const Color(0xFF2A1619)),
      SwitchIdle() => ('', AppColors.textMuted, Colors.transparent),
    };

    return Container(
      key: const Key('local.active'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: state is SwitchFailed ? AppColors.dangerBorder : AppColors.successBorder),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            group: group,
            pills: [
              StatusPill(label: badge, fg: badgeFg, bg: badgeBg),
              const StatusPill(
                label: 'Starts on login',
                fg: AppColors.textSecondary,
                bg: AppColors.navActive,
              ),
            ],
            actions: [
              if (active && waiting != null)
                FilledButton.icon(
                  key: Key('local.start.${waiting.id}'),
                  style: _tonal,
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final f = await startProject(context, ref, waiting);
                    if (f != null) messenger.showSnackBar(SnackBar(content: Text(f.message)));
                  },
                  icon: const Icon(Icons.play_arrow, size: 15),
                  label: Text('Start ${waiting.name}'),
                ),
              if (appUrl != null)
                FilledButton(
                  onPressed: active ? () => ref.read(linkOpenerProvider).open(appUrl) : null,
                  child: Text('Open app · :${appUrl.port} ↗'),
                ),
              _button(
                _Action.restart,
                'Restart all',
                'Restarting…',
                key: const Key('local.restartAll'),
                active
                    ? () => _run(
                        _Action.restart,
                        () => restartAll(ref, containers),
                        'Restarted ${_count(containers.length)} of $name',
                      )
                    : null,
              ),
              Tooltip(
                message: 'Stops the containers and keeps them. Down also removes them.',
                child: _button(
                  _Action.stop,
                  'Stop',
                  'Stopping…',
                  key: const Key('local.stop'),
                  active
                      ? () {
                          final n = containers.where((c) => c.isRunning).length;
                          _run(
                            _Action.stop,
                            () => stopAll(ref, containers),
                            'Stopped ${_count(n)} of $name; they are kept',
                          );
                        }
                      : null,
                ),
              ),
              _button(
                _Action.down,
                'Down',
                'Taking down…',
                key: const Key('local.down'),
                active || state is SwitchFailed
                    ? () {
                        final n = containers.length;
                        _run(
                          _Action.down,
                          () async => (await ref.read(projectSwitcherProvider).stopActive()).errorOrNull,
                          '$name is down · ${_count(n)} removed',
                        );
                      }
                    : null,
              ),
              _ProjectMenu(group: group, running: true),
            ],
          ),
          if (state case SwitchFailed(:final failure))
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              color: const Color(0xFF2A1619),
              child: Text(
                '$name did not start: ${failure.message}',
                style: const TextStyle(fontSize: 13, color: AppColors.dangerText),
              ),
            ),
          if (state is SwitchStarting || state is SwitchStopping)
            const LinearProgressIndicator(minHeight: 2, backgroundColor: AppColors.border),
          const Divider(height: 1),
          const Padding(padding: EdgeInsets.fromLTRB(18, 8, 18, 0), child: _ContainerHead()),
          for (final s in sections) ...[
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.fromLTRB(18, 2, 12, 2),
              color: AppColors.lane,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_folderName(group, s.project, s.stack)} · ${tildePath(s.stack.dir)}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                  _iconButton(
                    key: Key('local.shell.${s.stack.dir}'),
                    icon: Icons.terminal,
                    tooltip: 'Host shell in ${_folderName(group, s.project, s.stack)}',
                    onPressed: () => _openTerminal(context, ref, s.project, s.stack.dir),
                  ),
                ],
              ),
            ),
            _ContainerTable(containers: s.containers),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
            child: Text(
              '$running/${containers.length} containers running',
              style: const TextStyle(fontSize: 12, color: AppColors.textFaint),
            ),
          ),
        ],
      ),
    );
  }

  static String _count(int n) => n == 1 ? '1 container' : '$n containers';

  static Uri? _appUrl(List<ContainerInfo> containers) {
    for (final c in containers) {
      if (ContainerRole.of(c) == ContainerRole.web || ContainerRole.of(c) == ContainerRole.app) {
        for (final p in c.ports) {
          return Uri.parse('http://localhost:${p.split('→').first}');
        }
      }
    }
    return null;
  }
}

const _flex = [4, 3, 1, 1, 3];

class _ContainerHead extends StatelessWidget {
  const _ContainerHead();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final (i, title) in const ['CONTAINER', 'STATUS', 'CPU', 'MEMORY', 'ACTIONS'].indexed)
        Expanded(
          flex: _flex[i],
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: .6,
              color: AppColors.textFaint,
            ),
          ),
        ),
    ],
  );
}

class _ContainerTable extends ConsumerWidget {
  const _ContainerTable({required this.containers});

  final List<ContainerInfo> containers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Column(
        children: [
          for (final c in containers)
            Padding(
              key: Key('container.${c.id}'),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: _flex[0],
                    child: Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: AppColors.navActive,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            containerRoleIcon(ContainerRole.of(c)),
                            size: 16,
                            color: AppColors.accentSoft,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.name,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
                              ),
                              Text(
                                '${c.image.split(':').first.split('/').last} · ${ContainerRole.of(c).label}',
                                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: _flex[1],
                    child: Row(
                      children: [
                        StatusDot(_stateColor(c)),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _statusText(c, now),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: _flex[2],
                    child: Text(
                      c.isRunning ? '${c.cpuPercent.toStringAsFixed(1)}%' : '–',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Expanded(
                    flex: _flex[3],
                    child: Text(
                      c.isRunning ? formatBytes(c.memoryBytes, decimals: 0) : '–',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Expanded(
                    flex: _flex[4],
                    child: Wrap(
                      spacing: 6,
                      children: [
                        _SmallButton(
                          icon: Icons.terminal,
                          label: 'Shell',
                          onPressed: c.isRunning
                              ? () {
                                  ref.read(terminalTabsProvider.notifier).openContainer(c);
                                  context.go(AppRoute.terminal.path);
                                }
                              : null,
                        ),
                        _SmallButton(
                          icon: Icons.restart_alt,
                          label: 'Restart',
                          onPressed: () => ref.read(dockerEngineProvider).restart(c.id),
                        ),
                        _SmallButton(
                          icon: Icons.notes,
                          label: 'Logs',
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => LogsDialog(container: c),
                          ),
                        ),
                        if (c.isStopped)
                          _SmallButton(
                            key: Key('container.${c.id}.remove'),
                            icon: Icons.delete_outline,
                            label: 'Remove',
                            onPressed: () => _confirmAndRemove(context, ref, [c], activeProject: c.project),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static Color _stateColor(ContainerInfo c) => switch (c.state) {
    ContainerState.running => c.health == ContainerHealth.unhealthy ? AppColors.danger : AppColors.success,
    ContainerState.restarting || ContainerState.created || ContainerState.paused => AppColors.warning,
    ContainerState.exited || ContainerState.dead => AppColors.idle,
  };

  static String _statusText(ContainerInfo c, DateTime now) {
    if (!c.isRunning) return c.state.name;
    if (c.health == ContainerHealth.healthy) return 'running · healthy';
    if (c.health == ContainerHealth.unhealthy) return 'running · unhealthy';
    if (c.health == ContainerHealth.starting) return 'running · starting';
    return c.startedAt == null ? 'running' : 'running · ${formatUptime(now.difference(c.startedAt!))}';
  }
}

/// A button that shows a spinner while [run] works, then a snackbar with
/// the message [run] returns.
class _ProgressButton extends StatefulWidget {
  const _ProgressButton({
    super.key,
    required this.label,
    required this.busyLabel,
    required this.enabled,
    required this.run,
  });

  final String label;
  final String busyLabel;
  final bool enabled;
  final Future<String> Function() run;

  @override
  State<_ProgressButton> createState() => _ProgressButtonState();
}

class _ProgressButtonState extends State<_ProgressButton> {
  bool _busy = false;

  Future<void> _press() async {
    final messenger = ScaffoldMessenger.of(context); // this notice goes away once nothing strays
    setState(() => _busy = true);
    final String message;
    try {
      message = await widget.run();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => _busy
      ? OutlinedButton.icon(onPressed: null, icon: const _Spinner(), label: Text(widget.busyLabel))
      : OutlinedButton(onPressed: widget.enabled ? _press : null, child: Text(widget.label));
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2));
}

/// Confirms, then `docker rm`s [containers] and reports how it went.
Future<void> _confirmAndRemove(
  BuildContext context,
  WidgetRef ref,
  List<ContainerInfo> containers, {
  required String? activeProject,
  VoidCallback? onConfirmed,
}) async {
  final messenger = ScaffoldMessenger.of(context); // the row is gone once removed
  if (!await confirmRemoveContainers(context, containers: containers, activeProject: activeProject)) return;
  onConfirmed?.call();
  final r = await removeContainers(ref, containers);
  final n = containers.length;
  final what = n == 1 ? containers.single.name : '$n containers';
  messenger.showSnackBar(
    SnackBar(
      content: Text(switch (r.failure) {
        null => 'Removed $what',
        final f when r.removed == 0 => 'Could not remove $what: ${f.message}',
        final f => 'Removed ${r.removed} of $n. ${f.message}',
      }),
    ),
  );
}

/// Exited, dead and never-started containers of every compose project, with
/// per-row Logs / Remove and a Remove all.
class _StoppedContainers extends ConsumerStatefulWidget {
  const _StoppedContainers({required this.active});

  /// Compose project names of the running project, to warn before removing its containers.
  final List<String> active;

  @override
  ConsumerState<_StoppedContainers> createState() => _StoppedContainersState();
}

class _StoppedContainersState extends ConsumerState<_StoppedContainers> {
  bool _removingAll = false;

  Future<void> _removeAll(List<ContainerInfo> all) async {
    try {
      await _confirmAndRemove(
        context,
        ref,
        all,
        activeProject: widget.active.where((n) => all.any((c) => c.project == n)).firstOrNull,
        onConfirmed: () => setState(() => _removingAll = true),
      );
    } finally {
      if (mounted) setState(() => _removingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stopped = ref.watch(stoppedContainersProvider).value ?? const <ContainerInfo>[];
    if (stopped.isEmpty) return const SizedBox.shrink();
    final byProject = <String, List<ContainerInfo>>{};
    for (final c in stopped) {
      (byProject[c.project] ??= []).add(c);
    }

    return Padding(
      key: const Key('local.stopped'),
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('STOPPED CONTAINERS · ${stopped.length}', style: AppText.overline)),
              OutlinedButton.icon(
                key: const Key('stopped.removeAll'),
                onPressed: _removingAll ? null : () => _removeAll(stopped),
                icon: _removingAll ? const _Spinner() : const Icon(Icons.delete_sweep_outlined, size: 16),
                label: Text(_removingAll ? 'Removing…' : 'Remove all'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Left behind by Stop, a failed start, or a one-off command. Removing them keeps their volumes.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: AppColors.column,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, MapEntry(key: project, value: list)) in byProject.entries.indexed) ...[
                  if (i > 0) const Divider(),
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          project.isEmpty ? 'No project' : project,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        if (widget.active.contains(project))
                          const StatusPill(
                            label: 'RUNNING PROJECT',
                            fg: AppColors.successText,
                            bg: AppColors.successBg,
                          ),
                      ],
                    ),
                  ),
                  for (final c in list)
                    _StoppedRow(
                      container: c,
                      activeProject: widget.active.contains(c.project) ? c.project : null,
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StoppedRow extends ConsumerWidget {
  const _StoppedRow({required this.container, required this.activeProject});

  final ContainerInfo container;
  final String? activeProject;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = container;
    return Padding(
      key: Key('stopped.${c.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(containerRoleIcon(ContainerRole.of(c)), size: 16, color: AppColors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: Text(
              c.name,
              overflow: TextOverflow.ellipsis,
              style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: Text(
              '${c.image} · ${c.state.name}',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<VoidCallback>(
            key: Key('stopped.${c.id}.menu'),
            tooltip: 'Actions for ${c.name}',
            color: AppColors.surface,
            icon: const Icon(Icons.more_vert, size: 18, color: AppColors.textSecondary),
            onSelected: (run) => run(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () => showDialog<void>(
                  context: context,
                  builder: (_) => LogsDialog(container: c),
                ),
                child: const Text('Logs', style: TextStyle(fontSize: 13)),
              ),
              PopupMenuItem(
                key: Key('stopped.${c.id}.remove'),
                value: () => _confirmAndRemove(context, ref, [c], activeProject: activeProject),
                child: const Text('Remove', style: TextStyle(fontSize: 13, color: AppColors.dangerText)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({super.key, required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: TextButton.styleFrom(
      foregroundColor: AppColors.textSecondary,
      minimumSize: const Size(0, 30),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      textStyle: const TextStyle(fontFamily: AppFonts.sans, fontSize: 12, fontWeight: FontWeight.w500),
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 14),
    label: Text(label),
  );
}
