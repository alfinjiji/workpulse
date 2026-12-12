import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// Lessons in `lessons`, searched with SQLite FTS5 (BM25) over their rule and
/// tags, then ranked and trimmed to the prompt limits by `rankLessons`.
class DbLessonStore implements LessonStore {
  DbLessonStore(this._db, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final AppDatabase _db;
  final DateTime Function() _clock;
  static final _random = Random();

  @override
  Future<List<Lesson>> relevant(
    LessonQuery query, {
    int limit = kMaxLessons,
    int maxTokens = kMaxLessonTokens,
  }) async {
    final candidates = await _candidates(query.projectId);
    return rankLessons(
      candidates,
      query,
      now: _clock(),
      relevance: await search(query.terms),
      limit: limit,
      maxTokens: maxTokens,
    );
  }

  /// BM25 relevance (higher is better, always > 0) per lesson id for [terms];
  /// lessons that match none are left out.
  Future<Map<String, double>> search(Iterable<String> terms) async {
    final words = {for (final t in terms) ...lessonTerms(t)}.where((w) => w.length > 1).take(32);
    if (words.isEmpty) return const {};
    final match = words.map((w) => '"${w.replaceAll('"', '')}"').join(' OR ');
    final rows = await _db
        .customSelect(
          'SELECT lesson_id, bm25(lessons_fts) AS score FROM lessons_fts WHERE lessons_fts MATCH ?',
          variables: [Variable.withString(match)],
          readsFrom: {_db.lessons},
        )
        .get();
    // bm25() is negative, lower is better.
    return {for (final r in rows) r.read<String>('lesson_id'): 1 + (-r.read<double>('score'))};
  }

  Future<List<Lesson>> _candidates(String projectId) async {
    final q = _db.select(_db.lessons)
      ..where(
        (l) =>
            l.status.equals(LessonStatus.archived.name).not() &
            (l.projectId.isNull() | l.projectId.equals(projectId)),
      );
    return [for (final r in await q.get()) ?_decode(r.json)];
  }

  @override
  Future<AppResult<Lesson>> upsert(Lesson lesson) async {
    final rule = clampRule(lesson.rule);
    final key = rule.toLowerCase();
    final now = _clock();
    try {
      return await _db.transaction(() async {
        final q = _db.select(_db.lessons)..where((l) => l.ruleKey.equals(key));
        q.where((l) => lesson.roleId == null ? l.roleId.isNull() : l.roleId.equals(lesson.roleId!));
        final same = (await q.get()).map((r) => _decode(r.json)).nonNulls.firstOrNull;
        if (same != null) {
          var hit = same.copyWith(
            hits: same.hits + 1,
            hitProjects: {...same.hitProjects, ?lesson.projectId},
            lastUsedAt: now,
          );
          if (shouldPromote(hit)) hit = hit.copyWith(clearProject: true);
          await _write(hit);
          return Ok(hit);
        }
        final added = Lesson(
          id: lesson.id.isEmpty
              ? 'lesson-${now.microsecondsSinceEpoch}-${_random.nextInt(1 << 20)}'
              : lesson.id,
          projectId: lesson.projectId,
          roleId: lesson.roleId,
          tags: lesson.tags,
          rule: rule,
          source: lesson.source,
          evidence: lesson.evidence,
          hitProjects: {?lesson.projectId},
          createdAt: now,
          lastUsedAt: now,
        );
        await _write(added);
        return Ok(added);
      });
    } on Object catch (e) {
      return Err(UnknownFailure("Couldn't save the lesson: $e"));
    }
  }

  @override
  Future<AppResult<void>> setStatus(String id, LessonStatus status) =>
      _change(id, (l) => l.copyWith(status: status));

  @override
  Future<AppResult<void>> edit(String id, String rule) =>
      _change(id, (l) => l.copyWith(rule: clampRule(rule), userEdited: true));

  Future<AppResult<void>> _change(String id, Lesson Function(Lesson) fn) async {
    final row = await (_db.select(_db.lessons)..where((l) => l.id.equals(id))).getSingleOrNull();
    final lesson = row == null ? null : _decode(row.json);
    if (lesson == null) return Err(NotFoundFailure('lesson $id'));
    await _db.transaction(() => _write(fn(lesson)));
    return const Ok(null);
  }

  /// Archives lessons unused for [kLessonExpiry] (pinned and user-edited ones stay).
  Future<int> archiveExpired() async {
    final now = _clock();
    var n = 0;
    for (final r in await _db.select(_db.lessons).get()) {
      final l = _decode(r.json);
      if (l == null || l.status != LessonStatus.active || l.userEdited || !isExpired(l, now)) continue;
      await _db.transaction(() => _write(l.copyWith(status: LessonStatus.archived)));
      n++;
    }
    return n;
  }

  Future<void> _write(Lesson l) async {
    await _db
        .into(_db.lessons)
        .insertOnConflictUpdate(
          LessonsCompanion.insert(
            id: l.id,
            projectId: Value(l.projectId),
            roleId: Value(l.roleId),
            status: l.status.name,
            ruleKey: l.rule.toLowerCase(),
            json: jsonEncode(l.toJson()),
          ),
        );
    await _db.customStatement('DELETE FROM lessons_fts WHERE lesson_id = ?', [l.id]);
    await _db.customStatement('INSERT INTO lessons_fts (lesson_id, rule, tags) VALUES (?, ?, ?)', [
      l.id,
      l.rule,
      l.tags.join(' '),
    ]);
  }

  @override
  Stream<List<Lesson>> watch({String? projectId}) {
    final q = _db.select(_db.lessons);
    if (projectId != null) q.where((l) => l.projectId.isNull() | l.projectId.equals(projectId));
    return q.watch().map((rows) {
      final all = [for (final r in rows) ?_decode(r.json)]
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      return all;
    });
  }

  static Lesson? _decode(String json) {
    try {
      return Lesson.fromJson(jsonDecode(json) as Map<String, Object?>);
    } on Object {
      return null;
    }
  }
}
