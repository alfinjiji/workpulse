import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'deploy_widgets.dart';
import 'run_details.dart';
import 'deployments_page.dart';
import 'deployments_providers.dart';

/// A queued run this old counts as stuck: it may move to GitHub-hosted.
const kStuckAfter = Duration(minutes: 1);

/// A project's recent workflow runs.
class RunsTable extends ConsumerWidget {
  const RunsTable({super.key, required this.projectId});

  final String projectId;

  // Result · Workflow · Branch · Commit · Triggered by · Duration · Actions
  static const _flex = [3, 4, 3, 2, 3, 3, 3];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runs = ref.watch(runsProvider(projectId));
    final hosts = ref.watch(runnerHostsProvider).value ?? const <RunnerHost>[];
    final project = (ref.watch(enabledPipelinesProvider).value ?? const <PipelineProject>[])
        .where((p) => p.projectId == projectId)
        .firstOrNull;
    final hostedAllowed = project != null && project.overflow is! NeverOverflow;
    return asyncBody(
      runs,
      what: 'runs',
      retry: () => ref.invalidate(runsProvider(projectId)),
      data: (rows, banner) => TablePanel(
        key: const Key('deploy.runs'),
        banner: banner,
        header: [
          headerCell('Result', _flex[0]),
          headerCell('Workflow', _flex[1]),
          headerCell('Branch', _flex[2]),
          headerCell('Commit', _flex[3]),
          headerCell('Triggered by', _flex[4]),
          headerCell('Duration', _flex[5]),
          headerCell('Actions', _flex[6]),
        ],
        body: rows.isEmpty
            ? const StateMessage(
                key: Key('deploy.runs.empty'),
                icon: Icons.play_circle_outline,
                title: 'No runs yet',
                text: 'Workflow runs show here once GitHub Actions runs a workflow in this repo.',
              )
            : ListView.separated(
                itemCount: rows.length,
                separatorBuilder: (_, _) => const Divider(),
                itemBuilder: (context, i) => _RunRow(
                  key: ValueKey(rows[i].id),
                  projectId: projectId,
                  run: rows[i],
                  hosts: hosts,
                  hostedAllowed: hostedAllowed,
                  project: project,
                ),
              ),
      ),
    );
  }
}

/// The line under a run's duration: where it ran, or why it hasn't started.
String runNote(WorkflowRun run, List<RunnerHost> hosts) {
  final host = run.hostName;
  return switch (run.status) {
    RunStatus.queued => switch (hostQueueing(hosts, run.id)) {
      final h? => 'queued on ${h.id}',
      null => 'waiting for a runner',
    },
    RunStatus.waiting => 'waiting for approval',
    RunStatus.pending || RunStatus.requested => 'not started',
    _ when host != null => 'on $host',
    RunStatus.inProgress => 'running',
    _ => 'GitHub-hosted',
  };
}

/// Whether [run] may be moved to GitHub-hosted runners: queued for at least
/// [kStuckAfter] in a project whose overflow policy allows it.
bool canMoveToHosted(WorkflowRun run, {required bool hostedAllowed, required DateTime now}) =>
    hostedAllowed && run.status == RunStatus.queued && now.difference(run.createdAt) >= kStuckAfter;

class _RunRow extends ConsumerStatefulWidget {
  const _RunRow({
    super.key,
    required this.projectId,
    required this.run,
    required this.hosts,
    required this.hostedAllowed,
    this.project,
  });

  final String projectId;
  final WorkflowRun run;
  final List<RunnerHost> hosts;
  final bool hostedAllowed;

  /// The pipeline project, when it is enabled (needed to deploy).
  final PipelineProject? project;

  @override
  ConsumerState<_RunRow> createState() => _RunRowState();
}

class _RunRowState extends ConsumerState<_RunRow> {
  var _busy = false;
  String? _error;

  Future<void> _act(Future<AppResult<void>> Function(CiProvider ci) action) async {
    final ci = ref.read(ciProviderProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await action(ci);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = r.errorOrNull?.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final hosts = widget.hosts;
    final id = widget.projectId;
    final (label, look) = runLook(run);
    final flex = RunsTable._flex;
    final now = DateTime.now();
    final started = run.status == RunStatus.inProgress || run.status == RunStatus.completed;
    final elapsed = started ? run.duration(now) : null;
    final duration = elapsed == null ? '—' : formatRunDuration(elapsed);
    final finished = run.finishedAt;
    final durationTip = switch ((started, elapsed)) {
      (false, _) => 'Not started',
      (true, null) => 'Finish time not loaded yet',
      (true, final d?) => [
        '${formatElapsedLong(d)}${run.isActive ? ' so far' : ''}',
        'Started ${_stamp(run.startedAt ?? run.createdAt)}',
        if (finished != null && !run.isActive) 'Finished ${_stamp(finished)}',
      ].join('\n'),
    };
    // Deployed again through the Deploy dialog: it has the check gate and
    // the typed confirmation, a plain re-run has neither.
    final viaDialog = rerunMayDeployProd(run);
    const sub = TextStyle(fontSize: 12, color: AppColors.textMuted);
    return InkWell(
      key: Key('deploy.run.${run.id}'),
      // The whole row opens what is running: jobs, steps, why, logs.
      onTap: () => showRunDetails(context, id, run),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Expanded(
              flex: flex[0],
              child: Align(
                alignment: Alignment.centerLeft,
                child: StatusPill(label: label, fg: look.fg, bg: look.bg, dot: look.dot),
              ),
            ),
            Expanded(
              flex: flex[1],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${run.name} #${run.runNumber}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  if (run.displayTitle case final t? when t != run.name)
                    Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: sub),
                ],
              ),
            ),
            Expanded(
              flex: flex[2],
              child: Text(
                run.headBranch,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.mono.copyWith(color: AppColors.textSecondary),
              ),
            ),
            Expanded(
              flex: flex[3],
              child: Text(run.shortSha, style: AppText.mono.copyWith(color: AppColors.textSecondary)),
            ),
            Expanded(
              flex: flex[4],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    run.actor,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                  Text(
                    '${eventLabel(run.event)} · ${formatRelative(run.createdAt)}',
                    maxLines: 1,
                    style: sub,
                  ),
                ],
              ),
            ),
            Expanded(
              flex: flex[5],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    key: Key('deploy.run.${run.id}.duration'),
                    message: durationTip,
                    waitDuration: const Duration(milliseconds: 300),
                    child: Text(duration, style: const TextStyle(fontSize: 13)),
                  ),
                  if (_error case final e?)
                    Tooltip(
                      message: e,
                      child: Text(
                        e,
                        key: Key('deploy.run.${run.id}.error'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
                      ),
                    )
                  else
                    Text(
                      runNote(run, hosts),
                      key: Key('deploy.run.${run.id}.note'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sub,
                    ),
                ],
              ),
            ),
            Expanded(
              flex: flex[6],
              child: Row(
                children: [
                  _ActionIcon(
                    key: Key('deploy.run.${run.id}.details'),
                    tooltip: 'Details: jobs, steps and logs',
                    icon: Icons.list_alt,
                    onPressed: () => showRunDetails(context, id, run),
                  ),
                  if (_busy)
                    SizedBox.square(
                      key: Key('deploy.run.${run.id}.busy'),
                      dimension: 30,
                      child: const Center(
                        child: SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  else ...[
                    if (run.isActive)
                      _ActionIcon(
                        key: Key('deploy.run.${run.id}.cancel'),
                        tooltip: 'Cancel',
                        icon: Icons.stop_circle_outlined,
                        onPressed: () => _act((ci) => ci.cancel(id, run.id)),
                      ),
                    if (!viaDialog && canMoveToHosted(run, hostedAllowed: widget.hostedAllowed, now: now))
                      _ActionIcon(
                        key: Key('deploy.run.${run.id}.hosted'),
                        tooltip: 'Re-run on GitHub-hosted (cancels it, then runs it on ubuntu-24.04)',
                        icon: Icons.cloud_upload_outlined,
                        onPressed: () => _act((ci) => ci.rerunOnHosted(id, run.id)),
                      ),
                    if (!viaDialog && !run.isActive && run.isFailed)
                      _ActionIcon(
                        key: Key('deploy.run.${run.id}.rerunFailed'),
                        tooltip: 'Re-run failed jobs',
                        icon: Icons.replay,
                        onPressed: () => _act((ci) => ci.rerun(id, run.id, failedOnly: true)),
                      ),
                    if (widget.project case final project?
                        when !run.isActive && run.isFailed && isDeployRun(run))
                      _ActionIcon(
                        key: Key('deploy.run.${run.id}.local'),
                        tooltip: deployedRefOf(run) == null
                            ? "Deploy from this machine (this run doesn't say which ref it deployed: check it in the dialog)"
                            : 'Deploy this again from this machine',
                        icon: Icons.laptop_outlined,
                        onPressed: () => openDeploy(
                          context,
                          ref,
                          project,
                          initialRef: deployedRefOf(run) ?? run.headSha,
                          initialEnv: deployEnvOf(run),
                          initialTarget: DeployTarget.laptop,
                        ),
                      ),
                    if (viaDialog && !run.isActive)
                      if (widget.project case final project?)
                        _ActionIcon(
                          key: Key('deploy.run.${run.id}.deployAgain'),
                          tooltip: deployedRefOf(run) == null
                              ? "Deploy again… (this run doesn't say which ref it deployed: check it in the dialog)"
                              : 'Deploy again… (opens the Deploy dialog: checks and confirmation first)',
                          icon: Icons.rocket_launch_outlined,
                          onPressed: () => openDeploy(
                            context,
                            ref,
                            project,
                            initialRef: deployedRefOf(run) ?? run.headSha,
                            initialEnv: deployEnvOf(run),
                          ),
                        ),
                    if (!viaDialog && !run.isActive)
                      _ActionIcon(
                        key: Key('deploy.run.${run.id}.rerun'),
                        tooltip: 'Re-run all jobs',
                        icon: run.isFailed ? Icons.replay_circle_filled_outlined : Icons.replay,
                        onPressed: () => _act((ci) => ci.rerun(id, run.id)),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({super.key, required this.tooltip, required this.icon, this.onPressed});

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    waitDuration: const Duration(milliseconds: 500),
    child: SizedBox.square(
      dimension: 30,
      child: IconButton(
        padding: EdgeInsets.zero,
        iconSize: 16,
        color: AppColors.textSecondary,
        disabledColor: AppColors.idle,
        onPressed: onPressed,
        icon: Icon(icon),
      ),
    ),
  );
}

/// Whether [run] deploys: its workflow or run name says so (`Deploy`,
/// `Deploy prod (main)`, `Deploy Frontend to Production`).
bool isDeployRun(WorkflowRun run) =>
    RegExp(r'\bdeploy', caseSensitive: false).hasMatch('${run.name} ${run.displayTitle ?? ''}');

/// Local `2026-12-08 09:58`.
String _stamp(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}
