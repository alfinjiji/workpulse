import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// The shared queue policy as JSON in the `settings` table
/// ([kPipelineQueueSettingsKey]); null until the user saves one.
class DbPipelineQueueStore implements PipelineQueueStore {
  DbPipelineQueueStore(this._db);
  final AppDatabase _db;

  @override
  Stream<PipelineQueueSettings?> watch() => _db.watchSetting(kPipelineQueueSettingsKey).map(decode);

  /// The stored value (for building a host's config.json).
  Future<PipelineQueueSettings?> read() async => decode(await _db.getSetting(kPipelineQueueSettingsKey));

  @override
  Future<AppResult<void>> save(PipelineQueueSettings settings) async {
    if (validateQueueSettings(settings) case final e when e.isNotEmpty) {
      return Err(UnknownFailure(e.values.first));
    }
    await _db.setSetting(kPipelineQueueSettingsKey, jsonEncode(settings.toJson()));
    return const Ok(null);
  }

  static PipelineQueueSettings? decode(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map<String, Object?> ? PipelineQueueSettings.fromJson(j) : null;
    } on FormatException {
      return null;
    }
  }
}
