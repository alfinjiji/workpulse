import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/link_opener.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/shell/title_bar.dart' show formatUptime;
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/status_dot.dart';
import '../../projects/presentation/link_repo_dialog.dart';
import '../../terminal/presentation/terminal_controller.dart';
import 'container_role_icon.dart';
import 'local_projects_controller.dart';
import 'logs_dialog.dart';
import 'remove_containers_dialog.dart';
import 'workspace_roots_dialog.dart';

/// Local Docker Compose projects. One runs at a time.
class LocalProjectsPage extends ConsumerWidget {
  const LocalProjectsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = (ref.watch(projectsProvider).value ?? const <Project>[])
        .where((p) => p.localPath != null)
        .toList();
    final state = ref.watch(switchStateProvider).value ?? const SwitchIdle();
    final focus = switch (state) {
      SwitchActive(:final project) ||
      SwitchStarting(:final project) ||
      SwitchFailed(:final project) => project,
      SwitchStopping(:final from, :final to) => to ?? from,
      SwitchIdle() => null,
    };
    final busy = state is SwitchStopping || state is SwitchStarting;
    // A combined project's repos run together: each gets an active card.
    final stack = [?focus, ...state.stack.where((p) => p != focus)];
    final others = projects.where((p) => !stack.contains(p)).toList();
    final composeCount = projects.where((p) => p.hasLocalStack).length;
    final roots = ref.watch(appSettingsProvider.select((s) => s.workspaceRoots));
    final scanner = ref.watch(localRegistryProvider);
    final strays = (ref.watch(runningStacksProvider).value ?? const <String>{})
        .where((s) => !stack.any((p) => p.composeProject == s))
        .toList();
    final unlinked = ref.watch(unlinkedWorkspacesProvider);

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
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
                    'Workspace roots: ${roots.join(', ')} · $composeCount compose projects found',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                children: [
                  // Demo data has nothing to rescan: hide rather than show a dead button.
                  if (scanner != null) OutlinedButton(onPressed: scanner.rescan, child: const Text('Rescan')),
                  OutlinedButton(
                    onPressed: () =>
                        showDialog<void>(context: context, builder: (_) => const WorkspaceRootsDialog()),
                    child: const Text('Add workspace root'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF121A2B),
              border: Border.all(color: const Color(0xFF2B3D66)),
              borderRadius: BorderRadius.circular(AppRadii.lg),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, size: 16, color: AppColors.accentSoft),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Only one project runs at a time; a combined project runs all its repos together. Starting another one stops and downs the current stacks first. Named volumes are kept.',
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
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
        if (focus != null)
          for (final p in stack)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: _ActiveProject(key: Key('local.active.${p.id}'), project: p, state: state),
            )
        else
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 16, 24, 0),
            child: Text(
              'No project is running. Start one below.',
              style: TextStyle(fontSize: 14, color: AppColors.textMuted),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 10),
          child: Text(focus == null ? 'PROJECTS' : 'OTHER PROJECTS', style: AppText.overline),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [for (final p in others) _ProjectCard(project: p, disabled: busy)],
          ),
        ),
        _StoppedContainers(activeProject: focus?.composeProject),
        const _ComposeLogPanel(),
        if (unlinked.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 24, 24, 10),
            child: Text('UNLINKED COMPOSE FOLDERS', style: AppText.overline),
          ),
          for (final w in unlinked)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: _Notice(
                icon: Icons.folder_outlined,
                text:
                    '${w.name}  ·  ${w.path}${w.repo == null ? '  ·  no GitHub remote' : '  ·  ${w.repo!.fullName}'}',
                action: OutlinedButton(
                  onPressed: () => showDialog<bool>(context: context, builder: (_) => const LinkRepoDialog()),
                  child: const Text('Link repo'),
                ),
              ),
            ),
        ],
      ],
    );
  }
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

class _ActiveProject extends ConsumerStatefulWidget {
  const _ActiveProject({super.key, required this.project, required this.state});

  final Project project;
  final SwitchState state;

  @override
  ConsumerState<_ActiveProject> createState() => _ActiveProjectState();
}

enum _Action { restart, stop, down }

class _ActiveProjectState extends ConsumerState<_ActiveProject> {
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
    final project = widget.project;
    final state = widget.state;
    final containers = ref.watch(containersProvider(project.composeProject)).value ?? const <ContainerInfo>[];
    final running = containers.where((c) => c.isRunning).length;
    final appUrl = project.appUrl ?? _appUrl(containers);
    final active = state is SwitchActive;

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
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: state is SwitchFailed ? AppColors.dangerBorder : AppColors.successBorder),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 12,
              spacing: 16,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ProjectSwatch(project.id, size: 12),
                        Text(
                          project.label,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                        ),
                        StatusPill(label: badge, fg: badgeFg, bg: badgeBg),
                        const StatusPill(
                          label: 'Starts on login',
                          fg: AppColors.textSecondary,
                          bg: AppColors.navActive,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        project.localPath,
                        project.composeFile,
                        project.repo?.fullName,
                      ].whereType<String>().join(' · '),
                      style: AppText.mono.copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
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
                              'Restarted ${_count(containers.length)} of ${project.name}',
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
                                  'Stopped ${_count(n)} of ${project.name}; they are kept',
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
                                () async =>
                                    (await ref.read(projectSwitcherProvider).stopActive()).errorOrNull,
                                '${project.name} is down · ${_count(n)} removed',
                              );
                            }
                          : null,
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        ref.read(terminalTabsProvider.notifier).openHost(project);
                        context.go(AppRoute.terminal.path);
                      },
                      icon: const Icon(Icons.terminal, size: 15),
                      label: const Text('Host shell'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (state case SwitchFailed(:final failure))
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              color: const Color(0xFF2A1619),
              child: Text(
                '${project.name} did not start: ${failure.message}',
                style: const TextStyle(fontSize: 13, color: AppColors.dangerText),
              ),
            ),
          if (state is SwitchStarting || state is SwitchStopping)
            const LinearProgressIndicator(minHeight: 2, backgroundColor: AppColors.border),
          const Divider(),
          _ContainerTable(containers: containers),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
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

class _ContainerTable extends ConsumerWidget {
  const _ContainerTable({required this.containers});

  final List<ContainerInfo> containers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const flex = [4, 3, 1, 1, 3];
    Widget head(String t, int f) => Expanded(
      flex: f,
      child: Text(
        t.toUpperCase(),
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: .6,
          color: AppColors.textFaint,
        ),
      ),
    );
    final now = DateTime.now();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                head('Container', flex[0]),
                head('Status', flex[1]),
                head('CPU', flex[2]),
                head('Memory', flex[3]),
                head('Actions', flex[4]),
              ],
            ),
          ),
          for (final c in containers)
            Padding(
              key: Key('container.${c.id}'),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: flex[0],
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
                    flex: flex[1],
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
                    flex: flex[2],
                    child: Text(
                      c.isRunning ? '${c.cpuPercent.toStringAsFixed(1)}%' : '–',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Expanded(
                    flex: flex[3],
                    child: Text(
                      c.isRunning ? formatBytes(c.memoryBytes, decimals: 0) : '–',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Expanded(
                    flex: flex[4],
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

class _ProjectCard extends ConsumerWidget {
  const _ProjectCard({required this.project, required this.disabled});

  final Project project;
  final bool disabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(containersProvider(project.composeProject)).value?.length ?? 0;
    final ready = project.hasLocalStack;
    return Container(
      key: Key('local.card.${project.id}'),
      width: 300,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ProjectSwatch(project.id),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  project.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              StatusPill(
                label: ready ? 'stopped' : 'needs setup',
                fg: ready ? AppColors.textMuted : AppColors.warning,
                bg: ready ? AppColors.navActive : const Color(0xFF2A2212),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Tooltip(
            message: '${project.localPath}',
            waitDuration: const Duration(milliseconds: 600),
            child: Text(
              ready
                  // Only a stack that ran before has containers to count.
                  ? '${project.localPath}${services > 0 ? ' · $services container${services == 1 ? '' : 's'}' : ''}'
                  : 'No compose file found in ${project.localPath}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(height: 14),
          if (ready)
            FilledButton(
              key: Key('local.start.${project.id}'),
              onPressed: disabled
                  ? null
                  : () async {
                      final f = await startProject(context, ref, project);
                      if (f != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(f.message)));
                      }
                    },
              child: const Text('Start'),
            )
          else
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Add a compose.yaml to the folder, then rescan.',
                    style: TextStyle(fontSize: 12, color: AppColors.textFaint),
                  ),
                ),
                if (ref.watch(localRegistryProvider) case final registry?)
                  OutlinedButton(
                    key: Key('local.rescan.${project.id}'),
                    onPressed: registry.rescan,
                    child: const Text('Rescan'),
                  ),
              ],
            ),
        ],
      ),
    );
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
  const _StoppedContainers({required this.activeProject});

  /// Compose project name of the running project, to warn before removing its containers.
  final String? activeProject;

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
        activeProject: widget.activeProject,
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
                        if (project == widget.activeProject)
                          const StatusPill(
                            label: 'RUNNING PROJECT',
                            fg: AppColors.successText,
                            bg: AppColors.successBg,
                          ),
                      ],
                    ),
                  ),
                  for (final c in list) _StoppedRow(container: c, activeProject: widget.activeProject),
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
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 30),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 14),
    label: Text(label),
  );
}
