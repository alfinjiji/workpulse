import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/shell/phone_shell.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/phone_widgets.dart';
import 'deploy_widgets.dart';
import 'deployments_providers.dart';
import 'run_details.dart';

/// Deployments on a phone: the runs of the pipeline projects synced from the
/// desktop, a run's jobs and steps, re-run and cancel (each asks first).
/// Runs that may deploy prod can't be re-run here. Starting deploys stays on the desktop (it may need this machine).
class PhoneDeployments extends ConsumerStatefulWidget {
  const PhoneDeployments({super.key});

  @override
  ConsumerState<PhoneDeployments> createState() => _PhoneDeploymentsState();
}

class _PhoneDeploymentsState extends ConsumerState<PhoneDeployments> {
  String? _project;
  WorkflowRun? _open;

  @override
  Widget build(BuildContext context) {
    final pipelines = ref.watch(enabledPipelinesProvider).value ?? const <PipelineProject>[];
    if (pipelines.isEmpty) {
      return const PhoneEmpty(
        icon: Icons.rocket_launch_outlined,
        title: 'No pipelines yet',
        text: 'Turn pipelines on for a project in Settings → Pipelines on your desktop; it syncs here.',
      );
    }
    final selected = ref.watch(selectedProjectProvider);
    final id =
        pipelines.where((p) => p.projectId == _project).firstOrNull?.projectId ??
        pipelines.where((p) => p.projectId == selected).firstOrNull?.projectId ??
        pipelines.first.projectId;
    final open = _open;
    return PhoneBackHandler(
      active: open != null,
      onBack: () => setState(() => _open = null),
      child: open != null
          ? _RunDetail(
              key: Key('deploy.detail.${open.id}'),
              projectId: id,
              run: open,
              onClose: () => setState(() => _open = null),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pipelines.length > 1)
                  PhoneChipBar(
                    children: [
                      for (final p in pipelines)
                        PhoneChip(
                          key: Key('deploy.project.${p.projectId}'),
                          label: p.projectId,
                          selected: p.projectId == id,
                          onTap: () => setState(() => _project = p.projectId),
                        ),
                    ],
                  ),
                Expanded(
                  child: _RunList(projectId: id, onOpen: (r) => setState(() => _open = r)),
                ),
              ],
            ),
    );
  }
}

class _RunList extends ConsumerWidget {
  const _RunList({required this.projectId, required this.onOpen});

  final String projectId;
  final ValueChanged<WorkflowRun> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runs = ref.watch(runsProvider(projectId));
    Future<void> refresh() async => ref.read(ciProviderProvider).refresh(projectId);
    return switch (runs) {
      AsyncError(:final error) => PhoneEmpty(
        icon: Icons.error_outline,
        title: "Couldn't load runs",
        text: error is AppFailure ? error.message : '$error',
        action: OutlinedButton(onPressed: refresh, child: const Text('Try again')),
      ),
      AsyncData(:final value) when value.isEmpty => const PhoneEmpty(
        icon: Icons.history,
        title: 'No runs yet',
        text: 'Runs appear here once a workflow runs on GitHub.',
      ),
      AsyncData(:final value) => RefreshIndicator(
        onRefresh: refresh,
        child: ListView.builder(
          key: const Key('deploy.runs'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          itemCount: value.length,
          itemBuilder: (_, i) => _RunCard(run: value[i], onTap: () => onOpen(value[i])),
        ),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

class _RunCard extends StatelessWidget {
  const _RunCard({required this.run, required this.onTap});

  final WorkflowRun run;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (label, look) = runLook(run);
    final elapsed = run.duration(DateTime.now());
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          side: const BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          key: Key('deploy.run.${run.id}'),
          borderRadius: BorderRadius.circular(AppRadii.xl),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    StatusPill(label: label, fg: look.fg, bg: look.bg, dot: look.dot),
                    const Spacer(),
                    if (elapsed != null)
                      Text(
                        formatRunDuration(elapsed),
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${run.name} #${run.runNumber}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                if (run.displayTitle case final t? when t != run.name)
                  Text(
                    t,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                const SizedBox(height: 4),
                Text(
                  '${run.headBranch} · ${run.shortSha} · ${eventLabel(run.event)} · ${run.actor}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RunDetail extends ConsumerStatefulWidget {
  const _RunDetail({super.key, required this.projectId, required this.run, required this.onClose});

  final String projectId;
  final WorkflowRun run;
  final VoidCallback onClose;

  @override
  ConsumerState<_RunDetail> createState() => _RunDetailState();
}

class _RunDetailState extends ConsumerState<_RunDetail> {
  /// Bumped after an action, so the jobs are read again.
  var _reload = 0;
  bool _busy = false;

  /// The run as last polled (it moves on while the detail is open).
  WorkflowRun get _run =>
      (ref.watch(runsProvider(widget.projectId)).value ?? const <WorkflowRun>[])
          .where((r) => r.id == widget.run.id)
          .firstOrNull ??
      widget.run;

  Future<void> _act({
    required String title,
    required String body,
    required String confirm,
    required String done,
    bool danger = false,
    required Future<AppResult<void>> Function(CiProvider ci) action,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: title,
        width: 440,
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(body, style: const TextStyle(fontSize: 14, height: 1.4, color: AppColors.textBody)),
        ),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('deploy.confirm'),
              style: danger ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final ci = ref.read(ciProviderProvider);
    final r = await action(ci);
    if (!mounted) return;
    unawaited(ci.refresh(widget.projectId));
    setState(() {
      _busy = false;
      _reload++;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.errorOrNull?.message ?? done)));
  }

  @override
  Widget build(BuildContext context) {
    final run = _run;
    final (label, look) = runLook(run);
    final failed = run.conclusion == RunConclusion.failure || run.conclusion == RunConclusion.timedOut;
    final name = '${run.name} #${run.runNumber}';
    final viaDialog = rerunMayDeployProd(run);
    return ListView(
      key: const Key('deploy.detail'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Row(
          children: [
            IconButton(
              key: const Key('deploy.backToList'),
              tooltip: 'Back to runs',
              icon: const Icon(Icons.arrow_back),
              onPressed: widget.onClose,
            ),
            const SizedBox(width: 4),
            StatusPill(label: label, fg: look.fg, bg: look.bg, dot: look.dot),
          ],
        ),
        const SizedBox(height: 8),
        Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        if (run.displayTitle case final t? when t != run.name)
          Text(t, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
        const SizedBox(height: 4),
        Text(
          '${run.headBranch} · ${run.shortSha} · ${eventLabel(run.event)} · by ${run.actor}',
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (run.isActive)
              FilledButton.icon(
                key: const Key('deploy.cancel'),
                style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                onPressed: _busy
                    ? null
                    : () => _act(
                        title: 'Cancel $name?',
                        body: 'GitHub stops its jobs. A deploy that is half done stays half done.',
                        confirm: 'Cancel run',
                        done: 'Cancelling $name',
                        danger: true,
                        action: (ci) => ci.cancel(widget.projectId, run.id),
                      ),
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
                label: const Text('Cancel'),
              )
            else if (!viaDialog) ...[
              if (failed)
                FilledButton.icon(
                  key: const Key('deploy.rerunFailed'),
                  onPressed: _busy
                      ? null
                      : () => _act(
                          title: 'Re-run failed jobs of $name?',
                          body: 'Only the jobs that failed run again, on the same commit.',
                          confirm: 'Re-run failed',
                          done: 'Re-running the failed jobs',
                          action: (ci) => ci.rerun(widget.projectId, run.id, failedOnly: true),
                        ),
                  icon: const Icon(Icons.replay, size: 18),
                  label: const Text('Re-run failed'),
                ),
              OutlinedButton.icon(
                key: const Key('deploy.rerun'),
                onPressed: _busy
                    ? null
                    : () => _act(
                        title: 'Re-run $name?',
                        body:
                            'Every job runs again on the same commit${run.event == 'workflow_dispatch' ? ', deploys included' : ''}.',
                        confirm: 'Re-run',
                        done: 'Re-running $name',
                        action: (ci) => ci.rerun(widget.projectId, run.id),
                      ),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Re-run all'),
              ),
            ],
            TextButton.icon(
              onPressed: () => ref.read(linkOpenerProvider).open(run.htmlUrl),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('GitHub'),
            ),
          ],
        ),
        if (viaDialog && !run.isActive)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'This run may deploy to prod. Deploy it again from the desktop, where the checks and the '
              'confirmation run first.',
              key: Key('deploy.rerun.desktopOnly'),
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
          ),
        const PhoneSectionTitle('Jobs'),
        // Jobs, steps, why a job didn't start, and logs (same as desktop).
        RunJobsView(key: ValueKey('jobs.$_reload'), projectId: widget.projectId, run: run),
      ],
    );
  }
}
