import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'deploy_widgets.dart';
import 'deployments_providers.dart';

/// Where GitHub's Actions billing (payment method, spending limit) is set.
final kGitHubBillingUrl = Uri.parse('https://github.com/settings/billing');

/// Opens the details of [run]: its jobs and their steps, why a job didn't
/// start, and each job's log. Refreshes itself while the run is active.
Future<void> showRunDetails(BuildContext context, String projectId, WorkflowRun run) => showDialog<void>(
  context: context,
  builder: (context) => _RunDetailsDialog(projectId: projectId, run: run),
);

class _RunDetailsDialog extends ConsumerWidget {
  const _RunDetailsDialog({required this.projectId, required this.run});

  final String projectId;
  final WorkflowRun run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = currentRun(ref, projectId, run);
    final (label, look) = runLook(current);
    return AppDialog(
      key: const Key('run.details'),
      title: '${current.name} #${current.runNumber}',
      width: 880,
      subtitle: Text(
        [
          if (current.displayTitle case final t? when t != current.name) t,
          '${current.headBranch} · ${current.shortSha}',
          '${eventLabel(current.event)} by ${current.actor}',
          formatRelative(current.createdAt),
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill(label: label, fg: look.fg, bg: look.bg, dot: look.dot),
              const SizedBox(width: 10),
              if (current.duration(DateTime.now()) case final d?)
                Text(
                  '${formatElapsedLong(d)}${current.isActive ? ' so far' : ''}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
            ],
          ),
          const SizedBox(height: 14),
          RunJobsView(projectId: projectId, run: current),
        ],
      ),
      footer: Row(
        children: [
          TextButton.icon(
            key: const Key('run.details.github'),
            onPressed: () => ref.read(linkOpenerProvider).open(current.htmlUrl),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Open on GitHub'),
          ),
          const Spacer(),
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        ],
      ),
    );
  }
}

/// [run] as last polled (it moves on while its details are open).
WorkflowRun currentRun(WidgetRef ref, String projectId, WorkflowRun run) =>
    (ref.watch(runsProvider(projectId)).value ?? const <WorkflowRun>[])
        .where((r) => r.id == run.id)
        .firstOrNull ??
    run;

/// A run's jobs: each with its steps, GitHub's annotations (why it didn't
/// start, errors) and its log on demand. A run GitHub refused for billing
/// gets one banner on top saying so.
class RunJobsView extends ConsumerStatefulWidget {
  const RunJobsView({super.key, required this.projectId, required this.run});

  final String projectId;
  final WorkflowRun run;

  /// How often an active run's jobs (and an open log) are read again.
  static const refreshEvery = Duration(seconds: 5);

  @override
  ConsumerState<RunJobsView> createState() => _RunJobsViewState();
}

class _RunJobsViewState extends ConsumerState<RunJobsView> {
  late final CiProvider _ci;
  AppResult<List<WorkflowJob>>? _jobs;
  final _annotations = <int, AppResult<List<JobAnnotation>>>{};
  Timer? _timer;
  var _loading = false;

  @override
  void initState() {
    super.initState();
    _ci = ref.read(ciProviderProvider);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(RunJobsView old) {
    super.didUpdateWidget(old);
    // The run finished or started again: read its jobs once more.
    if (old.run.status != widget.run.status || old.run.updatedAt != widget.run.updatedAt) unawaited(_load());
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    if (!widget.run.isActive) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(RunJobsView.refreshEvery, (_) => unawaited(_load()));
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    final r = await _ci.jobs(widget.projectId, widget.run.id);
    _loading = false;
    if (!mounted) return;
    setState(() => _jobs = r);
    _schedule();
    // Why a job failed or never ran is the first thing to show.
    for (final job in r.valueOrNull ?? const <WorkflowJob>[]) {
      final ended = job.status == RunStatus.completed && job.conclusion != RunConclusion.success;
      if (ended && !_annotations.containsKey(job.id)) unawaited(_loadAnnotations(job.id));
    }
  }

  Future<void> _loadAnnotations(int jobId) async {
    final r = await _ci.jobAnnotations(widget.projectId, jobId);
    if (mounted) setState(() => _annotations[jobId] = r);
  }

  @override
  Widget build(BuildContext context) {
    final jobs = _jobs;
    if (jobs == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return switch (jobs) {
      Err(:final error) => Text(
        error.message,
        key: const Key('run.jobs.error'),
        style: const TextStyle(color: AppColors.dangerText),
      ),
      Ok(:final value) when value.isEmpty => const Text(
        'No jobs yet: GitHub creates them once the run is picked up.',
        key: Key('run.jobs.empty'),
        style: TextStyle(color: AppColors.textMuted),
      ),
      Ok(:final value) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_billingBlock(value) case final a?) ...[
            _BillingBanner(annotation: a),
            const SizedBox(height: 12),
          ],
          for (final job in value)
            _JobCard(
              key: Key('run.job.${job.id}'),
              projectId: widget.projectId,
              job: job,
              annotations: _annotations[job.id],
            ),
        ],
      ),
    };
  }

  /// A billing refusal on any job (they all share it).
  JobAnnotation? _billingBlock(List<WorkflowJob> jobs) {
    for (final j in jobs) {
      for (final a in _annotations[j.id]?.valueOrNull ?? const <JobAnnotation>[]) {
        if (a.isBillingBlock) return a;
      }
    }
    return null;
  }
}

class _BillingBanner extends ConsumerWidget {
  const _BillingBanner({required this.annotation});

  final JobAnnotation annotation;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    key: const Key('run.billing'),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      border: Border.all(color: AppColors.dangerBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.credit_card_off_outlined, size: 18, color: AppColors.dangerText),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                "GitHub didn't run this: Actions billing is blocked",
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.dangerText),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          annotation.message,
          style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.textBody),
        ),
        const SizedBox(height: 6),
        const Text(
          'No job of this account runs on GitHub-hosted runners until the payment method or spending limit '
          'is fixed. Re-run the run afterwards, or deploy from This machine meanwhile.',
          style: TextStyle(fontSize: 12, height: 1.4, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('run.billing.open'),
          onPressed: () => ref.read(linkOpenerProvider).open(kGitHubBillingUrl),
          icon: const Icon(Icons.open_in_new, size: 16),
          label: const Text('Open GitHub billing'),
        ),
      ],
    ),
  );
}

(IconData, Color) _statusIcon(RunStatus s, RunConclusion? c) => switch ((s, c)) {
  (RunStatus.completed, RunConclusion.success) => (Icons.check_circle, AppColors.success),
  (RunStatus.completed, RunConclusion.failure || RunConclusion.timedOut) => (Icons.cancel, AppColors.danger),
  (RunStatus.completed, RunConclusion.skipped || RunConclusion.cancelled) => (
    Icons.remove_circle_outline,
    AppColors.idle,
  ),
  (RunStatus.completed, _) => (Icons.circle_outlined, AppColors.idle),
  (RunStatus.inProgress, _) => (Icons.timelapse, AppColors.accent),
  _ => (Icons.schedule, AppColors.warning),
};

String _statusWord(RunStatus s, RunConclusion? c) => switch ((s, c)) {
  (RunStatus.completed, final c?) => c.name,
  (RunStatus.inProgress, _) => 'running',
  _ => 'waiting',
};

class _JobCard extends ConsumerStatefulWidget {
  const _JobCard({super.key, required this.projectId, required this.job, required this.annotations});

  final String projectId;
  final WorkflowJob job;
  final AppResult<List<JobAnnotation>>? annotations;

  @override
  ConsumerState<_JobCard> createState() => _JobCardState();
}

class _JobCardState extends ConsumerState<_JobCard> {
  late final CiProvider _ci;
  late var _open = widget.job.status == RunStatus.inProgress || _failed(widget.job);
  var _showLog = false;
  AppResult<String?>? _log;
  var _logLoading = false;
  Timer? _logTimer;

  static bool _failed(WorkflowJob j) =>
      j.status == RunStatus.completed &&
      (j.conclusion == RunConclusion.failure || j.conclusion == RunConclusion.timedOut);

  @override
  void initState() {
    super.initState();
    _ci = ref.read(ciProviderProvider);
  }

  @override
  void didUpdateWidget(_JobCard old) {
    super.didUpdateWidget(old);
    if (old.job.status != widget.job.status && _showLog) unawaited(_loadLog());
  }

  @override
  void dispose() {
    _logTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadLog() async {
    if (_logLoading) return;
    setState(() => _logLoading = true);
    final r = await _ci.jobLog(widget.projectId, widget.job.id);
    if (!mounted) return;
    setState(() {
      _log = r;
      _logLoading = false;
    });
    // A running job's log grows: read it again while it is shown.
    if (_showLog && widget.job.status != RunStatus.completed) {
      _logTimer ??= Timer.periodic(RunJobsView.refreshEvery, (_) => unawaited(_loadLog()));
    } else {
      _logTimer?.cancel();
      _logTimer = null;
    }
  }

  void _toggleLog() {
    setState(() => _showLog = !_showLog);
    if (_showLog) {
      unawaited(_loadLog());
    } else {
      _logTimer?.cancel();
      _logTimer = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final (icon, color) = _statusIcon(job.status, job.conclusion);
    final now = DateTime.now();
    final d = job.duration(now);
    final where = job.runnerName != null
        ? 'on ${job.runnerName}'
        : job.labels.isEmpty
        ? null
        : 'runs-on ${job.labels.join(', ')}';
    final notes = widget.annotations?.valueOrNull ?? const <JobAnnotation>[];
    final never = jobNeverStarted(job);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: Key('run.job.${job.id}.toggle'),
            borderRadius: BorderRadius.circular(AppRadii.lg),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: color),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(job.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                        Text(
                          [
                            never ? 'never started' : _statusWord(job.status, job.conclusion),
                            if (d != null) formatRunDuration(d),
                            ?where,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  Icon(_open ? Icons.expand_less : Icons.expand_more, color: AppColors.textSecondary),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final a in notes) _AnnotationLine(annotation: a),
                  if (widget.annotations case Err(:final error))
                    Text(
                      "Couldn't read GitHub's notes for this job: ${error.message}",
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  if (never && notes.isEmpty && widget.annotations != null)
                    const Text(
                      'No step ran and GitHub gave no reason here: open it on GitHub for more.',
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  if (notes.isNotEmpty) const SizedBox(height: 6),
                  for (final s in job.steps) _StepLine(step: s, now: now),
                  if (job.steps.isEmpty && !never)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        'Waiting for a runner to pick it up.',
                        style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (!never)
                        TextButton.icon(
                          key: Key('run.job.${job.id}.log'),
                          onPressed: _toggleLog,
                          icon: Icon(_showLog ? Icons.notes : Icons.subject, size: 16),
                          label: Text(_showLog ? 'Hide log' : 'Show log'),
                        ),
                      TextButton.icon(
                        onPressed: () => ref.read(linkOpenerProvider).open(job.htmlUrl),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('Job on GitHub'),
                      ),
                    ],
                  ),
                  if (_showLog)
                    _LogBox(key: Key('run.job.${job.id}.logBox'), log: _log, loading: _logLoading),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _AnnotationLine extends StatelessWidget {
  const _AnnotationLine({required this.annotation});

  final JobAnnotation annotation;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (annotation.level) {
      AnnotationLevel.failure => (Icons.error_outline, AppColors.dangerText),
      AnnotationLevel.warning => (Icons.warning_amber_outlined, AppColors.warning),
      AnnotationLevel.notice => (Icons.info_outline, AppColors.textSecondary),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              [?annotation.title, annotation.message].join(': '),
              style: TextStyle(fontSize: 13, height: 1.35, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepLine extends StatelessWidget {
  const _StepLine({required this.step, required this.now});

  final JobStep step;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _statusIcon(step.status, step.conclusion);
    final start = step.startedAt;
    final d = start == null ? null : (step.completedAt ?? now).difference(start);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              step.name,
              style: TextStyle(
                fontSize: 13,
                color: step.status == RunStatus.inProgress ? AppColors.textStrong : AppColors.textBody,
                fontWeight: step.status == RunStatus.inProgress ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          if (d != null)
            Text(formatRunDuration(d), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class _LogBox extends StatefulWidget {
  const _LogBox({super.key, required this.log, required this.loading});

  final AppResult<String?>? log;
  final bool loading;

  @override
  State<_LogBox> createState() => _LogBoxState();
}

class _LogBoxState extends State<_LogBox> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(_LogBox old) {
    super.didUpdateWidget(old);
    // Follow the end of a growing log unless the reader scrolled up.
    if (_scroll.hasClients && _scroll.position.extentAfter < 40) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    final body = switch (widget.log) {
      null => const Padding(
        padding: EdgeInsets.all(12),
        child: Text('Reading the log…', style: muted),
      ),
      Err(:final error) => Padding(
        padding: const EdgeInsets.all(12),
        child: Text(error.message, style: const TextStyle(fontSize: 12, color: AppColors.dangerText)),
      ),
      Ok(value: null) => const Padding(
        padding: EdgeInsets.all(12),
        child: Text('No log yet: GitHub publishes it once the job has started.', style: muted),
      ),
      Ok(value: final String raw) => () {
        final (:lines, :cut) = readableJobLog(raw);
        final text = [
          if (cut > 0) '… $cut earlier lines (open the job on GitHub for all)',
          ...lines,
        ].join('\n');
        return Stack(
          children: [
            Scrollbar(
              controller: _scroll,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  text,
                  style: AppText.mono.copyWith(fontSize: 12, height: 1.4, color: AppColors.textBody),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                tooltip: 'Copy log',
                iconSize: 16,
                onPressed: () => Clipboard.setData(ClipboardData(text: lines.join('\n'))),
                icon: const Icon(Icons.copy, color: AppColors.textSecondary),
              ),
            ),
          ],
        );
      }(),
    };
    return Container(
      constraints: const BoxConstraints(maxHeight: 360),
      decoration: BoxDecoration(
        color: AppColors.input,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.borderInput),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.loading) const LinearProgressIndicator(minHeight: 2),
          Flexible(child: body),
        ],
      ),
    );
  }
}
