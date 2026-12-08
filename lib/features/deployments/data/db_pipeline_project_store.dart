import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// Pipeline settings in the `pipeline_projects` table, one row per project.
/// Enum and policy values are stored with the core model's own names and
/// JSON, so the table and `PipelineProject.toJson` share one vocabulary.
class DbPipelineProjectStore implements PipelineProjectStore {
  DbPipelineProjectStore(this._db, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final AppDatabase _db;
  final DateTime Function() _clock;

  @override
  Stream<List<PipelineProject>> watch() =>
      (_db.select(_db.pipelineProjects)..orderBy([(p) => OrderingTerm(expression: p.createdAt)])).watch().map(
        (rows) => [for (final r in rows) ?_toModel(r)],
      );

  @override
  Future<AppResult<PipelineProject>> save(PipelineProject p) async {
    if (p.maxParallel < 1) return const Err(UnknownFailure('Max parallel must be at least 1'));
    final row = PipelineProjectsCompanion.insert(
      projectId: p.projectId,
      repo: p.repo.fullName,
      enabled: Value(p.enabled),
      provider: Value(p.provider.name),
      hostMode: Value(p.hostMode.name),
      hostLabels: Value(jsonEncode(p.hostLabels)),
      pinnedHostIds: Value(jsonEncode(p.pinnedHostIds)),
      maxParallel: Value(p.maxParallel),
      overflowJson: Value(jsonEncode(p.overflow.toJson())),
      createdAt: _clock(),
    );
    // Replacing keeps the row's original created_at.
    await _db
        .into(_db.pipelineProjects)
        .insert(row, onConflict: DoUpdate((_) => row.copyWith(createdAt: const Value.absent())));
    return Ok(p);
  }

  @override
  Future<AppResult<void>> delete(String projectId) async {
    final n = await (_db.delete(_db.pipelineProjects)..where((p) => p.projectId.equals(projectId))).go();
    return n == 0 ? const Err(NotFoundFailure()) : const Ok(null);
  }

  /// Null for a row whose repo can't be parsed (skipped, never thrown).
  static PipelineProject? _toModel(PipelineProjectRow r) {
    final repo = RepoRef.parse(r.repo);
    if (repo == null) return null;
    return PipelineProject(
      projectId: r.projectId,
      repo: repo,
      enabled: r.enabled,
      provider: CiProviderKind.parse(r.provider),
      hostMode: HostMode.parse(r.hostMode),
      hostLabels: _strings(r.hostLabels),
      pinnedHostIds: _strings(r.pinnedHostIds),
      maxParallel: r.maxParallel ?? 1,
      overflow: OverflowPolicy.fromJson(switch (_decode(r.overflowJson)) {
        final Map<String, Object?> m => m,
        _ => const {},
      }),
    );
  }

  static Object? _decode(String s) {
    try {
      return jsonDecode(s);
    } on FormatException {
      return null;
    }
  }

  static List<String> _strings(String json) => switch (_decode(json)) {
    final List<Object?> l => l.whereType<String>().toList(),
    _ => const [],
  };
}
