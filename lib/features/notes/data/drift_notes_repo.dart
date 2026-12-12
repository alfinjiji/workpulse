import 'dart:async';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// Notes, stickies and todos in SQLite. Deletes leave tombstones for sync; every
/// local change is announced on [changes] (sync debounces on it).
class DriftNotesRepo implements NotesRepo, NotesSyncLocal {
  DriftNotesRepo(this._db, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;
  final _changes = StreamController<void>.broadcast();

  /// Fires after every local edit (not after sync writes).
  Stream<void> get changes => _changes.stream;

  void dispose() => _changes.close();

  // --- NotesRepo ---------------------------------------------------------------

  @override
  Stream<List<Note>> watchNotes() => (_db.select(
    _db.noteRows,
  )..where((n) => n.deleted.equals(false))).watch().map((rows) => [for (final r in rows) _note(r)]);

  @override
  Future<Note> upsertNote(Note note) async {
    final n = note.copyWith(updatedAt: _clock());
    await _db
        .into(_db.noteRows)
        .insertOnConflictUpdate(
          NoteRowsCompanion.insert(
            id: n.id,
            projectId: Value(n.projectId),
            title: Value(n.title),
            body: Value(n.body),
            pinned: Value(n.pinned),
            updatedAt: n.updatedAt,
            deleted: const Value(false),
          ),
        );
    _changes.add(null);
    return n;
  }

  @override
  Future<void> deleteNote(String id) async {
    await (_db.update(_db.noteRows)..where((n) => n.id.equals(id))).write(
      NoteRowsCompanion(deleted: const Value(true), updatedAt: Value(_clock())),
    );
    _changes.add(null);
  }

  @override
  Stream<List<Sticky>> watchStickies() =>
      (_db.select(_db.stickyRows)
            ..where((s) => s.deleted.equals(false))
            ..orderBy([(s) => OrderingTerm(expression: s.position)]))
          .watch()
          .map((rows) => [for (final r in rows) _sticky(r)]);

  @override
  Future<Sticky> upsertSticky(Sticky sticky) async {
    final s = sticky.copyWith(updatedAt: _clock());
    await _db.into(_db.stickyRows).insertOnConflictUpdate(_stickyCompanion(s));
    _changes.add(null);
    return s;
  }

  @override
  Future<void> deleteSticky(String id) async {
    await (_db.update(_db.stickyRows)..where((s) => s.id.equals(id))).write(
      StickyRowsCompanion(deleted: const Value(true), updatedAt: Value(_clock())),
    );
    _changes.add(null);
  }

  @override
  Future<void> reorderStickies(List<String> orderedIds) async {
    final now = _clock();
    await _db.transaction(() async {
      for (final (i, id) in orderedIds.indexed) {
        await (_db.update(_db.stickyRows)..where((s) => s.id.equals(id) & s.position.equals(i).not())).write(
          StickyRowsCompanion(position: Value(i), updatedAt: Value(now)),
        );
      }
    });
    _changes.add(null);
  }

  @override
  Stream<List<Todo>> watchTodos() =>
      (_db.select(_db.todoRows)
            ..where((t) => t.deleted.equals(false))
            ..orderBy([(t) => OrderingTerm(expression: t.createdAt), (t) => OrderingTerm(expression: t.id)]))
          .watch()
          .map((rows) => [for (final r in rows) _todo(r)]);

  @override
  Future<Todo> upsertTodo(Todo todo) async {
    final t = todo.stamped(_clock());
    if (t.title.isEmpty) throw ArgumentError('A todo needs a title');
    await _db.into(_db.todoRows).insertOnConflictUpdate(_todoCompanion(t));
    _changes.add(null);
    return t;
  }

  @override
  Future<void> deleteTodo(String id) async {
    await (_db.update(_db.todoRows)..where((t) => t.id.equals(id))).write(
      TodoRowsCompanion(deleted: const Value(true), updatedAt: Value(_clock())),
    );
    _changes.add(null);
  }

  // --- NotesSyncLocal ------------------------------------------------------------

  @override
  Future<List<LocalRecord>> notes() async => [
    for (final r in await _db.select(_db.noteRows).get()) LocalRecord(_noteRecord(r), r.syncedHash),
  ];

  @override
  Future<List<LocalRecord>> stickies() async => [
    for (final r in await _db.select(_db.stickyRows).get()) LocalRecord(_stickyRecord(r), r.syncedHash),
  ];

  @override
  Future<List<LocalRecord>> todos() async => [
    for (final r in await _db.select(_db.todoRows).get()) LocalRecord(_todoRecord(r), r.syncedHash),
  ];

  @override
  Future<void> apply({
    required List<SyncRecord> notes,
    required List<SyncRecord> stickies,
    required List<SyncRecord> todos,
    required Map<String, String> readHashes,
  }) => _db.transaction(() async {
    final noteRows = {for (final r in await _db.select(_db.noteRows).get()) r.id: r};
    final stickyRows = {for (final r in await _db.select(_db.stickyRows).get()) r.id: r};

    // Edited here since sync read it: keep the local edit for the next sync.
    // If the file now holds exactly what we read (our own version went up),
    // that is the new common base: record it, or the next sync sees both
    // sides changed and keeps the user's previous draft as a "(conflict
    // from …)" copy. If it holds someone else's version the base stays, so a
    // real concurrent edit still conflicts.
    bool untouched(String id, String? currentHash) =>
        currentHash == null || readHashes[id] == null || readHashes[id] == currentHash;

    for (final rec in notes) {
      final cur = noteRows.remove(rec.id);
      if (!untouched(rec.id, cur == null ? null : _noteRecord(cur).hash)) {
        if (readHashes[rec.id] == rec.hash) {
          await (_db.update(
            _db.noteRows,
          )..where((n) => n.id.equals(rec.id))).write(NoteRowsCompanion(syncedHash: Value(rec.hash)));
        }
        continue;
      }
      final n = rec.toNote();
      await _db
          .into(_db.noteRows)
          .insertOnConflictUpdate(
            NoteRowsCompanion.insert(
              id: rec.id,
              projectId: Value(rec.deleted ? cur?.projectId : n.projectId),
              title: Value(rec.deleted ? (cur?.title ?? '') : n.title),
              body: Value(rec.deleted ? (cur?.body ?? '') : n.body),
              pinned: Value(!rec.deleted && n.pinned),
              updatedAt: rec.updatedAt,
              deleted: Value(rec.deleted),
              syncedHash: Value(rec.hash),
            ),
          );
    }
    for (final rec in stickies) {
      final cur = stickyRows.remove(rec.id);
      if (!untouched(rec.id, cur == null ? null : _stickyRecord(cur).hash)) {
        if (readHashes[rec.id] == rec.hash) {
          await (_db.update(
            _db.stickyRows,
          )..where((n) => n.id.equals(rec.id))).write(StickyRowsCompanion(syncedHash: Value(rec.hash)));
        }
        continue;
      }
      final s = rec.deleted && cur != null ? _sticky(cur).copyWith(updatedAt: rec.updatedAt) : rec.toSticky();
      await _db
          .into(_db.stickyRows)
          .insertOnConflictUpdate(
            _stickyCompanion(s).copyWith(deleted: Value(rec.deleted), syncedHash: Value(rec.hash)),
          );
    }
    final todoRows = {for (final r in await _db.select(_db.todoRows).get()) r.id: r};
    for (final rec in todos) {
      final cur = todoRows.remove(rec.id);
      if (!untouched(rec.id, cur == null ? null : _todoRecord(cur).hash)) {
        if (readHashes[rec.id] == rec.hash) {
          await (_db.update(
            _db.todoRows,
          )..where((t) => t.id.equals(rec.id))).write(TodoRowsCompanion(syncedHash: Value(rec.hash)));
        }
        continue;
      }
      // A tombstone carries no content: keep what the row had.
      final t = rec.deleted && cur != null ? _todo(cur) : rec.toTodo();
      await _db
          .into(_db.todoRows)
          .insertOnConflictUpdate(
            _todoCompanion(t).copyWith(
              updatedAt: Value(rec.updatedAt),
              deleted: Value(rec.deleted),
              syncedHash: Value(rec.hash),
            ),
          );
    }
    // Tombstones the merge dropped (expired) go for good.
    for (final r in noteRows.values.where((r) => r.deleted && readHashes[r.id] == 'deleted')) {
      await (_db.delete(_db.noteRows)..where((n) => n.id.equals(r.id))).go();
    }
    for (final r in stickyRows.values.where((r) => r.deleted && readHashes[r.id] == 'deleted')) {
      await (_db.delete(_db.stickyRows)..where((n) => n.id.equals(r.id))).go();
    }
    for (final r in todoRows.values.where((r) => r.deleted && readHashes[r.id] == 'deleted')) {
      await (_db.delete(_db.todoRows)..where((t) => t.id.equals(r.id))).go();
    }
  });

  // --- Mapping ---------------------------------------------------------------

  static Note _note(NoteRow r) => Note(
    id: r.id,
    projectId: r.projectId,
    title: r.title,
    body: r.body,
    pinned: r.pinned,
    updatedAt: r.updatedAt,
  );

  static Sticky _sticky(StickyRow r) => Sticky(
    id: r.id,
    text: r.body,
    color: StickyColor.values.asNameMap()[r.color] ?? StickyColor.yellow,
    projectId: r.projectId,
    due: r.due,
    position: r.position,
    noteId: r.noteId,
    updatedAt: r.updatedAt,
  );

  static Todo _todo(TodoRow r) => Todo(
    id: r.id,
    projectId: r.projectId,
    title: r.title,
    done: r.done,
    doneAt: r.doneAt,
    due: r.due,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
  );

  static SyncRecord _todoRecord(TodoRow r) => r.deleted
      ? SyncRecord(id: r.id, updatedAt: r.updatedAt, data: const {}, deleted: true)
      : SyncRecord.fromTodo(_todo(r));

  static TodoRowsCompanion _todoCompanion(Todo t) => TodoRowsCompanion.insert(
    id: t.id,
    projectId: Value(t.projectId),
    title: Value(t.title),
    done: Value(t.done),
    doneAt: Value(t.doneAt),
    due: Value(t.due),
    createdAt: t.createdAt,
    updatedAt: t.updatedAt,
    deleted: const Value(false),
  );

  static SyncRecord _noteRecord(NoteRow r) => r.deleted
      ? SyncRecord(id: r.id, updatedAt: r.updatedAt, data: const {}, deleted: true)
      : SyncRecord.fromNote(_note(r));

  static SyncRecord _stickyRecord(StickyRow r) => r.deleted
      ? SyncRecord(id: r.id, updatedAt: r.updatedAt, data: const {}, deleted: true)
      : SyncRecord.fromSticky(_sticky(r));

  static StickyRowsCompanion _stickyCompanion(Sticky s) => StickyRowsCompanion.insert(
    id: s.id,
    body: Value(s.text),
    color: Value(s.color.name),
    projectId: Value(s.projectId),
    due: Value(s.due),
    position: Value(s.position),
    noteId: Value(s.noteId),
    updatedAt: s.updatedAt,
    deleted: const Value(false),
  );
}
