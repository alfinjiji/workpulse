import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../db/database.dart';

/// [OutboxStore] on the drift `outbox` table.
class DbOutboxStore implements OutboxStore {
  DbOutboxStore(this._db);
  final AppDatabase _db;

  @override
  Future<List<OutboxOp>> all() async {
    final rows = await (_db.select(
      _db.outboxEntries,
    )..orderBy([(o) => OrderingTerm.asc(o.createdAt), (o) => OrderingTerm.asc(o.id)])).get();
    return [for (final r in rows) ?_fromRow(r)];
  }

  OutboxOp? _fromRow(OutboxEntry r) {
    final type = OutboxOpType.values.where((t) => t.name == r.opType).firstOrNull;
    if (type == null) return null; // written by a newer version
    final Object? payload;
    try {
      payload = jsonDecode(r.payloadJson);
    } on FormatException {
      return null;
    }
    if (payload is! Map<String, Object?>) return null;
    return OutboxOp(
      id: r.id,
      type: type,
      payload: payload,
      attempts: r.attempts,
      nextTryAt: r.nextTryAt,
      createdAt: r.createdAt,
      lastError: r.lastError,
      lastErrorKind: OutboxErrorKind.values.where((k) => k.name == r.lastErrorKind).firstOrNull,
    );
  }

  @override
  Future<void> put(OutboxOp op) => _db
      .into(_db.outboxEntries)
      .insertOnConflictUpdate(
        OutboxEntriesCompanion.insert(
          id: op.id,
          opType: op.type.name,
          payloadJson: jsonEncode(op.payload),
          attempts: Value(op.attempts),
          nextTryAt: op.nextTryAt,
          lastError: Value(op.lastError),
          lastErrorKind: Value(op.lastErrorKind?.name),
          createdAt: op.createdAt,
        ),
      );

  @override
  Future<void> remove(String id) => (_db.delete(_db.outboxEntries)..where((o) => o.id.equals(id))).go();
}
