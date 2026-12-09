import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/database.dart';
import '../settings_store.dart';

/// Last good GitHub responses, so boards and PRs show offline. The cache can
/// be deleted at any time; GitHub stays the source of truth.
abstract interface class ApiCache {
  Future<Map<String, Object?>?> read(String key);
  Future<void> write(String key, Map<String, Object?> data);

  /// A raw REST response body (any JSON) with its `ETag`, for conditional
  /// GETs (`GitHubClient.getCached`).
  Future<CachedResponse?> readResponse(String key);
  Future<void> writeResponse(String key, CachedResponse response);
}

/// A REST body as GitHub sent it, and the `ETag` that names it.
typedef CachedResponse = ({Object? body, String etag});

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

  @override
  Future<CachedResponse?> readResponse(String key) async {
    final row = await _db.getCacheEntry(key);
    final etag = row?.etag;
    if (row == null || etag == null) return null;
    try {
      return (body: jsonDecode(row.json), etag: etag);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> writeResponse(String key, CachedResponse response) =>
      _db.setCache(key, jsonEncode(response.body), etag: response.etag);
}

class MemoryApiCache implements ApiCache {
  final values = <String, Map<String, Object?>>{};

  @override
  Future<Map<String, Object?>?> read(String key) async => values[key];

  @override
  Future<void> write(String key, Map<String, Object?> data) async => values[key] = data;

  final responses = <String, CachedResponse>{};

  @override
  Future<CachedResponse?> readResponse(String key) async => responses[key];

  @override
  Future<void> writeResponse(String key, CachedResponse response) async => responses[key] = response;
}

final apiCacheProvider = Provider<ApiCache>((ref) => DbApiCache(ref.watch(databaseProvider)));
