import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// Pipeline settings in the `pipeline_projects` table, one row per project.
/// Enum and policy values are stored with the core model's own names and
/// JSON, so the table and `PipelineProject.toJson` share one vocabulary.
/// A pinned project's hosts are rows of `project_host_pins` (they go with a
/// removed host); the `pinned_host_ids` column mirrors them.
class DbPipelineProjectStore implements PipelineProjectStore {
  DbPipelineProjectStore(this._db, {DateTime Function()? clock, this.changes})
    : _clock = clock ?? DateTime.now;
  final AppDatabase _db;
  final DateTime Function() _clock;

  /// Told about edits, for config sync.
  final ConfigChanges? changes;

  @override
  Stream<List<PipelineProject>> watch() => _query().watch().map(_toModels);

  /// What [watch] shows, read once (safe inside a transaction).
  Future<List<PipelineProject>> all() async => _toModels(await _query().get());

  JoinedSelectStatement<HasResultSet, dynamic> _query() => _db.select(_db.pipelineProjects).join([
    leftOuterJoin(
      _db.projectHostPins,
      _db.projectHostPins.projectId.equalsExp(_db.pipelineProjects.projectId),
    ),
  ])..orderBy([OrderingTerm(expression: _db.pipelineProjects.createdAt)]);

  List<PipelineProject> _toModels(List<TypedResult> rows) {
    final projects = <String, PipelineProjectRow>{};
    final pins = <String, List<String>>{};
    for (final r in rows) {
      final p = r.readTable(_db.pipelineProjects);
      projects[p.projectId] = p;
      if (r.readTableOrNull(_db.projectHostPins) case final pin?) {
        (pins[p.projectId] ??= []).add(pin.hostId);
      }
    }
    return [for (final p in projects.values) ?_toModel(p, pins[p.projectId] ?? const [])];
  }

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
      overflowJson: Value(jsonEncode({...p.overflow.toJson(), 'minutesReserve': ?p.overflowMinutesReserve})),
      createdAt: _clock(),
    );
    final hosts = {for (final h in await _db.select(_db.runnerHosts).get()) h.id};
    final pinned = p.hostMode == HostMode.pinned ? p.pinnedHostIds.where(hosts.contains).toSet() : <String>{};
    await _db.transaction(() async {
      final before = await _row(p.projectId);
      // Replacing keeps the row's original created_at.
      await _db
          .into(_db.pipelineProjects)
          .insert(row, onConflict: DoUpdate((_) => row.copyWith(createdAt: const Value.absent())));
      await (_db.delete(_db.projectHostPins)..where((x) => x.projectId.equals(p.projectId))).go();
      for (final h in pinned) {
        await _db
            .into(_db.projectHostPins)
            .insert(ProjectHostPinsCompanion.insert(projectId: p.projectId, hostId: h));
      }
      // Pinned hosts belong to this machine, so changing only them isn't synced.
      final after = await _row(p.projectId);
      if (before?.copyWith(pinnedHostIds: after!.pinnedHostIds) != after) {
        await changes?.changed(ConfigKind.pipeline, p.projectId);
      }
    });
    return Ok(p);
  }

  Future<PipelineProjectRow?> _row(String projectId) =>
      (_db.select(_db.pipelineProjects)..where((p) => p.projectId.equals(projectId))).getSingleOrNull();

  @override
  Future<AppResult<void>> delete(String projectId) async {
    final n = await _db.transaction(() async {
      await (_db.delete(_db.projectHostPins)..where((p) => p.projectId.equals(projectId))).go();
      final n = await (_db.delete(_db.pipelineProjects)..where((p) => p.projectId.equals(projectId))).go();
      if (n > 0) await changes?.deleted(ConfigKind.pipeline, projectId);
      return n;
    });
    return n == 0 ? const Err(NotFoundFailure()) : const Ok(null);
  }

  /// Null for a row whose repo can't be parsed (skipped, never thrown).
  static PipelineProject? _toModel(PipelineProjectRow r, List<String> pins) {
    final repo = RepoRef.parse(r.repo);
    if (repo == null) return null;
    final overflow = switch (_decode(r.overflowJson)) {
      final Map<String, Object?> m => m,
      _ => const <String, Object?>{},
    };
    return PipelineProject(
      projectId: r.projectId,
      repo: repo,
      enabled: r.enabled,
      provider: CiProviderKind.parse(r.provider),
      hostMode: HostMode.parse(r.hostMode),
      hostLabels: _strings(r.hostLabels),
      pinnedHostIds: pins,
      maxParallel: r.maxParallel ?? 1,
      overflow: OverflowPolicy.fromJson(overflow),
      overflowMinutesReserve: switch (overflow['minutesReserve']) {
        final int v => v,
        _ => null,
      },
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
