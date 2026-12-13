import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';

final notesProvider = StreamProvider<List<Note>>((ref) => ref.watch(notesRepoProvider).watchNotes());
final todosProvider = StreamProvider<List<Todo>>((ref) => ref.watch(notesRepoProvider).watchTodos());
final stickiesProvider = StreamProvider<List<Sticky>>((ref) => ref.watch(notesRepoProvider).watchStickies());

/// How long typing pauses before a note autosaves.
final autosaveDelayProvider = Provider<Duration>((_) => const Duration(milliseconds: 600));

/// Pinned first, then most recently edited.
List<Note> sortNotes(Iterable<Note> notes) => notes.toList()
  ..sort((a, b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    return b.updatedAt.compareTo(a.updatedAt);
  });

/// Debounced autosave for the open note.
class NoteAutosave {
  NoteAutosave(this._ref);
  final Ref _ref;
  Timer? _timer;
  Note? _pending;

  bool get dirty => _pending != null;

  void schedule(Note note, void Function() saved) {
    _pending = note;
    _timer?.cancel();
    _timer = Timer(_ref.read(autosaveDelayProvider), () => flush().then((_) => saved()));
  }

  /// Drops a pending save for [noteId] so a deleted note is not written back.
  void discard(String noteId) {
    if (_pending?.id != noteId) return;
    _timer?.cancel();
    _pending = null;
  }

  Future<void> flush() async {
    _timer?.cancel();
    final n = _pending;
    _pending = null;
    if (n != null) await _ref.read(notesRepoProvider).upsertNote(n);
  }
}

final noteAutosaveProvider = Provider<NoteAutosave>((ref) {
  final a = NoteAutosave(ref);
  ref.onDispose(() => a._timer?.cancel());
  return a;
});
