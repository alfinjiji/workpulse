import 'package:meta/meta.dart';

import '../failures.dart';

/// What a queued change does on GitHub.
enum OutboxOpType {
  /// `updateProjectV2ItemFieldValue` (Status).
  moveItem,

  /// `createIssue` → `addProjectV2ItemById` → set Status.
  createIssue,

  /// `addProjectV2DraftIssue` → set Status.
  createDraft,

  /// `updateIssue` / `updatePullRequest` / `updateProjectV2DraftIssue`.
  editItem,

  /// `convertProjectV2DraftIssueItemToIssue`.
  convertDraft,
}

/// Why the last send failed, which decides what happens next.
enum OutboxErrorKind {
  /// No connection or GitHub did not answer: retried, and sent again as
  /// soon as GitHub is reachable.
  offline,

  /// Hourly budget spent: waits for the reset.
  rateLimited,

  /// Anything else that may pass on a retry (5xx, unknown errors).
  transient,

  /// Retrying won't help (not found, no access, invalid input).
  permanent,
}

/// After this many failed sends a change stops retrying by itself and the
/// card shows "didn't sync" with Retry.
const kOutboxMaxAttempts = 5;

/// One local change waiting to reach GitHub. Stored in the `outbox` table, so
/// it survives restarts.
@immutable
class OutboxOp {
  const OutboxOp({
    required this.id,
    required this.type,
    required this.payload,
    required this.createdAt,
    required this.nextTryAt,
    this.attempts = 0,
    this.lastError,
    this.lastErrorKind,
  });

  final String id;
  final OutboxOpType type;

  /// JSON-safe op data: `projectId`, `itemId`, the change, its `base` (the
  /// item as the user saw it) and progress checkpoints of multi-step ops.
  final Map<String, Object?> payload;
  final int attempts;
  final DateTime nextTryAt;
  final DateTime createdAt;
  final String? lastError;
  final OutboxErrorKind? lastErrorKind;

  String get projectId => payload['projectId'] as String? ?? '';
  String get itemId => payload['itemId'] as String? ?? '';

  /// Ops on the same card are sent strictly in order.
  String get key => '$projectId/$itemId';

  /// Stopped retrying; waits for Retry.
  bool get failed => attempts >= kOutboxMaxAttempts;

  OutboxOp copyWith({
    Map<String, Object?>? payload,
    int? attempts,
    DateTime? nextTryAt,
    String? lastError,
    OutboxErrorKind? lastErrorKind,
    bool clearError = false,
  }) => OutboxOp(
    id: id,
    type: type,
    payload: payload ?? this.payload,
    createdAt: createdAt,
    attempts: attempts ?? this.attempts,
    nextTryAt: nextTryAt ?? this.nextTryAt,
    lastError: clearError ? null : lastError ?? this.lastError,
    lastErrorKind: clearError ? null : lastErrorKind ?? this.lastErrorKind,
  );

  @override
  String toString() => 'OutboxOp($id, ${type.name}, $key, attempts: $attempts)';
}

/// Where queued ops live. The app stores them in drift; tests use memory.
abstract interface class OutboxStore {
  /// Every op, oldest first.
  Future<List<OutboxOp>> all();

  /// Inserts or replaces by [OutboxOp.id].
  Future<void> put(OutboxOp op);
  Future<void> remove(String id);
}

class MemoryOutboxStore implements OutboxStore {
  final ops = <String, OutboxOp>{};

  @override
  Future<List<OutboxOp>> all() async =>
      ops.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  @override
  Future<void> put(OutboxOp op) async => ops[op.id] = op;

  @override
  Future<void> remove(String id) async => ops.remove(id);
}

/// Exponential back-off: [base], 2×, 4× … capped at [max].
@immutable
class Backoff {
  const Backoff({this.base = const Duration(seconds: 2), this.max = const Duration(minutes: 5)});
  final Duration base;
  final Duration max;

  /// Wait before the next try after [attempts] failures (1-based).
  Duration after(int attempts) {
    final factor = 1 << (attempts - 1).clamp(0, 20);
    final d = base * factor;
    return d > max ? max : d;
  }
}

/// Maps a failure to what the outbox does with it.
OutboxErrorKind classifyFailure(AppFailure f) => switch (f) {
  NetworkFailure() => OutboxErrorKind.offline,
  RateLimitedFailure() => OutboxErrorKind.rateLimited,
  NotFoundFailure() || ConflictFailure() || AuthFailure() => OutboxErrorKind.permanent,
  _ => OutboxErrorKind.transient,
};
