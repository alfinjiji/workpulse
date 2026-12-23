import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../crypto/crypto_box.dart';
import '../crypto/encrypted_vault_repo.dart';
import '../failures.dart';
import '../models/docker.dart';
import '../models/github.dart';
import '../models/local.dart';
import '../models/notes.dart';
import '../models/notification.dart';
import '../models/project.dart';
import '../models/release.dart';
import '../models/servers.dart';
import '../models/system.dart';
import '../system/power.dart';
import '../models/vault.dart';
import '../sync/board_sync.dart';
import '../sync/outbox.dart';
import '../update/release_assets.dart';
import '../ports/ports.dart';
import '../result.dart';
import '../switching/hosted_apps.dart';
import 'seed.dart';
import 'value_stream.dart';

/// In-memory implementations of every port, seeded with prototype data.
///
/// [latency] simulates network or process time so the UI shows its busy
/// states. Tests pass [Duration.zero].

class FakeGitHubAuth implements GitHubAuth {
  FakeGitHubAuth({this.latency = Duration.zero, GitHubAccount? signedIn}) : _account = ValueStream(signedIn);

  final Duration latency;
  final ValueStream<GitHubAccount?> _account;
  static const account = GitHubAccount(login: 'alfinjiji', name: 'Alfin Jiji');

  @override
  Stream<GitHubAccount?> watchAccount() => _account.stream;

  @override
  Future<AppResult<DeviceCode>> startDeviceFlow() async {
    await Future<void>.delayed(latency);
    return Ok(
      DeviceCode(
        deviceCode: 'fake-device-code',
        userCode: 'WDJB-MJHT',
        verificationUri: Uri.parse('https://github.com/login/device'),
        expiresAt: DateTime.now().add(const Duration(minutes: 15)),
        interval: const Duration(seconds: 5),
      ),
    );
  }

  @override
  Future<AppResult<GitHubAccount>> completeDeviceFlow(DeviceCode code) async {
    // Simulates the user approving on github.com.
    await Future<void>.delayed(latency * 10);
    if (_cancelled.remove(code.deviceCode)) return const Err(AuthFailure('Sign-in was cancelled'));
    _account.value = account;
    return const Ok(account);
  }

  final _cancelled = <String>{};

  @override
  void cancelDeviceFlow(DeviceCode code) => _cancelled.add(code.deviceCode);

  @override
  Future<AppResult<GitHubAccount>> signInWithToken(String token) async {
    await Future<void>.delayed(latency);
    if (token.trim().length < 20) return const Err(AuthFailure('That token looks too short'));
    _account.value = account;
    return const Ok(account);
  }

  @override
  Future<void> signOut() async => _account.value = null;
}

class FakeProjectRegistry implements ProjectRegistry {
  FakeProjectRegistry([List<Project>? projects]) : _projects = ValueStream(projects ?? Seed.projects);
  final ValueStream<List<Project>> _projects;

  @override
  Stream<List<Project>> watchProjects() => _projects.stream;

  @override
  Future<void> rename(String projectId, String? name) async => _projects.value = [
    for (final p in _projects.value)
      p.id == projectId ? p.copyWith(name: (name?.trim().isEmpty ?? true) ? p.id : name!.trim()) : p,
  ];

  @override
  Future<void> setGroup(List<String> projectIds, String? name) async => _projects.value = [
    for (final p in _projects.value)
      projectIds.contains(p.id)
          ? p.copyWith(group: () => (name?.trim().isEmpty ?? true) ? null : name!.trim())
          : p,
  ];
}

class FakeGitHubBoardRepo implements GitHubBoardRepo {
  FakeGitHubBoardRepo({this.latency = Duration.zero});

  final Duration latency;

  /// When true, writes fail with [NetworkFailure] (to exercise error states).
  bool failWrites = false;

  /// When set, GitHub refuses new issues with this reason.
  String? refuseCreate;

  /// Labels the fake repos don't have; optional ones are dropped.
  final missingLabels = <String>{};
  final _boards = <String, ValueStream<Board>>{};
  final _changes = StreamController<BoardChange>.broadcast();
  final _conflicts = StreamController<SyncConflict>.broadcast();

  /// Last failed move per card, so Retry can re-send it.
  final _failedMoves = <String, String>{};

  /// Simulates a change made on GitHub by someone else.
  void emitChange(BoardChange change) => _changes.add(change);

  /// Simulates GitHub winning a conflict.
  void emitConflict(SyncConflict conflict) => _conflicts.add(conflict);
  var _nextNumber = 80;

  ValueStream<Board> _board(String projectId) => _boards.putIfAbsent(
    projectId,
    () => ValueStream(Seed.board(Seed.projectById(projectId) ?? Seed.nestofar)),
  );

  void _replace(String projectId, String itemId, BoardItem Function(BoardItem) f) {
    final b = _board(projectId);
    b.value = b.value.copyWith(items: [for (final i in b.value.items) i.id == itemId ? f(i) : i]);
  }

  void _reorder(String projectId, String itemId, CardPosition position) {
    final b = _board(projectId);
    b.value = b.value.copyWith(items: BoardOps.place(b.value.items, itemId, position));
  }

  BoardItem? _find(String projectId, String itemId) {
    for (final i in _board(projectId).value.items) {
      if (i.id == itemId) return i;
    }
    return null;
  }

  @override
  Stream<Board> watchBoard(String projectId) => _board(projectId).stream;

  @override
  Future<AppResult<void>> refresh(String projectId) async {
    await Future<void>.delayed(latency);
    final b = _board(projectId);
    b.value = b.value.copyWith(syncedAt: DateTime.now());
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> moveItem(
    String projectId,
    String itemId,
    String toStatusOptionId, {
    CardPosition? position,
  }) async {
    final item = _find(projectId, itemId);
    if (item == null) return const Err(NotFoundFailure('Card not found'));
    if (position != null) _reorder(projectId, itemId, position);
    _replace(
      projectId,
      itemId,
      (i) => i.copyWith(statusOptionId: toStatusOptionId, syncState: SyncState.syncing),
    );
    await Future<void>.delayed(latency);
    if (failWrites) {
      _failedMoves['$projectId/$itemId'] = toStatusOptionId;
      _replace(projectId, itemId, (i) => i.copyWith(syncState: SyncState.failed));
      return const Err(NetworkFailure("Move didn't sync to GitHub"));
    }
    _failedMoves.remove('$projectId/$itemId');
    _replace(projectId, itemId, (i) => i.copyWith(syncState: SyncState.synced, updatedAt: DateTime.now()));
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> retrySync(String projectId, String itemId) async {
    final item = _find(projectId, itemId);
    if (item == null) return const Err(NotFoundFailure('Card not found'));
    return moveItem(projectId, itemId, _failedMoves['$projectId/$itemId'] ?? item.statusOptionId);
  }

  @override
  Stream<BoardChange> changes() => _changes.stream;

  @override
  Stream<SyncConflict> conflicts() => _conflicts.stream;

  @override
  Stream<OutboxOp> syncFailures() => const Stream.empty();

  Future<AppResult<BoardItem>> _create(String projectId, NewTask task, {required bool draft}) async {
    if (task.title.trim().isEmpty) return const Err(UnknownFailure('A title is required'));
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(NetworkFailure());
    if (refuseCreate case final reason?) return Err(UnknownFailure(reason));
    final number = draft ? null : _nextNumber++;
    final item = BoardItem(
      id: '$projectId-new-${DateTime.now().microsecondsSinceEpoch}',
      kind: draft ? BoardItemKind.draft : BoardItemKind.issue,
      number: number,
      title: task.title.trim(),
      body: task.body,
      statusOptionId: task.statusOptionId,
      labels: {
        ...task.labels,
        for (final l in task.optionalLabels)
          if (!missingLabels.contains(l)) l,
      }.toList(),
      assignees: task.assignees,
      updatedAt: DateTime.now(),
    );
    final b = _board(projectId);
    b.value = b.value.copyWith(items: [item, ...b.value.items]);
    return Ok(item);
  }

  @override
  Future<AppResult<BoardItem>> createIssue(String projectId, NewTask task) =>
      _create(projectId, task, draft: false);

  @override
  Future<AppResult<BoardItem>> createDraft(String projectId, NewTask task) =>
      _create(projectId, task, draft: true);

  @override
  Future<AppResult<BoardItem>> convertDraft(String projectId, String itemId) async {
    final item = _find(projectId, itemId);
    if (item == null || !item.isDraft) return const Err(NotFoundFailure('Draft not found'));
    await Future<void>.delayed(latency);
    final converted = item.copyWith(kind: BoardItemKind.issue, number: _nextNumber++);
    _replace(projectId, itemId, (_) => converted);
    return Ok(converted);
  }

  @override
  Future<AppResult<void>> updateItem(String projectId, String itemId, TaskPatch patch) async {
    if (_find(projectId, itemId) == null) return const Err(NotFoundFailure());
    if (patch.title != null && patch.title!.trim().isEmpty) {
      return const Err(UnknownFailure('A title is required'));
    }
    await Future<void>.delayed(latency);
    if (failWrites) return const Err(NetworkFailure());
    _replace(
      projectId,
      itemId,
      (i) => i.copyWith(
        title: patch.title,
        body: patch.body,
        labels: patch.labels,
        assignees: patch.assignees,
        updatedAt: DateTime.now(),
      ),
    );
    return const Ok(null);
  }
}

class FakePullRepo implements PullRepo {
  FakePullRepo([List<PullRequest>? pulls]) : _pulls = ValueStream(pulls ?? Seed.pulls());
  final ValueStream<List<PullRequest>> _pulls;

  @override
  Stream<List<PullRequest>> watch() => _pulls.stream;

  final merged = <(int, MergeMethod)>[];
  int refreshes = 0;

  @override
  Future<AppResult<void>> refresh() async {
    refreshes++;
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> merge(PullRequest pr, MergeMethod method) async {
    if (!pr.canMerge) return const Err(UnknownFailure('Pull request is not mergeable'));
    merged.add((pr.number, method));
    _pulls.value = [
      for (final p in _pulls.value) p.id == pr.id ? p.withState(PrState.merged, at: DateTime.now()) : p,
    ];
    return const Ok(null);
  }

  final deletedBranches = <String>[];

  @override
  Future<AppResult<void>> deleteBranch(PullRequest pr) async {
    if (pr.headRefId == null) return const Err(UnknownFailure("The branch is in another repository"));
    deletedBranches.add(pr.headRef);
    return const Ok(null);
  }

  /// PR id → commits behind its base; absent means up to date.
  final behind = <String, int>{};
  final updatedBranches = <(int, BranchUpdateMethod)>[];

  /// When set, GitHub refuses "Update branch" with this reason.
  String? refuseUpdate;

  /// When set, "Update branch" waits for it (to show the updating state).
  Completer<void>? updateGate;

  @override
  Future<AppResult<BranchStatus>> branchStatus(PullRequest pr) async =>
      Ok(BranchStatus(behindBy: behind[pr.id] ?? 0));

  @override
  Future<AppResult<void>> updateBranch(PullRequest pr, BranchUpdateMethod method) async {
    await updateGate?.future;
    if (refuseUpdate case final reason?) return Err(UnknownFailure(reason));
    updatedBranches.add((pr.number, method));
    behind.remove(pr.id);
    return const Ok(null);
  }
}

class FakeDockerEngine implements DockerEngine {
  FakeDockerEngine({this.latency = Duration.zero, Set<String> running = const {'nestofar'}}) {
    for (final p in Seed.projects) {
      _containers[p.composeProject] = ValueStream(Seed.containers(p, running: running.contains(p.id)));
    }
    _running = ValueStream({
      for (final p in Seed.projects)
        if (running.contains(p.id)) p.composeProject,
    });
    _syncStopped();
  }

  final Duration latency;
  final _containers = <String, ValueStream<List<ContainerInfo>>>{};
  late final ValueStream<Set<String>> _running;
  final _stopped = ValueStream<List<ContainerInfo>>(const []);
  final _events = StreamController<DockerEvent>.broadcast();

  ValueStream<List<ContainerInfo>> _project(String name) =>
      _containers.putIfAbsent(name, () => ValueStream(const []));

  /// Every write to a project's containers goes through here, so
  /// [watchStopped] stays in step.
  void _set(String project, List<ContainerInfo> containers) {
    _project(project).value = containers;
    _syncStopped();
  }

  void _syncStopped() =>
      _stopped.value = [for (final list in _containers.values) ...list.value.where((c) => c.isStopped)];

  /// Used by [FakeComposeRunner] to bring a whole stack up or down.
  void setProjectRunning(String project, bool running) {
    _set(project, [
      for (final x in _project(project).value)
        x.copyWith(
          state: running ? ContainerState.running : ContainerState.exited,
          health: running ? ContainerHealth.healthy : ContainerHealth.none,
          startedAt: running ? DateTime.now() : null,
        ),
    ]);
    _running.value = {..._running.value.where((p) => p != project), if (running) project};
  }

  /// Replaces the containers of [project] (tests).
  void seed(String project, List<ContainerInfo> containers) => _set(project, containers);

  /// Simulates a container event (tests and demo).
  void emit(DockerEvent event) => _events.add(event);

  @override
  Stream<List<ContainerInfo>> watchProject(String composeProject) => _project(composeProject).stream;

  @override
  Stream<Set<String>> watchRunningProjects() => _running.stream;

  @override
  Stream<DockerEvent> events() => _events.stream;

  static const _gb = 1024 * 1024 * 1024;
  static const _mb = 1024 * 1024;
  final _pruned = <PruneTarget>{};
  final _volumes = <VolumeUsage>[
    VolumeUsage(name: 'core-be_pgdata', size: (4.9 * _gb).round(), refCount: 1, project: 'core-be'),
    VolumeUsage(name: 'nestofar_pgdata', size: (2.4 * _gb).round(), refCount: 1, project: 'nestofar'),
    VolumeUsage(name: 'nestofar_redis', size: (0.8 * _gb).round(), refCount: 0, project: 'nestofar'),
    VolumeUsage(
      name: 'expense-tracker_db',
      size: (1.1 * _gb).round(),
      refCount: 0,
      project: 'expense-tracker',
    ),
    VolumeUsage(name: '3f9c1e0b7a52d8e4', size: (0.4 * _gb).round(), refCount: 0),
  ];

  @override
  Future<AppResult<void>> removeVolume(String name) async {
    await Future<void>.delayed(latency);
    final v = _volumes.where((v) => v.name == name).firstOrNull;
    if (v == null) return const Err(NotFoundFailure('No such volume'));
    if (!v.orphaned) return Err(DockerFailure('Volume $name is in use by a container'));
    _volumes.remove(v);
    return const Ok(null);
  }

  @override
  Future<DiskUsage> systemDf() async {
    await Future<void>.delayed(latency);
    final images = _pruned.contains(PruneTarget.unusedImages);
    final cache = _pruned.contains(PruneTarget.buildCache);
    final stopped = _pruned.contains(PruneTarget.stoppedContainers);
    return DiskUsage(
      images: (images ? 13.2 * _gb : 21.4 * _gb).round(),
      imagesReclaimable: images ? 0 : (8.2 * _gb).round(),
      unusedImages: images ? 0 : 6,
      buildCache: cache ? 0 : (6.1 * _gb).round(),
      buildCacheReclaimable: cache ? 0 : (6.1 * _gb).round(),
      volumes: _volumes.fold(0, (n, v) => n + v.size),
      volumesReclaimable: _volumes.where((v) => v.orphaned).fold(0, (n, v) => n + v.size),
      orphanedVolumes: _volumes.where((v) => v.orphaned).length,
      volumeList: List.unmodifiable(_volumes),
      containers: stopped ? 500 * _mb : 700 * _mb,
      containersReclaimable: stopped ? 0 : 200 * _mb,
      stoppedContainers: stopped ? 0 : 2,
      byProject: {
        'core-be': ProjectDiskUsage(images: (6.8 * _gb).round(), volumes: (4.9 * _gb).round()),
        'nestofar': ProjectDiskUsage(images: (4.1 * _gb).round(), volumes: (3.2 * _gb).round()),
        'expense-tracker': ProjectDiskUsage(images: (2.2 * _gb).round(), volumes: (1.1 * _gb).round()),
        '': ProjectDiskUsage(images: (8.3 * _gb).round(), volumes: (0.6 * _gb).round()),
      },
    );
  }

  @override
  Future<AppResult<int>> prune(PruneTarget target) async {
    final before = await systemDf();
    _pruned.add(target);
    return Ok(switch (target) {
      PruneTarget.unusedImages => before.imagesReclaimable,
      PruneTarget.buildCache => before.buildCacheReclaimable,
      PruneTarget.stoppedContainers => before.containersReclaimable,
    });
  }

  Future<AppResult<void>> _setState(String containerId, ContainerState state) async {
    for (final entry in _containers.entries) {
      final list = entry.value.value;
      if (list.any((c) => c.id == containerId)) {
        await Future<void>.delayed(latency);
        _set(entry.key, [
          for (final c in list) c.id == containerId ? c.copyWith(state: state, startedAt: DateTime.now()) : c,
        ]);
        final up = entry.value.value.any((c) => c.isRunning);
        _running.value = {..._running.value.where((p) => p != entry.key), if (up) entry.key};
        return const Ok(null);
      }
    }
    return const Err(DockerFailure('No such container'));
  }

  @override
  Future<AppResult<void>> restart(String containerId) => _setState(containerId, ContainerState.running);

  @override
  Future<AppResult<void>> stop(String containerId) => _setState(containerId, ContainerState.exited);

  @override
  Stream<List<ContainerInfo>> watchStopped() => _stopped.stream;

  @override
  Future<AppResult<void>> remove(String containerId) async {
    for (final entry in _containers.entries) {
      final c = entry.value.value.where((c) => c.id == containerId).firstOrNull;
      if (c == null) continue;
      await Future<void>.delayed(latency);
      if (!c.isStopped) return Err(DockerFailure('${c.name} is running; stop it first'));
      _set(entry.key, [...entry.value.value.where((x) => x.id != containerId)]);
      return const Ok(null);
    }
    return const Err(NotFoundFailure('No such container'));
  }

  @override
  Stream<String> logs(String containerId, {int tail = 200}) => Stream.fromIterable([
    '$containerId  | [${Seed.now.toIso8601String()}] Starting…',
    '$containerId  | Listening on 0.0.0.0',
    '$containerId  | GET /health 200 3ms',
    '$containerId  | GET /api/albums 200 41ms',
    '$containerId  | POST /api/uploads 201 212ms',
  ]);

  @override
  Future<AppResult<int>> pruneSafe() async {
    var freed = 0;
    for (final t in PruneTarget.values) {
      freed += (await prune(t)).valueOrNull ?? 0;
    }
    return Ok(freed);
  }
}

class FakeComposeRunner implements ComposeRunner {
  FakeComposeRunner(this.engine, {this.latency = Duration.zero});
  final FakeDockerEngine engine;
  final Duration latency;
  final _out = StreamController<String>.broadcast();

  /// Project ids whose `up` fails (to exercise the failed switch state).
  final Set<String> failingUp = {};

  @override
  Stream<String> get output => _out.stream;

  @override
  Future<AppResult<void>> up(Project project) async {
    _out.add('[+] Running ${project.name}: docker compose up -d');
    await Future<void>.delayed(latency);
    if (failingUp.contains(project.id)) {
      _out.add('Error: container ${project.id}-app-1 exited (1)');
      return const Err(DockerFailure('A container exited during start'));
    }
    for (final name in project.composeProjects) {
      engine.setProjectRunning(name, true);
    }
    _out.add('[+] ${project.name} started');
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> down(Project project) async {
    _out.add('[+] Running ${project.name}: docker compose down');
    await Future<void>.delayed(latency);
    for (final name in project.composeProjects) {
      engine.setProjectRunning(name, false);
    }
    _out.add('[+] ${project.name} stopped');
    return const Ok(null);
  }
}

class FakeProjectSwitcher implements ProjectSwitcher {
  FakeProjectSwitcher(
    this.compose, {
    this.latency = Duration.zero,
    Project? active,
    Future<List<Project>> Function()? projects,
  }) : _projects = projects, // ignore: prefer_initializing_formals
       _state = ValueStream(
         active == null ? const SwitchIdle() : SwitchActive(project: active, since: Seed.now),
       );

  final FakeComposeRunner compose;
  final Duration latency;
  final Future<List<Project>> Function()? _projects;
  final ValueStream<SwitchState> _state;
  Future<AppResult<void>>? _inFlight;

  @override
  Stream<SwitchState> get state => _state.stream;

  @override
  SwitchState get current => _state.value;

  @override
  Future<AppResult<void>> activate(Project next) {
    // Switches are serialised: a second request while one runs is rejected.
    if (_inFlight != null) return Future.value(const Err(ConflictFailure('A switch is already running')));
    final run = _activate(next);
    _inFlight = run;
    return run.whenComplete(() => _inFlight = null);
  }

  /// [p] plus the other repos of its combined project with a stack.
  Future<List<Project>> _stackOf(Project p) async => [
    p,
    for (final m in await _projects?.call() ?? const <Project>[])
      if (m.id != p.id && m.groupId == p.groupId && m.hasLocalStack) m,
  ];

  Future<AppResult<void>> _activate(Project next) async {
    final prev = _state.value;
    // No await without a project list: state changes stay where they were.
    final stack = _projects == null ? [next] : await _stackOf(next);
    final also = stack.skip(1).toList();
    if (prev is SwitchActive) {
      if (prev.covers(next) && prev.stack.length == stack.length) return const Ok(null);
      for (final from in prev.stack.where((p) => !stack.any((s) => s.id == p.id))) {
        _state.value = SwitchStopping(from: from, to: next);
        final down = await compose.down(from);
        if (down case Err(:final error)) {
          _state.value = SwitchFailed(project: from, failure: error);
          return Err(error);
        }
      }
    }
    final total = [for (final p in stack) ...Seed.containers(p, running: true)].length;
    for (var i = 0; i < total; i++) {
      _state.value = SwitchStarting(project: next, also: also, running: i, total: total);
      await Future<void>.delayed(latency);
    }
    for (final p in stack) {
      final up = await compose.up(p);
      if (up case Err(:final error)) {
        _state.value = SwitchFailed(project: next, also: also, failure: error);
        return Err(error);
      }
    }
    _state.value = SwitchActive(project: next, also: also, since: DateTime.now());
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> stopOthers() async {
    final keep = {...hostedComposeProjects, for (final p in _state.value.stack) ...p.composeProjects};
    final running = await compose.engine.watchRunningProjects().first;
    for (final p in running.where((p) => !keep.contains(p))) {
      compose.engine.setProjectRunning(p, false);
    }
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> stopActive() async {
    final s = _state.value;
    if (s is! SwitchActive) return const Ok(null);
    for (final p in s.stack) {
      var total = 0;
      for (final name in p.composeProjects) {
        total += (await compose.engine.watchProject(name).first).length;
      }
      _state.value = SwitchStopping(from: p, total: total);
      final r = await compose.down(p);
      if (r case Err(:final error)) {
        _state.value = SwitchFailed(project: p, failure: error);
        return r;
      }
    }
    _state.value = const SwitchIdle();
    return const Ok(null);
  }
}

/// Echoes input back with a prompt; good enough to exercise the terminal UI.
class FakeTerminalSession implements TerminalSession {
  FakeTerminalSession({this.prompt = r'$ ', String banner = ''}) {
    // Greets the first listener, like a shell printing its prompt.
    _out = StreamController<Uint8List>.broadcast(
      onListen: () {
        if (_greeted) return;
        _greeted = true;
        scheduleMicrotask(() => _out.add(utf8.encode('$banner$prompt')));
      },
    );
  }

  final String prompt;
  late final StreamController<Uint8List> _out;
  bool _greeted = false;
  final _exit = Completer<int>();
  final _line = StringBuffer();
  (int, int) size = (80, 24);

  @override
  Stream<Uint8List> get output => _out.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List input) {
    final text = utf8.decode(input, allowMalformed: true);
    for (final ch in text.split('')) {
      if (ch == '\r' || ch == '\n') {
        final cmd = _line.toString();
        _line.clear();
        if (cmd.trim() == 'exit') {
          _out.add(utf8.encode('\r\n'));
          unawaited(close());
          return;
        }
        final reply = cmd.trim().isEmpty ? '' : 'fake: $cmd\r\n';
        _out.add(utf8.encode('\r\n$reply$prompt'));
      } else if (ch == '\x7f') {
        if (_line.isNotEmpty) {
          final s = _line.toString();
          _line
            ..clear()
            ..write(s.substring(0, s.length - 1));
          _out.add(utf8.encode('\b \b'));
        }
      } else {
        _line.write(ch);
        _out.add(utf8.encode(ch));
      }
    }
  }

  @override
  void resize(int cols, int rows) => size = (cols, rows);

  @override
  Future<void> close() async {
    if (_out.isClosed) return;
    await _out.close();
    if (!_exit.isCompleted) _exit.complete(0);
  }
}

class FakeTerminalLauncher implements TerminalLauncher {
  @override
  Future<AppResult<TerminalSession>> hostShell({String? workingDirectory}) async =>
      Ok(FakeTerminalSession(prompt: '${workingDirectory ?? '~'} \$ '));

  @override
  Future<AppResult<TerminalSession>> containerShell(String containerId) async =>
      Ok(FakeTerminalSession(prompt: 'root@$containerId:/app# '));

  @override
  Future<AppResult<TerminalSession>> command(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String> environment = const {},
  }) async => Ok(FakeTerminalSession(banner: '\$ $executable ${arguments.join(' ')}\r\n', prompt: ''));
}

class FakeVaultRepo implements VaultRepo {
  FakeVaultRepo({this.passphrase = 'correct horse', this.latency = Duration.zero});

  String passphrase;
  final Duration latency;
  final _unlocked = ValueStream(false);
  final _entries = <String, List<VaultEntry>>{};
  final _secrets = <String, String>{};

  List<VaultEntry> _for(String projectId) => _entries.putIfAbsent(projectId, () {
    final seeded = Seed.vault(projectId);
    for (final e in seeded) {
      _secrets[e.id] = 'demo-${e.id}-s3cr3t';
    }
    return seeded;
  });

  @override
  Stream<bool> watchUnlocked() => _unlocked.stream;

  @override
  bool get isUnlocked => _unlocked.value;

  @override
  Future<AppResult<void>> unlock(String passphrase) async {
    await Future<void>.delayed(latency);
    if (passphrase != this.passphrase && passphrase.trim() != this.passphrase) {
      return const Err(VaultFailure(EncryptedVaultRepo.wrongPassphrase));
    }
    _unlocked.value = true;
    return const Ok(null);
  }

  @override
  void lock() => _unlocked.value = false;

  // No real encryption in the fake: the "fingerprint" is the passphrase.

  @override
  Future<AppResult<SealedBlob>> sealBlob(String plaintext, {required String context}) async => isUnlocked
      ? Ok(SealedBlob(Sealed(utf8.encode('$context\n$plaintext'), Uint8List(12)), 'fake-$passphrase'))
      : const Err(VaultFailure('Vault is locked'));

  @override
  Future<AppResult<String>> openBlob(SealedBlob blob, {required String context}) async {
    if (!isUnlocked) return const Err(VaultFailure('Vault is locked'));
    final text = utf8.decode(blob.sealed.cipherText);
    return text.startsWith('$context\n')
        ? Ok(text.substring(context.length + 1))
        : const Err(VaultFailure('That file was sealed for something else'));
  }

  @override
  Future<AppResult<String>> keyFingerprint() async =>
      isUnlocked ? Ok('fake-$passphrase') : const Err(VaultFailure('Vault is locked'));

  @override
  Future<AppResult<bool>> keyIsCurrent() async => const Ok(true);

  @override
  Future<bool> canOpen(String fingerprint) async => isUnlocked && fingerprint == 'fake-$passphrase';

  /// The demo vault's recovery key.
  static const demoRecoveryKey = 'WPRK1-demo-recovery-key';
  bool _exists = true;

  /// Starts as if no vault was set up yet (to exercise the setup flow).
  void startEmpty() => _exists = false;

  @override
  Future<AppResult<bool>> exists() async => Ok(_exists);

  @override
  Future<AppResult<String>> create(String passphrase) async {
    await Future<void>.delayed(latency);
    this.passphrase = passphrase;
    _exists = true;
    _unlocked.value = true;
    return const Ok(demoRecoveryKey);
  }

  @override
  Future<AppResult<void>> unlockWithRecoveryKey(String recoveryKey) async {
    if (recoveryKey.trim() != demoRecoveryKey) return const Err(VaultFailure('That is not the recovery key'));
    _unlocked.value = true;
    return const Ok(null);
  }

  @override
  Future<AppResult<String>> recoveryKey() async =>
      isUnlocked ? const Ok(demoRecoveryKey) : const Err(VaultFailure('Vault is locked'));

  @override
  Future<AppResult<String>> changePassphrase(String next) async {
    if (!isUnlocked) return const Err(VaultFailure('Vault is locked'));
    await Future<void>.delayed(latency);
    passphrase = next;
    return const Ok(demoRecoveryKey);
  }

  @override
  Future<AppResult<VaultEntry>> update(String entryId, NewSecret secret) async {
    if (!isUnlocked) return const Err(VaultFailure('Vault is locked'));
    for (final list in _entries.values) {
      final i = list.indexWhere((e) => e.id == entryId);
      if (i < 0) continue;
      final old = list[i];
      final e = VaultEntry(
        id: old.id,
        projectId: old.projectId,
        env: secret.env,
        label: secret.label.trim(),
        kind: secret.kind,
        username: secret.username,
        notes: secret.notes,
        hint: secret.hint,
        updatedAt: DateTime.now(),
      );
      list[i] = e;
      _secrets[entryId] = secret.secret;
      return Ok(e);
    }
    return const Err(NotFoundFailure('No such entry'));
  }

  @override
  Future<AppResult<List<VaultEntry>>> list(String projectId, {VaultEnv? env}) async {
    if (!isUnlocked) return const Err(VaultFailure('Vault is locked'));
    await Future<void>.delayed(latency);
    return Ok(_for(projectId).where((e) => env == null || e.env == env).toList());
  }

  @override
  Future<AppResult<VaultEntry>> add(String projectId, NewSecret secret) async {
    if (!isUnlocked) return const Err(VaultFailure('Vault is locked'));
    if (secret.label.trim().isEmpty || secret.secret.isEmpty) {
      return const Err(VaultFailure('Label and secret are required'));
    }
    await Future<void>.delayed(latency);
    final entry = VaultEntry(
      id: '$projectId-${DateTime.now().microsecondsSinceEpoch}',
      projectId: projectId,
      env: secret.env,
      label: secret.label.trim(),
      kind: secret.kind,
      username: secret.username,
      notes: secret.notes,
      hint: secret.hint,
      updatedAt: DateTime.now(),
    );
    _for(projectId).add(entry);
    _secrets[entry.id] = secret.secret;
    return Ok(entry);
  }

  @override
  Future<AppResult<String>> reveal(String entryId) async {
    if (!isUnlocked) return const Err(VaultFailure('Vault is locked'));
    final s = _secrets[entryId];
    return s == null ? const Err(NotFoundFailure('No such entry')) : Ok(s);
  }

  @override
  Future<AppResult<void>> delete(String entryId) async {
    if (!isUnlocked) return const Err(VaultFailure('Vault is locked'));
    for (final list in _entries.values) {
      list.removeWhere((e) => e.id == entryId);
    }
    _secrets.remove(entryId);
    return const Ok(null);
  }
}

class FakeServerRepo implements ServerRepo {
  final _servers = ValueStream(Seed.servers());

  @override
  Stream<List<ServerProfile>> watchServers() => _servers.stream;

  @override
  Future<AppResult<ServerProfile>> save(ServerProfile profile) async {
    _servers.value = [..._servers.value.where((s) => s.id != profile.id), profile];
    return Ok(profile);
  }

  @override
  Future<AppResult<void>> delete(String id) async {
    _servers.value = [..._servers.value.where((s) => s.id != id)];
    return const Ok(null);
  }

  @override
  Future<AppResult<String>> readPrivateKey(String path, {String? passphrase}) async =>
      Ok('-----BEGIN OPENSSH PRIVATE KEY-----\nfake key for $path\n-----END OPENSSH PRIVATE KEY-----\n');

  @override
  Future<AppResult<String>> openPrivateKey(String pem, {String? passphrase}) async =>
      pem.contains('PRIVATE KEY-----') ? Ok(pem.trim()) : const Err(SshFailure('That is not a private key'));

  @override
  Future<List<LocalSshKey>> listLocalKeys() async => const [
    LocalSshKey(
      path: '~/.ssh/id_ed25519',
      type: 'ED25519',
      fingerprint: 'SHA256:7Hq2…kP0c',
      hasPassphrase: true,
    ),
    LocalSshKey(
      path: '~/.ssh/nestofar_deploy',
      type: 'ED25519',
      fingerprint: 'SHA256:Lm4x…Wq9a',
      hasPassphrase: false,
    ),
    LocalSshKey(
      path: '~/.ssh/id_rsa',
      type: 'RSA 4096',
      fingerprint: 'SHA256:c9Tb…3sVe',
      hasPassphrase: true,
    ),
  ];
}

class FakeSshConnector implements SshConnector {
  FakeSshConnector({this.latency = Duration.zero, this.onExec});
  final Duration latency;

  /// Answers [exec]; null: every command fails with an [SshFailure].
  AppResult<SshExecResult> Function(ServerProfile server, String command)? onExec;

  /// Commands passed to [exec], oldest first.
  final execLog = <String>[];

  /// What each [exec] got on stdin (null: nothing), same order as [execLog].
  final execStdin = <List<int>?>[];

  @override
  Future<AppResult<SshExecResult>> exec(
    ServerProfile server,
    String command, {
    Duration timeout = const Duration(seconds: 20),
    List<int>? stdin,
  }) async {
    await Future<void>.delayed(latency);
    execLog.add(command);
    execStdin.add(stdin);
    final handler = onExec;
    if (handler == null) {
      return Err(SshFailure('Running commands on ${server.name} is not available in demo mode'));
    }
    return handler(server, command);
  }

  @override
  Future<AppResult<HostKey>> probe(String host, int port) async {
    await Future<void>.delayed(latency);
    if (host.trim().isEmpty) return const Err(SshFailure('Host is required'));
    return const Ok(
      HostKey(type: 'ssh-ed25519', fingerprint: 'SHA256:q3Vb8kM2pXr7Lw1yZt9Ue4Hn6Jc0Df5Gs2Ai8Ko3Pm'),
    );
  }

  @override
  Future<AppResult<HostKey>> test(ServerProfile server, String secret) async {
    if (secret.isEmpty) return const Err(SshFailure('No key or password to sign in with'));
    return probe(server.host, server.port);
  }

  @override
  Future<AppResult<TerminalSession>> open(ServerProfile server) async {
    await Future<void>.delayed(latency);
    return Ok(
      FakeTerminalSession(
        banner: 'Welcome to Ubuntu 24.04 LTS (${server.host})\r\n',
        prompt: '${server.user}@${server.name}:~\$ ',
      ),
    );
  }
}

class FakeSystemMonitor implements SystemMonitor {
  /// [battery] false: a desktop without a battery (power from RAPL).
  FakeSystemMonitor({this.battery = true});
  final bool battery;

  @override
  Stream<ResourceSnapshot> watch(Duration every) async* {
    const gb = 1024 * 1024 * 1024;
    var tick = 0;
    while (true) {
      final wobble = (tick % 5) * 40 * 1024 * 1024;
      final cpu = 0.18 + (tick % 7) * 0.02;
      final cell = BatteryCell(
        name: 'BAT0',
        percent: 78,
        status: BatteryStatus.discharging,
        energyNowWh: 40.6,
        energyFullWh: 52.1,
        energyDesignWh: 57.0,
        powerW: 14.2 + (tick % 3) * 0.4,
        cycles: 312,
        model: '5B10W13930',
        manufacturer: 'SMP',
        technology: 'Li-ion',
      );
      final bat = battery ? BatteryInfo([cell]) : null;
      yield ResourceSnapshot(
        memTotal: 16 * gb,
        memUsed: (9.8 * gb).round() + wobble,
        memDocker: (1.1 * gb).round() + wobble,
        diskTotal: 256 * gb,
        diskUsed: 182 * gb,
        diskDocker: 39 * gb,
        at: DateTime.now(),
        cpu: CpuLoad(total: cpu, user: cpu * 0.7, system: cpu * 0.25, iowait: cpu * 0.05),
        battery: bat,
        power: pickPower(battery: bat, raplW: 6.8 + (tick % 4) * 0.3, raplExists: true),
      );
      tick++;
      if (every == Duration.zero) return;
      await Future<void>.delayed(every);
    }
  }
}

class FakeNotificationCenter implements NotificationCenter {
  FakeNotificationCenter([List<AppNotification>? seed]) : _items = ValueStream(seed ?? Seed.notifications());
  final ValueStream<List<AppNotification>> _items;

  @override
  Stream<List<AppNotification>> watch() => _items.stream;

  @override
  Future<void> post(AppNotification notification) async {
    final next = [notification, ..._items.value];
    _items.value = next.length > 200 ? next.sublist(0, 200) : next;
  }

  @override
  Future<void> markRead(String id) async =>
      _items.value = [for (final n in _items.value) n.id == id ? n.copyWith(read: true) : n];

  @override
  Future<void> markAllRead() async => _items.value = [for (final n in _items.value) n.copyWith(read: true)];

  @override
  Future<void> clearAll() async => _items.value = const [];
}

class FakeUpdater implements Updater {
  FakeUpdater({this.currentVersion = '1.1.3'});

  @override
  final String currentVersion;

  @override
  InstallKind installKind = InstallKind.deb;

  static final release = Release(
    version: '1.2.0',
    publishedAt: Seed.now.subtract(const Duration(days: 1)),
    sizeBytes: 12 * 1024 * 1024,
    notes:
        '### Added\n- Sticky board due dates\n- Stray compose projects get "Stop others"\n\n'
        '### Fixed\n- Title bar pill now updates within 2 s of a container exit\n- Vault auto-lock respects the setting',
  );

  /// What [latest] offers; [release] unless set.
  Release? offered;

  bool downloaded = false;
  bool installed = false;
  bool restarted = false;

  /// Set to make [install] fail, as a cancelled password prompt does.
  AppFailure? installFailure;

  @override
  Future<Release?> latest({bool prerelease = false}) async {
    final r = offered ?? release;
    return compareVersions(r.version, currentVersion) > 0 ? r : null;
  }

  @override
  Stream<double> download(Release release) async* {
    for (var i = 1; i <= 4; i++) {
      await Future<void>.delayed(Duration.zero);
      yield i / 4;
    }
    downloaded = true;
  }

  @override
  Future<void> install(Release release) async {
    final failure = installFailure;
    if (failure != null) throw failure;
    installed = true;
  }

  @override
  Future<void> restart() async => restarted = true;
}

class FakeNotesRepo implements NotesRepo {
  FakeNotesRepo()
    : _notes = ValueStream(Seed.notes()),
      _stickies = ValueStream(Seed.stickies()),
      _todos = ValueStream(Seed.todos());
  final ValueStream<List<Todo>> _todos;
  final ValueStream<List<Note>> _notes;
  final ValueStream<List<Sticky>> _stickies;

  @override
  Stream<List<Note>> watchNotes() => _notes.stream;

  @override
  Future<Note> upsertNote(Note note) async {
    final stamped = note.copyWith(updatedAt: DateTime.now());
    _notes.value = [stamped, ..._notes.value.where((n) => n.id != note.id)];
    return stamped;
  }

  @override
  Future<void> deleteNote(String id) async => _notes.value = _notes.value.where((n) => n.id != id).toList();

  @override
  Stream<List<Sticky>> watchStickies() => _stickies.stream;

  @override
  Future<Sticky> upsertSticky(Sticky sticky) async {
    final stamped = sticky.copyWith(updatedAt: DateTime.now());
    final list = _stickies.value;
    final exists = list.any((s) => s.id == sticky.id);
    _stickies.value = exists ? [for (final s in list) s.id == sticky.id ? stamped : s] : [...list, stamped];
    return stamped;
  }

  @override
  Future<void> deleteSticky(String id) async =>
      _stickies.value = _stickies.value.where((s) => s.id != id).toList();

  @override
  Stream<List<Todo>> watchTodos() => _todos.stream;

  @override
  Future<Todo> upsertTodo(Todo todo) async {
    final stamped = todo.stamped(DateTime.now());
    if (stamped.title.isEmpty) throw ArgumentError('A todo needs a title');
    final list = _todos.value;
    final exists = list.any((t) => t.id == todo.id);
    _todos.value = exists ? [for (final t in list) t.id == todo.id ? stamped : t] : [...list, stamped];
    return stamped;
  }

  @override
  Future<void> deleteTodo(String id) async => _todos.value = _todos.value.where((t) => t.id != id).toList();

  @override
  Future<void> reorderStickies(List<String> orderedIds) async {
    final byId = {for (final s in _stickies.value) s.id: s};
    _stickies.value = [
      for (final (i, id) in orderedIds.indexed)
        if (byId[id] != null) byId[id]!.copyWith(position: i),
    ];
  }
}

class FakeRuntimeStore implements RuntimeStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Folders on a pretend machine: [folders] are what a scan finds.
class FakeWorkspaceSource implements WorkspaceSource {
  FakeWorkspaceSource([this.folders = const [], this.evidence = const ComposeEvidence()]);
  List<LocalFolder> folders;
  ComposeEvidence? evidence;

  @override
  Future<List<LocalFolder>> scan(List<String> roots) async => folders;

  @override
  Future<LocalFolder?> inspect(String path) async {
    final clean = path.trim().replaceFirst(RegExp(r'/+$'), '');
    return folders.where((f) => f.path == clean).firstOrNull;
  }

  @override
  Future<ComposeEvidence?> composeEvidence() async => evidence;
}

/// Answers every check with [result] and records the reasons asked.
class FakeDeviceAuth implements DeviceAuth {
  FakeDeviceAuth({this.result = DeviceAuthResult.ok, this.isAvailable = true});

  DeviceAuthResult result;
  bool isAvailable;
  final asked = <String>[];

  @override
  Future<bool> available() async => isAvailable;

  @override
  Future<DeviceAuthResult> confirm(String reason) async {
    asked.add(reason);
    return isAvailable ? result : DeviceAuthResult.unavailable;
  }
}
