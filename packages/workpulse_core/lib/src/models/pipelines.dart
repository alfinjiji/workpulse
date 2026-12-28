import 'dart:convert';

import 'package:meta/meta.dart';

import '../pipelines/capacity.dart';
import '../pipelines/deploy_recipe.dart' show kDeployRecipePath;
import '../pipelines/host_manage.dart' as manage;
import '../pipelines/pipeline_settings.dart';
import '../pipelines/queue.dart';
import '../failures.dart';
import '../result.dart';
import 'deploy_board.dart';
import 'github.dart';
import 'servers.dart';
import 'vault.dart';

// --- JSON helpers -------------------------------------------------------------

typedef _Json = Map<String, Object?>;

_Json _map(Object? v) => v is Map ? v.cast<String, Object?>() : const {};

List<Object?> _list(Object? v) => v is List ? v.cast<Object?>() : const [];

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;

DateTime _requiredDate(_Json j, String key) =>
    _date(j[key]) ?? (throw FormatException('Missing or invalid "$key"', j));

String _requiredString(_Json j, String key) {
  final v = j[key];
  if (v is String && v.isNotEmpty) return v;
  throw FormatException('Missing or invalid "$key"', j);
}

int _requiredInt(_Json j, String key) =>
    (j[key] is num) ? (j[key]! as num).toInt() : (throw FormatException('Missing or invalid "$key"', j));

int? _int(Object? v) => v is num ? v.toInt() : null;

double? _double(Object? v) => v is num ? v.toDouble() : null;

String? _string(Object? v) => v is String ? v : null;

String? _login(Object? user) => _string(_map(user)['login']);

/// A runner class label (`wp-ci`, `wp-deploy`): one kind of runner slot.
final runnerClassPattern = RegExp(r'^wp-[a-z0-9-]+$');

// --- GitHub Actions -------------------------------------------------------------

/// A workflow run's or job's `status` on GitHub.
enum RunStatus {
  requested('requested'),
  pending('pending'),
  waiting('waiting'),
  queued('queued'),
  inProgress('in_progress'),
  completed('completed'),

  /// A value this version doesn't know.
  unknown('unknown');

  const RunStatus(this.json);

  /// GitHub's REST value.
  final String json;

  /// Not finished yet (anything but [completed]).
  bool get isActive => this != completed;

  static RunStatus parse(Object? v) => values.firstWhere((s) => s.json == v, orElse: () => unknown);
}

/// A finished run's or job's `conclusion` on GitHub.
enum RunConclusion {
  success('success'),
  failure('failure'),
  cancelled('cancelled'),
  skipped('skipped'),
  timedOut('timed_out'),
  actionRequired('action_required'),
  neutral('neutral'),
  stale('stale'),
  startupFailure('startup_failure'),

  /// A value this version doesn't know.
  unknown('unknown');

  const RunConclusion(this.json);
  final String json;

  bool get isFailure => this == failure || this == timedOut || this == startupFailure;

  /// Whether a check that ended like this lets its commit through. An allow
  /// list: cancelled, stale and unknown ones don't.
  bool get passes => this == success || this == neutral || this == skipped;

  /// Null while the run is still going.
  static RunConclusion? parse(Object? v) =>
      v == null ? null : values.firstWhere((c) => c.json == v, orElse: () => unknown);
}

/// One run of a GitHub Actions workflow (`GET /repos/{o}/{r}/actions/runs`).
@immutable
class WorkflowRun {
  const WorkflowRun({
    required this.id,
    required this.name,
    required this.runNumber,
    required this.headBranch,
    required this.headSha,
    required this.event,
    required this.actor,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.htmlUrl,
    this.conclusion,
    this.displayTitle,
    this.path,
    this.hostName,
    this.startedAt,
    this.finishedAt,
  });

  final int id;

  /// The workflow's name (`CI`, `Deploy`).
  final String name;
  final int runNumber;
  final String headBranch;
  final String headSha;

  /// What triggered it: `push`, `pull_request`, `workflow_dispatch` …
  final String event;

  /// Login of the user who triggered it.
  final String actor;
  final RunStatus status;

  /// Null until the run completes.
  final RunConclusion? conclusion;
  final DateTime createdAt;
  final DateTime updatedAt;
  final Uri htmlUrl;

  /// The commit or PR title GitHub shows for the run.
  final String? displayTitle;

  /// The workflow file (`.github/workflows/deploy.yml`); null when unknown.
  final String? path;

  /// The WorkPulse host that ran it, filled from its jobs' `runner_name`.
  /// Null for GitHub-hosted runs or before the jobs are known.
  final String? hostName;

  /// When the latest attempt started (`run_started_at`; a re-run resets it).
  final DateTime? startedAt;

  /// When its last job completed, read from the run's jobs. Null until the
  /// jobs of a finished run are known. GitHub bumps `updated_at` long after
  /// a run ends (re-runs, log expiry), so it is no finish time.
  final DateTime? finishedAt;

  bool get isActive => status.isActive;

  /// How long the run took (or has taken so far, while active). Null when a
  /// finished run's end is unknown. Never negative.
  Duration? duration(DateTime now) {
    final start = startedAt ?? createdAt;
    final end = isActive ? now : finishedAt;
    if (end == null) return null;
    final d = end.difference(start);
    return d.isNegative ? Duration.zero : d;
  }

  bool get isFailed => conclusion?.isFailure ?? false;
  String get shortSha => headSha.length > 7 ? headSha.substring(0, 7) : headSha;

  WorkflowRun copyWith({
    RunStatus? status,
    RunConclusion? Function()? conclusion,
    DateTime? updatedAt,
    String? Function()? hostName,
    DateTime? Function()? finishedAt,
  }) => WorkflowRun(
    id: id,
    name: name,
    runNumber: runNumber,
    headBranch: headBranch,
    headSha: headSha,
    event: event,
    actor: actor,
    status: status ?? this.status,
    conclusion: conclusion == null ? this.conclusion : conclusion(),
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    htmlUrl: htmlUrl,
    displayTitle: displayTitle,
    path: path,
    hostName: hostName == null ? this.hostName : hostName(),
    startedAt: startedAt,
    finishedAt: finishedAt == null ? this.finishedAt : finishedAt(),
  );

  /// One element of `workflow_runs[]`.
  factory WorkflowRun.fromJson(Map<String, Object?> j) => WorkflowRun(
    id: _requiredInt(j, 'id'),
    name: _string(j['name']) ?? '',
    runNumber: _int(j['run_number']) ?? 0,
    headBranch: _string(j['head_branch']) ?? '',
    headSha: _string(j['head_sha']) ?? '',
    event: _string(j['event']) ?? '',
    actor: _login(j['actor']) ?? _login(j['triggering_actor']) ?? '',
    status: RunStatus.parse(j['status']),
    conclusion: RunConclusion.parse(j['conclusion']),
    createdAt: _requiredDate(j, 'created_at'),
    updatedAt: _date(j['updated_at']) ?? _requiredDate(j, 'created_at'),
    htmlUrl: Uri.parse(_string(j['html_url']) ?? ''),
    displayTitle: _string(j['display_title']),
    path: _string(j['path']),
    startedAt: _date(j['run_started_at']),
  );

  /// The `{total_count, workflow_runs: [...]}` list response.
  static List<WorkflowRun> listFromJson(Map<String, Object?> j) => [
    for (final r in _list(j['workflow_runs'])) WorkflowRun.fromJson(_map(r)),
  ];
}

/// One step of a [WorkflowJob].
@immutable
class JobStep {
  const JobStep({
    required this.number,
    required this.name,
    required this.status,
    this.conclusion,
    this.startedAt,
    this.completedAt,
  });
  final int number;
  final String name;
  final RunStatus status;
  final RunConclusion? conclusion;
  final DateTime? startedAt;
  final DateTime? completedAt;

  factory JobStep.fromJson(Map<String, Object?> j) => JobStep(
    number: _int(j['number']) ?? 0,
    name: _string(j['name']) ?? '',
    status: RunStatus.parse(j['status']),
    conclusion: RunConclusion.parse(j['conclusion']),
    startedAt: _date(j['started_at']),
    completedAt: _date(j['completed_at']),
  );
}

/// One job of a [WorkflowRun] (`GET …/actions/runs/{id}/jobs`).
@immutable
class WorkflowJob {
  const WorkflowJob({
    required this.id,
    required this.runId,
    required this.name,
    required this.status,
    required this.htmlUrl,
    this.conclusion,
    this.startedAt,
    this.completedAt,
    this.runnerName,
    this.labels = const [],
    this.steps = const [],
  });
  final int id;
  final int runId;
  final String name;
  final RunStatus status;
  final RunConclusion? conclusion;
  final DateTime? startedAt;
  final DateTime? completedAt;

  /// The runner that picked it up; null while queued.
  final String? runnerName;

  /// The `runs-on` labels (`self-hosted`, `wp-ci` …).
  final List<String> labels;
  final List<JobStep> steps;
  final Uri htmlUrl;

  bool get isSelfHosted => labels.contains('self-hosted');

  /// The WorkPulse runner class it asks for (`wp-ci`), or null.
  String? get runnerClass => labels.where(runnerClassPattern.hasMatch).firstOrNull;

  /// How long it ran (so far, given [now], while still running).
  Duration? duration(DateTime now) {
    final start = startedAt;
    if (start == null) return null;
    return (completedAt ?? now).difference(start);
  }

  factory WorkflowJob.fromJson(Map<String, Object?> j) => WorkflowJob(
    id: _requiredInt(j, 'id'),
    runId: _int(j['run_id']) ?? 0,
    name: _string(j['name']) ?? '',
    status: RunStatus.parse(j['status']),
    conclusion: RunConclusion.parse(j['conclusion']),
    startedAt: _date(j['started_at']),
    completedAt: _date(j['completed_at']),
    runnerName: _string(j['runner_name']),
    labels: [for (final l in _list(j['labels'])) ?_string(l)],
    steps: [for (final s in _list(j['steps'])) JobStep.fromJson(_map(s))],
    htmlUrl: Uri.parse(_string(j['html_url']) ?? ''),
  );

  /// The `{total_count, jobs: [...]}` list response.
  static List<WorkflowJob> listFromJson(Map<String, Object?> j) => [
    for (final r in _list(j['jobs'])) WorkflowJob.fromJson(_map(r)),
  ];
}

/// How serious a [JobAnnotation] is.
enum AnnotationLevel {
  notice,
  warning,
  failure;

  static AnnotationLevel parse(Object? v) => switch (v) {
    'failure' => failure,
    'warning' => warning,
    _ => notice,
  };
}

/// A message GitHub attached to a job (its check run's annotations): why
/// it didn't start (billing, no runner), `::error::` lines, deprecations.
@immutable
class JobAnnotation {
  const JobAnnotation({required this.level, required this.message, this.title, this.path, this.line});
  final AnnotationLevel level;
  final String message;
  final String? title;

  /// The file it points at (`.github` for runner and billing notices).
  final String? path;
  final int? line;

  factory JobAnnotation.fromJson(Map<String, Object?> j) => JobAnnotation(
    level: AnnotationLevel.parse(j['annotation_level']),
    message: _string(j['message']) ?? '',
    title: switch (_string(j['title'])) {
      final t? when t.trim().isNotEmpty => t,
      _ => null,
    },
    path: _string(j['path']),
    line: _int(j['start_line']),
  );

  /// `GET …/check-runs/{job_id}/annotations` (a list).
  static List<JobAnnotation> listFromJson(Object? j) => [
    for (final a in _list(j)) JobAnnotation.fromJson(_map(a)),
  ];

  /// GitHub refused to run it for the account's billing (failed payment or
  /// spending limit): no runner, hosted or not, picks it up until fixed.
  bool get isBillingBlock {
    final m = message.toLowerCase();
    return m.contains('spending limit') || m.contains('payments have failed') || m.contains('billing');
  }
}

/// A job that ended without ever running a step: GitHub refused it
/// (billing, a disallowed runner) or no runner took it before it was
/// cancelled. Its annotations say why.
bool jobNeverStarted(WorkflowJob job) =>
    job.status == RunStatus.completed &&
    job.steps.isEmpty &&
    job.runnerName == null &&
    (job.conclusion == RunConclusion.failure || job.conclusion == RunConclusion.cancelled);

final _logStamp = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z ');

/// The readable tail of a raw job log (`GET …/actions/jobs/{id}/logs`):
/// timestamps stripped, `##[group]` shown as a step header, `##[endgroup]`
/// dropped, only the last [maxLines] lines (with how many were cut).
({List<String> lines, int cut}) readableJobLog(String raw, {int maxLines = 500}) {
  final out = <String>[];
  for (var line in const LineSplitter().convert(raw)) {
    if (line.startsWith('\uFEFF')) line = line.substring(1);
    line = line.replaceFirst(_logStamp, '');
    if (line.startsWith('##[endgroup]')) continue;
    if (line.startsWith('##[group]')) line = '▸ ${line.substring(9)}';
    out.add(line);
  }
  final cut = out.length > maxLines ? out.length - maxLines : 0;
  return (lines: cut == 0 ? out : out.sublist(cut), cut: cut);
}

/// A deployment's latest status `state` on GitHub.
enum DeploymentState {
  queued('queued'),
  pending('pending'),
  inProgress('in_progress'),
  success('success'),
  failure('failure'),
  error('error'),
  inactive('inactive'),

  /// A value this version doesn't know.
  unknown('unknown');

  const DeploymentState(this.json);
  final String json;

  bool get isActive => this == queued || this == pending || this == inProgress;
  bool get isFailure => this == failure || this == error;

  static DeploymentState parse(Object? v) => values.firstWhere((s) => s.json == v, orElse: () => unknown);
}

/// Where a deploy ran.
enum DeploySource {
  /// On a WorkPulse self-hosted runner.
  runner,

  /// On a GitHub-hosted runner.
  hosted,

  /// From this machine (the recipe run by `LocalDeployer`).
  local,

  /// On a runner host over SSH, outside GitHub Actions (`LocalDeployer`
  /// with a host).
  host;

  /// [v] is a name, or the `payload.source` WorkPulse records
  /// (`workpulse-local`, `workpulse-host`).
  static DeploySource? parse(Object? v) => switch (v) {
    kLocalDeploySource => local,
    kHostDeploySource => host,
    _ => values.where((s) => s.name == v).firstOrNull,
  };
}

/// A GitHub deployment with its latest status.
@immutable
class Deployment {
  const Deployment({
    required this.id,
    required this.sha,
    required this.ref,
    required this.environment,
    required this.creator,
    required this.state,
    required this.source,
    required this.createdAt,
    required this.updatedAt,
    this.description,
    this.logUrl,
    this.environmentUrl,
  });
  final int id;
  final String sha;
  final String ref;

  /// GitHub's environment name (`staging`, `production` …).
  final String environment;
  final String creator;
  final DeploymentState state;
  final DeploySource source;
  final DateTime createdAt;

  /// When the latest status was set (or the deployment changed).
  final DateTime updatedAt;
  final String? description;

  /// The run or log behind the latest status.
  final Uri? logUrl;

  /// The deployed site.
  final Uri? environmentUrl;

  /// The vault environment whose secrets it uses (`production` → prod);
  /// null for other names.
  VaultEnv? get vaultEnv => switch (environment.toLowerCase()) {
    'staging' || 'stage' => VaultEnv.staging,
    'prod' || 'production' => VaultEnv.prod,
    _ => null,
  };

  String get shortSha => sha.length > 7 ? sha.substring(0, 7) : sha;

  /// [deployment] is one element of `GET …/deployments`; [latestStatus] the
  /// first element of `GET …/deployments/{id}/statuses` (none yet: pending).
  ///
  /// GitHub doesn't record where a deploy ran: [source] wins, then the
  /// payload's `source` (`runner|hosted|local`, set by WorkPulse when it
  /// dispatches), else [DeploySource.hosted].
  factory Deployment.fromJson(
    Map<String, Object?> deployment, {
    Map<String, Object?>? latestStatus,
    DeploySource? source,
  }) {
    final d = deployment;
    final s = latestStatus;
    final createdAt = _requiredDate(d, 'created_at');
    final payload = _map(d['payload']);
    return Deployment(
      id: _requiredInt(d, 'id'),
      sha: _string(d['sha']) ?? '',
      ref: _string(d['ref']) ?? '',
      environment: _string(d['environment']) ?? '',
      creator: _login(d['creator']) ?? '',
      state: s == null ? DeploymentState.pending : DeploymentState.parse(s['state']),
      source: source ?? DeploySource.parse(payload['source']) ?? DeploySource.hosted,
      createdAt: createdAt,
      updatedAt: _date(s?['updated_at']) ?? _date(s?['created_at']) ?? _date(d['updated_at']) ?? createdAt,
      description: _string(s?['description']) ?? _string(d['description']),
      logUrl: switch (_string(s?['log_url']) ?? _string(s?['target_url'])) {
        final u? when u.isNotEmpty => Uri.tryParse(u),
        _ => null,
      },
      environmentUrl: switch (_string(s?['environment_url'])) {
        final u? when u.isNotEmpty => Uri.tryParse(u),
        _ => null,
      },
    );
  }
}

/// The `payload.source` of a deploy run from this machine.
const kLocalDeploySource = 'workpulse-local';

/// The `payload.source` of a deploy run on a runner host over SSH.
const kHostDeploySource = 'workpulse-host';

/// Where a deploy started from WorkPulse runs (the Deploy dialog's Run on).
enum DeployTarget {
  /// A `wp-deploy` runner on a runner host (`RUNS_ON_DEPLOY` as configured).
  pool,

  /// A GitHub-hosted runner, for this dispatch only.
  hosted,

  /// This machine, with the repo's `.workpulse/deploy.yml` (#53).
  laptop,

  /// A runner host over SSH, in a throwaway container, with the repo's
  /// `.workpulse/deploy.yml`: no GitHub Actions involved.
  host,
}

/// What CI says about a commit (its workflow runs other than deploys).
enum CiState {
  /// No runs for the commit.
  none,
  running,
  passed,
  failed;

  /// The overall state of a commit's runs: failed if any ended without
  /// passing ([RunConclusion.passes]), else running if any is still going,
  /// else passed.
  static CiState of(Iterable<WorkflowRun> runs) {
    if (runs.isEmpty) return none;
    if (runs.any((r) => !r.isActive && !(r.conclusion?.passes ?? false))) return failed;
    if (runs.any((r) => r.isActive)) return running;
    return passed;
  }
}

/// The commit a branch, tag or SHA points at, and what its checks say.
@immutable
class RefHead {
  const RefHead({
    required this.ref,
    required this.sha,
    required this.message,
    this.checks = BoardChecks.none,
  });

  /// What the user typed.
  final String ref;
  final String sha;

  /// The commit message's first line.
  final String message;
  final BoardChecks checks;

  CiState get ci => checks.state;

  String get shortSha => sha.length > 7 ? sha.substring(0, 7) : sha;
}

// --- Per-project pipeline settings ----------------------------------------------

/// The CI system a project's pipelines run on.
enum CiProviderKind {
  githubActions,

  /// A value this version doesn't know.
  unknown;

  /// Missing reads as [githubActions] (the only one so far).
  static CiProviderKind parse(Object? v) =>
      v == null ? githubActions : values.firstWhere((k) => k.name == v, orElse: () => unknown);
}

/// Where a project's jobs run.
enum HostMode {
  /// On any capable WorkPulse host: one that serves a class in the project's
  /// [PipelineProject.hostLabels] (all of them by default).
  pool,

  /// Like [pool], but only for the runner classes the user picked in
  /// [PipelineProject.hostLabels] (Settings → Pipelines → Hosts: Labels).
  labels,

  /// Only on [PipelineProject.pinnedHostIds].
  pinned,

  /// On GitHub-hosted runners only (no WorkPulse host).
  hostedOnly;

  static HostMode parse(Object? v) => values.firstWhere((m) => m.name == v, orElse: () => pool);
}

/// Whether a job may fall back to a GitHub-hosted runner when every
/// WorkPulse slot it can use is busy, gated or offline.
@immutable
sealed class OverflowPolicy {
  const OverflowPolicy();

  /// Wait for a WorkPulse slot however long it takes.
  const factory OverflowPolicy.never() = NeverOverflow;

  /// Fall back after waiting [wait].
  const factory OverflowPolicy.afterWait(Duration wait) = OverflowAfterWait;

  /// Fall back as soon as no slot is free.
  const factory OverflowPolicy.always() = AlwaysOverflow;

  /// Fall back once no WorkPulse host has been able to take the project's
  /// jobs for [grace] (wp-agent `overflow.mode: no-host-online`).
  const factory OverflowPolicy.noHostOnline(Duration grace) = NoHostOnlineOverflow;

  /// Whether a job that has waited [waited] for a slot should overflow (for
  /// [NoHostOnlineOverflow]: whether hosts that have been offline for
  /// [waited] should).
  bool shouldOverflow(Duration waited);

  Map<String, Object?> toJson();

  /// Unknown or missing kinds read as [NeverOverflow] (the safe choice:
  /// nothing leaves the user's machines unasked). Also reads the wp-agent
  /// config spelling (`mode`: `off` / `wait` / `no-host-online`, with
  /// `waitMinutes`).
  factory OverflowPolicy.fromJson(Map<String, Object?> j) {
    final wait = Duration(seconds: _int(j['waitSeconds']) ?? (_int(j['waitMinutes']) ?? 0) * 60);
    return switch (j['kind'] ?? j['mode']) {
      'always' => const AlwaysOverflow(),
      'afterWait' || 'wait' || 'wait-over-n-min' => OverflowAfterWait(wait),
      'noHostOnline' || 'no-host-online' => NoHostOnlineOverflow(
        j.containsKey('graceSeconds') ? Duration(seconds: _int(j['graceSeconds']) ?? 0) : wait,
      ),
      _ => const NeverOverflow(),
    };
  }
}

final class NeverOverflow extends OverflowPolicy {
  const NeverOverflow();
  @override
  bool shouldOverflow(Duration waited) => false;
  @override
  Map<String, Object?> toJson() => {'kind': 'never'};
  @override
  bool operator ==(Object other) => other is NeverOverflow;
  @override
  int get hashCode => (NeverOverflow).hashCode;
}

final class OverflowAfterWait extends OverflowPolicy {
  const OverflowAfterWait(this.wait);
  final Duration wait;
  @override
  bool shouldOverflow(Duration waited) => waited >= wait;
  @override
  Map<String, Object?> toJson() => {'kind': 'afterWait', 'waitSeconds': wait.inSeconds};
  @override
  bool operator ==(Object other) => other is OverflowAfterWait && other.wait == wait;
  @override
  int get hashCode => Object.hash(OverflowAfterWait, wait);
}

final class AlwaysOverflow extends OverflowPolicy {
  const AlwaysOverflow();
  @override
  bool shouldOverflow(Duration waited) => true;
  @override
  Map<String, Object?> toJson() => {'kind': 'always'};
  @override
  bool operator ==(Object other) => other is AlwaysOverflow;
  @override
  int get hashCode => (AlwaysOverflow).hashCode;
}

final class NoHostOnlineOverflow extends OverflowPolicy {
  const NoHostOnlineOverflow(this.grace);
  final Duration grace;
  @override
  bool shouldOverflow(Duration waited) => waited >= grace;
  @override
  Map<String, Object?> toJson() => {'kind': 'noHostOnline', 'graceSeconds': grace.inSeconds};
  @override
  bool operator ==(Object other) => other is NoHostOnlineOverflow && other.grace == grace;
  @override
  int get hashCode => Object.hash(NoHostOnlineOverflow, grace);
}

/// How a host orders the jobs waiting for its slots (across projects).
@immutable
class QueuePolicy {
  const QueuePolicy({this.classPriority = const ['wp-deploy', 'wp-ci'], this.maxQueued});

  /// Runner classes, highest priority first: deploys go before CI by
  /// default. Classes not listed come last.
  final List<String> classPriority;

  /// Jobs beyond this many wait on GitHub instead of in the host's queue
  /// (or overflow); null: no limit.
  final int? maxQueued;

  /// Lower is sooner.
  int priorityOf(String runnerClass) {
    final i = classPriority.indexOf(runnerClass);
    return i < 0 ? classPriority.length : i;
  }

  /// Orders queued jobs: by class priority, then oldest first.
  int compare(QueuedJob a, QueuedJob b) {
    final byClass = priorityOf(a.runnerClass).compareTo(priorityOf(b.runnerClass));
    return byClass != 0 ? byClass : a.queuedAt.compareTo(b.queuedAt);
  }

  Map<String, Object?> toJson() => {'classPriority': classPriority, 'maxQueued': ?maxQueued};

  factory QueuePolicy.fromJson(Map<String, Object?> j) => QueuePolicy(
    classPriority: j.containsKey('classPriority')
        ? [for (final c in _list(j['classPriority'])) ?_string(c)]
        : const QueuePolicy().classPriority,
    maxQueued: _int(j['maxQueued']),
  );
}

/// A WorkPulse project's pipeline settings: where its CI and deploy jobs run.
@immutable
class PipelineProject {
  const PipelineProject({
    required this.projectId,
    required this.repo,
    this.enabled = false,
    this.provider = CiProviderKind.githubActions,
    this.hostMode = HostMode.pool,
    this.hostLabels = const ['wp-ci', 'wp-deploy'],
    this.pinnedHostIds = const [],
    this.maxParallel = 1,
    this.overflow = const OverflowPolicy.never(),
    this.overflowMinutesReserve,
  });

  /// The `Project.id` it belongs to.
  final String projectId;

  /// The repo whose workflows run (a combined project has one per repo).
  final RepoRef repo;

  /// Opted into pipelines (Settings → Pipelines). Off until the user turns it on.
  final bool enabled;
  final CiProviderKind provider;
  final HostMode hostMode;

  /// The runner classes its workflows ask for (`runs-on`), e.g. `wp-ci`.
  final List<String> hostLabels;

  /// The hosts it may run on with [HostMode.pinned].
  final List<String> pinnedHostIds;

  /// At most this many of its jobs run at once across all hosts.
  final int maxParallel;
  final OverflowPolicy overflow;

  /// Overflow stops while this many hosted minutes or fewer are left. Null
  /// until edited in WorkPulse (#60): the hosts keep their own overflow
  /// settings while [overflow] is never; once set, WorkPulse writes the
  /// repo's whole `overflow` block.
  final int? overflowMinutesReserve;

  PipelineProject copyWith({
    bool? enabled,
    CiProviderKind? provider,
    HostMode? hostMode,
    List<String>? hostLabels,
    List<String>? pinnedHostIds,
    int? maxParallel,
    OverflowPolicy? overflow,
    int? Function()? overflowMinutesReserve,
  }) => PipelineProject(
    projectId: projectId,
    repo: repo,
    enabled: enabled ?? this.enabled,
    provider: provider ?? this.provider,
    hostMode: hostMode ?? this.hostMode,
    hostLabels: hostLabels ?? this.hostLabels,
    pinnedHostIds: pinnedHostIds ?? this.pinnedHostIds,
    maxParallel: maxParallel ?? this.maxParallel,
    overflow: overflow ?? this.overflow,
    overflowMinutesReserve: overflowMinutesReserve == null
        ? this.overflowMinutesReserve
        : overflowMinutesReserve(),
  );

  Map<String, Object?> toJson() => {
    'projectId': projectId,
    'repo': repo.fullName,
    'enabled': enabled,
    'provider': provider.name,
    'hostMode': hostMode.name,
    'hostLabels': hostLabels,
    'pinnedHostIds': pinnedHostIds,
    'maxParallel': maxParallel,
    'overflow': {...overflow.toJson(), 'minutesReserve': ?overflowMinutesReserve},
  };

  factory PipelineProject.fromJson(Map<String, Object?> j) => PipelineProject(
    projectId: _requiredString(j, 'projectId'),
    repo: RepoRef.parse(_string(j['repo'])) ?? (throw FormatException('Missing or invalid "repo"', j)),
    enabled: j['enabled'] == true,
    provider: CiProviderKind.parse(j['provider']),
    hostMode: HostMode.parse(j['hostMode']),
    hostLabels: [for (final l in _list(j['hostLabels'])) ?_string(l)],
    pinnedHostIds: [for (final h in _list(j['pinnedHostIds'])) ?_string(h)],
    maxParallel: _int(j['maxParallel']) ?? 1,
    overflow: OverflowPolicy.fromJson(_map(j['overflow'])),
    overflowMinutesReserve: _int(_map(j['overflow'])['minutesReserve']),
  );
}

/// A repo's `.workpulse/deploy.yml`: how to check and deploy it without
/// GitHub Actions (docs/pipelines/deploy-contract.md).
///
/// ```yaml
/// version: 2
/// checks:
///   - name: Test
///     run: make test
/// command: ./scripts/deploy.sh
/// environments: [staging, prod]
/// env: [DATABASE_URL, API_KEY]
/// publish:
///   - kind: github-release
/// ```
///
/// Version 1 files (no `checks`, no `publish`) still load.
@immutable
class DeployRecipe {
  const DeployRecipe({
    required this.command,
    required this.environments,
    this.env = const [],
    this.checks = const [],
    this.publish = const [],
    this.schemaVersion = latestVersion,
    this.origin,
  });

  /// Where it was read from, for display (`owner/repo on GitHub (main)`, a
  /// local path); null when unknown. Not part of the file.
  final String? origin;

  /// This recipe, read from [where].
  DeployRecipe withOrigin(String where) => DeployRecipe(
    command: command,
    environments: environments,
    env: env,
    checks: checks,
    publish: publish,
    schemaVersion: schemaVersion,
    origin: where,
  );

  /// The newest schema version this app writes.
  static const latestVersion = 2;
  static const versions = {1, 2};
  static final envNamePattern = RegExp(r'^[A-Z_][A-Z0-9_]*$');

  /// The file's `version` (1 or 2).
  final int schemaVersion;

  /// Run with `bash -c` from the repo root, with `DEPLOY_ENV` and
  /// `DEPLOY_REF` set (docs/pipelines/deploy-contract.md).
  final String command;

  /// The environments it may deploy to.
  final List<VaultEnv> environments;

  /// Names of the environment variables it needs; values come from the
  /// vault, never from the file.
  final List<String> env;

  /// Run in order before a deploy that doesn't go through GitHub Actions;
  /// every one must exit 0 (version 2).
  final List<RecipeCheck> checks;

  /// What the repo publishes, for the Release board (version 2).
  final List<PublishTarget> publish;

  bool allows(VaultEnv environment) => environments.contains(environment);

  Map<String, Object?> toJson() => {
    'version': schemaVersion,
    if (checks.isNotEmpty) 'checks': [for (final c in checks) c.toJson()],
    'command': command,
    'environments': [for (final e in environments) e.name],
    'env': env,
    if (publish.isNotEmpty) 'publish': [for (final p in publish) p.toJson()],
  };

  /// Throws a [FormatException] saying what's wrong with the file; its
  /// message starts with [file].
  factory DeployRecipe.fromJson(Map<String, Object?> j, {String file = 'deploy.yml'}) {
    final version = j['version'];
    if (version is! int || !versions.contains(version)) {
      throw FormatException('$file: "version" must be 1 or 2, got $version');
    }
    if (version == 1) {
      for (final k in ['checks', 'publish']) {
        if (j.containsKey(k)) throw FormatException('$file: "$k" needs "version: 2"');
      }
    }
    final command = j['command'];
    if (command is! String || command.trim().isEmpty) {
      throw FormatException('$file: "command" must be a non-empty string');
    }
    final envs = j['environments'];
    if (envs is! List || envs.isEmpty) {
      throw FormatException('$file: "environments" must list staging and/or prod');
    }
    final environments = <VaultEnv>[];
    for (final e in envs) {
      final env = switch (e) {
        'staging' => VaultEnv.staging,
        'prod' => VaultEnv.prod,
        _ => throw FormatException('$file: unknown environment "$e" (use staging or prod)'),
      };
      if (!environments.contains(env)) environments.add(env);
    }
    final names = j['env'] ?? const <Object?>[];
    if (names is! List) throw FormatException('$file: "env" must be a list of names');
    final env = <String>[];
    for (final n in names) {
      if (n is! String || !envNamePattern.hasMatch(n)) {
        throw FormatException('$file: "$n" is not a valid variable name (A-Z, 0-9, _)');
      }
      if (env.contains(n)) throw FormatException('$file: "$n" is listed twice');
      env.add(n);
    }
    final rawChecks = j['checks'] ?? const <Object?>[];
    if (rawChecks is! List) throw FormatException('$file: "checks" must be a list of {name, run}');
    final checks = <RecipeCheck>[];
    for (final (i, c) in rawChecks.indexed) {
      final check = RecipeCheck.fromJson(c, file: file, index: i);
      if (checks.any((x) => x.name == check.name)) {
        throw FormatException('$file: check "${check.name}" is listed twice');
      }
      checks.add(check);
    }
    final rawPublish = j['publish'] ?? const <Object?>[];
    if (rawPublish is! List) throw FormatException('$file: "publish" must be a list of {kind, …}');
    final publish = [
      for (final (i, p) in rawPublish.indexed) PublishTarget.fromJson(p, file: file, index: i),
    ];
    for (final p in publish) {
      if (p.secret case final s? when !env.contains(s) && !envNamePattern.hasMatch(s)) {
        throw FormatException('$file: publish secret "$s" is not a valid variable name');
      }
    }
    return DeployRecipe(
      command: command.trim(),
      environments: environments,
      env: env,
      checks: checks,
      publish: publish,
      schemaVersion: version,
    );
  }
}

/// One step of a recipe's `checks:` (lint, test, build …).
@immutable
class RecipeCheck {
  const RecipeCheck({required this.name, required this.run});

  /// Shown in the app and in the `workpulse/checks` commit status.
  final String name;

  /// Run with `bash -c` from the repo root.
  final String run;

  Map<String, Object?> toJson() => {'name': name, 'run': run};

  factory RecipeCheck.fromJson(Object? j, {required String file, required int index}) {
    final at = '$file: checks[${index + 1}]';
    if (j is! Map) throw FormatException('$at must have "name" and "run"');
    for (final k in j.keys) {
      if (k != 'name' && k != 'run') throw FormatException('$at: unknown key "$k" (use name, run)');
    }
    final name = j['name'];
    final run = j['run'];
    if (name is! String || name.trim().isEmpty) {
      throw FormatException('$at: "name" must be a non-empty string');
    }
    if (run is! String || run.trim().isEmpty) throw FormatException('$at: "run" must be a non-empty string');
    return RecipeCheck(name: name.trim(), run: run.trim());
  }

  @override
  bool operator ==(Object other) => other is RecipeCheck && other.name == name && other.run == run;

  @override
  int get hashCode => Object.hash(name, run);
}

/// Where a repo publishes its versions (a recipe's `publish:`).
enum PublishKind {
  githubRelease('github-release', 'GitHub release'),
  docker('docker', 'Docker image'),
  npm('npm', 'npm'),
  pub('pub', 'pub.dev'),
  pypi('pypi', 'PyPI'),
  play('play', 'Google Play'),
  appstore('appstore', 'App Store');

  const PublishKind(this.key, this.label);

  /// The value of `kind:` in the recipe.
  final String key;
  final String label;

  static PublishKind? parse(Object? v) => values.where((k) => k.key == v).firstOrNull;

  /// Kinds that need a [PublishTarget.package] (npm, pub, PyPI, Play).
  bool get needsPackage => this == npm || this == pub || this == pypi || this == play;

  /// Store kinds, shown in the Store column.
  bool get isStore => this == play || this == appstore;
}

/// One entry of a recipe's `publish:`.
@immutable
class PublishTarget {
  const PublishTarget({required this.kind, this.image, this.package, this.track, this.bundleId, this.secret});

  final PublishKind kind;

  /// `docker`: `ghcr.io/owner/name`, `docker.io/owner/name` or `owner/name`.
  final String? image;

  /// `npm` / `pub` / `pypi`: the package name; `play`: the application id.
  final String? package;

  /// `play`: the track to show (default `production`).
  final String? track;

  /// `appstore`: the app's bundle id.
  final String? bundleId;

  /// The name of a deploy secret (bound to a vault entry for prod) holding
  /// the credential: a Play service account JSON, an App Store Connect key
  /// (`issuerId:keyId:` then the .p8 PEM), or a registry token.
  final String? secret;

  /// What the board shows as the target's name.
  String get label => switch (kind) {
    PublishKind.githubRelease => 'GitHub release',
    PublishKind.docker => image ?? 'image',
    PublishKind.appstore => bundleId ?? 'App Store',
    _ => package ?? kind.label,
  };

  static const _keys = {'kind', 'image', 'package', 'track', 'bundleId', 'secret'};

  Map<String, Object?> toJson() => {
    'kind': kind.key,
    'image': ?image,
    'package': ?package,
    'track': ?track,
    'bundleId': ?bundleId,
    'secret': ?secret,
  };

  factory PublishTarget.fromJson(Object? j, {required String file, required int index}) {
    final at = '$file: publish[${index + 1}]';
    if (j is! Map) throw FormatException('$at must have a "kind"');
    for (final k in j.keys) {
      if (!_keys.contains(k)) throw FormatException('$at: unknown key "$k" (use ${_keys.join(', ')})');
    }
    final kind = PublishKind.parse(j['kind']);
    if (kind == null) {
      throw FormatException(
        '$at: unknown kind "${j['kind']}" (use ${PublishKind.values.map((k) => k.key).join(', ')})',
      );
    }
    String? text(String key) {
      final v = j[key];
      if (v == null) return null;
      if (v is! String || v.trim().isEmpty) throw FormatException('$at: "$key" must be a non-empty string');
      return v.trim();
    }

    final t = PublishTarget(
      kind: kind,
      image: text('image'),
      package: text('package'),
      track: text('track'),
      bundleId: text('bundleId'),
      secret: text('secret'),
    );
    if (kind == PublishKind.docker && t.image == null) throw FormatException('$at: docker needs "image"');
    if (kind.needsPackage && t.package == null) throw FormatException('$at: ${kind.key} needs "package"');
    if (kind == PublishKind.appstore && t.bundleId == null) {
      throw FormatException('$at: appstore needs "bundleId"');
    }
    if (kind.isStore && t.secret == null) {
      throw FormatException('$at: ${kind.key} needs "secret" (the deploy secret holding its API key)');
    }
    return t;
  }

  @override
  bool operator ==(Object other) =>
      other is PublishTarget &&
      other.kind == kind &&
      other.image == image &&
      other.package == package &&
      other.track == track &&
      other.bundleId == bundleId &&
      other.secret == secret;

  @override
  int get hashCode => Object.hash(kind, image, package, track, bundleId, secret);
}

/// A server profile field that can supply a deploy variable.
enum ServerSecretField {
  host('host'),
  user('SSH user'),
  port('port'),
  key('SSH key');

  const ServerSecretField(this.label);
  final String label;

  static ServerSecretField? parse(String v) => values.where((f) => f.name == v).firstOrNull;

  /// The field a variable named [envVar] most likely wants; null when the
  /// name doesn't say (`DEPLOY_HOST` → host, `DEPLOY_SSH_KEY` → key).
  static ServerSecretField? guess(String envVar) {
    final n = envVar.toUpperCase();
    if (n.contains('SSH_KEY') || n.contains('PRIVATE_KEY') || n.endsWith('_KEY') && n.contains('DEPLOY')) {
      return key;
    }
    if (n.endsWith('PORT')) return port;
    if (n.endsWith('USER') || n.endsWith('USERNAME')) return user;
    if (n.endsWith('HOST') || n.endsWith('HOSTNAME') || n.endsWith('SERVER')) return host;
    return null;
  }
}

/// What supplies [envVar] when [projectId] deploys to [environment] from
/// this machine: a vault entry, or a field of a server profile (Servers).
/// Only ids are kept (like `ServerProfile.vaultRef`); values are read at
/// deploy time, so editing the entry or the server updates the deploy.
@immutable
class DeploySecretBinding {
  const DeploySecretBinding({
    required this.projectId,
    required this.environment,
    required this.envVar,
    required this.vaultEntryId,
  });

  /// Binds [envVar] to [field] of the server profile [serverId].
  DeploySecretBinding.server({
    required String projectId,
    required VaultEnv environment,
    required String envVar,
    required String serverId,
    required ServerSecretField field,
  }) : this(
         projectId: projectId,
         environment: environment,
         envVar: envVar,
         vaultEntryId: '$serverPrefix$serverId/${field.name}',
       );

  /// Marks a server binding in [vaultEntryId] (stored in the same column).
  static const serverPrefix = 'server:';

  /// The server profile and field this binding reads; null for a vault entry.
  ({String serverId, ServerSecretField field})? get server => parseServerSource(vaultEntryId);

  static ({String serverId, ServerSecretField field})? parseServerSource(String source) {
    if (!source.startsWith(serverPrefix)) return null;
    final rest = source.substring(serverPrefix.length);
    final slash = rest.lastIndexOf('/');
    if (slash <= 0) return null;
    final field = ServerSecretField.parse(rest.substring(slash + 1));
    return field == null ? null : (serverId: rest.substring(0, slash), field: field);
  }

  final String projectId;

  /// `staging` or `prod`; WorkPulse never deploys `dev`.
  final VaultEnv environment;

  /// A name from the recipe's `env` ([DeployRecipe.envNamePattern]).
  final String envVar;
  final String vaultEntryId;

  @override
  bool operator ==(Object other) =>
      other is DeploySecretBinding &&
      other.projectId == projectId &&
      other.environment == environment &&
      other.envVar == envVar &&
      other.vaultEntryId == vaultEntryId;

  @override
  int get hashCode => Object.hash(projectId, environment, envVar, vaultEntryId);

  @override
  String toString() => 'DeploySecretBinding($projectId/${environment.name}/$envVar → $vaultEntryId)';
}

/// What a server binding for [envVar] reads from [server] (null: deleted):
/// the value itself, or for the SSH key the vault entry holding it.
AppResult<({String? value, String? vaultEntryId})> resolveServerBinding(
  String envVar,
  ServerProfile? server,
  ServerSecretField field,
) {
  if (server == null) {
    return Err(
      VaultFailure('The server profile bound to $envVar was deleted: bind it again in Settings → Pipelines'),
    );
  }
  return switch (field) {
    ServerSecretField.host => Ok((value: server.host, vaultEntryId: null)),
    ServerSecretField.user => Ok((value: server.user, vaultEntryId: null)),
    ServerSecretField.port => Ok((value: '${server.port}', vaultEntryId: null)),
    ServerSecretField.key when server.authKind != SshAuthKind.key => Err(
      VaultFailure('${server.name} signs in with a password, so it has no SSH key for $envVar'),
    ),
    ServerSecretField.key => Ok((value: null, vaultEntryId: server.vaultRef)),
  };
}

// --- Runner hosts (wp-agent status.json) ----------------------------------------

/// A host is offline when its agent hasn't written `status.json` for this long.
const kHostStaleAfter = Duration(minutes: 2);

/// What a host's machine offers (`status.json` → `capability`).
@immutable
class HostCapability {
  const HostCapability({
    this.cpus = 0,
    this.memoryMb = 0,
    this.arch = '',
    this.os = '',
    this.classes = const [],
    this.diskFreeGb,
    this.diskTotalGb,
  });
  final int cpus;
  final int memoryMb;
  final String arch;
  final String os;

  /// Free space on the host's Docker data root, in GiB; null when unknown.
  final double? diskFreeGb;

  /// The runner classes it serves.
  final List<String> classes;

  /// Size of the disk jobs run on; null when the agent doesn't report it.
  final double? diskTotalGb;

  factory HostCapability.fromJson(Map<String, Object?> j) => HostCapability(
    cpus: _int(j['cpus']) ?? 0,
    memoryMb: _int(j['memoryMb']) ?? 0,
    arch: _string(j['arch']) ?? '',
    os: _string(j['os']) ?? '',
    classes: [for (final c in _list(j['classes'])) ?_string(c)],
    diskFreeGb: _double(j['diskFreeGb']),
    diskTotalGb: _double(j['diskTotalGb']),
  );
}

/// A host's load (`status.json` → `load`); each value null when unknown.
@immutable
class HostLoad {
  const HostLoad({this.load1, this.cpuPercent, this.memoryUsedPercent, this.diskFreeGb});
  final double? load1;
  final double? cpuPercent;
  final double? memoryUsedPercent;

  /// Free GiB on the Docker data root; null when the agent doesn't report it.
  final double? diskFreeGb;

  factory HostLoad.fromJson(Map<String, Object?> j) => HostLoad(
    load1: _double(j['load1']),
    cpuPercent: _double(j['cpuPercent']),
    memoryUsedPercent: _double(j['memoryUsedPercent']),
    diskFreeGb: _double(j['diskFreeGb']),
  );
}

/// How many jobs a host runs at once (`status.json` → `capacity`); written by
/// agents with config schema 2, absent before.
@immutable
class HostCapacity {
  const HostCapacity({
    this.slotsMode = SlotsMode.fixed,
    this.slotLimit,
    this.activeSlots = 0,
    this.cpusPerJob,
    this.memoryMbPerJob,
  });

  final SlotsMode slotsMode;

  /// Jobs the host runs at once; null = every configured slot.
  final int? slotLimit;

  /// Runner + dind pairs that exist right now.
  final int activeSlots;

  /// The `--cpus` / `--memory` of each job's containers; null = unlimited.
  final double? cpusPerJob;
  final int? memoryMbPerJob;

  factory HostCapacity.fromJson(Map<String, Object?> j) => HostCapacity(
    slotsMode: j['slotsMode'] == 'auto' ? SlotsMode.auto : SlotsMode.fixed,
    slotLimit: _int(j['slotLimit']),
    activeSlots: _int(j['activeSlots']) ?? 0,
    cpusPerJob: _double(j['cpusPerJob']),
    memoryMbPerJob: _int(j['memoryMbPerJob']),
  );
}

enum RunnerState {
  starting,
  idle,
  busy,
  restarting,
  error,
  stopped,

  /// A value this version doesn't know.
  unknown;

  static RunnerState parse(Object? v) => values.firstWhere((s) => s.name == v, orElse: () => unknown);
}

/// One runner slot on a host (`status.json` → `runners[]`).
@immutable
class HostRunner {
  const HostRunner({
    required this.name,
    required this.slotId,
    required this.repo,
    required this.runnerClass,
    required this.state,
    this.since,
    this.jobsCompleted = 0,
    this.lastError,
    this.priorityClass,
    this.jobId,
    this.jobName,
    this.startedAt,
  });

  /// GitHub runner name, `<namePrefix>-<repoName>-<class>-<n>`.
  final String name;

  /// `<repoName>-<class>-<n>`; containers are `runner-<slotId>`, `dind-<slotId>`.
  final String slotId;

  /// `owner/name`.
  final String repo;
  final String runnerClass;
  final RunnerState state;
  final DateTime? since;
  final int jobsCompleted;
  final String? lastError;

  /// Priority dispatch: the class (`staging-deploy`, `ci-pr` …) and the
  /// queued job it was registered for, and when. GitHub may hand it another
  /// queued job of the same repo and label. Null with simple dispatch.
  final String? priorityClass;
  final int? jobId;
  final String? jobName;
  final DateTime? startedAt;

  factory HostRunner.fromJson(Map<String, Object?> j) => HostRunner(
    name: _string(j['name']) ?? '',
    slotId: _string(j['slotId']) ?? '',
    repo: _string(j['repo']) ?? '',
    runnerClass: _string(j['class']) ?? '',
    state: RunnerState.parse(j['state']),
    since: _date(j['since']),
    jobsCompleted: _int(j['jobsCompleted']) ?? 0,
    lastError: _string(j['lastError']),
    priorityClass: _string(j['priorityClass']),
    jobId: _int(_map(j['job'])['id']),
    jobName: _string(_map(j['job'])['name']),
    startedAt: _date(j['startedAt']),
  );
}

/// A job waiting for one of a host's slots (`status.json` → `queuedJobs[]`).
@immutable
class QueuedJob {
  const QueuedJob({
    required this.repo,
    required this.runId,
    required this.jobId,
    required this.name,
    required this.runnerClass,
    required this.queuedAt,
    this.priorityClass,
    this.dispatched = false,
    this.reason,
  });
  final String repo;
  final int runId;
  final int jobId;
  final String name;

  /// The runner class label it needs (`wp-ci`, `wp-deploy`).
  final String runnerClass;
  final DateTime queuedAt;

  /// Priority dispatch: `prod-deploy`, `staging-deploy`, `ci-main`, `ci-pr`
  /// or `other`; null from agents without it.
  final String? priorityClass;

  /// A runner is registered / starting for it.
  final bool dispatched;

  /// Why it still waits (`no free slot` …).
  final String? reason;

  /// How long it has waited by [now].
  Duration waited(DateTime now) => now.difference(queuedAt);

  factory QueuedJob.fromJson(Map<String, Object?> j) => QueuedJob(
    repo: _string(j['repo']) ?? '',
    runId: _int(j['runId']) ?? 0,
    jobId: _int(j['jobId']) ?? 0,
    name: _string(j['name']) ?? '',
    runnerClass: _string(j['class']) ?? '',
    queuedAt: _requiredDate(j, 'queuedAt'),
    priorityClass: _string(j['priority']),
    dispatched: j['dispatched'] == true,
    reason: _string(j['reason']),
  );
}

/// A repo the agent won't serve, and why (`status.json` → `refusedRepos[]`).
@immutable
class RefusedRepo {
  const RefusedRepo({required this.repo, required this.reason});
  final String repo;
  final String reason;
}

/// A recent agent error (`status.json` → `errors[]`).
@immutable
class HostError {
  const HostError({required this.at, required this.message});
  final DateTime? at;
  final String message;
}

/// How a host looks right now.
enum HostHealth {
  /// Fresh status and accepting work.
  online,

  /// Fresh status but not taking new jobs ([HostStatus.gate]).
  gated,

  /// No fresh status (agent down, machine off or unreachable).
  offline,
}

/// What a host's agent last wrote to `~/.local/state/workpulse-agent/status.json`.
@immutable
class HostStatus {
  const HostStatus({
    required this.hostId,
    required this.hostName,
    required this.updatedAt,
    this.schemaVersion = 1,
    this.agentVersion,
    this.appliedConfigVersion,
    this.startedAt,
    this.capability = const HostCapability(),
    this.load = const HostLoad(),
    this.gate,
    this.capacity,
    this.slots = const {},
    this.runners = const [],
    this.queuedJobs = const [],
    this.refusedRepos = const [],
    this.errors = const [],
    this.dispatch = 'simple',
    this.classSlots = const [],
    this.lastError,
    this.draining = false,
  });

  static const supportedSchema = 1;

  /// The agent registers no new runners; busy ones finish their job (config
  /// `draining: true`, set from WorkPulse's Drain / Disable).
  final bool draining;

  /// `simple` (every configured slot kept alive) or `priority` (runners
  /// registered per queued job, see `planDispatch`). Missing = `simple`.
  final String dispatch;

  /// Priority dispatch: slots per class, highest priority first.
  final List<ClassSlots> classSlots;

  /// The agent's most recent error, if any (also the last of [errors]).
  final String? lastError;

  bool get isPriorityDispatch => dispatch == 'priority';

  final int schemaVersion;
  final String hostId;
  final String hostName;
  final String? agentVersion;

  /// The `configVersion` of the config.json the agent is running.
  final int? appliedConfigVersion;

  /// When the agent last wrote the file.
  final DateTime updatedAt;
  final DateTime? startedAt;
  final HostCapability capability;
  final HostLoad load;

  /// Why the host isn't taking new jobs (`memory 92% > 85%`); null when it is.
  final String? gate;

  /// Slot sizing; null for agents without auto capacity.
  final HostCapacity? capacity;

  /// Runner class → configured slots (summed across repos).
  final Map<String, int> slots;
  final List<HostRunner> runners;
  final List<QueuedJob> queuedJobs;
  final List<RefusedRepo> refusedRepos;
  final List<HostError> errors;

  DateTime get lastSeen => updatedAt;

  /// Whether the agent wrote within [staleAfter] of [now].
  bool isFresh(DateTime now, {Duration staleAfter = kHostStaleAfter}) =>
      now.difference(updatedAt) <= staleAfter;

  HostHealth health(DateTime now, {Duration staleAfter = kHostStaleAfter}) =>
      !isFresh(now, staleAfter: staleAfter)
      ? HostHealth.offline
      : gate != null
      ? HostHealth.gated
      : HostHealth.online;

  /// Whether the agent runs the config with [configVersion] (false: an edit
  /// hasn't been picked up yet).
  bool isApplied(int configVersion) => appliedConfigVersion == configVersion;

  List<HostRunner> runnersOf(String runnerClass) =>
      runners.where((r) => r.runnerClass == runnerClass).toList();

  int busySlots(String runnerClass) =>
      runnersOf(runnerClass).where((r) => r.state == RunnerState.busy).length;

  int idleSlots(String runnerClass) =>
      runnersOf(runnerClass).where((r) => r.state == RunnerState.idle).length;

  List<QueuedJob> queuedOf(String runnerClass) =>
      queuedJobs.where((q) => q.runnerClass == runnerClass).toList();

  HostStatus copyWith({
    DateTime? updatedAt,
    String? Function()? gate,
    List<HostRunner>? runners,
    List<QueuedJob>? queuedJobs,
  }) => HostStatus(
    schemaVersion: schemaVersion,
    hostId: hostId,
    hostName: hostName,
    agentVersion: agentVersion,
    appliedConfigVersion: appliedConfigVersion,
    updatedAt: updatedAt ?? this.updatedAt,
    startedAt: startedAt,
    capability: capability,
    load: load,
    gate: gate == null ? this.gate : gate(),
    capacity: capacity,
    slots: slots,
    runners: runners ?? this.runners,
    queuedJobs: queuedJobs ?? this.queuedJobs,
    refusedRepos: refusedRepos,
    errors: errors,
    dispatch: dispatch,
    classSlots: classSlots,
    lastError: lastError,
    draining: draining,
  );

  /// Parses `status.json`. Unknown fields are ignored and missing optional
  /// ones default; throws a [FormatException] without `hostId` or
  /// `updatedAt`, or for another `schemaVersion`.
  factory HostStatus.fromJson(Map<String, Object?> j) {
    final schema = _int(j['schemaVersion']) ?? supportedSchema;
    if (schema != supportedSchema) {
      throw FormatException(
        'status.json: schemaVersion $schema is not supported (expected $supportedSchema)',
      );
    }
    final hostId = _requiredString(j, 'hostId');
    final gate = _string(j['gate']);
    return HostStatus(
      schemaVersion: schema,
      hostId: hostId,
      hostName: _string(j['hostName']) ?? hostId,
      agentVersion: _string(j['agentVersion']),
      appliedConfigVersion: _int(j['appliedConfigVersion']),
      updatedAt: _requiredDate(j, 'updatedAt'),
      startedAt: _date(j['startedAt']),
      capability: HostCapability.fromJson(_map(j['capability'])),
      load: HostLoad.fromJson(_map(j['load'])),
      gate: gate == null || gate.isEmpty ? null : gate,
      capacity: j['capacity'] is Map<String, Object?> ? HostCapacity.fromJson(_map(j['capacity'])) : null,
      slots: {
        for (final e in _map(j['slots']).entries)
          if (e.value is num) e.key: (e.value! as num).toInt(),
      },
      runners: [for (final r in _list(j['runners'])) HostRunner.fromJson(_map(r))],
      queuedJobs: [
        for (final q in _list(j['queuedJobs']))
          if (_date(_map(q)['queuedAt']) != null) QueuedJob.fromJson(_map(q)),
      ],
      refusedRepos: [
        for (final r in _list(j['refusedRepos']))
          RefusedRepo(repo: _string(_map(r)['repo']) ?? '', reason: _string(_map(r)['reason']) ?? ''),
      ],
      errors: [
        for (final e in _list(j['errors']))
          HostError(at: _date(_map(e)['at']), message: _string(_map(e)['message']) ?? ''),
      ],
      dispatch: _string(j['dispatch']) ?? 'simple',
      classSlots: [for (final c in _list(j['classSlots'])) ClassSlots.fromJson(_map(c))],
      lastError: _string(j['lastError']),
      draining: j['draining'] == true,
    );
  }
}

/// A machine that runs WorkPulse runners (through `wp-agent`).
@immutable
class RunnerHost {
  const RunnerHost({
    required this.id,
    required this.name,
    this.serverId,
    this.status,
    this.readError,
    this.offline = false,
    this.labels = const ['wp-ci', 'wp-deploy'],
    this.probe,
    this.enabled = true,
    this.draining = false,
    this.configVersion,
    this.hasRunnerPat = false,
    this.activity,
    this.settings,
    this.configPushPending = false,
    this.configPushError,
  });

  /// WorkPulse's id for the host (the agent's `hostId` for the samples).
  final String id;
  final String name;

  /// The `ServerProfile` WorkPulse reads it over; null: this machine.
  final String? serverId;

  /// Its last `status.json`; null if never read.
  final HostStatus? status;

  /// Why the last read of `status.json` failed (shown on the host card).
  final String? readError;

  /// Known to be down even if [status] is recent: the agent is stopped, or
  /// several reads in a row failed.
  final bool offline;

  /// The runner classes it serves.
  final List<String> labels;

  /// What the host offered when it was added (cores, RAM, disk).
  final RunnerHostProbe? probe;

  /// False after Disable: drained on the host, and WorkPulse stops reading
  /// its status until it is enabled again.
  final bool enabled;

  /// Drain was asked for: no new runners, running jobs finish.
  final bool draining;

  /// The `configVersion` WorkPulse last pushed; null if it never did.
  final int? configVersion;

  /// A runner PAT for the host is in the vault (referenced by id only).
  final bool hasRunnerPat;

  /// What WorkPulse is doing on the host right now (`Installing: …`); null
  /// when nothing.
  final String? activity;

  /// Capacity, budgets, thresholds and reserved slots edited in Settings →
  /// Pipelines (#60); null: never edited (its config.json keeps its own).
  final HostSettings? settings;

  /// Saved settings couldn't be pushed (the host was unreachable); WorkPulse
  /// pushes them the next time it reaches the host.
  final bool configPushPending;

  /// Why the last push of saved settings failed for another reason.
  final String? configPushError;

  bool get isLocal => serverId == null;

  /// The agent runs an older version than the one shipped with the app.
  bool get agentOutdated => manage.agentOutdated(status?.agentVersion);

  /// A pushed config the agent hasn't applied yet.
  bool get configPending {
    final v = configVersion, s = status;
    return v != null && s != null && (s.appliedConfigVersion ?? -1) < v;
  }

  HostHealth health(DateTime now, {Duration staleAfter = kHostStaleAfter}) =>
      offline ? HostHealth.offline : status?.health(now, staleAfter: staleAfter) ?? HostHealth.offline;

  bool isOnline(DateTime now, {Duration staleAfter = kHostStaleAfter}) =>
      health(now, staleAfter: staleAfter) != HostHealth.offline;

  RunnerHost copyWith({
    HostStatus? status,
    String? Function()? readError,
    bool? offline,
    bool? enabled,
    bool? draining,
    int? configVersion,
    bool? hasRunnerPat,
    String? Function()? activity,
    HostSettings? settings,
    List<String>? labels,
    bool? configPushPending,
    String? Function()? configPushError,
  }) => RunnerHost(
    id: id,
    name: name,
    serverId: serverId,
    status: status ?? this.status,
    readError: readError == null ? this.readError : readError(),
    offline: offline ?? this.offline,
    labels: labels ?? this.labels,
    probe: probe,
    enabled: enabled ?? this.enabled,
    draining: draining ?? this.draining,
    configVersion: configVersion ?? this.configVersion,
    hasRunnerPat: hasRunnerPat ?? this.hasRunnerPat,
    activity: activity == null ? this.activity : activity(),
    settings: settings ?? this.settings,
    configPushPending: configPushPending ?? this.configPushPending,
    configPushError: configPushError == null ? this.configPushError : configPushError(),
  );
}

/// Where a [RunnerHostProbe] came from.
enum ProbeSource {
  /// `wp-agent --probe` (the agent is installed).
  agent,

  /// `nproc`, `/proc/meminfo` and `df` (no agent yet).
  system,
}

/// What a would-be runner host offers, and how many jobs it could run at once.
@immutable
class RunnerHostProbe {
  const RunnerHostProbe({
    required this.source,
    required this.cpus,
    required this.memoryMb,
    required this.suggestedSlots,
    this.arch = '',
    this.os = '',
    this.diskTotalGb,
    this.diskFreeGb,
    this.diskPath,
    this.load1,
    this.slotLimit,
    this.note,
  });

  final ProbeSource source;
  final int cpus;
  final int memoryMb;
  final String arch;
  final String os;

  /// Of the Docker data root (or the home directory without Docker).
  final double? diskTotalGb;
  final double? diskFreeGb;

  /// Which filesystem the disk numbers are for; null when the agent measured
  /// its Docker data root.
  final String? diskPath;
  final double? load1;

  /// `autoSlots` with the default (or, from the agent, the configured)
  /// capacity rules.
  final int suggestedSlots;

  /// The agent's host-wide limit from its config.json; null = none.
  final int? slotLimit;

  /// Something the probe couldn't measure (e.g. the disk).
  final String? note;

  bool get agentInstalled => source == ProbeSource.agent;
  double get memoryGb => memoryMb / 1024;

  Map<String, Object?> toJson() => {
    'source': source.name,
    'cpus': cpus,
    'memoryMb': memoryMb,
    'arch': arch,
    'os': os,
    'diskTotalGb': ?diskTotalGb,
    'diskFreeGb': ?diskFreeGb,
    'diskPath': ?diskPath,
    'load1': ?load1,
    'suggestedSlots': suggestedSlots,
    'slotLimit': ?slotLimit,
    'note': ?note,
  };

  factory RunnerHostProbe.fromJson(Map<String, Object?> j) => RunnerHostProbe(
    source: j['source'] == 'agent' ? ProbeSource.agent : ProbeSource.system,
    cpus: _int(j['cpus']) ?? 0,
    memoryMb: _int(j['memoryMb']) ?? 0,
    arch: _string(j['arch']) ?? '',
    os: _string(j['os']) ?? '',
    diskTotalGb: _double(j['diskTotalGb']),
    diskFreeGb: _double(j['diskFreeGb']),
    diskPath: _string(j['diskPath']),
    load1: _double(j['load1']),
    suggestedSlots: _int(j['suggestedSlots']) ?? 1,
    slotLimit: _int(j['slotLimit']),
    note: _string(j['note']),
  );

  /// `wp-agent --probe`'s JSON report. Throws a [FormatException] when it
  /// has no CPU count.
  factory RunnerHostProbe.fromAgentReport(Map<String, Object?> j) {
    final cpus = _int(j['cpus']);
    if (cpus == null || cpus <= 0) throw FormatException('wp-agent --probe: no "cpus"', j);
    final memoryMb = _int(j['memoryMb']) ?? 0;
    final disk = _map(j['disk']);
    final capacity = _map(j['capacity']);
    return RunnerHostProbe(
      source: ProbeSource.agent,
      cpus: cpus,
      memoryMb: memoryMb,
      arch: _string(j['arch']) ?? '',
      os: _string(j['os']) ?? '',
      diskTotalGb: _double(disk['totalGb']),
      diskFreeGb: _double(disk['freeGb']),
      load1: _double(_map(j['load'])['load1']),
      suggestedSlots: _int(capacity['autoSlots']) ?? autoSlots(cores: cpus, ramGb: memoryMb / 1024),
      slotLimit: _int(capacity['slotLimit']),
      note: switch (_string(disk['error'])) {
        final e? => "Couldn't measure the Docker disk: $e",
        _ => null,
      },
    );
  }
}

// --- Deploy from this machine ---------------------------------------------------

/// What a deploy from this machine will do, checked before it starts
/// (`LocalDeployer.plan`): the commit, the recipe read at that commit, and
/// which of its variables can be filled from the vault.
@immutable
class LocalDeployPlan {
  const LocalDeployPlan({
    required this.projectId,
    required this.repo,
    required this.localPath,
    required this.environment,
    required this.ref,
    required this.sha,
    required this.recipe,
    this.bindings = const {},
    this.vaultLocked = false,
  });

  final String projectId;
  final RepoRef repo;

  /// The project's local clone (as configured, may start with `~`).
  final String localPath;
  final VaultEnv environment;

  /// What the user asked for (branch, tag or SHA); recorded on GitHub and
  /// passed as `DEPLOY_REF`.
  final String ref;

  /// The commit [ref] resolved to; checked out in a temporary worktree.
  final String sha;

  /// `.workpulse/deploy.yml` as of [sha].
  final DeployRecipe recipe;

  /// Variable name → vault entry id, for the names in `recipe.env` that are
  /// bound for [environment].
  final Map<String, String> bindings;

  /// The vault is locked (only matters when the recipe needs secrets).
  final bool vaultLocked;

  /// The recipe's variables with no vault entry bound for [environment].
  List<String> get missingBindings => [
    for (final n in recipe.env)
      if (!bindings.containsKey(n)) n,
  ];

  bool get needsVault => recipe.env.isNotEmpty;

  /// Why the deploy can't start yet; null when it can.
  String? get blocker {
    final missing = missingBindings;
    if (missing.isNotEmpty) {
      return 'Nothing is bound to ${missing.join(', ')} for ${environment.name} '
          '(Settings → Pipelines → Deploy from this machine — secrets)';
    }
    if (needsVault && vaultLocked) return 'Unlock the vault to deploy from this machine';
    return null;
  }

  bool get canStart => blocker == null;

  String get shortSha => sha.length > 7 ? sha.substring(0, 7) : sha;

  /// Builds a plan from [bindings] (any of the project's; only [environment]'s
  /// are kept). Fails with a message when [recipe] doesn't allow
  /// [environment].
  static LocalDeployPlan of({
    required String projectId,
    required RepoRef repo,
    required String localPath,
    required VaultEnv environment,
    required String ref,
    required String sha,
    required DeployRecipe recipe,
    required Iterable<DeploySecretBinding> bindings,
    required bool vaultUnlocked,
  }) {
    if (!recipe.allows(environment)) {
      throw FormatException(
        "$kDeployRecipePath at $ref doesn't allow ${environment.name} "
        '(it lists ${recipe.environments.map((e) => e.name).join(', ')})',
      );
    }
    return LocalDeployPlan(
      projectId: projectId,
      repo: repo,
      localPath: localPath,
      environment: environment,
      ref: ref,
      sha: sha,
      recipe: recipe,
      bindings: {
        for (final b in bindings)
          if (b.projectId == projectId && b.environment == environment && recipe.env.contains(b.envVar))
            b.envVar: b.vaultEntryId,
      },
      vaultLocked: !vaultUnlocked,
    );
  }
}

/// How a deploy from this machine ended up (the `local_deploy_runs` table).
enum LocalDeployStatus {
  running,
  success,
  failed,
  cancelled;

  static LocalDeployStatus parse(Object? v) => values.firstWhere((s) => s.name == v, orElse: () => failed);
}
