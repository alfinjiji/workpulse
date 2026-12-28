import 'dart:async';

import '../failures.dart';
import '../models/deploy_board.dart';
import '../models/pipelines.dart';
import '../models/project.dart';
import '../pipelines/check_gate.dart';
import '../pipelines/deploy_recipe.dart';
import '../pipelines/deploy_runs.dart';
import '../pipelines/host_manage.dart';
import '../pipelines/pipeline_settings.dart';
import '../models/vault.dart';
import '../pipelines/prod_sync.dart';
import '../ports/ports.dart';
import '../result.dart';
import 'seed.dart';
import 'value_stream.dart';

/// In-memory [CiProvider] seeded with [Seed.runs] and [Seed.deployments].
class FakeCiProvider implements CiProvider {
  FakeCiProvider({this.latency = Duration.zero});

  final Duration latency;

  /// When true, writes fail with [NetworkFailure].
  bool failWrites = false;
  final _runs = <String, ValueStream<List<WorkflowRun>>>{};
  final _deploys = <String, ValueStream<List<Deployment>>>{};
  var _nextId = 9900000;

  ValueStream<List<WorkflowRun>> _runsOf(String projectId) =>
      _runs.putIfAbsent(projectId, () => ValueStream(Seed.runs(projectId)));

  ValueStream<List<Deployment>> _deploysOf(String projectId) =>
      _deploys.putIfAbsent(projectId, () => ValueStream(Seed.deployments(projectId)));

  WorkflowRun? _run(String projectId, int runId) =>
      _runsOf(projectId).value.where((r) => r.id == runId).firstOrNull;

  void _replace(String projectId, WorkflowRun run) {
    final s = _runsOf(projectId);
    s.value = [for (final r in s.value) r.id == run.id ? run : r];
  }

  @override
  Stream<List<WorkflowRun>> watchRuns(String projectId) => _runsOf(projectId).stream;

  @override
  Stream<List<Deployment>> watchDeployments(String projectId) => _deploysOf(projectId).stream;

  /// Replaces [projectId]'s deployments (newest first), as a poll would.
  void setDeployments(String projectId, List<Deployment> deployments) =>
      _deploysOf(projectId).value = deployments;

  /// [projectId]'s deployments now.
  List<Deployment> deploymentsOf(String projectId) => _deploysOf(projectId).value;

  @override
  Future<AppResult<void>> refresh(String projectId) async {
    await Future<void>.delayed(latency);
    final s = _runsOf(projectId);
    s.value = [...s.value];
    return const Ok(null);
  }

  @override
  Future<AppResult<List<WorkflowJob>>> jobs(String projectId, int runId) async {
    await Future<void>.delayed(latency);
    final run = _run(projectId, runId);
    if (run == null) return const Err(NotFoundFailure('Run not found'));
    return Ok(Seed.jobs(run));
  }

  /// Annotations by job id (default: none).
  final annotations = <int, List<JobAnnotation>>{};

  /// Logs by job id (default: a few lines per step of a started job).
  final logs = <int, String?>{};

  @override
  Future<AppResult<List<JobAnnotation>>> jobAnnotations(String projectId, int jobId) async {
    await Future<void>.delayed(latency);
    return Ok(annotations[jobId] ?? const []);
  }

  @override
  Future<AppResult<String?>> jobLog(String projectId, int jobId) async {
    await Future<void>.delayed(latency);
    if (logs.containsKey(jobId)) return Ok(logs[jobId]);
    for (final run in _runsOf(projectId).value) {
      for (final job in Seed.jobs(run)) {
        if (job.id != jobId) continue;
        if (job.steps.isEmpty || job.startedAt == null) return const Ok(null);
        return Ok(
          [
            for (final s in job.steps) ...['##[group]${s.name}', '${s.name}: ok', '##[endgroup]'],
          ].map((l) => '2026-01-01T00:00:00.0000000Z $l').join('\n'),
        );
      }
    }
    return const Err(NotFoundFailure('Job not found'));
  }

  /// What [refHead] says about a ref's checks (by ref or SHA), over the
  /// seeded runs.
  final checks = <String, BoardChecks>{};

  /// The commit the last [dispatchDeploy] was pinned to.
  String? lastDispatchSha;

  /// Refs [refHead] doesn't know (no such branch, tag or commit).
  final unknownRefs = <String>{'nope'};

  @override
  Future<AppResult<String>> defaultBranch(String projectId) async {
    await Future<void>.delayed(latency);
    return const Ok('main');
  }

  @override
  Future<AppResult<RefHead>> refHead(String projectId, String ref) async {
    await Future<void>.delayed(latency);
    if (unknownRefs.contains(ref)) return Err(NotFoundFailure('No branch, tag or commit "$ref"'));
    final sha = fakeRefSha(projectId, ref);
    final runs = _runsOf(projectId).value.where((r) => r.headSha == sha && r.name != 'Deploy');
    final head = runs.firstOrNull;
    return Ok(
      RefHead(
        ref: ref,
        sha: sha,
        message: head?.displayTitle ?? 'Latest commit on $ref',
        checks:
            checks[ref] ??
            checks[sha] ??
            (head != null
                ? BoardChecks(state: CiState.of([head]))
                : sha == Seed.boardHeads[projectId]
                ? Seed.boardChecks[projectId] ?? BoardChecks.none
                : BoardChecks.none),
      ),
    );
  }

  @override
  Future<AppResult<void>> dispatchDeploy(
    String projectId,
    VaultEnv environment, {
    required String ref,
    String? sha,
    DeployTarget runOn = DeployTarget.pool,
  }) async {
    await Future<void>.delayed(latency);
    if (runOn == DeployTarget.laptop) {
      return const Err(UnknownFailure('Deploying from this machine is coming soon'));
    }
    if (failWrites) return const Err(NetworkFailure());
    if (environment == VaultEnv.prod && sha == null) {
      return const Err(UnknownFailure('A prod deploy needs the exact commit it was checked at'));
    }
    lastDispatchSha = sha;
    final now = DateTime.now();
    final id = _nextId++;
    final repo = Seed.pipelineProjects.where((p) => p.projectId == projectId).firstOrNull?.repo;
    if (repo == null) return const Err(NotFoundFailure('No pipeline for this project'));
    final runs = _runsOf(projectId);
    runs.value = [
      WorkflowRun(
        id: id,
        name: 'Deploy',
        runNumber: (runs.value.firstOrNull?.runNumber ?? 0) + 1,
        headBranch: ref,
        headSha: '0' * 40,
        event: 'workflow_dispatch',
        actor: 'alfinjiji',
        status: RunStatus.queued,
        createdAt: now,
        updatedAt: now,
        htmlUrl: Uri.parse('https://github.com/${repo.fullName}/actions/runs/$id'),
      ),
      ...runs.value,
    ];
    final deploys = _deploysOf(projectId);
    deploys.value = [
      Deployment(
        id: id,
        sha: '0' * 40,
        ref: ref,
        environment: environment == VaultEnv.prod ? 'production' : environment.name,
        creator: 'alfinjiji',
        state: DeploymentState.queued,
        source: runOn == DeployTarget.hosted ? DeploySource.hosted : DeploySource.runner,
        createdAt: now,
        updatedAt: now,
      ),
      ...deploys.value,
    ];
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> rerun(String projectId, int runId, {bool failedOnly = false}) async {
    await Future<void>.delayed(latency);
    final run = _run(projectId, runId);
    if (run == null) return const Err(NotFoundFailure('Run not found'));
    if (rerunMayDeployProd(run)) return const Err(ConflictFailure(kNoProdRerun));
    if (run.isActive) return const Err(ConflictFailure('The run is still going'));
    if (failedOnly && !run.isFailed) return const Err(ConflictFailure('No failed jobs to re-run'));
    if (failWrites) return const Err(NetworkFailure());
    _replace(
      projectId,
      run.copyWith(status: RunStatus.queued, conclusion: () => null, updatedAt: DateTime.now()),
    );
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> rerunOnHosted(String projectId, int runId) async {
    await Future<void>.delayed(latency);
    final run = _run(projectId, runId);
    if (run == null) return const Err(NotFoundFailure('Run not found'));
    if (rerunMayDeployProd(run)) return const Err(ConflictFailure(kNoProdRerun));
    if (failWrites) return const Err(NetworkFailure());
    _replace(
      projectId,
      run.copyWith(
        status: RunStatus.queued,
        conclusion: () => null,
        updatedAt: DateTime.now(),
        hostName: () => null,
      ),
    );
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> cancel(String projectId, int runId) async {
    await Future<void>.delayed(latency);
    final run = _run(projectId, runId);
    if (run == null) return const Err(NotFoundFailure('Run not found'));
    if (!run.isActive) return const Err(ConflictFailure('The run has already finished'));
    if (failWrites) return const Err(NetworkFailure());
    _replace(
      projectId,
      run.copyWith(
        status: RunStatus.completed,
        conclusion: () => RunConclusion.cancelled,
        updatedAt: DateTime.now(),
      ),
    );
    return const Ok(null);
  }
}

/// In-memory [RunnerHostRepo] seeded with [Seed.runnerHosts].
class FakeRunnerHostRepo implements RunnerHostRepo {
  FakeRunnerHostRepo({List<RunnerHost>? hosts, this.latency = Duration.zero})
    : _hosts = ValueStream(hosts ?? Seed.runnerHosts());

  final Duration latency;
  final ValueStream<List<RunnerHost>> _hosts;

  /// What [probe] answers per server id; missing ids get [Seed.hostProbe].
  final probes = <String, AppResult<RunnerHostProbe>>{};

  /// Replaces the hosts (to drive UI states in tests).
  set hosts(List<RunnerHost> hosts) => _hosts.value = hosts;
  List<RunnerHost> get hosts => _hosts.value;

  @override
  Stream<List<RunnerHost>> watchHosts() => _hosts.stream;

  /// Reachable hosts (no [RunnerHost.readError]) report a fresh status.
  @override
  Future<AppResult<void>> refresh() async {
    await Future<void>.delayed(latency);
    final now = DateTime.now();
    _hosts.value = [
      for (final h in _hosts.value)
        switch (h.status) {
          final s? when h.readError == null => h.copyWith(status: s.copyWith(updatedAt: now)),
          _ => h,
        },
    ];
    // Settings saved while a host was unreachable go out once it answers.
    _hosts.value = [for (final h in _hosts.value) h.configPushPending && _reachable(h) ? _applied(h) : h];
    return const Ok(null);
  }

  @override
  Future<AppResult<RunnerHostProbe>> probe(String serverId) async {
    await Future<void>.delayed(latency);
    return probes[serverId] ?? const Ok(Seed.hostProbe);
  }

  @override
  Future<AppResult<RunnerHost>> add({
    required String serverId,
    required String name,
    RunnerHostProbe? probe,
    List<String> labels = const ['wp-ci', 'wp-deploy'],
  }) async {
    await Future<void>.delayed(latency);
    if (name.trim().isEmpty) return const Err(UnknownFailure('Give the host a name'));
    if (_hosts.value.any((h) => h.serverId == serverId)) {
      return const Err(UnknownFailure('That server is already a runner host'));
    }
    final host = RunnerHost(
      id: 'host-$serverId',
      name: name.trim(),
      serverId: serverId,
      labels: labels,
      probe: probe,
      readError: probe?.agentInstalled ?? false ? null : 'wp-agent is not installed on this host yet',
    );
    _hosts.value = [..._hosts.value, host];
    return Ok(host);
  }

  /// What each management call did, oldest first (`install host-x`, `drain host-x`, …).
  final actions = <String>[];

  /// When set, every management call fails with it.
  AppFailure? actionError;

  @override
  Future<AppResult<void>> remove(String hostId, {bool stopAgent = false}) async {
    await Future<void>.delayed(latency);
    final list = _hosts.value;
    if (!list.any((h) => h.id == hostId)) return const Err(NotFoundFailure());
    if (stopAgent) {
      if (actionError case final e?) return Err(e);
      actions.add('stop $hostId');
    }
    _hosts.value = [
      for (final h in list)
        if (h.id != hostId) h,
    ];
    return const Ok(null);
  }

  Future<AppResult<RunnerHost>> _act(
    String hostId,
    String action,
    RunnerHost Function(RunnerHost h) change,
  ) async {
    await Future<void>.delayed(latency);
    final host = _hosts.value.where((h) => h.id == hostId).firstOrNull;
    if (host == null) return const Err(NotFoundFailure());
    if (actionError case final e?) return Err(e);
    actions.add('$action $hostId');
    final next = change(host);
    _hosts.value = [for (final h in _hosts.value) h.id == hostId ? next : h];
    return Ok(next);
  }

  /// A running agent at the shipped version, its status fresh.
  RunnerHost _installed(RunnerHost h) {
    final now = DateTime.now();
    final s =
        h.status ??
        HostStatus(hostId: h.id, hostName: h.name, updatedAt: now, slots: {for (final l in h.labels) l: 1});
    return h.copyWith(
      status: HostStatus.fromJson({
        ..._statusJson(s),
        'agentVersion': kAgentVersion,
        'updatedAt': now.toUtc().toIso8601String(),
      }),
      readError: () => null,
      offline: false,
    );
  }

  static Map<String, Object?> _statusJson(HostStatus s) => {
    'hostId': s.hostId,
    'hostName': s.hostName,
    'appliedConfigVersion': s.appliedConfigVersion,
    'updatedAt': s.updatedAt.toUtc().toIso8601String(),
    'gate': s.gate,
    'draining': s.draining,
    'slots': s.slots,
  };

  @override
  Future<AppResult<String>> install(String hostId, {String? runnerPat}) async {
    final r = await _act(
      hostId,
      'install',
      (h) => _installed(h).copyWith(
        hasRunnerPat: h.hasRunnerPat || runnerPat != null,
        configVersion: (h.configVersion ?? 0) + 1,
      ),
    );
    return r.map((h) => 'wp-agent $kAgentVersion is up on ${h.name}');
  }

  @override
  Future<AppResult<String>> update(String hostId) async {
    final r = await _act(hostId, 'update', _installed);
    return r.map((h) => 'wp-agent $kAgentVersion is up on ${h.name}');
  }

  @override
  Future<AppResult<int>> pushConfig(String hostId) async {
    final r = await _act(hostId, 'config', (h) => h.copyWith(configVersion: (h.configVersion ?? 0) + 1));
    return r.map((h) => h.configVersion!);
  }

  @override
  Future<AppResult<void>> setRunnerPat(String hostId, String pat) async {
    if (pat.trim().isEmpty) return const Err(UnknownFailure('Paste the runner PAT'));
    final r = await _act(hostId, 'pat', (h) => h.copyWith(hasRunnerPat: true));
    return r.map((_) {});
  }

  RunnerHost _drained(RunnerHost h, bool draining) => h.copyWith(
    draining: draining,
    status: switch (h.status) {
      final s? => HostStatus.fromJson({..._statusJson(s), 'draining': draining || !h.enabled}),
      null => null,
    },
  );

  @override
  Future<AppResult<void>> setDraining(String hostId, bool draining) async {
    final r = await _act(hostId, draining ? 'drain' : 'resume', (h) => _drained(h, draining));
    return r.map((_) {});
  }

  /// A host the fake can "reach": no read error and not offline.
  static bool _reachable(RunnerHost h) => h.readError == null && !h.offline;

  /// A new configVersion that the agent applies at once; pending when unreachable.
  RunnerHost _applied(RunnerHost h) {
    if (!_reachable(h)) return h.copyWith(configPushPending: true);
    final v = (h.configVersion ?? h.status?.appliedConfigVersion ?? 0) + 1;
    return h.copyWith(
      configVersion: v,
      configPushPending: false,
      configPushError: () => null,
      status: switch (h.status) {
        final s? => HostStatus.fromJson({..._statusJson(s), 'appliedConfigVersion': v}),
        null => null,
      },
    );
  }

  @override
  Future<AppResult<int?>> saveSettings(
    String hostId, {
    required HostSettings settings,
    required List<String> labels,
    required bool enabled,
    required bool draining,
  }) async {
    final r = await _act(
      hostId,
      'settings',
      (h) => _applied(_drained(h.copyWith(settings: settings, labels: labels, enabled: enabled), draining)),
    );
    return r.map((h) => h.configPushPending ? null : h.configVersion);
  }

  @override
  Future<AppResult<int?>> applyConfig(String hostId) async {
    final r = await _act(hostId, 'apply', _applied);
    return r.map((h) => h.configPushPending ? null : h.configVersion);
  }

  @override
  Future<AppResult<void>> setEnabled(String hostId, bool enabled) async {
    final r = await _act(
      hostId,
      enabled ? 'enable' : 'disable',
      (h) => _drained(h.copyWith(enabled: enabled), h.draining),
    );
    return r.map((_) {});
  }
}

/// In-memory [PipelineQueueStore]; null (never saved) unless given.
class FakePipelineQueueStore implements PipelineQueueStore {
  FakePipelineQueueStore([PipelineQueueSettings? initial]) : _value = ValueStream(initial);
  final ValueStream<PipelineQueueSettings?> _value;

  PipelineQueueSettings? get value => _value.value;

  @override
  Stream<PipelineQueueSettings?> watch() => _value.stream;

  @override
  Future<AppResult<void>> save(PipelineQueueSettings settings) async {
    if (validateQueueSettings(settings) case final e when e.isNotEmpty) {
      return Err(UnknownFailure(e.values.first));
    }
    _value.value = settings;
    return const Ok(null);
  }
}

/// In-memory [PipelineProjectStore] seeded with [Seed.pipelineProjects].
class FakePipelineProjectStore implements PipelineProjectStore {
  FakePipelineProjectStore([List<PipelineProject>? projects])
    : _projects = ValueStream(projects ?? Seed.pipelineProjects);

  final ValueStream<List<PipelineProject>> _projects;

  @override
  Stream<List<PipelineProject>> watch() => _projects.stream;

  @override
  Future<AppResult<PipelineProject>> save(PipelineProject project) async {
    if (project.maxParallel < 1) return const Err(UnknownFailure('Max parallel must be at least 1'));
    final list = _projects.value;
    final exists = list.any((p) => p.projectId == project.projectId);
    _projects.value = exists
        ? [for (final p in list) p.projectId == project.projectId ? project : p]
        : [...list, project];
    return Ok(project);
  }

  @override
  Future<AppResult<void>> delete(String projectId) async {
    final list = _projects.value;
    if (!list.any((p) => p.projectId == projectId)) return const Err(NotFoundFailure());
    _projects.value = [
      for (final p in list)
        if (p.projectId != projectId) p,
    ];
    return const Ok(null);
  }
}

/// Validates a binding the way every [DeploySecretBindingStore] does.
AppFailure? checkDeploySecretBinding(DeploySecretBinding b) {
  if (b.environment == VaultEnv.dev) return const UnknownFailure('Deploys use staging or prod, not dev');
  if (!DeployRecipe.envNamePattern.hasMatch(b.envVar)) {
    return UnknownFailure('"${b.envVar}" is not a valid variable name (A-Z, 0-9, _)');
  }
  if (b.vaultEntryId.isEmpty) return const UnknownFailure('Pick a vault entry');
  if (b.vaultEntryId.startsWith(DeploySecretBinding.serverPrefix) && b.server == null) {
    return const UnknownFailure('Pick a server profile and a field');
  }
  return null;
}

/// In-memory [DeploySecretBindingStore] seeded with [Seed.deploySecretBindings].
class FakeDeploySecretBindingStore implements DeploySecretBindingStore {
  FakeDeploySecretBindingStore([List<DeploySecretBinding>? bindings])
    : _all = ValueStream(bindings ?? Seed.deploySecretBindings);

  final ValueStream<List<DeploySecretBinding>> _all;

  static bool _same(DeploySecretBinding a, DeploySecretBinding b) =>
      a.projectId == b.projectId && a.environment == b.environment && a.envVar == b.envVar;

  @override
  Stream<List<DeploySecretBinding>> watch(String projectId) => _all.stream.map(
    (l) =>
        [
          for (final b in l)
            if (b.projectId == projectId) b,
        ]..sort(
          (a, b) => a.envVar == b.envVar
              ? a.environment.name.compareTo(b.environment.name)
              : a.envVar.compareTo(b.envVar),
        ),
  );

  @override
  Future<AppResult<void>> bind(DeploySecretBinding binding) async {
    if (checkDeploySecretBinding(binding) case final f?) return Err(f);
    _all.value = [
      for (final b in _all.value)
        if (!_same(b, binding)) b,
      binding,
    ];
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> unbind(String projectId, VaultEnv environment, String envVar) async {
    _all.value = [
      for (final b in _all.value)
        if (b.projectId != projectId || b.environment != environment || b.envVar != envVar) b,
    ];
    return const Ok(null);
  }
}

/// Serves recipe text per project id (default [Seed.deployRecipes]) as if
/// read from each clone's `.workpulse/deploy.yml`.
class FakeDeployRecipeSource implements DeployRecipeSource {
  FakeDeployRecipeSource([Map<String, String>? recipes]) : recipes = recipes ?? Seed.deployRecipes;

  final Map<String, String> recipes;

  @override
  Future<AppResult<DeployRecipe?>> load(Project project) async {
    final text = recipes[project.id];
    if (text == null || project.localPath == null) return const Ok(null);
    try {
      return Ok(parseDeployRecipe(text, file: '${project.localPath}/$kDeployRecipePath'));
    } on FormatException catch (e) {
      return Err(UnknownFailure(e.message));
    }
  }
}

/// A [LocalDeployRun] that prints a few lines and exits with [FakeLocalDeployer.exitCode].
class FakeLocalDeployRun implements LocalDeployRun {
  FakeLocalDeployRun._(this.plan, this.deploymentId);

  @override
  final LocalDeployPlan plan;

  @override
  final int? deploymentId;

  final _output = StreamController<String>();
  final _exit = Completer<int>();

  @override
  Stream<String> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  void _finish(int code, [String? line]) {
    if (_exit.isCompleted) return;
    if (line != null) _output.add(line);
    _exit.complete(code);
    unawaited(_output.close());
  }

  @override
  Future<void> cancel() async => _finish(130, 'Cancelled.');
}

/// Pretends to deploy from this machine: plans from the recipes in
/// [recipes] (default [Seed.deployRecipes]), the bindings in [bindings] and
/// whether [vault] is unlocked; runs print a few lines. Secret values never
/// reach the output.
class FakeLocalDeployer implements LocalDeployer {
  FakeLocalDeployer({
    this.latency = Duration.zero,
    Map<String, String>? recipes,
    DeploySecretBindingStore? bindings,
    this.vault,
    List<Project>? projects,
  }) : recipes = recipes ?? Seed.deployRecipes,
       bindings = bindings ?? FakeDeploySecretBindingStore(),
       projects = projects ?? Seed.projects;

  final Duration latency;
  final Map<String, String> recipes;
  final DeploySecretBindingStore bindings;

  /// Null: always unlocked.
  final VaultRepo? vault;
  final List<Project> projects;

  /// The exit code the next deploys finish with.
  int exitCode = 0;

  /// When true, runs keep running until [finish] or their cancel.
  bool hold = false;

  /// Every run started, oldest first.
  final runs = <FakeLocalDeployRun>[];

  /// Ends every held run still running with [code].
  void finish([int? code]) {
    for (final r in runs) {
      r._finish(code ?? exitCode, (code ?? exitCode) == 0 ? 'Done.' : 'Failed.');
    }
  }

  final _running = <String>{};
  var _nextDeployment = 7000;

  /// How many times [recover] ran.
  int recovered = 0;

  @override
  Future<AppResult<LocalDeployPlan>> plan(
    PipelineProject project,
    VaultEnv environment, {
    required String ref,
  }) async {
    await Future<void>.delayed(latency);
    final path = projects.where((p) => p.id == project.projectId).firstOrNull?.localPath;
    if (path == null) return const Err(UnknownFailure('Set a local folder for this project first'));
    final text = recipes[project.projectId];
    if (text == null) return Err(NotFoundFailure('No $kDeployRecipePath at $ref'));
    if (ref.trim().isEmpty || ref == 'missing') return Err(NotFoundFailure("Couldn't find $ref"));
    try {
      return Ok(
        LocalDeployPlan.of(
          projectId: project.projectId,
          repo: project.repo,
          localPath: path,
          environment: environment,
          ref: ref,
          sha: shas[ref] ?? fakeRefSha(project.projectId, ref),
          recipe: parseDeployRecipe(text),
          bindings: await bindings.watch(project.projectId).first,
          vaultUnlocked: vault?.isUnlocked ?? true,
        ),
      );
    } on FormatException catch (e) {
      return Err(UnknownFailure(e.message));
    }
  }

  /// Overrides the commit [plan] resolves a ref to (a ref that moved on).
  final shas = <String, String>{};

  /// A check of this name fails (the deploy then doesn't start).
  String? failingCheck;

  /// How the last run was started.
  ({bool runChecks, String? hostId})? lastRun;

  @override
  Future<AppResult<LocalDeployRun>> run(
    LocalDeployPlan plan, {
    bool runChecks = true,
    RunnerHost? host,
  }) async {
    if (plan.blocker case final b?) return Err(VaultFailure(b));
    if (host != null && host.serverId == null) {
      return const Err(NotFoundFailure('This host has no server profile'));
    }
    if (runChecks) {
      if (noProdChecksReason(plan.environment, plan.recipe) case final why?) return Err(ConflictFailure(why));
    }
    final slot = '${plan.projectId}/${plan.environment.name}';
    if (!_running.add(slot)) return const Err(ConflictFailure('A deploy is already running'));
    lastRun = (runChecks: runChecks, hostId: host?.id);
    final run = FakeLocalDeployRun._(plan, _nextDeployment++);
    final where = host == null ? 'this machine' : host.name;
    run._output.add(
      'Deploying ${plan.repo.fullName} ${plan.ref} (${plan.shortSha}) to ${plan.environment.name} on $where',
    );
    var failed = false;
    if (runChecks) {
      for (final c in plan.recipe.checks) {
        run._output.add('▸ Check ${c.name}: \$ ${c.run}');
        if (c.name == failingCheck) {
          failed = true;
          run._output.add('✗ ${c.name} failed');
          break;
        }
        run._output.add('✓ ${c.name} passed');
      }
    }
    if (!failed) {
      run._output
        ..add('\$ ${plan.recipe.command}')
        ..add('Deploying with ${plan.recipe.env.length} secret(s)…');
    }
    unawaited(run.exitCode.whenComplete(() => _running.remove(slot)));
    runs.add(run);
    final code = failed ? 1 : exitCode;
    if (!hold || failed) {
      unawaited(
        Future<void>.delayed(latency).then((_) => run._finish(code, code == 0 ? 'Done.' : 'Failed.')),
      );
    }
    return Ok(run);
  }

  @override
  Future<void> recover() async => recovered++;
}

/// The commit the fakes resolve [ref] to: a full SHA is itself, a branch its
/// newest seeded CI run's commit, anything else a made-up one.
String fakeRefSha(String projectId, String ref) => isFullCommitSha(ref)
    ? ref
    : Seed.runs(projectId)
              .where((r) => (r.headBranch == ref || r.headSha == ref) && r.name != 'Deploy')
              .firstOrNull
              ?.headSha ??
          ref.hashCode.toUnsigned(32).toRadixString(16).padLeft(8, '0').padRight(40, 'b');
