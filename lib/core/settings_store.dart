import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'db/database.dart';

/// Non-secret, JSON-encoded user settings (filters, toggles, …).
abstract interface class SettingsStore {
  Future<Object?> read(String key);
  Future<void> write(String key, Object? value);
}

class DbSettingsStore implements SettingsStore {
  DbSettingsStore(this._db);
  final AppDatabase _db;

  @override
  Future<Object?> read(String key) async {
    final raw = await _db.getSetting(key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(String key, Object? value) =>
      value == null ? _db.deleteSetting(key) : _db.setSetting(key, jsonEncode(value));
}

class MemorySettingsStore implements SettingsStore {
  final values = <String, Object?>{};

  @override
  Future<Object?> read(String key) async => values[key];

  @override
  Future<void> write(String key, Object? value) async => values[key] = value;
}

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.open();
  ref.onDispose(db.close);
  return db;
});

final settingsStoreProvider = Provider<SettingsStore>((ref) => DbSettingsStore(ref.watch(databaseProvider)));
