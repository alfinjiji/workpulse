import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

/// Non-secret settings (key → JSON-encoded value). Secrets never go here.
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// App runtime state, e.g. `active_project_id` and `switch_in_progress`,
/// which lets the app recover after a crash mid-switch.
class RuntimeState extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// Raw JSON of the last good GitHub response per key (board, pull list).
class ApiCacheEntries extends Table {
  TextColumn get key => text()();
  TextColumn get json => text()();
  DateTimeColumn get fetchedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// Board changes waiting to reach GitHub (see `OutboxWorker`). Rows leave
/// once GitHub confirms them; failed rows stay until Retry.
class OutboxEntries extends Table {
  @override
  String get tableName => 'outbox';

  TextColumn get id => text()();
  TextColumn get opType => text()();
  TextColumn get payloadJson => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextTryAt => dateTime()();
  TextColumn get lastError => text().nullable()();
  TextColumn get lastErrorKind => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// SSH server profiles. The key or password lives in the vault; only its
/// reference ([vaultRef]) and the pinned host key are kept here.
class Servers extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text()();
  TextColumn get name => text()();
  TextColumn get env => text()();
  TextColumn get host => text()();
  IntColumn get port => integer().withDefault(const Constant(22))();
  TextColumn get user => text()();
  TextColumn get authKind => text()();
  TextColumn get vaultRef => text()();
  TextColumn get hostKeyFp => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(tables: [Settings, RuntimeState, ApiCacheEntries, OutboxEntries, Servers])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// The on-disk database in the app support directory
  /// (`~/.local/share/<app id>/workpulse.sqlite` on Linux).
  factory AppDatabase.open() => AppDatabase(
    driftDatabase(
      name: 'workpulse',
      native: const DriftNativeOptions(databaseDirectory: getApplicationSupportDirectory),
    ),
  );

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      // One step per schema version; never drop user data.
      if (from < 2) await m.createTable(apiCacheEntries);
      if (from < 3) await m.createTable(outboxEntries);
      if (from < 4) await m.createTable(servers);
    },
  );

  Future<String?> getSetting(String key) async =>
      (await (select(settings)..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Stream<String?> watchSetting(String key) =>
      (select(settings)..where((s) => s.key.equals(key))).watchSingleOrNull().map((r) => r?.value);

  Future<void> setSetting(String key, String value) =>
      into(settings).insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  Future<void> deleteSetting(String key) => (delete(settings)..where((s) => s.key.equals(key))).go();

  Future<String?> getRuntime(String key) async =>
      (await (select(runtimeState)..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setRuntime(String key, String value) =>
      into(runtimeState).insertOnConflictUpdate(RuntimeStateCompanion.insert(key: key, value: value));

  Future<void> clearRuntime(String key) => (delete(runtimeState)..where((s) => s.key.equals(key))).go();

  Future<String?> getCache(String key) async =>
      (await (select(apiCacheEntries)..where((c) => c.key.equals(key))).getSingleOrNull())?.json;

  Future<void> setCache(String key, String json) => into(
    apiCacheEntries,
  ).insertOnConflictUpdate(ApiCacheEntriesCompanion.insert(key: key, json: json, fetchedAt: DateTime.now()));
}
