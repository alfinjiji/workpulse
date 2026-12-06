import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/features/notes/data/drift_notes_repo.dart';
import 'package:workpulse/features/notes/data/drive_sync.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Drive's appDataFolder, in memory: list, download, multipart create, update.
class FakeDrive {
  final files = <String, String>{};
  final requests = <String>[];
  int status = 200;

  late final client = MockClient((req) async {
    requests.add('${req.method} ${req.url.path}');
    if (status != 200) return http.Response('{}', status);
    final path = req.url.path;
    if (path == '/drive/v3/files' && req.method == 'GET') {
      expect(req.url.queryParameters['spaces'], 'appDataFolder');
      return http.Response(
        jsonEncode({
          'files': [
            for (final id in files.keys) {'id': id},
          ],
        }),
        200,
      );
    }
    if (path.startsWith('/drive/v3/files/') && req.url.queryParameters['alt'] == 'media') {
      return http.Response(files[path.split('/').last] ?? '', 200);
    }
    if (path == '/upload/drive/v3/files' && req.method == 'POST') {
      expect(req.body, contains('"parents":["appDataFolder"]'));
      final content = req.body.split('\r\n')[7];
      files['f1'] = content;
      return http.Response('{"id":"f1"}', 200);
    }
    if (path.startsWith('/upload/drive/v3/files/') && req.method == 'PATCH') {
      files[path.split('/').last] = req.body;
      return http.Response('{}', 200);
    }
    return http.Response('{}', 400);
  });
}

void main() {
  late FakeDrive drive;
  late AppDatabase dbA, dbB;
  late DriftNotesRepo a, b;
  late NotesSync syncA, syncB;
  var clock = DateTime.utc(2026, 12, 1, 9);

  setUp(() {
    drive = FakeDrive();
    dbA = AppDatabase(NativeDatabase.memory());
    dbB = AppDatabase(NativeDatabase.memory());
    a = DriftNotesRepo(dbA, clock: () => clock);
    b = DriftNotesRepo(dbB, clock: () => clock);
    syncA = NotesSync(a, DriveNotesRemote(() async => drive.client), clock: () => clock);
    syncB = NotesSync(b, DriveNotesRemote(() async => drive.client), clock: () => clock);
  });

  tearDown(() async {
    await dbA.close();
    await dbB.close();
  });

  void tick() => clock = clock.add(const Duration(minutes: 1));
  Future<List<Note>> notesOf(DriftNotesRepo r) async =>
      (await r.watchNotes().first)..sort((x, y) => x.id.compareTo(y.id));

  test('a note written on machine A appears on machine B; the file is hidden in appDataFolder', () async {
    await a.upsertNote(Note(id: 'n1', title: 'Deploy', body: 'see #58', updatedAt: clock));
    await syncA.sync();
    expect(drive.files, hasLength(1));
    await syncB.sync();
    final onB = await notesOf(b);
    expect(onB.single.title, 'Deploy');
    expect(onB.single.taskRefs, [58]);
  });

  test('offline edits on both machines merge without losing either side\'s notes', () async {
    await a.upsertNote(Note(id: 'shared', title: 'Shared', body: 'v1', updatedAt: clock));
    await syncA.sync();
    await syncB.sync();

    tick();
    await b.upsertNote(Note(id: 'shared', title: 'Shared', body: 'v2 from B offline', updatedAt: clock));
    await b.upsertNote(Note(id: 'b-only', title: 'B', body: 'new on B', updatedAt: clock));
    tick();
    await a.upsertNote(Note(id: 'a-only', title: 'A', body: 'new on A', updatedAt: clock));

    await syncA.sync();
    await syncB.sync();
    await syncA.sync();
    for (final r in [a, b]) {
      expect(
        {for (final n in await notesOf(r)) n.id: n.body},
        {'a-only': 'new on A', 'b-only': 'new on B', 'shared': 'v2 from B offline'},
      );
    }
  });

  test('deletes and stickies sync; tombstones hide deleted rows locally', () async {
    await a.upsertNote(Note(id: 'n1', title: 'gone soon', body: '', updatedAt: clock));
    await a.upsertSticky(Sticky(id: 's1', text: 'water plants', position: 0, updatedAt: clock));
    await a.upsertSticky(Sticky(id: 's2', text: 'call Bob', position: 1, updatedAt: clock));
    await syncA.sync();
    await syncB.sync();
    expect((await b.watchStickies().first).map((s) => s.text), ['water plants', 'call Bob']);

    tick();
    await b.deleteNote('n1');
    await b.reorderStickies(['s2', 's1']);
    expect(await notesOf(b), isEmpty);
    await syncB.sync();
    await syncA.sync();
    expect(await notesOf(a), isEmpty);
    expect((await a.watchStickies().first).map((s) => s.text), ['call Bob', 'water plants']);
  });

  test('a missing drive.appdata grant is reported as a reconnect', () async {
    await a.upsertNote(Note(id: 'n1', title: 'x', body: '', updatedAt: clock));
    drive.status = 403;
    await expectLater(syncA.sync(), throwsA(isA<AuthFailure>()));
  });

  test('the scheduler syncs after local edits and reports status', () async {
    final scheduler = NotesSyncScheduler(syncA, localChanges: a.changes, debounce: Duration.zero);
    addTearDown(scheduler.dispose);
    final statuses = <NotesSyncStatus>[];
    final sub = scheduler.status.stream.listen(statuses.add);
    addTearDown(sub.cancel);
    await a.upsertNote(Note(id: 'n1', title: 'x', body: 'y', updatedAt: clock));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(statuses.last, isA<NotesSynced>());
    expect(drive.files, hasLength(1));
  });

  group('typing while a sync is uploading', () {
    /// Runs [during] after the sync file is written, before local apply:
    /// the moment the user keeps typing while sync is on the network.
    NotesSync syncWith(DriftNotesRepo repo, Future<void> Function() during) =>
        NotesSync(repo, _Hooked(DriveNotesRemote(() async => drive.client), during), clock: () => clock);

    for (final firstSync in [true, false]) {
      test('makes no conflict copy (${firstSync ? 'new note' : 'synced note'})', () async {
        var note = await a.upsertNote(Note(id: 'n1', title: 'Reqs', body: 'one', updatedAt: clock));
        if (!firstSync) {
          await syncA.sync();
          tick();
          note = await a.upsertNote(note.copyWith(body: 'one two'));
        }
        tick();
        await syncWith(a, () async {
          tick();
          await a.upsertNote(note.copyWith(body: 'one two three'));
        }).sync();
        tick();
        final report = await syncA.sync();

        expect(report.conflicts, 0);
        expect((await notesOf(a)).map((n) => n.body), ['one two three']);
        await syncB.sync();
        expect((await notesOf(b)).map((n) => n.body), ['one two three']);
      });
    }

    test('a real edit from another machine still keeps a conflict copy', () async {
      final note = await a.upsertNote(Note(id: 'n1', title: 'Reqs', body: 'base', updatedAt: clock));
      await syncA.sync();
      await syncB.sync();
      tick();
      await b.upsertNote(note.copyWith(body: 'from B'));
      await syncB.sync();
      tick();
      await syncWith(a, () async {
        tick();
        await a.upsertNote(note.copyWith(body: 'from A'));
      }).sync();
      tick();
      final report = await syncA.sync();

      expect(report.conflicts, 1);
      expect((await notesOf(a)).map((n) => n.body), unorderedEquals(['from A', 'from B']));
    });
  });
}

class _Hooked implements NotesSyncRemote {
  _Hooked(this._inner, this._afterWrite);
  final NotesSyncRemote _inner;
  final Future<void> Function() _afterWrite;

  @override
  Future<NotesSyncFile?> read() => _inner.read();

  @override
  Future<void> write(NotesSyncFile file) async {
    await _inner.write(file);
    await _afterWrite();
  }
}
