import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';
import 'agent_bundle.dart';

final _log = Logger('runner-hosts');

/// Runner hosts reached over SSH through their server profile (vault key,
/// pinned host key). The list lives in the `runner_hosts` table; each host's
/// `status.json` is read with `cat` every [interval] while a Hosts or Runs
/// view is on screen and the app is in the foreground, and kept in the table
/// so an offline host still shows when it was last seen.
///
/// Managing a host (#51) runs the scripts of core's `host_manage.dart` over
/// the same connection: install / update (upload the stack, `make up`
/// detached on the host), config.json, drain, disable, remove. The runner
/// PAT goes to the vault (the row keeps its id in `configJson.patVaultRef`)
/// and to the host only on a command's stdin; never into the table or a log.
///
/// Settings → Pipelines (#60) stores each host's [HostSettings] in
/// `configJson.settings`; saving them (or a project / the queue policy)
/// pushes the affected hosts' config.json. A host that can't be reached
/// gets `configJson.pushPending` and is pushed the next time a status read
/// reaches it.
class SshRunnerHostRepo implements RunnerHostRepo {
  SshRunnerHostRepo({
    required AppDatabase db,
    required ServerRepo servers,
    required SshConnector ssh,
    VaultRepo? vault,
    Future<List<PipelineProject>> Function()? pipelineProjects,
    Future<List<Project>> Function()? projects,
    Future<PipelineQueueSettings?> Function()? queueSettings,
    Future<List<int>> Function()? bundle,
    this.interval = const Duration(seconds: 15),
    this.offlineAfterMisses = 2,
    this.installPoll = const Duration(seconds: 5),
    this.installTimeout = const Duration(minutes: 45),
    DateTime Function()? clock,
  }) : _db = db,
       _servers = servers,
       _ssh = ssh,
       _vault = vault,
       _pipelineProjects = pipelineProjects ?? (() async => const []),
       _projects = projects ?? (() async => const []),
       _queueSettings = queueSettings ?? (() async => null),
       _bundle = bundle ?? loadAgentBundle,
       _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final ServerRepo _servers;
  final SshConnector _ssh;
  final VaultRepo? _vault;
  final Future<List<PipelineProject>> Function() _pipelineProjects;
  final Future<List<Project>> Function() _projects;
  final Future<PipelineQueueSettings?> Function() _queueSettings;
  final Future<List<int>> Function() _bundle;
  final DateTime Function() _clock;

  /// How often a running install is checked, and how long it may take
  /// (the first runner image build downloads a few hundred MB).
  final Duration installPoll;
  final Duration installTimeout;

  /// How often `status.json` is read while shown.
  final Duration interval;

  /// Failed reads in a row after which a host shows as offline even though
  /// its last status is still recent.
  final int offlineAfterMisses;

  static const readTimeout = Duration(seconds: 12);
  static const probeTimeout = Duration(seconds: 90);

  final _reads = <String, _Read>{};
  late final _hub = StreamController<List<RunnerHost>>.broadcast(onListen: _startDb, onCancel: _stopDb);
  StreamSubscription<List<RunnerHostRow>>? _rowsSub;
  List<RunnerHostRow>? _rows;
  List<RunnerHost>? _last;
  Timer? _timer;
  Future<AppResult<void>>? _polling;
  DateTime? _lastPoll;
  var _shown = 0;
  var _foreground = true;

  /// False while the app is in the background: no polling then.
  bool get foreground => _foreground;
  set foreground(bool v) {
    if (v == _foreground) return;
    _foreground = v;
    _apply();
  }

  bool get _active => _foreground && _shown > 0;

  // --- Watching --------------------------------------------------------------------

  /// Each subscriber counts as "shown" until Riverpod pauses it (no widget
  /// on screen) or it cancels; polling runs while any is shown.
  @override
  Stream<List<RunnerHost>> watchHosts() {
    StreamSubscription<List<RunnerHost>>? sub;
    late final StreamController<List<RunnerHost>> out;
    void shown(int delta) {
      _shown += delta;
      _apply();
    }

    out = StreamController<List<RunnerHost>>(
      onListen: () {
        sub = _hub.stream.listen((v) => out.isPaused ? null : out.add(v), onError: out.addError);
        if (_last case final last?) out.add(last);
        shown(1);
      },
      onPause: () => shown(-1),
      onResume: () {
        if (_last case final last?) out.add(last);
        shown(1);
      },
      onCancel: () async {
        if (!out.isPaused) shown(-1);
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  void _startDb() {
    _rowsSub = (_db.select(_db.runnerHosts)..orderBy([(h) => OrderingTerm(expression: h.createdAt)]))
        .watch()
        .listen((rows) {
          _rows = rows;
          _emit();
        }, onError: _hub.addError);
  }

  Future<void> _stopDb() async {
    await _rowsSub?.cancel();
    _rowsSub = null;
    _rows = null;
    _last = null;
  }

  void _emit() {
    final rows = _rows;
    if (rows == null || _hub.isClosed) return;
    _hub.add(_last = [for (final r in rows) _toHost(r)]);
  }

  /// Polls at once when a poll is overdue, then every [interval]; stops
  /// while nothing is shown.
  void _apply() {
    _timer?.cancel();
    _timer = null;
    if (!_active) return;
    final last = _lastPoll;
    if (last == null || _clock().difference(last) >= interval) {
      unawaited(refresh().then((_) => _schedule()));
    } else {
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (!_active) return;
    _timer = Timer(interval, () async {
      await refresh();
      _schedule();
    });
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await _stopDb();
    await _hub.close();
  }

  // --- Reading status.json ------------------------------------------------------------

  @override
  Future<AppResult<void>> refresh() => _polling ??= _poll().whenComplete(() => _polling = null);

  Future<AppResult<void>> _poll() async {
    _lastPoll = _clock();
    final rows = await (_db.select(_db.runnerHosts)..where((h) => h.enabled.equals(true))).get();
    if (rows.isEmpty) return const Ok(null);
    final servers = {for (final s in await _servers.watchServers().first) s.id: s};
    await Future.wait([for (final r in rows) _read(r, servers[r.serverId])]);
    _emit();
    return const Ok(null);
  }

  Future<void> _read(RunnerHostRow row, ServerProfile? server) async {
    final prev = _reads[row.id];
    final misses = prev?.misses ?? 0;
    if (server == null) {
      _reads[row.id] = _Read(
        error: 'Its server profile is gone: remove the host and add it again',
        misses: misses + 1,
      );
      return;
    }
    final r = await _ssh.exec(server, shScript(hostStatusScript), timeout: readTimeout);
    switch (r) {
      case Err(:final error):
        _reads[row.id] = _Read(error: error.message, misses: misses + 1);
      case Ok(value: final out):
        final read = parseHostStatusRead(out.stdout);
        final stopped = read.agentRunning == false;
        _reads[row.id] = _Read(
          error: stopped ? 'wp-agent is stopped on ${server.host}' : read.error,
          agentStopped: stopped,
        );
        if (read.status case final status?) await _store(row, out.stdout, status);
        // Reachable again: push the settings saved while it wasn't.
        if (_config(row)['pushPending'] == true && _activity[row.id] == null) unawaited(_push(row.id));
    }
  }

  /// Keeps the status read so the card survives restarts and offline spells.
  Future<void> _store(RunnerHostRow row, String output, HostStatus status) async {
    final raw = splitSections(output)['status'];
    if (raw == null || raw == row.lastStatusJson) return;
    await (_db.update(_db.runnerHosts)..where((h) => h.id.equals(row.id))).write(
      RunnerHostsCompanion(
        lastStatusJson: Value(raw),
        lastSeen: Value(status.updatedAt),
        agentVersion: Value(status.agentVersion),
      ),
    );
  }

  RunnerHost _toHost(RunnerHostRow r) {
    final read = _reads[r.id];
    final config = _decode(r.configJson);
    return RunnerHost(
      id: r.id,
      name: r.name,
      serverId: r.serverId,
      labels: switch (_decode(r.labels)) {
        final List<Object?> l => l.whereType<String>().toList(),
        _ => const [],
      },
      probe: switch (config) {
        {'probe': final Map<String, Object?> p} => RunnerHostProbe.fromJson(p),
        _ => null,
      },
      enabled: r.enabled,
      draining: r.draining,
      configVersion: switch (config) {
        {'configVersion': final int v} => v,
        _ => null,
      },
      hasRunnerPat: config is Map && config['patVaultRef'] is String,
      settings: switch (config) {
        {'settings': final Map<String, Object?> s} => HostSettings.fromJson(s),
        _ => null,
      },
      configPushPending: config is Map && config['pushPending'] == true,
      configPushError: switch (config) {
        {'pushError': final String e} => e,
        _ => null,
      },
      activity: _activity[r.id],
      status: switch (_decode(r.lastStatusJson)) {
        final Map<String, Object?> j => _status(j),
        _ => null,
      },
      readError: read?.error,
      offline: read != null && (read.agentStopped || read.misses >= offlineAfterMisses),
    );
  }

  static HostStatus? _status(Map<String, Object?> j) {
    try {
      return HostStatus.fromJson(j);
    } on FormatException {
      return null;
    }
  }

  static Object? _decode(String? s) {
    if (s == null) return null;
    try {
      return jsonDecode(s);
    } on FormatException {
      return null;
    }
  }

  // --- Adding and removing -------------------------------------------------------------

  Future<ServerProfile?> _server(String id) async =>
      (await _servers.watchServers().first).where((s) => s.id == id).firstOrNull;

  @override
  Future<AppResult<RunnerHostProbe>> probe(String serverId) async {
    final server = await _server(serverId);
    if (server == null) return const Err(NotFoundFailure('That server profile no longer exists'));
    final r = await _ssh.exec(server, shScript(hostProbeScript), timeout: probeTimeout);
    if (r case Err(:final error)) return Err(error);
    final out = r.valueOrNull!;
    try {
      return Ok(parseHostProbe(out.stdout));
    } on FormatException catch (e) {
      final stderr = out.stderr.trim();
      return Err(UnknownFailure('${e.message}${stderr.isEmpty ? '' : ': $stderr'}'));
    }
  }

  @override
  Future<AppResult<RunnerHost>> add({
    required String serverId,
    required String name,
    RunnerHostProbe? probe,
    List<String> labels = const ['wp-ci', 'wp-deploy'],
  }) async {
    if (name.trim().isEmpty) return const Err(UnknownFailure('Give the host a name'));
    if (await _server(serverId) == null) {
      return const Err(NotFoundFailure('That server profile no longer exists'));
    }
    final taken = await (_db.select(
      _db.runnerHosts,
    )..where((h) => h.serverId.equals(serverId))).getSingleOrNull();
    if (taken != null) return Err(UnknownFailure('That server is already the runner host "${taken.name}"'));
    final id = 'host-$serverId';
    await _db
        .into(_db.runnerHosts)
        .insert(
          RunnerHostsCompanion.insert(
            id: id,
            name: name.trim(),
            serverId: serverId,
            labels: Value(jsonEncode(labels)),
            configJson: Value(jsonEncode({'probe': ?probe?.toJson()})),
            createdAt: _clock(),
          ),
        );
    _reads.remove(id);
    // Read its status right away when someone is looking.
    if (_active) unawaited(refresh());
    return Ok(RunnerHost(id: id, name: name.trim(), serverId: serverId, labels: labels, probe: probe));
  }

  @override
  Future<AppResult<void>> remove(String hostId, {bool stopAgent = false}) async {
    if (stopAgent) {
      final r = await _manage<void>(hostId, 'Stopping wp-agent…', (t) async {
        // The agent deregisters its runners on SIGTERM; give compose its 2 min grace and some.
        final out = await _run(t, removeHostScript, timeout: const Duration(minutes: 4));
        if (out case Err(:final error)) return Err<void, AppFailure>(error);
        _log.info('stopped wp-agent on ${t.row.name} and removed the runner PAT file');
        return const Ok(null);
      });
      if (r case Err(:final error)) return Err(error);
    }
    final n = await _db.transaction(() async {
      await (_db.delete(_db.projectHostPins)..where((p) => p.hostId.equals(hostId))).go();
      return (_db.delete(_db.runnerHosts)..where((h) => h.id.equals(hostId))).go();
    });
    _reads.remove(hostId);
    return n == 0 ? const Err(NotFoundFailure()) : const Ok(null);
  }

  // --- Managing (#51) ---------------------------------------------------------------

  final _activity = <String, String>{};

  void _setActivity(String hostId, String? text) {
    if (text == null) {
      _activity.remove(hostId);
    } else {
      _activity[hostId] = text;
    }
    _emit();
  }

  /// Runs [body] for [hostId] with [activity] on its card; one operation per
  /// host at a time.
  Future<AppResult<T>> _manage<T>(
    String hostId,
    String activity,
    Future<AppResult<T>> Function(_Target t) body,
  ) async {
    if (_activity[hostId] case final busy?) return Err(UnknownFailure('Busy with the host: $busy'));
    _setActivity(hostId, activity);
    try {
      final row = await _row(hostId);
      if (row == null) return const Err(NotFoundFailure('That runner host no longer exists'));
      final server = await _server(row.serverId);
      if (server == null) {
        return const Err(NotFoundFailure('Its server profile is gone: remove the host and add it again'));
      }
      return await body(_Target(row, server));
    } finally {
      _setActivity(hostId, null);
    }
  }

  /// Runs [script] with `sh`; a non-zero exit is an error with its (masked)
  /// stderr. [secret] is masked too.
  Future<AppResult<String>> _run(
    _Target t,
    String script, {
    List<int>? stdin,
    String? secret,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final r = await _ssh.exec(t.server, shScript(script), stdin: stdin, timeout: timeout);
    switch (r) {
      case Err(:final error):
        // Keep "couldn't reach it" apart from "it said no" (pending pushes).
        final m = _mask(error.message, secret);
        return Err(switch (error) {
          SshFailure() => SshFailure(m),
          VaultFailure() => VaultFailure(m),
          _ => UnknownFailure(m),
        });
      case Ok(value: final out) when out.exitCode != 0:
        final detail = [
          out.stderr.trim(),
          out.stdout.trim(),
        ].firstWhere((s) => s.isNotEmpty, orElse: () => '');
        return Err(
          UnknownFailure(
            _mask(
              '${t.row.name}: the command failed (exit ${out.exitCode})${detail.isEmpty ? '' : ': $detail'}',
              secret,
            ),
          ),
        );
      case Ok(value: final out):
        return Ok(out.stdout);
    }
  }

  static String _mask(String s, String? secret) =>
      maskSecrets(secret == null || secret.isEmpty ? s : s.replaceAll(secret, '***'));

  Future<AppResult<HostInspection>> _inspect(_Target t) async {
    final r = await _run(t, hostInspectScript);
    return r.map(parseHostInspection);
  }

  Future<RunnerHostRow?> _row(String id) =>
      (_db.select(_db.runnerHosts)..where((h) => h.id.equals(id))).getSingleOrNull();

  Map<String, Object?> _config(RunnerHostRow row) => switch (_decode(row.configJson)) {
    final Map<String, Object?> m => Map.of(m),
    _ => <String, Object?>{},
  };

  Future<void> _saveConfig(String hostId, Map<String, Object?> config, {bool? draining, bool? enabled}) =>
      (_db.update(_db.runnerHosts)..where((h) => h.id.equals(hostId))).write(
        RunnerHostsCompanion(
          configJson: Value(jsonEncode(config)),
          draining: draining == null ? const Value.absent() : Value(draining),
          enabled: enabled == null ? const Value.absent() : Value(enabled),
        ),
      );

  @override
  Future<AppResult<String>> install(String hostId, {String? runnerPat}) =>
      _manage(hostId, 'Checking the host…', (t) => _install(t, runnerPat: runnerPat?.trim(), update: false));

  @override
  Future<AppResult<String>> update(String hostId) =>
      _manage(hostId, 'Checking the host…', (t) => _install(t, update: true));

  Future<AppResult<String>> _install(_Target t, {String? runnerPat, required bool update}) async {
    final id = t.row.id;
    final inspected = await _inspect(t);
    if (inspected case Err(:final error)) return Err(error);
    final host = inspected.valueOrNull!;
    if (host.missing case final m?) return Err(UnknownFailure(m));

    // 1. The runner PAT: a new one goes to the vault, then the host; else the host keeps its own.
    if (runnerPat != null && runnerPat.isNotEmpty) {
      _setActivity(id, 'Storing the runner PAT…');
      final r = await _storePat(t, runnerPat);
      if (r case Err(:final error)) return Err(error);
    } else if (!host.hasPat) {
      final ref = _config(t.row)['patVaultRef'];
      if (ref is! String) {
        return const Err(
          UnknownFailure(
            'The host has no runner PAT yet: paste one (fine-grained, the private repos only, Administration '
            'read & write)',
          ),
        );
      }
      final pat = await _vault?.reveal(ref);
      if (pat == null) return const Err(VaultFailure('No vault to read the runner PAT from'));
      if (pat case Err(:final error)) {
        return Err(VaultFailure("Couldn't open the runner PAT: ${error.message}"));
      }
      final w = await _writePat(t, pat.valueOrNull!);
      if (w case Err(:final error)) return Err(error);
    }

    // 2. config.json (refuses public repos before anything runs on the host).
    _setActivity(id, 'Writing config.json…');
    final pushed = await _pushConfig(t, host.config);
    if (pushed case Err(:final error)) return Err(error);

    // 3. Upload the stack and start `make up` detached.
    _setActivity(id, 'Uploading the stack…');
    final List<int> bundle;
    try {
      bundle = await _bundle();
    } on Object catch (e) {
      return Err(UnknownFailure("Couldn't read the wp-agent stack shipped with WorkPulse: $e"));
    }
    final adopt = host.handSetUp ? host.projectDir : null;
    final started = await _run(
      t,
      installScript(adoptDir: adopt),
      stdin: bundle,
      timeout: const Duration(minutes: 3),
    );
    if (started case Err(:final error)) return Err(error);
    _log.info(
      '${update ? 'updating' : 'installing'} wp-agent $kAgentVersion on ${t.row.name}'
      '${adopt == null ? '' : ' (adopting the stack set up by hand in $adopt)'}',
    );

    // 4. Follow the build; it carries on if WorkPulse quits.
    final deadline = _clock().add(installTimeout);
    InstallProgress? progress;
    while (true) {
      await Future<void>.delayed(installPoll);
      final r = await _run(t, installProgressScript);
      if (r case Ok(:final value)) {
        progress = parseInstallProgress(value);
        if (progress.done) break;
        _setActivity(id, 'Installing: ${_mask(progress.lastLine ?? 'building the images', null)}');
      }
      if (_clock().isAfter(deadline)) {
        return Err(
          UnknownFailure(
            '`make up` is still running on ${t.row.name} after ${installTimeout.inMinutes} min; it carries on '
            'there (~/$kAgentInstallLog)',
          ),
        );
      }
    }
    if (progress.exitCode != 0) {
      final tail = const LineSplitter().convert(progress.log).where((l) => l.trim().isNotEmpty).toList();
      return Err(
        UnknownFailure(
          _mask(
            '`make up` failed on ${t.row.name} (exit ${progress.exitCode}):\n'
            '${tail.skip(math.max(0, tail.length - 8)).join('\n')}',
            runnerPat,
          ),
        ),
      );
    }
    _reads.remove(id);
    unawaited(refresh());
    final what = adopt != null
        ? 'adopted the stack set up by hand in $adopt'
        : update
        ? 'updated'
        : 'installed';
    return Ok('wp-agent $kAgentVersion is up on ${t.row.name} ($what; config v${pushed.valueOrNull})');
  }

  /// Into the vault (by id on the row), then the host's github.token.
  Future<AppResult<void>> _storePat(_Target t, String pat) async {
    final vault = _vault;
    if (vault == null || !vault.isUnlocked) {
      return const Err(VaultFailure('Unlock the vault to store the runner PAT'));
    }
    final config = _config(await _row(t.row.id) ?? t.row);
    final secret = NewSecret(
      env: t.server.env,
      label: 'Runner PAT · ${t.row.name}',
      kind: SecretKind.apiKey,
      secret: pat,
      notes: 'GitHub PAT wp-agent on ${t.row.name} registers runners with (written to ~/$kAgentTokenPath)',
    );
    final existing = config['patVaultRef'];
    var stored = existing is String ? await vault.update(existing, secret) : null;
    if (stored == null || stored is Err) stored = await vault.add(t.server.projectId, secret);
    if (stored case Err(:final error)) {
      return Err(VaultFailure(_mask("Couldn't store the runner PAT: ${error.message}", pat)));
    }
    final w = await _writePat(t, pat);
    if (w case Err(:final error)) return Err(error);
    config['patVaultRef'] = stored.valueOrNull!.id;
    await _saveConfig(t.row.id, config);
    return const Ok(null);
  }

  /// `~/.config/workpulse-agent/github.token` (0600, atomic) from stdin.
  Future<AppResult<void>> _writePat(_Target t, String pat) async {
    final r = await _run(t, writeHomeFileScript(kAgentTokenPath), stdin: utf8.encode(pat), secret: pat);
    if (r case Err(:final error)) return Err(error);
    _log.info('wrote the runner PAT to ${t.row.name}:~/$kAgentTokenPath');
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> setRunnerPat(String hostId, String pat) {
    final p = pat.trim();
    if (p.isEmpty) return Future.value(const Err(UnknownFailure('Paste the runner PAT')));
    return _manage(hostId, 'Rotating the runner PAT…', (t) => _storePat(t, p));
  }

  @override
  Future<AppResult<int>> pushConfig(String hostId) => _manage(hostId, 'Writing config.json…', (t) async {
    final inspected = await _inspect(t);
    if (inspected case Err(:final error)) return Err(error);
    return _pushConfig(t, inspected.valueOrNull!.config);
  });

  @override
  Future<AppResult<void>> setDraining(String hostId, bool draining) =>
      _manage(hostId, draining ? 'Draining…' : 'Resuming…', (t) async {
        final inspected = await _inspect(t);
        if (inspected case Err(:final error)) return Err(error);
        final r = await _pushConfig(t, inspected.valueOrNull!.config, draining: draining);
        if (r case Err(:final error)) return Err(error);
        _log.info('${draining ? 'draining' : 'resumed'} ${t.row.name} (config v${r.valueOrNull})');
        return const Ok(null);
      });

  @override
  Future<AppResult<void>> setEnabled(String hostId, bool enabled) =>
      _manage(hostId, enabled ? 'Enabling…' : 'Disabling…', (t) async {
        final inspected = await _inspect(t);
        if (inspected case Err(:final error)) return Err(error);
        final r = await _pushConfig(t, inspected.valueOrNull!.config, enabled: enabled);
        if (r case Err(:final error)) return Err(error);
        _reads.remove(hostId);
        _log.info('${enabled ? 'enabled' : 'disabled'} ${t.row.name} (config v${r.valueOrNull})');
        if (enabled && _active) unawaited(refresh());
        return const Ok(null);
      });

  /// Writes config.json with the next `configVersion`, then stores it (and
  /// [draining] / [enabled]) on the row.
  Future<AppResult<int>> _pushConfig(
    _Target t,
    Map<String, Object?>? current, {
    bool? draining,
    bool? enabled,
  }) async {
    // Fresh: an earlier step (the PAT) may have changed the row.
    final row = await _row(t.row.id) ?? t.row;
    final host = _toHost(row);
    final repos = reposForHost(host, await _pipelineProjects());
    if (publicRepoProblem(repos, await _projects()) case final problem?) return Err(UnknownFailure(problem));
    final stored = _config(row);
    final version =
        [
          stored['configVersion'],
          current?['configVersion'],
          host.status?.appliedConfigVersion,
        ].whereType<int>().fold(0, math.max) +
        1;
    final statusId = host.status?.hostId;
    final overrides = agentConfigOverrides(
      host: host.settings,
      queue: await _queueSettings(),
      currentQueue: switch (current?['queue']) {
        final Map<String, Object?> q => q,
        _ => null,
      },
    );
    final config = buildAgentConfig(
      current: current,
      hostId: statusId != null && RegExp(r'^[a-z0-9][a-z0-9-]*$').hasMatch(statusId)
          ? statusId
          : agentHostId(row.name),
      hostName: row.name,
      configVersion: version,
      draining: (draining ?? row.draining) || !(enabled ?? row.enabled),
      repos: [for (final (_, r) in repos) r],
      overrides: overrides,
    );
    if (runnerNameProblem(config) case final problem?) return Err(UnknownFailure(problem));
    final w = await _run(
      t,
      writeHomeFileScript(kAgentConfigPath),
      stdin: utf8.encode(encodeAgentConfig(config)),
    );
    if (w case Err(:final error)) return Err(error);
    stored['configVersion'] = version;
    stored
      ..remove('pushPending')
      ..remove('pushError');
    await _saveConfig(row.id, stored, draining: draining, enabled: enabled);
    return Ok(version);
  }

  // --- Settings → Pipelines (#60) ------------------------------------------------------

  @override
  Future<AppResult<int?>> saveSettings(
    String hostId, {
    required HostSettings settings,
    required List<String> labels,
    required bool enabled,
    required bool draining,
  }) async {
    final row = await _row(hostId);
    if (row == null) return const Err(NotFoundFailure('That runner host no longer exists'));
    final host = _toHost(row);
    final cores = host.status?.capability.cpus ?? host.probe?.cpus;
    final ramMb = host.status?.capability.memoryMb ?? host.probe?.memoryMb;
    final errors = validateHostSettings(
      settings,
      labels: labels,
      cores: cores == 0 ? null : cores,
      ramGb: ramMb == null || ramMb == 0 ? null : ramMb / 1024,
    );
    if (errors.isNotEmpty) return Err(UnknownFailure(errors.values.first));
    // Refuse before storing anything: the repos the host would serve with the new classes.
    final next = RunnerHost(id: host.id, name: host.name, serverId: host.serverId, labels: labels);
    final repos = reposForHost(next, await _pipelineProjects());
    if (publicRepoProblem(repos, await _projects()) case final problem?) return Err(UnknownFailure(problem));
    final config = _config(row)
      ..['settings'] = settings.toJson()
      ..['pushPending'] = true
      ..remove('pushError');
    await (_db.update(_db.runnerHosts)..where((h) => h.id.equals(hostId))).write(
      RunnerHostsCompanion(
        configJson: Value(jsonEncode(config)),
        labels: Value(jsonEncode(labels)),
        enabled: Value(enabled),
        draining: Value(draining),
      ),
    );
    return _push(hostId);
  }

  @override
  Future<AppResult<int?>> applyConfig(String hostId) async {
    final row = await _row(hostId);
    if (row == null) return const Err(NotFoundFailure('That runner host no longer exists'));
    await _saveConfig(hostId, _config(row)..['pushPending'] = true);
    return _push(hostId);
  }

  /// Pushes a host marked `pushPending`. Unreachable (SSH, a locked vault)
  /// or busy: it stays pending, Ok(null). Refused: the reason is kept on the
  /// host (`pushError`) and returned.
  Future<AppResult<int?>> _push(String hostId) async {
    if (_activity[hostId] != null) return const Ok(null);
    final r = await _manage(hostId, 'Writing config.json…', (t) async {
      final inspected = await _inspect(t);
      if (inspected case Err(:final error)) return Err<int, AppFailure>(error);
      return _pushConfig(t, inspected.valueOrNull!.config);
    });
    switch (r) {
      case Ok(:final value):
        _log.info('pushed config v$value to $hostId');
        return Ok(value);
      case Err(error: SshFailure() || VaultFailure()):
        _log.info("couldn't reach $hostId: its config push is pending");
        return const Ok(null);
      case Err(:final error):
        if (await _row(hostId) case final row?) {
          await _saveConfig(
            hostId,
            _config(row)
              ..remove('pushPending')
              ..['pushError'] = error.message,
          );
        }
        return Err(error);
    }
  }
}

/// A host row and the server profile it is reached through.
class _Target {
  const _Target(this.row, this.server);
  final RunnerHostRow row;
  final ServerProfile server;
}

/// The last read of one host.
class _Read {
  const _Read({this.error, this.misses = 0, this.agentStopped = false});
  final String? error;

  /// Failed reads (SSH errors) in a row.
  final int misses;
  final bool agentStopped;
}
