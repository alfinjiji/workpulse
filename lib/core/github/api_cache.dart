import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/database.dart';
import '../settings_store.dart';

/// Last good GitHub responses, so boards and PRs show offline. The cache can
/// be deleted at any time; GitHub stays the source of truth.
abstract interface class ApiCache {
  Future<Map<String, Object?>?> read(String key);
  Future<void> write(String key, Map<String, Object?> data);
}

class DbApiCache implements ApiCache {
  DbApiCache(this._db);
  final AppDatabase _db;

  @override
  Future<Map<String, Object?>?> read(String key) async {
    final raw = await _db.getCache(key);
    if (raw == null) return null;
    try {
      final v = jsonDecode(raw);
      return v is Map<String, Object?> ? v : null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(String key, Map<String, Object?> data) => _db.setCache(key, jsonEncode(data));
}

class MemoryApiCache implements ApiCache {
  final values = <String, Map<String, Object?>>{};

  @override
  Future<Map<String, Object?>?> read(String key) async => values[key];

  @override
  Future<void> write(String key, Map<String, Object?> data) async => values[key] = data;
}

final apiCacheProvider = Provider<ApiCache>((ref) => DbApiCache(ref.watch(databaseProvider)));
