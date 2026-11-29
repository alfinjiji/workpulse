import 'dart:async';
import 'dart:math';

import '../failures.dart';
import '../result.dart';
import 'outbox.dart';

/// Sends one op. Multi-step ops call [checkpoint] after each step that
/// GitHub confirmed (e.g. `{'issueId': …}` once the issue exists); the
/// worker saves it at once, so a retry continues from there instead of
/// creating a second issue. Returns what GitHub confirmed (ids, `updatedAt`).
typedef OutboxSender = Future<AppResult<Map<String, Object?>>> Function(
  OutboxOp op,
  Future<void> Function(Map<String, Object?> progress) checkpoint,
);

/// Something happened to the queue.
sealed class OutboxEvent {
  const OutboxEvent(this.op);
  final OutboxOp op;
}

/// The op was queued, merged, re-tried or failed again.
final class OutboxChanged extends OutboxEvent {
  const OutboxChanged(super.op);
}

/// GitHub confirmed the op; it left the queue.
final class OutboxConfirmed extends OutboxEvent {
  const OutboxConfirmed(super.op, this.result);
  final Map<String, Object?> result;
}

/// The op was dropped without being sent (conflict, or the user gave up).
final class OutboxDiscarded extends OutboxEvent {
  const OutboxDiscarded(super.op);
}

/// Sends queued changes to GitHub in order, one at a time.
///
/// - Optimistic: callers show [ops] on top of the last GitHub data right away.
/// - Ops on the same card go strictly in order; a waiting or failed op holds
///   back the ones queued after it for that card.
/// - A failed send waits [backoff] (2 s, 4 s, 8 s …) and tries again; after
///   [kOutboxMaxAttempts] failures it stops until [retry].
/// - Idempotent: a send never runs twice at once, a newer move of the same
///   card replaces an unsent one, edits merge, and multi-step ops resume
///   from their last checkpoint.
class OutboxWorker {
  OutboxWorker({
    required this.store,
    required this.send,
    this.backoff = const Backoff(),
    DateTime Function()? now,
    Random? random,
  }) : _now = now ?? DateTime.now,
       _random = random ?? Random();

  final OutboxStore store;
  final OutboxSender send;
  final Backoff backoff;
  final DateTime Function() _now;
  final Random _random;

  final _ops = <OutboxOp>[];
  final _events = StreamController<OutboxEvent>.broadcast(sync: true);
  Future<void>? _loaded;
  Future<void>? _draining;
  bool _again = false;
  Timer? _timer;
  bool _disposed = false;
  int _seq = 0;

  /// The op being sent right now, if any.
  String? inFlightId;

  Stream<OutboxEvent> get events => _events.stream;

  void _emit(OutboxEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  /// Queued ops, oldest first.
  List<OutboxOp> get ops => List.unmodifiable(_ops);

  /// Loads what a previous run left in the store. Safe to call many times.
  Future<void> load() => _loaded ??= () async {
    _ops
      ..clear()
      ..addAll(await store.all());
  }();

  /// Loads, then sends whatever is due.
  Future<void> start() async {
    await load();
    unawaited(drain());
  }

  String _newId() =>
      '${_now().microsecondsSinceEpoch.toRadixString(36)}-${(_seq++).toRadixString(36)}'
      '-${_random.nextInt(1 << 32).toRadixString(36)}';

  /// Queues a change and starts sending. A move replaces an unsent move of
  /// the same card; an edit merges into an unsent edit ([mergePayload]).
  Future<OutboxOp> enqueue(
    OutboxOpType type,
    Map<String, Object?> payload, {
    Map<String, Object?> Function(Map<String, Object?> older, Map<String, Object?> newer)? mergePayload,
  }) async {
    await load();
    final key = '${payload['projectId']}/${payload['itemId']}';
    final coalesce = type == OutboxOpType.moveItem || type == OutboxOpType.editItem;
    final existing = coalesce
        ? _ops.where((o) => o.type == type && o.key == key && o.id != inFlightId).lastOrNull
        : null;
    // Only fold into the newest op of the card, so the order of changes holds.
    final newestOfCard = _ops.where((o) => o.key == key).lastOrNull;
    final OutboxOp op;
    if (existing != null && identical(existing, newestOfCard)) {
      op = existing.copyWith(
        payload: mergePayload?.call(existing.payload, payload) ?? {...existing.payload, ...payload},
        attempts: 0,
        nextTryAt: _now(),
        clearError: true,
      );
      _ops[_ops.indexOf(existing)] = op;
    } else {
      op = OutboxOp(id: _newId(), type: type, payload: payload, createdAt: _now(), nextTryAt: _now());
      _ops.add(op);
    }
    await store.put(op);
    _emit(OutboxChanged(op));
    unawaited(drain());
    return op;
  }

  /// Sends again now, from the start of the back-off.
  Future<void> retry(String opId) => retryWhere((o) => o.id == opId);

  /// [retry] for every matching op, then one send run.
  Future<void> retryWhere(bool Function(OutboxOp) where) async {
    await load();
    for (final (i, o) in _ops.indexed) {
      if (o.id == inFlightId || !where(o)) continue;
      _ops[i] = o.copyWith(attempts: 0, nextTryAt: _now(), clearError: true);
      await store.put(_ops[i]);
      _emit(OutboxChanged(_ops[i]));
    }
    await drain();
  }

  /// Re-sends every op that failed only because GitHub was unreachable
  /// (call when a request just went through).
  Future<void> retryOffline() async {
    await load();
    var any = false;
    for (final (i, o) in _ops.indexed) {
      if (o.lastErrorKind == OutboxErrorKind.offline && o.id != inFlightId) {
        _ops[i] = o.copyWith(attempts: 0, nextTryAt: _now(), clearError: true);
        await store.put(_ops[i]);
        _emit(OutboxChanged(_ops[i]));
        any = true;
      }
    }
    if (any) await drain();
  }

  /// Drops an op without sending it.
  Future<void> discard(String opId) async {
    await load();
    final i = _ops.indexWhere((o) => o.id == opId);
    if (i < 0 || _ops[i].id == inFlightId) return;
    final op = _ops.removeAt(i);
    await store.remove(op.id);
    _emit(OutboxDiscarded(op));
  }

  /// Rewrites queued ops, e.g. to swap a `local:` id for the real item id.
  Future<void> rewrite(bool Function(OutboxOp) where, Map<String, Object?> Function(OutboxOp) payload) async {
    for (final (i, o) in _ops.indexed) {
      if (o.id == inFlightId || !where(o)) continue;
      _ops[i] = o.copyWith(payload: payload(o));
      await store.put(_ops[i]);
    }
  }

  /// Sends every due op. Concurrent calls share one run.
  Future<void> drain() async {
    if (_disposed) return;
    await load();
    if (_draining != null) {
      _again = true;
      return _draining;
    }
    final run = _drain();
    _draining = run;
    try {
      await run;
    } finally {
      _draining = null;
    }
    if (_again && !_disposed) {
      _again = false;
      await drain();
    }
  }

  OutboxOp? _nextDue() {
    final blocked = <String>{};
    final now = _now();
    for (final o in _ops) {
      if (blocked.contains(o.key)) continue;
      blocked.add(o.key); // later ops of this card wait for this one
      if (!o.failed && !o.nextTryAt.isAfter(now)) return o;
    }
    return null;
  }

  Future<void> _drain() async {
    _timer?.cancel();
    while (!_disposed) {
      _again = false;
      final op = _nextDue();
      if (op == null) break;
      await _sendOne(op);
    }
    _scheduleNext();
  }

  Future<void> _sendOne(OutboxOp op) async {
    inFlightId = op.id;
    var current = op;
    AppResult<Map<String, Object?>> result;
    try {
      result = await send(current, (progress) async {
        final i = _ops.indexWhere((o) => o.id == op.id);
        if (i < 0) return;
        current = _ops[i].copyWith(payload: {..._ops[i].payload, ...progress});
        _ops[i] = current;
        await store.put(current);
      });
    } on Object catch (e) {
      result = Err(UnknownFailure('$e'));
    } finally {
      inFlightId = null;
    }
    final i = _ops.indexWhere((o) => o.id == op.id);
    if (i < 0) return; // discarded meanwhile
    current = _ops[i];
    switch (result) {
      case Ok(:final value):
        _ops.removeAt(i);
        await store.remove(op.id);
        _emit(OutboxConfirmed(current, value));
      case Err(:final error):
        final kind = classifyFailure(error);
        final attempts = switch (kind) {
          OutboxErrorKind.permanent => kOutboxMaxAttempts,
          OutboxErrorKind.rateLimited => current.attempts, // not the op's fault
          _ => current.attempts + 1,
        };
        final wait = error is RateLimitedFailure && error.resetAt.isAfter(_now())
            ? error.resetAt.difference(_now())
            : backoff.after(max(attempts, 1));
        final failed = current.copyWith(
          attempts: attempts,
          nextTryAt: _now().add(wait),
          lastError: error.message,
          lastErrorKind: kind,
        );
        _ops[i] = failed;
        await store.put(failed);
        _emit(OutboxChanged(failed));
    }
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (_disposed) return;
    DateTime? next;
    for (final o in _ops) {
      if (o.failed) continue;
      if (next == null || o.nextTryAt.isBefore(next)) next = o.nextTryAt;
    }
    if (next == null) return;
    final wait = next.difference(_now());
    _timer = Timer(wait.isNegative ? Duration.zero : wait, () => unawaited(drain()));
  }

  /// True while an automatic re-send is scheduled.
  bool get hasTimer => _timer?.isActive ?? false;

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    await _events.close();
  }
}
