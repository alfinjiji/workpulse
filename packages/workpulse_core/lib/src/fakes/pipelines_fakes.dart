import 'dart:async';

import '../failures.dart';
import '../models/pipelines.dart';
import '../models/vault.dart';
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

  @override
  Future<AppResult<void>> dispatchDeploy(
    String projectId,
    VaultEnv environment, {
    required String ref,
  }) async {
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(NetworkFailure());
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
        source: DeploySource.runner,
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

  /// Replaces the hosts (to drive UI states in tests).
  set hosts(List<RunnerHost> hosts) => _hosts.value = hosts;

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

/// A [LocalDeployRun] that prints a few lines and exits with [FakeLocalDeployer.exitCode].
class FakeLocalDeployRun implements LocalDeployRun {
  FakeLocalDeployRun._();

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

/// Pretends to run the recipe. Secret values never reach the output.
class FakeLocalDeployer implements LocalDeployer {
  FakeLocalDeployer({this.latency = Duration.zero});

  final Duration latency;

  /// The exit code the next deploys finish with.
  int exitCode = 0;
  final _running = <String>{};

  @override
  Future<AppResult<LocalDeployRun>> deploy(
    String projectId,
    DeployRecipe recipe, {
    required VaultEnv environment,
    required Map<String, String> secrets,
  }) async {
    if (!recipe.allows(environment)) {
      return Err(UnknownFailure("deploy.yml doesn't allow ${environment.name}"));
    }
    final missing = recipe.env.where((n) => !secrets.containsKey(n)).toList();
    if (missing.isNotEmpty) return Err(VaultFailure('Missing secrets: ${missing.join(', ')}'));
    if (!_running.add(projectId)) return const Err(ConflictFailure('A deploy is already running'));
    final run = FakeLocalDeployRun._();
    run._output
      ..add('\$ ${recipe.command}')
      ..add('Deploying $projectId to ${environment.name} with ${recipe.env.length} secret(s)…');
    unawaited(run.exitCode.whenComplete(() => _running.remove(projectId)));
    unawaited(
      Future<void>.delayed(latency).then((_) => run._finish(exitCode, exitCode == 0 ? 'Done.' : 'Failed.')),
    );
    return Ok(run);
  }
}
