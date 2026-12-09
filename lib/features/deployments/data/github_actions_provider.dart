import 'dart:async';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/api_cache.dart';
import '../../../core/github/github_client.dart';
import '../../../core/github/poller.dart';

/// Where a run ran, as learned from its jobs (cached per run).
typedef RunPlacement = ({String? host, bool selfHosted, bool settled});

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
    this.interval = const Duration(seconds: 30),
    this.backgroundInterval = const Duration(minutes: 2),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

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

  static const _writesLater = UnknownFailure(
    'Deploying, re-running and cancelling from WorkPulse are coming soon (#48). Use GitHub for now.',
  );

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

  // --- Writes (#48) --------------------------------------------------------------

  @override
  Future<AppResult<void>> dispatchDeploy(
    String projectId,
    VaultEnv environment, {
    required String ref,
  }) async => const Err(_writesLater);

  @override
  Future<AppResult<void>> rerun(String projectId, int runId, {bool failedOnly = false}) async =>
      const Err(_writesLater);

  @override
  Future<AppResult<void>> cancel(String projectId, int runId) async => const Err(_writesLater);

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
      if (placements[id]?.settled ?? false) continue;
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
  return (host: host, selfHosted: self.isNotEmpty, settled: settled);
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
  'html_url',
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
      '${e.key}': {'host': e.value.host, 'selfHosted': e.value.selfHosted, 'settled': e.value.settled},
  },
};

Map<int, RunPlacement> placementsFromCache(Map<String, Object?> data) => {
  for (final e in (data.obj('placements') ?? const {}).entries)
    if (int.tryParse(e.key) case final id? when e.value is Map<String, Object?>)
      id: (
        host: (e.value! as Map<String, Object?>).str('host'),
        selfHosted: (e.value! as Map<String, Object?>).flag('selfHosted'),
        settled: (e.value! as Map<String, Object?>).flag('settled'),
      ),
};

List<WorkflowRun> runsFromCache(Map<String, Object?> data) {
  final placements = placementsFromCache(data);
  return [
    for (final r in data.list('runs'))
      if (_tryRun(r) case final run?) run.copyWith(hostName: () => placements[run.id]?.host),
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
  if (source == 'workpulse-local') return DeploySource.local;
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
