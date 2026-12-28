import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';

/// How many samples the sparklines keep (15 s apart: about 10 minutes).
const kServerHistory = 40;

/// A maintenance action's progress on one server.
sealed class ActionStatus {
  const ActionStatus();
}

class ActionRunning extends ActionStatus {
  const ActionRunning();
}

class ActionDone extends ActionStatus {
  const ActionDone(this.result, {this.memBefore, this.diskBefore});
  final MaintenanceResult result;

  /// MemAvailable / disk free before the action, to show what it freed.
  final int? memBefore;
  final int? diskBefore;
}

class ActionFailed extends ActionStatus {
  const ActionFailed(this.failure);
  final AppFailure failure;
}

/// One server's live health, its short history and its actions.
class ServerHealth {
  const ServerHealth({
    this.stats,
    this.error,
    this.loading = false,
    this.cpu = const [],
    this.mem = const [],
    this.actions = const {},
  });

  /// The newest good sample (kept while a later one fails).
  final ServerStats? stats;

  /// Why the newest sample failed; null when it worked.
  final AppFailure? error;
  final bool loading;

  /// CPU busy and memory used (0–1), oldest first.
  final List<double> cpu;
  final List<double> mem;
  final Map<MaintenanceAction, ActionStatus> actions;

  bool get reachable => stats != null && error == null;

  ServerHealthLevel? get level => stats == null ? null : healthOf(stats!);

  ServerHealth copyWith({
    ServerStats? stats,
    AppFailure? Function()? error,
    bool? loading,
    List<double>? cpu,
    List<double>? mem,
    Map<MaintenanceAction, ActionStatus>? actions,
  }) => ServerHealth(
    stats: stats ?? this.stats,
    error: error == null ? this.error : error(),
    loading: loading ?? this.loading,
    cpu: cpu ?? this.cpu,
    mem: mem ?? this.mem,
    actions: actions ?? this.actions,
  );
}

/// Polls one server while something watches it (the Servers page), every
/// [serverPollIntervalProvider]; zero samples once.
final serverHealthProvider = NotifierProvider.autoDispose
    .family<ServerHealthController, ServerHealth, String>(ServerHealthController.new);

class ServerHealthController extends Notifier<ServerHealth> {
  ServerHealthController(this.serverId);

  final String serverId;
  Timer? _timer;
  bool _sampling = false;

  @override
  ServerHealth build() {
    final every = ref.watch(serverPollIntervalProvider);
    final ops = ref.watch(serverOpsProvider);
    _timer?.cancel();
    if (every > Duration.zero) _timer = Timer.periodic(every, (_) => unawaited(_sample(ops)));
    final timer = _timer;
    ref.onDispose(() => timer?.cancel());
    // The profiles may still be loading: sample once they arrive.
    ref.listen(serversProvider, (_, _) {
      if (state.stats == null && state.error == null) unawaited(_sample(ops));
    });
    scheduleMicrotask(() => unawaited(_sample(ops)));
    return const ServerHealth(loading: true);
  }

  ServerProfile? _server() =>
      (ref.read(serversProvider).value ?? const <ServerProfile>[]).where((s) => s.id == serverId).firstOrNull;

  /// Samples now (Refresh).
  Future<void> refresh() => _sample(ref.read(serverOpsProvider));

  Future<void> _sample(ServerOps ops) async {
    if (_sampling || !ref.mounted) return;
    final server = _server();
    if (server == null) return;
    _sampling = true;
    state = state.copyWith(loading: true);
    final r = await ops.sample(server);
    _sampling = false;
    if (!ref.mounted) return;
    switch (r) {
      case Ok(value: final s):
        final stats = s.withCpuPercent(s.cpuPercent ?? cpuPercentBetween(state.stats?.cpuTimes, s.cpuTimes));
        List<double> push(List<double> l, double? v) =>
            v == null ? l : [...l.skip(l.length >= kServerHistory ? l.length - kServerHistory + 1 : 0), v];
        state = state.copyWith(
          stats: stats,
          error: () => null,
          loading: false,
          cpu: push(state.cpu, stats.cpuPercent == null ? null : stats.cpuPercent! / 100),
          mem: push(state.mem, stats.memTotal == 0 ? null : stats.memPercent / 100),
        );
      case Err(:final error):
        state = state.copyWith(error: () => error, loading: false);
    }
  }

  /// Runs [action] (the caller has confirmed it), then samples again so the
  /// page shows what it freed.
  Future<ActionStatus> run(MaintenanceAction action) async {
    final server = _server();
    if (server == null) return const ActionFailed(NotFoundFailure('This server was removed'));
    final ops = ref.read(serverOpsProvider);
    final before = state.stats;
    state = state.copyWith(actions: {...state.actions, action: const ActionRunning()});
    final r = await ops.run(server, action);
    if (!ref.mounted) return const ActionFailed(UnknownFailure('Closed'));
    final ActionStatus done = switch (r) {
      Ok(value: final res) => ActionDone(
        res,
        memBefore: before?.memAvailable,
        diskBefore: before?.diskAvailable,
      ),
      Err(:final error) => ActionFailed(error),
    };
    state = state.copyWith(actions: {...state.actions, action: done});
    await _sample(ops);
    return done;
  }

  /// Forgets a finished action's result.
  void dismiss(MaintenanceAction action) {
    final next = {...state.actions}..remove(action);
    state = state.copyWith(actions: next);
  }
}

/// The server picked on the Servers page.
final selectedServerProvider = NotifierProvider<SelectedServer, String?>(SelectedServer.new);

class SelectedServer extends Notifier<String?> {
  @override
  String? build() => null;

  // ignore: use_setters_to_change_properties
  void select(String? id) => state = id;
}
