import 'dart:async';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../db/database.dart';

/// The `config_sync_state` table: when each synced setting changed and what
/// it last synced as. The stores report their edits here.
class DriftConfigState implements ConfigChanges {
  DriftConfigState(this._db, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;
  final _edits = StreamController<void>.broadcast();

  /// Fires on every local edit.
  Stream<void> get edits => _edits.stream;

  @override
  Future<void> changed(ConfigKind kind, String key) => _edit(kind, key, deleted: false);

  @override
  Future<void> deleted(ConfigKind kind, String key) => _edit(kind, key, deleted: true);

  Future<ConfigSyncRow?> row(ConfigKind kind, String key) => (_db.select(
    _db.configSyncStates,
  )..where((s) => s.type.equals(kind.name) & s.key.equals(key))).getSingleOrNull();

  Future<List<ConfigSyncRow>> rows() => _db.select(_db.configSyncStates).get();

  Future<void> put(
    ConfigKind kind,
    String key, {
    required int updatedAtMs,
    required String? syncedHash,
    bool deleted = false,
    bool localOnly = false,
  }) => _db
      .into(_db.configSyncStates)
      .insertOnConflictUpdate(
        ConfigSyncStatesCompanion.insert(
          type: kind.name,
          key: key,
          updatedAtMs: updatedAtMs,
          syncedHash: Value(syncedHash),
          deleted: Value(deleted),
          localOnly: Value(localOnly),
        ),
      );

  Future<void> forget(ConfigKind kind, String key) =>
      (_db.delete(_db.configSyncStates)..where((s) => s.type.equals(kind.name) & s.key.equals(key))).go();

  /// The sync file's id is kept in a row of its own type, beside the items.
  static const _fileType = 'file';

  Future<String?> syncedFile() async => (await (_db.select(
    _db.configSyncStates,
  )..where((s) => s.type.equals(_fileType))).getSingleOrNull())?.key;

  Future<void> setSyncedFile(String id) => _db.transaction(() async {
    await (_db.delete(_db.configSyncStates)..where((s) => s.type.equals(_fileType))).go();
    await _db
        .into(_db.configSyncStates)
        .insert(ConfigSyncStatesCompanion.insert(type: _fileType, key: id, updatedAtMs: 0));
  });

  /// Forgets the file, its deletions and what each item last synced as, but
  /// not when items were edited here: edits still waiting must not be lost.
  Future<void> forgetSync() => _db.transaction(() async {
    await (_db.delete(
      _db.configSyncStates,
    )..where((s) => s.deleted.equals(true) | s.type.equals(_fileType))).go();
    await _db.update(_db.configSyncStates).write(const ConfigSyncStatesCompanion(syncedHash: Value(null)));
  });

  Future<void> _edit(ConfigKind kind, String key, {required bool deleted}) async {
    final old = await row(kind, key);
    var at = _clock().millisecondsSinceEpoch;
    // Always later than the version it was made from, even when the machine
    // that wrote that one has a faster clock.
    if (old != null && at <= old.updatedAtMs) at = old.updatedAtMs + 1;
    await put(kind, key, updatedAtMs: at, syncedHash: old?.syncedHash, deleted: deleted);
    _edits.add(null);
  }

  void dispose() => unawaited(_edits.close());
}
