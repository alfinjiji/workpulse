import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// One machine's notes store: rows + the hash each had at its last sync.
class MemoryLocal implements NotesSyncLocal {
  final notesById = <String, (SyncRecord, String?)>{};
  final stickiesById = <String, (SyncRecord, String?)>{};
  final todosById = <String, (SyncRecord, String?)>{};

  void edit(Note n) => notesById[n.id] = (SyncRecord.fromNote(n), notesById[n.id]?.$2);
  void remove(String id, DateTime at) =>
      notesById[id] = (SyncRecord(id: id, updatedAt: at, data: const {}, deleted: true), notesById[id]?.$2);

  List<Note> get visible => [
    for (final (r, _) in notesById.values)
      if (!r.deleted) r.toNote(),
  ]..sort((a, b) => a.id.compareTo(b.id));

  @override
  Future<List<LocalRecord>> notes() async => [for (final (r, h) in notesById.values) LocalRecord(r, h)];

  @override
  Future<List<LocalRecord>> stickies() async => [for (final (r, h) in stickiesById.values) LocalRecord(r, h)];

  @override
  Future<List<LocalRecord>> todos() async => [for (final (r, h) in todosById.values) LocalRecord(r, h)];

  @override
  Future<void> apply({
    required List<SyncRecord> notes,
    required List<SyncRecord> stickies,
    required List<SyncRecord> todos,
    required Map<String, String> readHashes,
  }) async {
    void put(Map<String, (SyncRecord, String?)> into, List<SyncRecord> rows) {
      final keep = {for (final r in rows) r.id};
      into.removeWhere((id, v) => !keep.contains(id) && readHashes[id] == v.$1.hash);
      for (final r in rows) {
        final cur = into[r.id];
        if (cur != null && readHashes[r.id] != null && cur.$1.hash != readHashes[r.id]) continue;
        into[r.id] = (r, r.hash);
      }
    }

    put(notesById, notes);
    put(stickiesById, stickies);
    put(todosById, todos);
  }
}

class MemoryRemote implements NotesSyncRemote {
  NotesSyncFile? file;
  @override
  Future<NotesSyncFile?> read() async => file == null ? null : NotesSyncFile.decode(file!.encode());
  @override
  Future<void> write(NotesSyncFile f) async => file = f;
}

DateTime t(int minute) => DateTime.utc(2026, 12, 1, 10, minute);
Note note(String id, String body, int minute, {String title = 'T'}) =>
    Note(id: id, title: title, body: body, updatedAt: t(minute));

void main() {
  late MemoryRemote drive;
  late MemoryLocal a, b;
  late NotesSync syncA, syncB;
  var ids = 0;

  setUp(() {
    drive = MemoryRemote();
    a = MemoryLocal();
    b = MemoryLocal();
    ids = 0;
    String newId() => 'copy${ids++}';
    syncA = NotesSync(a, drive, clock: () => t(59), newId: newId);
    syncB = NotesSync(b, drive, clock: () => t(59), newId: newId);
  });

  test('a note written on one machine appears on the other', () async {
    a.edit(note('n1', 'from A', 1));
    await syncA.sync();
    await syncB.sync();
    expect(b.visible.single.body, 'from A');
  });

  test('new notes on both sides are all kept', () async {
    a.edit(note('a1', 'A only', 1));
    b.edit(note('b1', 'B only', 2));
    await syncA.sync();
    await syncB.sync();
    await syncA.sync();
    expect(a.visible.map((n) => n.id), ['a1', 'b1']);
    expect(b.visible.map((n) => n.id), ['a1', 'b1']);
  });

  test('an offline edit merges without losing the other side\'s other notes', () async {
    a.edit(note('n1', 'v1', 1));
    a.edit(note('n2', 'other', 1));
    await syncA.sync();
    await syncB.sync();
    // B goes offline and edits n1; meanwhile A adds n3.
    b.edit(note('n1', 'v2 offline', 5));
    a.edit(note('n3', 'new on A', 6));
    await syncA.sync();
    await syncB.sync();
    await syncA.sync();
    for (final m in [a, b]) {
      expect(
        {for (final n in m.visible) n.id: n.body},
        {'n1': 'v2 offline', 'n2': 'other', 'n3': 'new on A'},
      );
    }
  });

  test('concurrent edits: newest wins, the other edit is kept as a conflict copy', () async {
    a.edit(note('n1', 'base', 1, title: 'Plan'));
    await syncA.sync();
    await syncB.sync();
    a.edit(note('n1', 'A edit', 10, title: 'Plan'));
    b.edit(note('n1', 'B edit (newer)', 12, title: 'Plan'));
    await syncA.sync();
    final report = await syncB.sync();
    await syncA.sync();
    expect(report.conflicts, 1);
    for (final m in [a, b]) {
      final byId = {for (final n in m.visible) n.id: n};
      expect(byId['n1']!.body, 'B edit (newer)');
      expect(byId['copy0']!.body, 'A edit');
      expect(byId['copy0']!.title, startsWith('Plan (conflict from '));
    }
  });

  test('the same edit on both sides is not a conflict', () async {
    a.edit(note('n1', 'base', 1));
    await syncA.sync();
    await syncB.sync();
    a.edit(note('n1', 'same', 3));
    b.edit(note('n1', 'same', 4));
    await syncA.sync();
    expect((await syncB.sync()).conflicts, 0);
    expect(b.visible.single.body, 'same');
  });

  test('deletes travel as tombstones', () async {
    a.edit(note('n1', 'doomed', 1));
    a.edit(note('n2', 'stays', 1));
    await syncA.sync();
    await syncB.sync();
    b.remove('n1', t(5));
    await syncB.sync();
    await syncA.sync();
    expect(a.visible.map((n) => n.id), ['n2']);
    expect(drive.file!.notes.firstWhere((r) => r.id == 'n1').deleted, isTrue);
  });

  test('delete vs a concurrent edit: the newer delete wins, the edit survives as a copy', () async {
    a.edit(note('n1', 'base', 1));
    await syncA.sync();
    await syncB.sync();
    a.edit(note('n1', 'edited on A', 3));
    b.remove('n1', t(4));
    await syncB.sync();
    await syncA.sync();
    expect(a.visible.map((n) => n.body), ['edited on A']);
    expect(a.visible.single.id, isNot('n1'));
  });

  test('an edit newer than a delete brings the note back', () async {
    a.edit(note('n1', 'base', 1));
    await syncA.sync();
    await syncB.sync();
    b.remove('n1', t(2));
    a.edit(note('n1', 'still needed', 7));
    await syncB.sync();
    await syncA.sync();
    await syncB.sync();
    expect(b.visible.single.body, 'still needed');
  });

  test('old tombstones are dropped', () {
    final r = mergeRecords(
      local: const [],
      remote: [SyncRecord(id: 'x', updatedAt: t(0), data: const {}, deleted: true)],
      now: t(0).add(const Duration(days: 91)),
      newId: () => 'unused',
    );
    expect(r.records, isEmpty);
  });

  test('stickies: newest wins, no copies; round-trip through the file', () async {
    final s = Sticky(
      id: 's1',
      text: 'call Bob',
      position: 0,
      updatedAt: t(1),
      color: StickyColor.pink,
      due: t(30),
    );
    a.stickiesById['s1'] = (SyncRecord.fromSticky(s), null);
    await syncA.sync();
    await syncB.sync();
    b.stickiesById['s1'] = (
      SyncRecord.fromSticky(s.copyWith(text: 'call Bob (B)', updatedAt: t(5))),
      b.stickiesById['s1']!.$2,
    );
    a.stickiesById['s1'] = (
      SyncRecord.fromSticky(s.copyWith(text: 'call Bob (A)', updatedAt: t(4))),
      a.stickiesById['s1']!.$2,
    );
    await syncA.sync();
    final report = await syncB.sync();
    expect(report.conflicts, 0);
    final back = b.stickiesById['s1']!.$1.toSticky();
    expect(back.text, 'call Bob (B)');
    expect(back.color, StickyColor.pink);
    expect(back.due!.toUtc(), t(30));
  });

  test('a row edited during a sync is not overwritten', () async {
    a.edit(note('n1', 'v1', 1));
    await syncA.sync();
    // Simulate: apply arrives after the user typed again.
    final read = {'n1': SyncRecord.fromNote(note('n1', 'v1', 1)).hash};
    a.edit(note('n1', 'typed meanwhile', 9));
    await a.apply(
      notes: [SyncRecord.fromNote(note('n1', 'v1', 1))],
      stickies: const [],
      todos: const [],
      readHashes: read,
    );
    expect(a.visible.single.body, 'typed meanwhile');
  });

  group('todos', () {
    Todo todo(String id, String title, int minute, {bool done = false, DateTime? due}) =>
        Todo(id: id, title: title, done: done, due: due, createdAt: t(0), updatedAt: t(minute));
    void edit(MemoryLocal on, Todo x) =>
        on.todosById[x.id] = (SyncRecord.fromTodo(x), on.todosById[x.id]?.$2);
    Todo read(MemoryLocal on, String id) => on.todosById[id]!.$1.toTodo();

    test('travel both ways; the newest edit wins without a conflict copy', () async {
      edit(a, todo('t1', 'Ship it', 1, due: DateTime(2026, 12, 24)));
      await syncA.sync();
      await syncB.sync();
      expect(read(b, 't1').title, 'Ship it');
      expect(read(b, 't1').due, DateTime(2026, 12, 24));

      edit(a, todo('t1', 'Ship it today', 3));
      edit(b, todo('t1', 'Ship it', 2, done: true));
      await syncB.sync();
      await syncA.sync();
      await syncB.sync();
      expect(b.todosById.keys, ['t1']);
      expect((read(b, 't1').title, read(b, 't1').done), ('Ship it today', false));
    });

    test('a delete reaches the other machine', () async {
      edit(a, todo('t1', 'Old', 1));
      await syncA.sync();
      await syncB.sync();
      a.todosById['t1'] = (
        SyncRecord(id: 't1', updatedAt: t(5), data: const {}, deleted: true),
        a.todosById['t1']!.$2,
      );
      await syncA.sync();
      await syncB.sync();
      expect(b.todosById['t1']!.$1.deleted, isTrue);
    });

    test('a file written without todos still decodes, and they are put back', () async {
      expect(NotesSyncFile.decode('{"v":1,"notes":[],"stickies":[]}').todos, isEmpty);
      edit(a, todo('t1', 'Keep me', 1));
      await syncA.sync();
      drive.file = NotesSyncFile(notes: drive.file!.notes, stickies: drive.file!.stickies);
      await syncA.sync();
      expect(drive.file!.todos.single.toTodo().title, 'Keep me');
    });
  });
}
