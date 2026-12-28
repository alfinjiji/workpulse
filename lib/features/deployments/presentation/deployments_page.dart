import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/layout/phone_scope.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/status_dot.dart';
import 'deploy_dialog.dart';
import 'deploy_widgets.dart';
import 'deployments_providers.dart';
import 'deployments_table.dart';
import 'hosts_tab.dart';
import 'phone_deployments.dart';
import 'release_board.dart';
import 'runs_table.dart';

/// CI runs and deployments of the projects with pipelines on, and the
/// runner hosts with their queue. A preview: shown only while
/// Settings → Updates → Pipelines preview is on.
class DeploymentsPage extends ConsumerWidget {
  const DeploymentsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isPhone(context)) return const PhoneDeployments();
    final tab = ref.watch(deploymentsTabProvider);
    final pipelines = ref.watch(enabledPipelinesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Header(),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
          child: Row(
            children: [
              Segmented<DeploymentsTab>(
                key: const Key('deploy.tabs'),
                semanticLabel: 'Deployments view',
                options: {for (final t in DeploymentsTab.values) t: t.label},
                value: tab,
                onChanged: ref.read(deploymentsTabProvider.notifier).select,
              ),
              const Spacer(),
              if (tab != DeploymentsTab.hosts && tab != DeploymentsTab.board)
                if (ref.watch(selectedPipelineProvider) case final p?)
                  Text(p.repo.fullName, style: AppText.mono.copyWith(color: AppColors.textMuted)),
            ],
          ),
        ),
        Expanded(
          child: switch (tab) {
            DeploymentsTab.hosts => const HostsTab(),
            // Every linked repo, pipelines on or not.
            DeploymentsTab.board => const ReleaseBoard(),
            _ => asyncBody(
              pipelines,
              what: 'pipeline projects',
              retry: () => ref.invalidate(pipelineProjectsProvider),
              data: (list, _) => list.isEmpty ? const _NoProjects() : _ProjectView(tab: tab, projects: list),
            ),
          },
        ),
      ],
    );
  }
}

class _Header extends ConsumerStatefulWidget {
  const _Header();

  @override
  ConsumerState<_Header> createState() => _HeaderState();
}

class _HeaderState extends ConsumerState<_Header> {
  var _refreshing = false;

  /// Reads the open tab's data again (board rows and minutes, the selected
  /// project's runs, the hosts), then says how it went.
  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final p = ref.read(selectedPipelineProvider);
    final failures = <String>[
      ...await Future.wait([
        if (ref.read(deploymentsTabProvider) == DeploymentsTab.board) refreshBoard(ref),
        if (p != null)
          ref
              .read(ciProviderProvider)
              .refresh(p.projectId)
              .then((r) => [if (r case Err(:final error)) 'Runs: ${error.message}']),
        ref
            .read(runnerHostRepoProvider)
            .refresh()
            .then((r) => [if (r case Err(:final error)) 'Hosts: ${error.message}']),
      ]).then((l) => l.expand((e) => e)),
    ];
    if (!mounted) return;
    setState(() => _refreshing = false);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('deploy.refreshed'),
          content: Text(
            failures.isEmpty
                ? 'Refreshed'
                : 'Refreshed, but ${failures.length} failed: ${failures.join(' · ')}',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(enabledPipelinesProvider).value ?? const <PipelineProject>[];
    final hosts = ref.watch(runnerHostsProvider).value;
    final now = DateTime.now();
    final summary = [
      '${projects.length} ${projects.length == 1 ? 'project' : 'projects'}',
      if (hosts != null) '${hosts.where((h) => h.isOnline(now)).length}/${hosts.length} hosts online',
      if (hosts != null) '${waitingJobs(hosts).length} jobs waiting',
    ].join(' · ');
    return Container(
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
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Deployments', style: AppText.pageTitle),
                  const SizedBox(width: 10),
                  TagChip(
                    'Preview',
                    fg: AppColors.accentSoft,
                    border: AppColors.accent.withValues(alpha: .5),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                summary,
                key: const Key('deploy.summary'),
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                key: const Key('deploy.refresh'),
                onPressed: _refreshing ? null : _refresh,
                icon: _refreshing
                    ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh, size: 16),
                label: Text(_refreshing ? 'Refreshing…' : 'Refresh'),
              ),
              const SizedBox(width: 10),
              FilledButton(
                key: const Key('deploy.deploy'),
                onPressed: switch (ref.watch(selectedPipelineProvider)) {
                  final p? => () => openDeploy(context, ref, p),
                  null => null,
                },
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.rocket_launch_outlined, size: 16),
                    SizedBox(width: 8),
                    Text('Deploy'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens the Deploy dialog for [project]; after a dispatch, shows its runs;
/// after a deploy from this machine, its terminal. The `initial*` values
/// prefill it ([showDeployDialog]).
Future<void> openDeploy(
  BuildContext context,
  WidgetRef ref,
  PipelineProject project, {
  String? initialRef,
  VaultEnv? initialEnv,
  DeployTarget? initialTarget,
  bool mustRunChecks = false,
}) async {
  final name = (ref.read(projectsProvider).value ?? const <Project>[])
      .where((p) => p.id == project.projectId)
      .firstOrNull
      ?.name;
  final tab = ref.read(deploymentsTabProvider.notifier);
  final router = GoRouter.maybeOf(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final label = name ?? project.repo.name;
  void tell(String text) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(key: const Key('deploy.started'), content: Text(text)));
  switch (await showDeployDialog(
    context,
    project,
    projectName: name,
    initialRef: initialRef,
    initialEnv: initialEnv,
    initialTarget: initialTarget,
    mustRunChecks: mustRunChecks,
  )) {
    case null:
      break;
    // Shown in a Terminal tab; recorded on the Deployments tab.
    case DeployTarget.laptop:
      tab.select(DeploymentsTab.deployments);
      router?.go(AppRoute.terminal.path);
      tell('Deploying $label from this machine: follow it in this Terminal tab');
    case DeployTarget.host:
      tab.select(DeploymentsTab.deployments);
      router?.go(AppRoute.terminal.path);
      tell('Deploying $label on the runner host: follow it in this Terminal tab');
    case DeployTarget.pool || DeployTarget.hosted:
      tab.select(DeploymentsTab.runs);
      tell('Deploy of $label sent to GitHub Actions: it shows in Runs');
  }
}

class _NoProjects extends StatelessWidget {
  const _NoProjects();

  @override
  Widget build(BuildContext context) => StateMessage(
    key: const Key('deploy.noProjects'),
    icon: Icons.rocket_launch_outlined,
    title: 'No projects use pipelines yet',
    text:
        'Turn pipelines on for a private repo in Settings → Pipelines to see its runs and deployments here.',
    actions: [
      FilledButton(
        key: const Key('deploy.openSettings'),
        onPressed: () => context.go(AppRoute.settings.path),
        child: const Text('Open Settings'),
      ),
    ],
  );
}

/// The project list on the left and the picked project's runs or deployments.
class _ProjectView extends ConsumerWidget {
  const _ProjectView({required this.tab, required this.projects});

  final DeploymentsTab tab;
  final List<PipelineProject> projects;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedPipelineProvider) ?? projects.first;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 260,
          child: ListView(
            key: const Key('deploy.projects'),
            padding: const EdgeInsets.fromLTRB(24, 0, 14, 20),
            children: [
              for (final p in projects)
                _ProjectTile(
                  project: p,
                  selected: p.projectId == selected.projectId,
                  onTap: () => ref.read(pickedPipelineProvider.notifier).select(p.projectId),
                ),
            ],
          ),
        ),
        Expanded(
          child: tab == DeploymentsTab.deployments
              ? DeploymentsTable(key: ValueKey('d.${selected.projectId}'), projectId: selected.projectId)
              : RunsTable(key: ValueKey('r.${selected.projectId}'), projectId: selected.projectId),
        ),
      ],
    );
  }
}

/// The latest deployment of each environment, newest first.
List<Deployment> latestPerEnvironment(List<Deployment> deployments) {
  final seen = <String>{};
  return [
    for (final d in deployments)
      if (seen.add(d.environment)) d,
  ];
}

/// A project in the list: name, repo, last run, and what each environment runs.
class _ProjectTile extends ConsumerWidget {
  const _ProjectTile({required this.project, required this.selected, required this.onTap});

  final PipelineProject project;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = project.projectId;
    final name =
        (ref.watch(projectsProvider).value ?? const <Project>[]).where((p) => p.id == id).firstOrNull?.name ??
        id;
    final runs = ref.watch(runsProvider(id));
    final lastRun = runs.value?.firstOrNull;
    final envs = latestPerEnvironment(ref.watch(deploymentsProvider(id)).value ?? const []);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? AppColors.navActive : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: selected ? AppColors.accent.withValues(alpha: .6) : AppColors.borderStrong),
        ),
        child: InkWell(
          key: Key('deploy.project.$id'),
          borderRadius: BorderRadius.circular(AppRadii.lg),
          onTap: onTap,
          child: Semantics(
            selected: selected,
            button: true,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ProjectSwatch(id, size: 8),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    project.repo.fullName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.mono.copyWith(fontSize: 11, color: AppColors.textFaint),
                  ),
                  const SizedBox(height: 8),
                  if (lastRun == null)
                    Text(
                      runs.hasValue
                          ? 'No runs yet'
                          : runs.hasError
                          ? "Couldn't load runs"
                          : 'Loading runs…',
                      style: const TextStyle(fontSize: 12, color: AppColors.textFaint),
                    )
                  else
                    Builder(
                      builder: (context) {
                        final (label, look) = runLook(lastRun);
                        return Row(
                          key: Key('deploy.project.$id.lastRun'),
                          children: [
                            StatusPill(label: label, fg: look.fg, bg: look.bg, dot: look.dot),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${lastRun.name} · ${formatRelative(lastRun.createdAt)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  for (final d in envs)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        key: Key('deploy.project.$id.env.${d.environment}'),
                        children: [
                          StatusDot(deploymentLook(d.state).$2.dot, size: 6),
                          const SizedBox(width: 6),
                          Text(
                            d.environment,
                            style: TextStyle(
                              fontSize: 12,
                              color: isProduction(d.environment)
                                  ? AppColors.prodText
                                  : AppColors.textSecondary,
                            ),
                          ),
                          const Text(' → ', style: TextStyle(fontSize: 12, color: AppColors.textFaint)),
                          Text(
                            d.shortSha,
                            style: AppText.mono.copyWith(fontSize: 11, color: AppColors.textBody),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
