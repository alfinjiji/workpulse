import 'package:workpulse_core/workpulse_core.dart'
    show DispatchJob, classifyJob, jobBilledMinutes, runnerLabelFor;

import 'github_api.dart';
import 'log.dart';

/// Reads the queued jobs of the host's repos for priority dispatch, cheaply.
///
/// Per repo and poll: `GET …/actions/runs?status=queued` and `?status=in_progress` (a run whose
/// first job started is `in_progress` while its other jobs still queue), both conditional on
/// the last ETag, so an unchanged queue costs two 304s, which don't count against the rate limit.
/// Jobs are listed only for runs that are new or changed (`updated_at`) in a listing GitHub
/// answered with 200, plus runs whose cached jobs still have queued ones (also conditional,
/// usually 304). On a rate-limit answer it stops calling GitHub until the reset time and keeps
/// serving the last known queue.
class QueuePoller {
  QueuePoller({required this.github, required this.log, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final GitHubApi github;
  final Log log;
  final DateTime Function() _clock;

  static const _statuses = ['queued', 'in_progress'];

  /// repo -> status -> listing.
  final Map<String, Map<String, _Listing>> _runs = {};

  /// repo -> run id -> cached jobs.
  final Map<String, Map<int, _Jobs>> _jobs = {};
  DateTime? _pausedUntil;

  /// Requests that counted against the rate limit (2xx), and free 304s; for tests and the log.
  int billable = 0;
  int notModified = 0;

  /// Why the last poll was incomplete; null when it worked.
  String? error;

  /// Rate-limited until then (null: not paused).
  DateTime? get pausedUntil => _pausedUntil;

  /// Repos whose GitHub-hosted jobs are tracked (overflow, #59).
  Set<String> _trackHosted = const {};
  final List<FinishedHostedJob> _finishedHosted = [];

  /// GitHub-hosted jobs of tracked repos that finished since the last call (may repeat a job
  /// after a restart; callers dedupe by job id).
  List<FinishedHostedJob> drainFinishedHosted() {
    final out = List.of(_finishedHosted);
    _finishedHosted.clear();
    return out;
  }

  /// [repo] has a GitHub-hosted job queued or running (seen in the last poll).
  bool hostedActive(String repo) => (_jobs[repo] ?? const <int, _Jobs>{}).values.any(
    (c) => c.jobs.any((j) => j.hosted && j.status != 'completed'),
  );

  /// Queued jobs of [repos] that a WorkPulse runner can take, classified. [defaultBranch] gives
  /// a repo's default branch (for `ci-main`), null when unknown.
  ///
  /// For repos in [trackHosted] it also reports finished GitHub-hosted jobs
  /// ([drainFinishedHosted]): from every jobs listing it fetches anyway, plus one more listing of a
  /// run that left the queued / in-progress listings while a hosted job of it was unfinished.
  Future<List<DispatchJob>> poll(
    List<String> repos,
    String? Function(String repo) defaultBranch, {
    Set<String> trackHosted = const {},
  }) async {
    _trackHosted = trackHosted;
    final now = _clock();
    _runs.removeWhere((r, _) => !repos.contains(r));
    _jobs.removeWhere((r, _) => !repos.contains(r));
    final paused = _pausedUntil;
    if (paused != null && now.isBefore(paused)) return _collect(repos, defaultBranch);
    _pausedUntil = null;
    String? err;
    for (final repo in repos) {
      try {
        await _pollRepo(repo);
      } on RateLimitException catch (e) {
        _pausedUntil = e.retryAt;
        err = '${e.message} (dispatch pauses GitHub calls until ${e.retryAt.toUtc().toIso8601String()})';
        break;
      } on GitHubException catch (e) {
        err = e.message;
      }
    }
    if (err != null && err != error) log.warn('queue: $err');
    error = err;
    return _collect(repos, defaultBranch);
  }

  Future<void> _pollRepo(String repo) async {
    final listings = _runs.putIfAbsent(repo, () => {});
    final changed = <int>{};
    for (final status in _statuses) {
      final prev = listings[status];
      final res = await github.listRuns(repo, status: status, etag: prev?.etag);
      if (res.notModified && prev != null) {
        notModified++;
        continue;
      }
      billable++;
      final runs = res.value ?? const <QueueRun>[];
      final before = {for (final r in prev?.runs ?? const <QueueRun>[]) r.id: r.updatedAt};
      for (final r in runs) {
        if (before[r.id] != r.updatedAt) changed.add(r.id);
      }
      listings[status] = _Listing(res.etag, runs);
    }
    final live = {
      for (final l in listings.values)
        for (final r in l.runs) r.id: r,
    };
    final cache = _jobs.putIfAbsent(repo, () => {});
    final track = _trackHosted.contains(repo);
    for (final gone in cache.entries.where((e) => !live.containsKey(e.key)).toList()) {
      cache.remove(gone.key);
      if (!track || !gone.value.jobs.any((j) => j.hosted && j.status != 'completed')) continue;
      // The run finished (or was cancelled) between polls: one more listing for its hosted minutes.
      final res = await github.listRunJobs(repo, gone.key);
      billable++;
      _collectHosted(repo, res.value ?? const []);
    }
    for (final run in live.values) {
      final cached = cache[run.id];
      final hasQueued = cached?.jobs.any((j) => j.status == 'queued') ?? false;
      if (cached != null && !changed.contains(run.id) && !hasQueued) continue;
      final res = await github.listRunJobs(repo, run.id, etag: cached?.etag);
      if (res.notModified && cached != null) {
        notModified++;
        continue;
      }
      billable++;
      cache[run.id] = _Jobs(res.etag, res.value ?? const []);
      if (track) _collectHosted(repo, res.value ?? const []);
    }
  }

  void _collectHosted(String repo, List<QueueJob> jobs) {
    for (final j in jobs) {
      if (!j.hosted || j.status != 'completed') continue;
      final s = j.startedAt;
      final c = j.completedAt;
      if (s == null || c == null) continue;
      _finishedHosted.add(FinishedHostedJob(repo: repo, jobId: j.id, minutes: jobBilledMinutes(s, c)));
    }
  }

  List<DispatchJob> _collect(List<String> repos, String? Function(String repo) defaultBranch) {
    final out = <DispatchJob>[];
    for (final repo in repos) {
      final runs = {
        for (final l in (_runs[repo] ?? const <String, _Listing>{}).values)
          for (final r in l.runs) r.id: r,
      };
      for (final e in (_jobs[repo] ?? const <int, _Jobs>{}).entries) {
        final run = runs[e.key];
        if (run == null) continue;
        for (final j in e.value.jobs) {
          if (j.status != 'queued') continue;
          final label = runnerLabelFor(j.labels);
          if (label == null) continue;
          out.add(
            DispatchJob(
              repo: repo,
              runId: run.id,
              jobId: j.id,
              name: j.name,
              runnerLabel: label,
              createdAt: j.createdAt,
              priorityClass: classifyJob(
                labels: j.labels,
                event: run.event,
                headBranch: run.headBranch,
                defaultBranch: defaultBranch(repo),
                hints: [run.displayTitle, j.name, run.name],
              ),
            ),
          );
        }
      }
    }
    return out;
  }
}

/// A GitHub-hosted job that finished, with its billed minutes.
class FinishedHostedJob {
  FinishedHostedJob({required this.repo, required this.jobId, required this.minutes});
  final String repo;
  final int jobId;
  final int minutes;
}

class _Listing {
  _Listing(this.etag, this.runs);
  final String? etag;
  final List<QueueRun> runs;
}

class _Jobs {
  _Jobs(this.etag, this.jobs);
  final String? etag;
  final List<QueueJob> jobs;
}
