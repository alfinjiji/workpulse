import 'dart:async';
import 'dart:convert';

import '../failures.dart';
import '../fakes/value_stream.dart';
import '../models/docker.dart';
import '../models/project.dart';
import '../ports/ports.dart';
import '../result.dart';

/// Keeps exactly one compose stack running.
///
/// Switches are serialised. Before the old stack goes down,
/// [switchKey] is written to the [RuntimeStore]; it is cleared once the new
/// stack is up (or the switch has failed). If the app dies in between,
/// [recover] finishes the switch on the next launch, or rolls back to the old
/// project when the new one is gone.
///
/// A stack counts as started when every one of its containers is running.
/// A failed `down` leaves the old project failed (degraded) and never starts
/// the new one, so two stacks are never up at once.
class ProjectSwitchService implements ProjectSwitcher {
  ProjectSwitchService({
    required this._compose,
    required this._engine,
    required this._store,
    required this._projects,
    Duration Function()? startTimeout,
  }) : _startTimeout = startTimeout ?? (() => const Duration(seconds: 90));

  /// The project whose stack WorkPulse brought up (or last tried to).
  static const activeKey = 'active_project_id';

  /// `{"from": id?, "to": id}` while a switch is running.
  static const switchKey = 'switch_in_progress';

  /// The last project that started; autostart brings it back up.
  static const lastKey = 'last_project_id';

  final ComposeRunner _compose;
  final DockerEngine _engine;
  final RuntimeStore _store;
  final Future<List<Project>> Function() _projects;
  final Duration Function() _startTimeout;
  final _state = ValueStream<SwitchState>(const SwitchIdle());

  /// Whose stack may be up; downed before anything else starts.
  Project? _owner;
  Future<AppResult<void>>? _inFlight;

  /// Completes once [recover] has run.
  Future<void> get ready => _ready ?? Future.value();
  Future<void>? _ready;

  @override
  Stream<SwitchState> get state => _state.stream;

  @override
  SwitchState get current => _state.value;

  /// The project autostart should bring back, if it still has a stack.
  Future<Project?> lastProject() async => _find(await _store.read(lastKey));

  @override
  Future<AppResult<void>> activate(Project next) => _serial(() => _activate(next));

  @override
  Future<AppResult<void>> stopActive() => _serial(() async {
    final owner = _owner;
    if (owner == null) return const Ok(null);
    final down = await _down(owner);
    if (down case Err(:final error)) {
      _state.value = SwitchFailed(project: owner, failure: error);
      return down;
    }
    _owner = null;
    await _store.delete(activeKey);
    _state.value = const SwitchIdle();
    return const Ok(null);
  });

  /// Stops every running compose project except the active one, then checks
  /// they really are stopped. A read can come back empty while the daemon is
  /// busy (the engine's polls yield "nothing" on an error), so it retries a
  /// few times and reports what is still running instead of claiming success.
  @override
  Future<AppResult<void>> stopOthers() async {
    final keep = _owner?.composeProject;
    Future<List<String>> strays() async =>
        (await _engine.watchRunningProjects().first).where((n) => n != keep).toList();

    for (var attempt = 0; attempt < 3; attempt++) {
      final names = await strays();
      if (names.isEmpty) return const Ok(null);
      for (final name in names) {
        final containers = await _engine.watchProject(name).first;
        for (final c in containers.where((c) => c.isRunning)) {
          final r = await _engine.stop(c.id);
          if (r is Err) return r;
        }
      }
    }
    final left = await strays();
    return left.isEmpty ? const Ok(null) : Err(DockerFailure('Still running: ${left.join(', ')}'));
  }

  /// Run once at launch: finishes or rolls back a switch the app did not
  /// complete, else picks up the stack that is still running.
  Future<void> recover() => _ready = _serial(() async {
    final raw = await _store.read(switchKey);
    if (raw != null) {
      final (fromId, toId) = _decode(raw);
      final from = await _find(fromId);
      final to = await _find(toId);
      if (to != null) {
        _owner = from;
        return _activate(to);
      }
      if (from != null) {
        // The target is gone (unlinked or folder moved): go back to where we were.
        _owner = null;
        return _activate(from);
      }
      await _store.delete(switchKey);
      return const Ok(null);
    }
    final active = await _find(await _store.read(activeKey));
    if (active == null) return const Ok(null);
    final running = await _engine.watchRunningProjects().first;
    if (running.contains(active.composeProject)) {
      _owner = active;
      _state.value = SwitchActive(project: active, since: DateTime.now());
    } else {
      await _store.delete(activeKey);
    }
    return const Ok(null);
  });

  /// `docker compose down` on [from], reporting how many of its containers
  /// have stopped as [SwitchStopping] while it runs.
  Future<AppResult<void>> _down(Project from, {Project? to}) async {
    _state.value = SwitchStopping(from: from, to: to);
    var total = 0;
    final progress = _engine.watchProject(from.composeProject).listen((cs) {
      if (_state.value is! SwitchStopping) return;
      // `down` removes containers, so the list shrinks; the first read is the total.
      if (cs.length > total) total = cs.length;
      _state.value = SwitchStopping(
        from: from,
        to: to,
        done: total - cs.where((c) => c.isRunning).length,
        total: total,
      );
    });
    try {
      return await _compose.down(from);
    } finally {
      await progress.cancel();
    }
  }

  Future<AppResult<void>> _serial(Future<AppResult<void>> Function() run) {
    if (_inFlight != null) return Future.value(const Err(ConflictFailure('A switch is already running')));
    final f = run();
    _inFlight = f;
    return f.whenComplete(() => _inFlight = null);
  }

  Future<AppResult<void>> _activate(Project next) async {
    if (!next.hasLocalStack) {
      return Err(NotFoundFailure('${next.name} has no local compose file'));
    }
    final from = _owner;
    if (from == next && _state.value is SwitchActive) return const Ok(null);
    await _store.write(switchKey, jsonEncode({'from': from?.id, 'to': next.id}));

    if (from != null && from != next) {
      final down = await _down(from, to: next);
      if (down case Err(:final error)) {
        await _store.delete(switchKey);
        _state.value = SwitchFailed(project: from, failure: error);
        return down;
      }
      _owner = null;
      await _store.delete(activeKey);
    }

    _owner = next;
    await _store.write(activeKey, next.id);
    _state.value = SwitchStarting(project: next, running: 0, total: 0);
    final progress = _engine.watchProject(next.composeProject).listen((cs) {
      if (_state.value is SwitchStarting) {
        _state.value = SwitchStarting(
          project: next,
          running: cs.where((c) => c.isRunning).length,
          total: cs.length,
        );
      }
    });
    try {
      final up = await _compose.up(next);
      if (up case Err(:final error)) return await _fail(next, error);
      try {
        await _engine
            .watchProject(next.composeProject)
            .firstWhere((cs) => cs.isNotEmpty && cs.every((c) => c.isRunning))
            .timeout(_startTimeout());
      } on TimeoutException {
        return await _fail(
          next,
          DockerFailure('Not every container was running after ${_startTimeout().inSeconds} s'),
        );
      } on StateError {
        return await _fail(next, const DockerFailure('Lost the Docker connection while starting'));
      }
    } finally {
      await progress.cancel();
    }
    await _store.delete(switchKey);
    await _store.write(lastKey, next.id);
    _state.value = SwitchActive(project: next, since: DateTime.now());
    return const Ok(null);
  }

  Future<AppResult<void>> _fail(Project p, AppFailure f) async {
    await _store.delete(switchKey);
    _state.value = SwitchFailed(project: p, failure: f);
    return Err(f);
  }

  Future<Project?> _find(String? id) async {
    if (id == null) return null;
    for (final p in await _projects()) {
      if (p.id == id && p.hasLocalStack) return p;
    }
    return null;
  }

  static (String?, String?) _decode(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is Map) return (j['from'] as String?, j['to'] as String?);
    } on FormatException {
      // Fall through: an unreadable marker is dropped.
    }
    return (null, null);
  }
}
