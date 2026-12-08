import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'deploy_widgets.dart';
import 'deployments_providers.dart';

/// Re-run and Cancel arrive with the GitHub Actions adapter.
const kComingSoon = 'Coming soon: runs and deploys are read-only in this preview';

/// A project's recent workflow runs.
class RunsTable extends ConsumerWidget {
  const RunsTable({super.key, required this.projectId});

  final String projectId;

  // Result · Workflow · Branch · Commit · Triggered by · Duration · Actions
  static const _flex = [3, 4, 3, 2, 3, 3, 2];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runs = ref.watch(runsProvider(projectId));
    final hosts = ref.watch(runnerHostsProvider).value ?? const <RunnerHost>[];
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
                itemBuilder: (context, i) => _RunRow(run: rows[i], hosts: hosts),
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

class _RunRow extends ConsumerWidget {
  const _RunRow({required this.run, required this.hosts});

  final WorkflowRun run;
  final List<RunnerHost> hosts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (label, look) = runLook(run);
    final flex = RunsTable._flex;
    final now = DateTime.now();
    final started = run.status == RunStatus.inProgress || run.status == RunStatus.completed;
    final duration = !started
        ? '—'
        : formatRunDuration((run.isActive ? now : run.updatedAt).difference(run.createdAt));
    const sub = TextStyle(fontSize: 12, color: AppColors.textMuted);
    return Padding(
      key: Key('deploy.run.${run.id}'),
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
                Text('${eventLabel(run.event)} · ${formatRelative(run.createdAt)}', maxLines: 1, style: sub),
              ],
            ),
          ),
          Expanded(
            flex: flex[5],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(duration, style: const TextStyle(fontSize: 13)),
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
                  key: Key('deploy.run.${run.id}.open'),
                  tooltip: 'Open on GitHub',
                  icon: Icons.open_in_new,
                  onPressed: () => ref.read(linkOpenerProvider).open(run.htmlUrl),
                ),
                if (run.isActive)
                  const _ActionIcon(tooltip: 'Cancel · $kComingSoon', icon: Icons.stop_circle_outlined)
                else
                  const _ActionIcon(tooltip: 'Re-run · $kComingSoon', icon: Icons.replay),
              ],
            ),
          ),
        ],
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
