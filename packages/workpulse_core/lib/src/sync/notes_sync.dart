import 'dart:async';
import 'dart:convert';

import 'package:meta/meta.dart';

import '../failures.dart';
import '../models/notes.dart';
import 'multi_sync.dart';

/// One note, sticky or todo as it travels in the sync file. A deleted row stays as
/// a tombstone ([deleted]) so the delete reaches the other machines.
@immutable
class SyncRecord {
  const SyncRecord({required this.id, required this.updatedAt, required this.data, this.deleted = false});

  final String id;
  final DateTime updatedAt;
  final bool deleted;

  /// The content fields (JSON-safe). Empty for a tombstone.
  final Map<String, Object?> data;

  /// Content fingerprint: equal content → equal hash, whatever the time.
  String get hash => deleted ? 'deleted' : jsonEncode(_sorted(data));

  Map<String, Object?> toJson() => {
    'id': id,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (deleted) 'deleted': true,
    if (!deleted) ...data,
  };

  static SyncRecord? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['updatedAt'] is! String) return null;
    final at = DateTime.tryParse(j['updatedAt'] as String);
    if (at == null) return null;
    final data = {
      for (final e in j.entries)
        if (e.key != 'id' && e.key != 'updatedAt' && e.key != 'deleted') '${e.key}': e.value,
    };
    return SyncRecord(id: j['id'] as String, updatedAt: at, deleted: j['deleted'] == true, data: data);
  }

  static Map<String, Object?> _sorted(Map<String, Object?> m) =>
      Map.fromEntries(m.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));

  // --- Notes, stickies and todos <-> records --------------------------------

  static SyncRecord fromNote(Note n) => SyncRecord(
    id: n.id,
    updatedAt: n.updatedAt,
    data: {'projectId': n.projectId, 'title': n.title, 'body': n.body, 'pinned': n.pinned},
  );

  Note toNote() => Note(
    id: id,
    projectId: data['projectId'] as String?,
    title: (data['title'] as String?) ?? '',
    body: (data['body'] as String?) ?? '',
    pinned: data['pinned'] == true,
    updatedAt: updatedAt,
  );

  static SyncRecord fromSticky(Sticky s) => SyncRecord(
    id: s.id,
    updatedAt: s.updatedAt,
    data: {
      'text': s.text,
      'color': s.color.name,
      'projectId': s.projectId,
      'due': s.due?.toUtc().toIso8601String(),
      'position': s.position,
      'noteId': s.noteId,
    },
  );

  Sticky toSticky() => Sticky(
    id: id,
    text: (data['text'] as String?) ?? '',
    color: StickyColor.values.asNameMap()[data['color']] ?? StickyColor.yellow,
    projectId: data['projectId'] as String?,
    due: data['due'] is String ? DateTime.tryParse(data['due'] as String)?.toLocal() : null,
    position: (data['position'] as num?)?.toInt() ?? 0,
    noteId: data['noteId'] as String?,
    updatedAt: updatedAt,
  );

  static SyncRecord fromTodo(Todo t) => SyncRecord(
    id: t.id,
    updatedAt: t.updatedAt,
    data: {
      'projectId': t.projectId,
      'title': t.title,
      'done': t.done,
      'doneAt': t.doneAt?.toUtc().toIso8601String(),
      // A date: the same day on every machine, whatever its time zone.
      'due': switch (t.due) {
        final d? => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}',
        null => null,
      },
      'createdAt': t.createdAt.toUtc().toIso8601String(),
    },
  );

  Todo toTodo() {
    DateTime? date(String key) =>
        data[key] is String ? DateTime.tryParse(data[key] as String)?.toLocal() : null;
    return Todo(
      id: id,
      projectId: data['projectId'] as String?,
      title: (data['title'] as String?) ?? '',
      done: data['done'] == true,
      doneAt: date('doneAt'),
      due: date('due'),
      createdAt: date('createdAt') ?? updatedAt,
      updatedAt: updatedAt,
    );
  }
}

/// A local row plus the hash it had when it last synced (null: never synced).
@immutable
class LocalRecord {
  const LocalRecord(this.record, this.syncedHash);
  final SyncRecord record;
  final String? syncedHash;

  bool get changedSinceSync => record.hash != syncedHash;
}

@immutable
class MergeResult {
  const MergeResult(this.records, this.conflictCopies);

  /// The merged set: written to the sync file and to the local store.
  final List<SyncRecord> records;

  /// Losing sides of concurrent note edits, kept as new notes (already
  /// included in [records]).
  final List<SyncRecord> conflictCopies;
}

/// How long a tombstone is kept so every machine sees the delete.
const tombstoneTtl = Duration(days: 90);

/// Merges local rows with the sync file, by id and `updatedAt` (newest wins).
///
/// When both sides changed the same note since the last sync and the loser
/// still has text, the loser is kept as a copy titled
/// "`title` (conflict from `date`)", so no edit is lost. Stickies are small
/// and simply take the newest version. Tombstones older than [tombstoneTtl]
/// are dropped.
MergeResult mergeRecords({
  required List<LocalRecord> local,
  required List<SyncRecord> remote,
  required DateTime now,
  required String Function() newId,
  bool keepConflictCopies = true,
}) {
  final byId = <String, SyncRecord>{for (final r in remote) r.id: r};
  final out = <String, SyncRecord>{...byId};
  final copies = <SyncRecord>[];

  for (final l in local) {
    final mine = l.record;
    final theirs = byId[mine.id];
    if (theirs == null || mine.hash == theirs.hash) {
      if (theirs == null || mine.updatedAt.isAfter(theirs.updatedAt)) out[mine.id] = mine;
      continue;
    }
    final theyChanged = theirs.hash != l.syncedHash;
    if (!l.changedSinceSync && theyChanged) continue; // only the remote moved: take it
    if (l.changedSinceSync && !theyChanged) {
      out[mine.id] = mine; // only we moved
      continue;
    }
    // Both sides changed: newest wins (ties go to the larger hash, so every
    // machine picks the same winner).
    final mineWins =
        mine.updatedAt.isAfter(theirs.updatedAt) ||
        (mine.updatedAt == theirs.updatedAt && mine.hash.compareTo(theirs.hash) > 0);
    final winner = mineWins ? mine : theirs;
    final loser = mineWins ? theirs : mine;
    out[mine.id] = winner;
    if (keepConflictCopies && !loser.deleted && _hasText(loser)) {
      final copy = SyncRecord(
        id: newId(),
        updatedAt: now,
        data: {
          ...loser.data,
          'pinned': false,
          'title': '${loser.data['title'] ?? 'Untitled'} (conflict from ${_day(loser.updatedAt)})',
        },
      );
      out[copy.id] = copy;
      copies.add(copy);
    }
  }

  out.removeWhere((_, r) => r.deleted && now.difference(r.updatedAt) > tombstoneTtl);
  final records = out.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  return MergeResult(records, copies);
}

bool _hasText(SyncRecord r) =>
    '${r.data['body'] ?? ''}'.trim().isNotEmpty || '${r.data['title'] ?? ''}'.isNotEmpty;

String _day(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// The sync file: `{"v": 1, "notes": [...], "stickies": [...], "todos": [...]}`.
/// An app that predates todos drops the key when it writes; an updated one
/// puts them back on its next sync.
@immutable
class NotesSyncFile {
  const NotesSyncFile({this.notes = const [], this.stickies = const [], this.todos = const []});
  final List<SyncRecord> notes;
  final List<SyncRecord> stickies;
  final List<SyncRecord> todos;

  String encode() => jsonEncode({
    'v': 1,
    'notes': [for (final r in notes) r.toJson()],
    'stickies': [for (final r in stickies) r.toJson()],
    'todos': [for (final r in todos) r.toJson()],
  });

  static NotesSyncFile decode(String text) {
    final j = jsonDecode(text);
    if (j is! Map) throw const FormatException('Not a WorkPulse notes file');
    List<SyncRecord> list(String k) => [for (final r in (j[k] as List?) ?? const []) ?SyncRecord.fromJson(r)];
    return NotesSyncFile(notes: list('notes'), stickies: list('stickies'), todos: list('todos'));
  }
}

/// This machine's notes, stickies and todos, tombstones included.
abstract interface class NotesSyncLocal {
  Future<List<LocalRecord>> notes();
  Future<List<LocalRecord>> stickies();
  Future<List<LocalRecord>> todos();

  /// Writes the merged rows and marks them synced. A row edited locally
  /// since [notes]/[stickies] were read is left alone (the next sync takes it).
  Future<void> apply({
    required List<SyncRecord> notes,
    required List<SyncRecord> stickies,
    required List<SyncRecord> todos,
    required Map<String, String> readHashes,
  });
}

/// The shared sync file (Drive appDataFolder).
abstract interface class NotesSyncRemote {
  Future<NotesSyncFile?> read();
  Future<void> write(NotesSyncFile file);
}

@immutable
class NotesSyncReport {
  const NotesSyncReport({required this.at, this.conflicts = 0, this.warning});
  final DateTime at;
  final int conflicts;

  /// A backend that was skipped while the others synced.
  final String? warning;
}

/// Read the file, merge, write the file, write local. Runs one at a time.
class NotesSync {
  NotesSync(this._local, this._remote, {DateTime Function()? clock, String Function()? newId})
    : _clock = clock ?? DateTime.now,
      _newId = newId ?? (() => 'n${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}');

  final NotesSyncLocal _local;
  final NotesSyncRemote _remote;
  final DateTime Function() _clock;
  final String Function() _newId;
  Future<NotesSyncReport>? _running;

  Future<NotesSyncReport> sync() => _running ??= _retrying().whenComplete(() => _running = null);

  /// Once more when another device wrote between our read and write.
  Future<NotesSyncReport> _retrying() async {
    try {
      return await _sync();
    } on ConflictFailure {
      return _sync();
    }
  }

  Future<NotesSyncReport> _sync() async {
    final now = _clock();
    final localNotes = await _local.notes();
    final localStickies = await _local.stickies();
    final localTodos = await _local.todos();
    final file = await _remote.read() ?? const NotesSyncFile();
    final notes = mergeRecords(local: localNotes, remote: file.notes, now: now, newId: _newId);
    final stickies = mergeRecords(
      local: localStickies,
      remote: file.stickies,
      now: now,
      newId: _newId,
      keepConflictCopies: false,
    );
    final todos = mergeRecords(
      local: localTodos,
      remote: file.todos,
      now: now,
      newId: _newId,
      keepConflictCopies: false,
    );
    await _remote.write(
      NotesSyncFile(notes: notes.records, stickies: stickies.records, todos: todos.records),
    );
    await _local.apply(
      notes: notes.records,
      stickies: stickies.records,
      todos: todos.records,
      readHashes: {
        for (final l in [...localNotes, ...localStickies, ...localTodos]) l.record.id: l.record.hash,
      },
    );
    final remote = _remote;
    return NotesSyncReport(
      at: now,
      conflicts: notes.conflictCopies.length,
      warning: remote is SyncWarnings ? (remote as SyncWarnings).warning : null,
    );
  }
}

/// What the Notes screen shows about sync.
sealed class NotesSyncStatus {
  const NotesSyncStatus();
}

/// Demo mode, or Google not connected.
final class NotesSyncOff extends NotesSyncStatus {
  const NotesSyncOff(this.reason);
  final String reason;
}

final class NotesSyncing extends NotesSyncStatus {
  const NotesSyncing({this.last});
  final DateTime? last;
}

final class NotesSynced extends NotesSyncStatus {
  const NotesSynced(this.at, {this.conflicts = 0, this.warning});
  final DateTime at;
  final int conflicts;

  /// A backend that was skipped while the others synced.
  final String? warning;
}

final class NotesSyncError extends NotesSyncStatus {
  const NotesSyncError(this.message, {this.last});
  final String message;
  final DateTime? last;
}
