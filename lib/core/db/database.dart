import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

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

@DriftDatabase(tables: [Settings, RuntimeState])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// The on-disk database in the app support directory.
  factory AppDatabase.open() => AppDatabase(driftDatabase(name: 'workpulse'));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      // Add a step per schema version here; never drop user data.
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
}
