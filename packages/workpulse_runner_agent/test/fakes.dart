import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

class FakeGitHub implements GitHubApi {
  /// repo -> visibility (`private`, `public`, `internal`); missing = 404.
  final Map<String, String> visibility = {};

  /// repo -> registered runners.
  final Map<String, List<RunnerInfo>> runners = {};
  final List<String> deleted = [];
  final List<String> tokensIssued = [];
  GitHubException? tokenError;
  var _next = 0;

  @override
  Future<String> registrationToken(String repo) async {
    if (tokenError != null) throw tokenError!;
    final t = 'REGTOKEN-${++_next}-secret';
    tokensIssued.add(t);
    return t;
  }

  /// Simulates `config.sh` registering [name].
  void register(String repo, String name, {bool online = true, bool busy = false}) {
    final list = runners.putIfAbsent(repo, () => []);
    list.removeWhere((r) => r.name == name);
    list.add(RunnerInfo(id: ++_next, name: name, online: online, busy: busy));
  }

  @override
  Future<List<RunnerInfo>> listRunners(String repo) async => List.of(runners[repo] ?? const []);

  @override
  Future<void> deleteRunner(String repo, int id) async {
    final list = runners[repo] ?? [];
    final r = list.firstWhere((r) => r.id == id);
    list.remove(r);
    deleted.add(r.name);
  }

  // --- Actions queue ---

  /// repo -> workflow runs (their status is derived from their jobs).
  final Map<String, List<FakeRun>> runs = {};
  final Map<String, String> defaultBranches = {};

  /// Every queue request: `runs <repo> <status> 200|304`, `jobs <runId> 200|304`.
  final List<String> queueCalls = [];
  GitHubException? queueError;
  var _runIds = 100;

  /// Adds a run with one queued job and returns the job.
  FakeJob queueJob(
    String repo, {
    required String name,
    List<String> labels = const ['self-hosted', 'workpulse', 'wp-ci'],
    String event = 'pull_request',
    String headBranch = 'feat/x',
    String? displayTitle,
    required DateTime createdAt,
  }) {
    final run = FakeRun(
      id: ++_runIds,
      name: name,
      event: event,
      headBranch: headBranch,
      displayTitle: displayTitle ?? name,
    );
    final job = FakeJob(id: run.id * 10, runId: run.id, name: name, labels: labels, createdAt: createdAt);
    run.jobs.add(job);
    runs.putIfAbsent(repo, () => []).add(run);
    return job;
  }

  @override
  Future<RepoInfo> getRepo(String repo) async {
    final v = visibility[repo];
    if (v == null) throw GitHubException('read repo $repo: 404 Not Found', statusCode: 404);
    return RepoInfo(private: v == 'private', visibility: v, defaultBranch: defaultBranches[repo] ?? 'main');
  }

  @override
  Future<Conditional<List<QueueRun>>> listRuns(String repo, {required String status, String? etag}) async {
    if (queueError != null) throw queueError!;
    final list = [
      for (final r in runs[repo] ?? const <FakeRun>[])
        if (r.status == status) r,
    ];
    final tag = '"${list.map((r) => '${r.id}@${r.updatedAt}').join(',')}"';
    final hit = etag == tag;
    queueCalls.add('runs $repo $status ${hit ? 304 : 200}');
    if (hit) return Conditional(null, tag);
    return Conditional([
      for (final r in list)
        QueueRun(
          id: r.id,
          name: r.name,
          event: r.event,
          status: r.status,
          headBranch: r.headBranch,
          displayTitle: r.displayTitle,
          updatedAt: '${r.updatedAt}',
        ),
    ], tag);
  }

  @override
  Future<Conditional<List<QueueJob>>> listRunJobs(String repo, int runId, {String? etag}) async {
    if (queueError != null) throw queueError!;
    final run = runs[repo]!.firstWhere((r) => r.id == runId);
    final tag = '"${run.jobs.map((j) => '${j.id}:${j.status}').join(',')}"';
    final hit = etag == tag;
    queueCalls.add('jobs $runId ${hit ? 304 : 200}');
    if (hit) return Conditional(null, tag);
    return Conditional([
      for (final j in run.jobs)
        QueueJob(
          id: j.id,
          runId: runId,
          name: j.name,
          status: j.status,
          labels: j.labels,
          createdAt: j.createdAt,
          startedAt: j.startedAt,
          completedAt: j.completedAt,
        ),
    ], tag);
  }

  // --- variables and billing ---

  /// repo -> variable name -> value.
  final Map<String, Map<String, String>> variables = {};

  /// Every variable request: `GET|PUT|DELETE <repo> <name>`.
  final List<String> variableCalls = [];
  GitHubException? variableError;

  /// Actions minutes the billing API reports; null = the endpoint fails with [billingError].
  int? minutesUsed = 100;
  GitHubException billingError = GitHubException('billing usage: 404 Not Found', statusCode: 404);
  int billingCalls = 0;

  /// Called after every variable write (to simulate a racing host).
  void Function(String repo, String name, String value)? onPutVariable;

  @override
  Future<String?> getVariable(String repo, String name) async {
    variableCalls.add('GET $repo $name');
    if (variableError != null) throw variableError!;
    return variables[repo]?[name];
  }

  @override
  Future<void> putVariable(String repo, String name, String value) async {
    variableCalls.add('PUT $repo $name');
    if (variableError != null) throw variableError!;
    variables.putIfAbsent(repo, () => {})[name] = value;
    onPutVariable?.call(repo, name, value);
  }

  @override
  Future<void> deleteVariable(String repo, String name) async {
    variableCalls.add('DELETE $repo $name');
    if (variableError != null) throw variableError!;
    variables[repo]?.remove(name);
  }

  @override
  Future<int> actionsMinutesUsed(String account, {required int year, required int month}) async {
    billingCalls++;
    final m = minutesUsed;
    if (m == null) throw billingError;
    return m;
  }

  /// A runner of [repo] takes [job]: it turns busy and the job `in_progress`.
  void assign(String repo, FakeJob job, String runnerName) {
    job.status = 'in_progress';
    _touch(repo, job);
    register(repo, runnerName, busy: true);
  }

  void finish(String repo, FakeJob job, {DateTime? startedAt, DateTime? completedAt}) {
    job.status = 'completed';
    job.startedAt = startedAt;
    job.completedAt = completedAt;
    _touch(repo, job);
  }

  void _touch(String repo, FakeJob job) => runs[repo]!.firstWhere((r) => r.id == job.runId).updatedAt++;
}

class FakeRun {
  FakeRun({
    required this.id,
    required this.name,
    required this.event,
    required this.headBranch,
    required this.displayTitle,
  });
  final int id;
  final String name;
  final String event;
  final String headBranch;
  final String displayTitle;
  final List<FakeJob> jobs = [];
  int updatedAt = 0;

  String get status => jobs.every((j) => j.status == 'queued')
      ? 'queued'
      : jobs.every((j) => j.status == 'completed')
      ? 'completed'
      : 'in_progress';
}

class FakeJob {
  FakeJob({
    required this.id,
    required this.runId,
    required this.name,
    required this.labels,
    required this.createdAt,
  });
  final int id;
  final int runId;
  final String name;
  final List<String> labels;
  final DateTime createdAt;
  String status = 'queued';
  DateTime? startedAt;
  DateTime? completedAt;
}

class FakeContainer {
  FakeContainer(this.spec);
  final ContainerSpec spec;
  bool running = true;
  int? exitCode;
}

class FakeDocker implements Docker {
  final Map<String, FakeContainer> containers = {};
  final Map<String, Map<String, String>> volumes = {};
  final Map<String, Map<String, String>> networks = {};
  final List<ContainerSpec> runs = [];

  /// Unlabelled resources that must never be touched.
  final Set<String> foreignContainers = {'someone-elses-db'};
  void Function(ContainerSpec spec)? onRun;
  void Function(Iterable<String> names)? onRemoveVolumes;
  DockerException? runError;

  void exit(String name, int code) {
    containers[name]!
      ..running = false
      ..exitCode = code;
  }

  @override
  Future<void> createNetwork(String name, Map<String, String> labels) async {
    if (networks.containsKey(name)) throw DockerException('network $name already exists');
    networks[name] = labels;
  }

  @override
  Future<void> createVolume(String name, Map<String, String> labels) async {
    volumes.putIfAbsent(name, () => labels);
  }

  @override
  Future<void> run(ContainerSpec spec) async {
    if (runError != null) throw runError!;
    if (containers.containsKey(spec.name)) throw DockerException('name ${spec.name} in use');
    containers[spec.name] = FakeContainer(spec);
    runs.add(spec);
    onRun?.call(spec);
  }

  @override
  Future<List<ContainerStatus>> listContainers() async => [
    for (final c in containers.values)
      ContainerStatus(name: c.spec.name, running: c.running, exitCode: c.exitCode, labels: c.spec.labels),
  ];

  @override
  Future<List<DockerResource>> listVolumes() async => [
    for (final e in volumes.entries) DockerResource(e.key, e.value),
  ];

  @override
  Future<List<DockerResource>> listNetworks() async => [
    for (final e in networks.entries) DockerResource(e.key, e.value),
  ];

  @override
  Future<void> removeContainers(Iterable<String> names) async {
    for (final n in names) {
      if (containers[n]?.spec.labels[agentLabel] == '1') containers.remove(n);
    }
  }

  @override
  Future<void> removeVolumes(Iterable<String> names) async {
    onRemoveVolumes?.call(names);
    for (final n in names) {
      if (volumes[n]?[agentLabel] == '1') volumes.remove(n);
    }
  }

  @override
  Future<void> removeNetworks(Iterable<String> names) async {
    for (final n in names) {
      if (networks[n]?[agentLabel] == '1') networks.remove(n);
    }
  }

  @override
  Future<String> logsTail(String name, int lines) async => 'config failed';
}

class MemorySink implements StatusSink {
  final List<Map<String, Object?>> written = [];
  Map<String, Object?> get last => written.last;

  @override
  Future<void> write(AgentStatus status) async => written.add(status.toJson());
}

class FakeProbe implements HostProbe {
  int cpus = 8;
  int memoryMb = 31890;
  double? load1 = 0.8;
  double? memoryUsedPercent = 41.2;

  @override
  HostCapability capability() => HostCapability(cpus: cpus, memoryMb: memoryMb, arch: 'x64', os: 'linux');
  @override
  HostLoad load() => HostLoad(load1: load1, memoryUsedPercent: memoryUsedPercent);
}

class FakeDiskProbe implements DiskProbe {
  /// Free GiB reported by the next [measure].
  double freeGb = 100;
  Object? error;
  int calls = 0;

  @override
  Future<DockerDisk?> measure() async {
    calls++;
    if (error != null) throw error!;
    const gib = 1024 * 1024 * 1024;
    return DockerDisk(rootDir: '/var/lib/docker', totalBytes: 500 * gib, freeBytes: (freeGb * gib).round());
  }
}

class FakeClock {
  DateTime now = DateTime.utc(2026, 12, 8, 9);
  void advance(Duration d) => now = now.add(d);
}
