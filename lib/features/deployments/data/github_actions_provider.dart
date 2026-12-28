import 'dart:async';
import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/api_cache.dart';
import '../../../core/github/github_client.dart';
import 'commit_checks.dart';
import '../../../core/github/poller.dart';

/// Where a run ran, as learned from its jobs (cached per run).
///
/// [finishedAt] is the latest job `completed_at` of a settled run: its real
/// end time.
typedef RunPlacement = ({String? host, bool selfHosted, bool settled, DateTime? finishedAt});

/// Workflow runs, their jobs and deployments of each pipeline project's repo,
/// read from the GitHub REST API: cached (shown first, offline too), polled
/// every [interval] while the screen shows them and [backgroundInterval]
/// otherwise (×4 with a low budget), with conditional GETs so unchanged
/// lists cost nothing.
///
/// Requests per project per poll: runs 1, plus jobs of active runs and of up
/// to [maxJobLookups] newest finished runs not seen before (each once);
/// deployments 1, plus the latest status of each of the newest
/// [deploymentsPerPage] still changing (settled ones are read from the
/// cache). With ETags every unchanged answer is a free `304`.
class GitHubActionsProvider implements CiProvider {
  GitHubActionsProvider({
    required this.client,
    required this.cache,
    required this.repoOf,
    this.hosts,
    this.hostedAllowed,
    RuntimeStore? journal,
    this.interval = const Duration(seconds: 30),
    this.backgroundInterval = const Duration(minutes: 2),
    this.pickupTimeout = const Duration(seconds: 90),
    this.pickupPoll = const Duration(seconds: 3),
    DateTime Function()? clock,
    Future<void> Function(Duration)? delay,
  }) : _clock = clock ?? DateTime.now,
       _delay = delay ?? Future<void>.delayed,
       journal = journal ?? _MemoryJournal();

  final DateTime Function() _clock;
  final Future<void> Function(Duration) _delay;

  /// Whether [projectId]'s overflow policy lets a job go to GitHub-hosted
  /// runners (not `never`). Null: allowed.
  final Future<bool> Function(String projectId)? hostedAllowed;

  /// Where a runner variable switched to GitHub-hosted is noted (with its
  /// previous value) until it has been put back, so a crash or failed
  /// restore is repaired by the next action, or the next start.
  final RuntimeStore journal;

  /// How long a GitHub-hosted dispatch waits for GitHub to place the run's
  /// jobs (fix their `runs-on`) before putting the variable back anyway.
  final Duration pickupTimeout;
  final Duration pickupPoll;

  final GitHubClient client;
  final ApiCache cache;

  /// The repo of [projectId] when its pipelines are on; null otherwise.
  final Future<RepoRef?> Function(String projectId) repoOf;

  /// The runner hosts, to name the host behind a self-hosted runner.
  final Future<List<RunnerHost>> Function()? hosts;
  final Duration interval;
  final Duration backgroundInterval;

  static const runsPerPage = 30;
  static const deploymentsPerPage = 20;

  /// Finished runs whose jobs are read per poll (newest first) to learn
  /// where they ran; active runs are always read.
  static const maxJobLookups = 5;

  /// Only this many newest runs get a host name looked up.
  static const hostLookupWindow = 10;

  /// A deployment's status is re-read while it is active or this recent.
  static const settleAfter = Duration(days: 1);

  /// The deploy workflow WorkPulse dispatches (docs/pipelines/deploy-contract.md).
  static const deployWorkflow = kDeployWorkflowFile;

  /// The repo variables `runs-on` reads (`fromJSON(vars.X || '"ubuntu-24.04"')`).
  static const deployVariable = 'RUNS_ON_DEPLOY';
  static const ciVariable = 'RUNS_ON';

  /// A runner variable value (JSON) that sends jobs to GitHub-hosted runners.
  static const hostedRunsOn = '"ubuntu-24.04"';

  final _runs = <String, _Watched<List<WorkflowRun>>>{};
  final _deploys = <String, _Watched<List<Deployment>>>{};
  final _placements = <String, Map<int, RunPlacement>>{};
  var _foreground = true;

  /// False while the app is in the background (window hidden): every feed
  /// polls at [backgroundInterval].
  bool get foreground => _foreground;
  set foreground(bool v) {
    if (v == _foreground) return;
    _foreground = v;
    for (final w in [..._runs.values, ..._deploys.values]) {
      _apply(w);
    }
  }

  void _apply(_Watched<Object?> w) => w.res.visible = _foreground && w.shown > 0;

  // --- Reads -------------------------------------------------------------------

  @override
  Stream<List<WorkflowRun>> watchRuns(String projectId) => _view(_runsOf(projectId));

  @override
  Stream<List<Deployment>> watchDeployments(String projectId) => _view(_deploysOf(projectId));

  @override
  Future<AppResult<void>> refresh(String projectId) async {
    final results = await Future.wait([
      _runsOf(projectId).res.refresh(),
      _deploysOf(projectId).res.refresh(),
    ]);
    for (final r in results) {
      if (r case Err(:final error)) return Err(error);
    }
    return const Ok(null);
  }

  @override
  Future<AppResult<List<WorkflowJob>>> jobs(String projectId, int runId) async {
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final r = await _getJobs(repo.valueOrNull!, runId);
    if (r case Err(:final error)) return Err(error);
    return Ok(WorkflowJob.listFromJson(r.valueOrNull!));
  }

  @override
  Future<AppResult<List<JobAnnotation>>> jobAnnotations(String projectId, int jobId) async {
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    // A job's id is its check run's id.
    final r = await client.get(
      '/repos/${repo.valueOrNull!.fullName}/check-runs/$jobId/annotations?per_page=50',
    );
    return switch (r) {
      Ok(value: final List<Object?> v) => Ok(JobAnnotation.listFromJson(v)),
      Ok() => const Err(UnknownFailure('Unexpected GitHub response')),
      Err(:final error) => Err(error),
    };
  }

  @override
  Future<AppResult<String?>> jobLog(String projectId, int jobId) async {
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final r = await client.getText('/repos/${repo.valueOrNull!.fullName}/actions/jobs/$jobId/logs');
    return switch (r) {
      Ok(:final value) => Ok(value),
      // No log yet (queued, or a job that never ran).
      Err(error: NotFoundFailure()) => const Ok(null),
      Err(:final error) => Err(error),
    };
  }

  // --- Writes -------------------------------------------------------------------

  @override
  Future<AppResult<String>> defaultBranch(String projectId) async {
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final info = await _info(repo.valueOrNull!);
    if (info case Err(:final error)) return Err(error);
    return Ok(info.valueOrNull!.defaultBranch);
  }

  @override
  Future<AppResult<RefHead>> refHead(String projectId, String ref) async {
    final name = ref.trim();
    if (name.isEmpty) return const Err(NotFoundFailure('Enter a branch, tag or commit'));
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final rr = repo.valueOrNull!;
    final r = await client.get('/repos/${rr.fullName}/commits/${Uri.encodeComponent(name)}');
    if (r case Err(:final error) when error is! NotFoundFailure && error is! UnknownFailure) {
      return Err(error);
    }
    final commit = r.valueOrNull is Map<String, Object?> ? r.valueOrNull! as Map<String, Object?> : null;
    final sha = commit?.str('sha');
    if (commit == null || sha == null) {
      return Err(NotFoundFailure('No branch, tag or commit "$name" in ${rr.fullName}'));
    }
    final message = (commit.obj('commit')?.str('message') ?? '').split('\n').first;
    final checks = await CommitChecksReader(client: client, cache: cache).read(rr.fullName, sha);
    return Ok(RefHead(ref: name, sha: sha, message: message, checks: checks));
  }

  @override
  Future<AppResult<void>> dispatchDeploy(
    String projectId,
    VaultEnv environment, {
    required String ref,
    String? sha,
    DeployTarget runOn = DeployTarget.pool,
  }) async {
    const what = "Couldn't start the deploy";
    if (runOn == DeployTarget.laptop) {
      return const Err(UnknownFailure('Deploying from this machine is coming soon'));
    }
    if (environment == VaultEnv.dev) return const Err(UnknownFailure('WorkPulse never deploys dev'));
    if (ref.trim().isEmpty) return const Err(UnknownFailure('$what: enter a branch, tag or commit'));
    if (environment == VaultEnv.prod && sha == null) {
      return const Err(UnknownFailure('A prod deploy needs the exact commit it was checked at'));
    }
    if (sha != null && !isFullCommitSha(sha)) {
      return const Err(UnknownFailure('$what: the commit to deploy is not a full SHA'));
    }
    if (runOn == DeployTarget.hosted) {
      final allowed = await _hostedAllowed(projectId);
      if (allowed case Err(:final error)) return Err(error);
    }
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final rr = repo.valueOrNull!;
    final info = await _info(rr);
    if (info case Err(:final error)) return Err(_writeError(error, what, rr));
    final (:defaultBranch, :private) = info.valueOrNull!;

    // Send only the inputs the repo's deploy.yml declares: a hand-written
    // workflow without the contract's environment/ref inputs rejects them.
    final plan = planDeployDispatch(
      workflowYaml: await _workflowFile(rr, deployWorkflow, defaultBranch),
      environment: environment,
      ref: ref,
      sha: sha,
      defaultBranch: defaultBranch,
      file: deployWorkflow,
    );
    if (plan case Err(:final error)) return Err(UnknownFailure('$what: ${error.message}'));
    final DeployDispatch(:workflowRef, :inputs) = plan.valueOrNull!;

    Future<AppResult<int?>> dispatch() async {
      final r = await client.post('/repos/${rr.fullName}/actions/workflows/$deployWorkflow/dispatches', {
        'ref': workflowRef,
        'inputs': inputs,
        'return_run_details': true,
      });
      return switch (r) {
        Ok(:final value) => Ok(value is Map<String, Object?> ? value.integer('workflow_run_id') : null),
        Err(error: NotFoundFailure()) => Err(
          NotFoundFailure(
            '$what: ${rr.fullName} has no .github/workflows/$deployWorkflow on $defaultBranch, '
            "or this sign-in can't see it",
          ),
        ),
        Err(:final error) => Err(_writeError(error, what, rr)),
      };
    }

    final r = await _locked<AppResult<void>>(rr.fullName, () async {
      final pending = await _restorePending(rr);
      if (pending case Err(:final error)) return Err(error);
      if (runOn == DeployTarget.pool) return (await dispatch()).map((_) {});
      return _withHostedRunsOn(rr, private: private, variable: deployVariable, attempt: 1, write: dispatch);
    });
    await refresh(projectId);
    return r;
  }

  /// The text of [workflow] on [ref], or null when it can't be read (then
  /// the dispatch assumes the deploy contract and GitHub has the last word).
  Future<String?> _workflowFile(RepoRef rr, String workflow, String ref) async {
    final r = await client.get(
      '/repos/${rr.fullName}/contents/.github/workflows/$workflow?ref=${Uri.encodeQueryComponent(ref)}',
    );
    if (r case Ok(value: {'content': final String c, 'encoding': 'base64'})) {
      try {
        return utf8.decode(base64.decode(c.replaceAll(RegExp(r'\s'), '')));
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  /// Why [run] can't be re-run: it, or one of its jobs, deploys prod (or
  /// that can't be read). Null when it can.
  Future<AppFailure?> _prodRerun(RepoRef rr, Map<String, Object?> run) async {
    const refused = ConflictFailure(kNoProdRerun);
    final parsed = _tryRun(run);
    if (parsed == null) return const UnknownFailure("Couldn't read what this run does");
    if (rerunMayDeployProd(parsed)) return refused;
    const unread = UnknownFailure("Couldn't read all the run's jobs, so it isn't clear if it deploys prod");
    var read = 0;
    for (var page = 1; page <= 5; page++) {
      final r = await client.get(
        '/repos/${rr.fullName}/actions/runs/${parsed.id}/jobs?filter=latest&per_page=100&page=$page',
      );
      if (r case Err(:final error)) return error;
      if (r case Ok(value: {'total_count': final int total, 'jobs': final List<Object?> jobs})) {
        try {
          if (WorkflowJob.listFromJson({'jobs': jobs}).any(jobDeployedProd)) return refused;
        } on FormatException {
          return unread;
        }
        read += jobs.length;
        if (read >= total) return null;
        if (jobs.isEmpty) return unread;
      } else {
        return unread;
      }
    }
    return unread;
  }

  @override
  Future<AppResult<void>> rerun(String projectId, int runId, {bool failedOnly = false}) async {
    final what = failedOnly ? "Couldn't re-run the failed jobs" : "Couldn't re-run";
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final rr = repo.valueOrNull!;
    // Under the repo's lock: a re-run during a GitHub-hosted switch would go hosted too.
    final r = await _locked(rr.fullName, () async {
      final pending = await _restorePending(rr);
      if (pending case Err(:final error)) return Err<void, AppFailure>(error);
      final run = await _getRun(rr, runId);
      if (run case Err(:final error)) return Err<void, AppFailure>(_writeError(error, what, rr));
      if (await _prodRerun(rr, run.valueOrNull!) case final f?) return Err<void, AppFailure>(f);
      final r = await client.post(
        '/repos/${rr.fullName}/actions/runs/$runId/${failedOnly ? 'rerun-failed-jobs' : 'rerun'}',
        const {},
      );
      return switch (r) {
        Ok() => const Ok<void, AppFailure>(null),
        Err(:final error) => Err<void, AppFailure>(_writeError(error, what, rr)),
      };
    });
    await refresh(projectId);
    return r;
  }

  @override
  Future<AppResult<void>> rerunOnHosted(String projectId, int runId) async {
    const what = "Couldn't move the run to GitHub-hosted";
    final allowed = await _hostedAllowed(projectId);
    if (allowed case Err(:final error)) return Err(error);
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final rr = repo.valueOrNull!;
    final info = await _info(rr);
    if (info case Err(:final error)) return Err(_writeError(error, what, rr));
    final r = await _locked(rr.fullName, () async {
      final pending = await _restorePending(rr);
      if (pending case Err(:final error)) return Err<void, AppFailure>(error);
      var run = await _getRun(rr, runId);
      if (run case Err(:final error)) return Err<void, AppFailure>(_writeError(error, what, rr));
      if (await _prodRerun(rr, run.valueOrNull!) case final f?) return Err<void, AppFailure>(f);
      final path = run.valueOrNull!.str('path');
      final attempt = run.valueOrNull!.integer('run_attempt') ?? 1;
      if (run.valueOrNull!.str('status') != 'completed') {
        final c = await client.post('/repos/${rr.fullName}/actions/runs/$runId/cancel', const {});
        if (c case Err(:final error) when error is! ConflictFailure) {
          return Err<void, AppFailure>(_writeError(error, what, rr));
        }
        // A cancelled run can be re-run only once GitHub has finished it.
        run = await _waitFor(() => _getRun(rr, runId), (r) => r.str('status') == 'completed');
        if (run case Err(:final error)) return Err<void, AppFailure>(_writeError(error, what, rr));
        if (run.valueOrNull?.str('status') != 'completed') {
          return const Err<void, AppFailure>(
            ConflictFailure('$what: GitHub is still cancelling it. Try again in a moment.'),
          );
        }
      }
      return _withHostedRunsOn(
        rr,
        private: info.valueOrNull!.private,
        variable: isDeployWorkflowPath(path) ? deployVariable : ciVariable,
        attempt: attempt + 1,
        write: () async {
          final r = await client.post('/repos/${rr.fullName}/actions/runs/$runId/rerun', const {});
          return switch (r) {
            Ok() => Ok<int?, AppFailure>(runId),
            Err(:final error) => Err<int?, AppFailure>(_writeError(error, what, rr)),
          };
        },
      );
    });
    await refresh(projectId);
    return r;
  }

  @override
  Future<AppResult<void>> cancel(String projectId, int runId) async {
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final rr = repo.valueOrNull!;
    final r = await client.post('/repos/${rr.fullName}/actions/runs/$runId/cancel', const {});
    await refresh(projectId);
    return switch (r) {
      Ok() => const Ok(null),
      Err(error: ConflictFailure()) => const Err(ConflictFailure('The run has already finished')),
      Err(:final error) => Err(_writeError(error, "Couldn't cancel", rr)),
    };
  }

  // --- Runner variable switch ------------------------------------------------------

  /// Runs [write] with the repo variable [variable] set to [hostedRunsOn],
  /// then puts the previous value back once GitHub has placed the jobs of
  /// the run [write] returns (attempt [attempt]), or after [pickupTimeout].
  ///
  /// Safety: the previous value is read first and noted in [journal] before
  /// anything changes. No variable: jobs already run GitHub-hosted, so
  /// nothing changes. A public repo's variables are never changed. The
  /// value is put back only while it still is [hostedRunsOn] (someone else
  /// changing it meanwhile wins), with retries; a failed restore stays in
  /// the journal and is retried by the next action on the repo.
  Future<AppResult<void>> _withHostedRunsOn(
    RepoRef repo, {
    required bool private,
    required String variable,
    required int attempt,
    required Future<AppResult<int?>> Function() write,
  }) async {
    final path = '/repos/${repo.fullName}/actions/variables/$variable';
    final current = await client.get(path);
    final String old;
    switch (current) {
      case Err(error: NotFoundFailure()):
        // Unset: the workflow already falls back to GitHub-hosted.
        return (await write()).map((_) {});
      case Err(:final error):
        return Err(_writeError(error, "Couldn't read $variable", repo));
      case Ok(:final value):
        final v = value is Map<String, Object?> ? value.str('value') : null;
        if (v == null) return Err(UnknownFailure("Couldn't read $variable: unexpected GitHub response"));
        old = v;
    }
    if (old.trim() == hostedRunsOn) return (await write()).map((_) {});
    if (!private) {
      return Err(
        ConflictFailure(
          "${repo.fullName} is public: WorkPulse doesn't change its runner variables. "
          'Run it on the host pool, or remove $variable on GitHub.',
        ),
      );
    }
    final key = _journalKey(repo, variable);
    await journal.write(key, jsonEncode({'value': old, 'set': hostedRunsOn}));
    final set = await client.patch(path, {'name': variable, 'value': hostedRunsOn});
    if (set case Err(:final error)) {
      await journal.delete(key);
      return Err(_writeError(error, "Couldn't switch $variable to GitHub-hosted", repo));
    }
    AppResult<int?> result = const Err(UnknownFailure('Not started'));
    AppResult<void> restored;
    try {
      result = await write();
      if (result case Ok(value: final runId?)) {
        await _waitFor(
          () => client.get('/repos/${repo.fullName}/actions/runs/$runId/jobs?per_page=100'),
          (v) => v is Map<String, Object?> && _placed(v, attempt),
        );
      } else if (result.isOk) {
        // No run id (older GitHub API): give GitHub a moment to place the job.
        await _delay(pickupPoll * 5);
      }
    } finally {
      restored = await _restore(repo, variable, old);
    }
    if (restored case Err(:final error)) {
      return Err(
        UnknownFailure(
          '${result.isOk ? 'Started on GitHub-hosted, but' : 'Nothing started, and'} '
          "$variable couldn't be put back to $old (${error.message}). "
          'WorkPulse tries again on your next action; or set it on GitHub.',
        ),
      );
    }
    return result.map((_) {});
  }

  /// Puts [variable] back to [old] while it still holds [hostedRunsOn].
  Future<AppResult<void>> _restore(RepoRef repo, String variable, String old) async {
    final path = '/repos/${repo.fullName}/actions/variables/$variable';
    final key = _journalKey(repo, variable);
    AppFailure last = const UnknownFailure('Not tried');
    for (var i = 0; i < 3; i++) {
      if (i > 0) await _delay(pickupPoll);
      final current = await client.get(path);
      final still = switch (current) {
        Ok(:final value) => value is Map<String, Object?> && value.str('value')?.trim() == hostedRunsOn,
        // Deleted meanwhile: someone else decided.
        Err(error: NotFoundFailure()) => false,
        Err(:final error) => (() {
          last = error;
          return null;
        })(),
      };
      if (still == null) continue;
      if (still) {
        final r = await client.patch(path, {'name': variable, 'value': old});
        if (r case Err(:final error)) {
          last = error;
          continue;
        }
      }
      await journal.delete(key);
      return const Ok(null);
    }
    return Err(last);
  }

  /// Restores variables a previous switch left at GitHub-hosted (crash,
  /// lost network). Call under the repo's lock.
  Future<AppResult<void>> _restorePending(RepoRef repo) async {
    for (final variable in const [deployVariable, ciVariable]) {
      final raw = await journal.read(_journalKey(repo, variable));
      if (raw == null) continue;
      final old = switch (_decode(raw)) {
        {'value': final String v} => v,
        _ => null,
      };
      if (old == null) {
        await journal.delete(_journalKey(repo, variable));
        continue;
      }
      final r = await _restore(repo, variable, old);
      if (r case Err(:final error)) {
        return Err(
          UnknownFailure(
            "$variable of ${repo.fullName} is still set to GitHub-hosted and couldn't be put back "
            'to $old (${error.message}). Fix it on GitHub, or try again.',
          ),
        );
      }
    }
    return const Ok(null);
  }

  final _recovered = <String>{};

  /// Once per repo and session: repairs a switch a crash left behind.
  void _recoverOnce(RepoRef repo) {
    if (!_recovered.add(repo.fullName)) return;
    unawaited(_locked(repo.fullName, () => _restorePending(repo)));
  }

  static String _journalKey(RepoRef repo, String variable) => 'ci.hostedSwitch.${repo.fullName}.$variable';

  static Object? _decode(String raw) {
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  /// Whether GitHub has created the jobs of attempt [attempt] (their
  /// `runs-on` labels are then fixed).
  static bool _placed(Map<String, Object?> jobs, int attempt) => jobs
      .list('jobs')
      .any(
        (j) =>
            (j.integer('run_attempt') ?? 1) >= attempt &&
            (j['labels'] is List) &&
            (j['labels']! as List).isNotEmpty,
      );

  /// Polls [get] every [pickupPoll] until [done] or [pickupTimeout]; returns the last answer.
  Future<AppResult<T>> _waitFor<T extends Object?>(
    Future<AppResult<T>> Function() get,
    bool Function(T value) done,
  ) async {
    final tries = (pickupTimeout.inMilliseconds / pickupPoll.inMilliseconds).ceil().clamp(1, 1000);
    AppResult<T> last = const Err(UnknownFailure('Not tried'));
    for (var i = 0; i < tries; i++) {
      if (i > 0) await _delay(pickupPoll);
      last = await get();
      if (last case Ok(:final value) when done(value)) return last;
      if (last case Err(error: RateLimitedFailure() || AuthFailure())) return last;
    }
    return last;
  }

  Future<AppResult<Map<String, Object?>>> _getRun(RepoRef repo, int runId) async {
    final r = await client.get('/repos/${repo.fullName}/actions/runs/$runId');
    return switch (r) {
      Ok(value: final Map<String, Object?> v) => Ok(v),
      Ok() => const Err(UnknownFailure('Unexpected GitHub response')),
      Err(:final error) => Err(error),
    };
  }

  Future<AppResult<void>> _hostedAllowed(String projectId) async {
    final allowed = await hostedAllowed?.call(projectId) ?? true;
    if (allowed) return const Ok(null);
    return const Err(
      ConflictFailure("This project's overflow policy is Never: its jobs don't go to GitHub-hosted runners"),
    );
  }

  /// The repo's default branch and visibility (a conditional GET: free when unchanged).
  Future<AppResult<({String defaultBranch, bool private})>> _info(RepoRef repo) async {
    final r = _repoError(await client.getCached('/repos/${repo.fullName}', cache), repo);
    return switch (r) {
      Ok(value: final Map<String, Object?> v) => Ok((
        defaultBranch: v.str('default_branch') ?? 'main',
        // Unknown visibility counts as public: its variables are left alone.
        private: v['private'] == true,
      )),
      Ok() => const Err(UnknownFailure('Unexpected GitHub response')),
      Err(:final error) => Err(error),
    };
  }

  /// A write's failure in words: [what] failed, and why.
  AppFailure _writeError(AppFailure e, String what, RepoRef repo) => switch (e) {
    RateLimitedFailure() || AuthFailure() || NetworkFailure() => e,
    NotFoundFailure(:final message) when message.contains(repo.fullName) => e,
    NotFoundFailure() => NotFoundFailure(
      "$what: not found in ${repo.fullName}, or this sign-in can't see it",
    ),
    ConflictFailure(:final message) => ConflictFailure('$what: $message'),
    UnknownFailure(:final message) when message.contains('(403)') => UnknownFailure(
      '$what: $message. This sign-in needs write access to the repo '
      '(a fine-grained token: Actions and Variables read and write).',
    ),
    _ => UnknownFailure('$what: ${e.message}'),
  };

  final _locks = <String, Future<void>>{};

  /// Runs [body] after every earlier [_locked] call for [key] has finished:
  /// writes to one repo never overlap a runner variable switch.
  Future<T> _locked<T>(String key, Future<T> Function() body) async {
    final previous = _locks[key];
    final done = Completer<void>();
    _locks[key] = done.future;
    try {
      if (previous != null) await previous;
      return await body();
    } finally {
      done.complete();
      if (identical(_locks[key], done.future)) _locks.remove(key)?.ignore();
    }
  }

  Future<void> dispose() async {
    for (final w in [..._runs.values, ..._deploys.values]) {
      await w.res.dispose();
    }
    _runs.clear();
    _deploys.clear();
  }

  // --- Feeds -----------------------------------------------------------------------

  _Watched<List<WorkflowRun>> _runsOf(String projectId) => _runs.putIfAbsent(
    projectId,
    () => _Watched(
      PolledResource(
        cacheKey: 'ci:runs:$projectId',
        cache: cache,
        client: client,
        fetch: () => _fetchRuns(projectId),
        map: (data, _) => runsFromCache(data),
        interval: interval,
        backgroundInterval: backgroundInterval,
        budget: () => client.restBudget,
        reportErrors: true,
        now: _clock,
      ),
    ),
  );

  _Watched<List<Deployment>> _deploysOf(String projectId) => _deploys.putIfAbsent(
    projectId,
    () => _Watched(
      PolledResource(
        cacheKey: 'ci:deployments:$projectId',
        cache: cache,
        client: client,
        fetch: () => _fetchDeployments(projectId),
        map: (data, _) => deploymentsFromCache(data),
        interval: interval,
        backgroundInterval: backgroundInterval,
        budget: () => client.restBudget,
        reportErrors: true,
        now: _clock,
      ),
    ),
  );

  /// One subscriber's view of a feed. Riverpod pauses it while no widget
  /// shows it; the feed then polls at the background rate, and the latest
  /// value (not every one missed) arrives on resume.
  Stream<T> _view<T>(_Watched<T> w) {
    StreamSubscription<T>? sub;
    late final StreamController<T> out;
    T? pending;
    var hasPending = false;
    void shown(int delta) {
      w.shown += delta;
      _apply(w);
    }

    out = StreamController<T>(
      onListen: () {
        shown(1);
        sub = w.res.stream.listen((v) {
          if (out.isPaused) {
            pending = v;
            hasPending = true;
          } else {
            out.add(v);
          }
        }, onError: (Object e, StackTrace s) => out.isPaused ? null : out.addError(e, s));
      },
      onPause: () => shown(-1),
      onResume: () {
        shown(1);
        if (hasPending) {
          hasPending = false;
          out.add(pending as T);
        }
      },
      onCancel: () async {
        if (!out.isPaused) shown(-1);
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  Future<AppResult<RepoRef>> _repo(String projectId) async {
    final repo = await repoOf(projectId);
    if (repo == null) return const Err(NotFoundFailure('Pipelines are off for this project'));
    return Ok(repo);
  }

  /// GitHub's 404 for a repo means it's gone or this sign-in can't see it.
  AppResult<Object?> _repoError(AppResult<Object?> r, RepoRef repo) => switch (r) {
    Err(error: NotFoundFailure()) => Err(
      NotFoundFailure("${repo.fullName} wasn't found on GitHub, or this sign-in can't see it"),
    ),
    _ => r,
  };

  Future<AppResult<Map<String, Object?>>> _getJobs(RepoRef repo, int runId) async {
    final r = await client.getCached('/repos/${repo.fullName}/actions/runs/$runId/jobs?per_page=100', cache);
    return switch (r) {
      Ok(value: final Map<String, Object?> v) => Ok(v),
      Ok() => const Err(UnknownFailure('Unexpected GitHub response')),
      Err(:final error) => Err(error),
    };
  }

  Future<Map<int, RunPlacement>> _placementsOf(String projectId) async {
    final known = _placements[projectId];
    if (known != null) return known;
    final cached = await cache.read('ci:runs:$projectId');
    return _placements[projectId] ??= placementsFromCache(cached ?? const {});
  }

  Future<AppResult<Map<String, Object?>>> _fetchRuns(String projectId) async {
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final rr = repo.valueOrNull!;
    _recoverOnce(rr);
    final r = _repoError(
      await client.getCached('/repos/${rr.fullName}/actions/runs?per_page=$runsPerPage', cache),
      rr,
    );
    if (r case Err(:final error)) return Err(error);
    final body = r.valueOrNull;
    if (body is! Map<String, Object?>) return const Err(UnknownFailure('Unexpected GitHub response'));
    final runs = body.list('workflow_runs');

    final placements = await _placementsOf(projectId);
    List<RunnerHost>? hostList;
    var lookups = 0;
    for (final (i, run) in runs.indexed) {
      final id = run.integer('id');
      if (id == null) continue;
      final active = run.str('status') != 'completed';
      // A placement cached before finish times were recorded is read again.
      if (placements[id] case final p? when p.settled && p.finishedAt != null) continue;
      if (!active && (i >= hostLookupWindow || lookups >= maxJobLookups)) continue;
      if (!active) lookups++;
      final jobs = await _getJobs(rr, id);
      // Rate limits and sign-in problems stop the poll; anything else only
      // leaves this run without a host.
      if (jobs case Err(error: final e) when e is RateLimitedFailure || e is AuthFailure) return Err(e);
      if (jobs case Ok(:final value)) {
        hostList ??= await hosts?.call() ?? const [];
        placements[id] = placementOf(WorkflowJob.listFromJson(value), hostList, settled: !active);
      }
    }
    final ids = {for (final run in runs) run.integer('id')};
    placements.removeWhere((id, _) => !ids.contains(id));
    return Ok(runsToCache(runs, placements));
  }

  Future<AppResult<Map<String, Object?>>> _fetchDeployments(String projectId) async {
    final repo = await _repo(projectId);
    if (repo case Err(:final error)) return Err(error);
    final rr = repo.valueOrNull!;
    final r = _repoError(
      await client.getCached('/repos/${rr.fullName}/deployments?per_page=$deploymentsPerPage', cache),
      rr,
    );
    if (r case Err(:final error)) return Err(error);
    final list = r.valueOrNull;
    if (list is! List) return const Err(UnknownFailure('Unexpected GitHub response'));
    final placements = await _placementsOf(projectId);
    final out = <Map<String, Object?>>[];
    for (final d in list.whereType<Map<String, Object?>>()) {
      final id = d.integer('id');
      if (id == null) continue;
      final path = '/repos/${rr.fullName}/deployments/$id/statuses?per_page=1';
      final cached = await cache.readResponse('rest:$path');
      Object? statuses;
      final created = DateTime.tryParse(d.str('created_at') ?? '');
      if (cached != null && _settled(cached.body, created)) {
        statuses = cached.body;
      } else {
        final s = await client.getCached(path, cache);
        if (s case Err(error: final e) when e is RateLimitedFailure || e is AuthFailure) return Err(e);
        statuses = s.valueOrNull;
      }
      final latest = statuses is List ? statuses.whereType<Map<String, Object?>>().firstOrNull : null;
      out.add({
        'deployment': _trimDeployment(d),
        'status': ?_trimStatus(latest),
        'source': deploySourceOf(d, latest, placements).name,
      });
    }
    return Ok({'deployments': out});
  }

  bool _settled(Object? statuses, DateTime? created) {
    final latest = statuses is List ? statuses.whereType<Map<String, Object?>>().firstOrNull : null;
    if (latest == null || created == null) return false;
    return !DeploymentState.parse(latest['state']).isActive && _clock().difference(created) > settleAfter;
  }
}

/// [GitHubActionsProvider.journal] when none is given (this session only).
class _MemoryJournal implements RuntimeStore {
  final _values = <String, String>{};
  @override
  Future<String?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, String value) async => _values[key] = value;
  @override
  Future<void> delete(String key) async => _values.remove(key);
}

class _Watched<T> {
  _Watched(this.res);
  final PolledResource<T> res;

  /// Subscribers currently shown on screen (listening and not paused).
  var shown = 0;
}

// --- Mapping (pure, tested on recorded fixtures) -----------------------------------

/// Where a run ran, from its jobs: the WorkPulse host whose runner took a
/// self-hosted job (else that runner's name), or null on GitHub-hosted.
RunPlacement placementOf(List<WorkflowJob> jobs, List<RunnerHost> hosts, {required bool settled}) {
  final self = jobs.where((j) => j.isSelfHosted).toList();
  final picked = [
    ...self.where((j) => j.status == RunStatus.inProgress),
    ...self.reversed,
  ].where((j) => (j.runnerName ?? '').isNotEmpty).firstOrNull;
  final runner = picked?.runnerName;
  final host = runner == null
      ? null
      : hosts.where((h) => h.status?.runners.any((r) => r.name == runner) ?? false).firstOrNull?.name ??
            runner;
  final ends = [for (final j in jobs) ?j.completedAt];
  final finishedAt = !settled || ends.isEmpty ? null : ends.reduce((a, b) => a.isAfter(b) ? a : b);
  return (host: host, selfHosted: self.isNotEmpty, settled: settled, finishedAt: finishedAt);
}

const _runKeys = [
  'id',
  'name',
  'run_number',
  'head_branch',
  'head_sha',
  'event',
  'status',
  'conclusion',
  'created_at',
  'updated_at',
  'run_started_at',
  'html_url',
  'path',
  'display_title',
];

Map<String, Object?> _login(Object? user) => {
  if (user is Map<String, Object?> && user['login'] is String) 'login': user['login'],
};

/// The cached form of a runs poll: the fields [WorkflowRun.fromJson] reads,
/// and where each run ran.
Map<String, Object?> runsToCache(List<Map<String, Object?>> runs, Map<int, RunPlacement> placements) => {
  'runs': [
    for (final r in runs)
      {
        for (final k in _runKeys)
          if (r.containsKey(k)) k: r[k],
        'actor': _login(r['actor']),
        'triggering_actor': _login(r['triggering_actor']),
      },
  ],
  'placements': {
    for (final e in placements.entries)
      '${e.key}': {
        'host': e.value.host,
        'selfHosted': e.value.selfHosted,
        'settled': e.value.settled,
        if (e.value.finishedAt case final f?) 'finishedAt': f.toUtc().toIso8601String(),
      },
  },
};

Map<int, RunPlacement> placementsFromCache(Map<String, Object?> data) => {
  for (final e in (data.obj('placements') ?? const {}).entries)
    if (int.tryParse(e.key) case final id? when e.value is Map<String, Object?>)
      id: (
        host: (e.value! as Map<String, Object?>).str('host'),
        selfHosted: (e.value! as Map<String, Object?>).flag('selfHosted'),
        settled: (e.value! as Map<String, Object?>).flag('settled'),
        finishedAt: DateTime.tryParse((e.value! as Map<String, Object?>).str('finishedAt') ?? ''),
      ),
};

List<WorkflowRun> runsFromCache(Map<String, Object?> data) {
  final placements = placementsFromCache(data);
  return [
    for (final r in data.list('runs'))
      if (_tryRun(r) case final run?)
        run.copyWith(
          hostName: () => placements[run.id]?.host,
          finishedAt: () => placements[run.id]?.finishedAt,
        ),
  ];
}

WorkflowRun? _tryRun(Map<String, Object?> j) {
  try {
    return WorkflowRun.fromJson(j);
  } on FormatException {
    return null;
  }
}

/// The run behind an Actions deployment status (`…/actions/runs/{id}/job/…`).
final _runInUrl = RegExp(r'/actions/runs/(\d+)');

/// Where a deploy ran. GitHub doesn't record it: `payload.source` set by
/// WorkPulse wins (`workpulse-local` → this machine), then the runner of the
/// run that made the status (when already known from the runs poll), else
/// GitHub-hosted.
DeploySource deploySourceOf(
  Map<String, Object?> deployment,
  Map<String, Object?>? latestStatus,
  Map<int, RunPlacement> placements,
) {
  final payload = deployment['payload'];
  final source = payload is Map<String, Object?> ? payload['source'] : null;
  if (source == kLocalDeploySource) return DeploySource.local;
  if (source == kHostDeploySource) return DeploySource.host;
  final named = DeploySource.parse(source);
  if (named != null) return named;
  final url = latestStatus?.str('log_url') ?? latestStatus?.str('target_url') ?? '';
  final runId = int.tryParse(_runInUrl.firstMatch(url)?.group(1) ?? '');
  if (runId != null && (placements[runId]?.selfHosted ?? false)) return DeploySource.runner;
  return DeploySource.hosted;
}

const _deploymentKeys = [
  'id',
  'sha',
  'ref',
  'environment',
  'description',
  'payload',
  'created_at',
  'updated_at',
];

Map<String, Object?> _trimDeployment(Map<String, Object?> d) => {
  for (final k in _deploymentKeys)
    if (d.containsKey(k)) k: d[k],
  'creator': _login(d['creator']),
};

const _statusKeys = [
  'state',
  'description',
  'log_url',
  'target_url',
  'environment_url',
  'created_at',
  'updated_at',
];

Map<String, Object?>? _trimStatus(Map<String, Object?>? s) => s == null
    ? null
    : {
        for (final k in _statusKeys)
          if (s.containsKey(k)) k: s[k],
      };

List<Deployment> deploymentsFromCache(Map<String, Object?> data) => [
  for (final e in data.list('deployments'))
    if (e.obj('deployment') case final d?)
      ?_tryDeployment(d, e.obj('status'), DeploySource.parse(e['source'])),
];

Deployment? _tryDeployment(Map<String, Object?> d, Map<String, Object?>? status, DeploySource? source) {
  try {
    return Deployment.fromJson(d, latestStatus: status, source: source);
  } on FormatException {
    return null;
  }
}
