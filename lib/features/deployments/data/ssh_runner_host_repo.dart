import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// Runner hosts reached over SSH through their server profile (vault key,
/// pinned host key). The list lives in the `runner_hosts` table; each host's
/// `status.json` is read with `cat` every [interval] while a Hosts or Runs
/// view is on screen and the app is in the foreground, and kept in the table
/// so an offline host still shows when it was last seen. Read-only: nothing
/// is installed or changed on the hosts.
class SshRunnerHostRepo implements RunnerHostRepo {
  SshRunnerHostRepo({
    required AppDatabase db,
    required ServerRepo servers,
    required SshConnector ssh,
    this.interval = const Duration(seconds: 15),
    this.offlineAfterMisses = 2,
    DateTime Function()? clock,
  }) : _db = db,
       _servers = servers,
       _ssh = ssh,
       _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final ServerRepo _servers;
  final SshConnector _ssh;
  final DateTime Function() _clock;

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
    return RunnerHost(
      id: r.id,
      name: r.name,
      serverId: r.serverId,
      labels: switch (_decode(r.labels)) {
        final List<Object?> l => l.whereType<String>().toList(),
        _ => const [],
      },
      probe: switch (_decode(r.configJson)) {
        {'probe': final Map<String, Object?> p} => RunnerHostProbe.fromJson(p),
        _ => null,
      },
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
  Future<AppResult<void>> remove(String hostId) async {
    final n = await _db.transaction(() async {
      await (_db.delete(_db.projectHostPins)..where((p) => p.hostId.equals(hostId))).go();
      return (_db.delete(_db.runnerHosts)..where((h) => h.id.equals(hostId))).go();
    });
    _reads.remove(hostId);
    return n == 0 ? const Err(NotFoundFailure()) : const Ok(null);
  }
}

/// The last read of one host.
class _Read {
  const _Read({this.error, this.misses = 0, this.agentStopped = false});
  final String? error;

  /// Failed reads (SSH errors) in a row.
  final int misses;
  final bool agentStopped;
}
