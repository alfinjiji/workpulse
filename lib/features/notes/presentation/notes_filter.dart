import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which projects Notes, Todos and Stickies show (ids, `general` for items
/// without a project); empty shows all. Shared with the phone's project
/// switcher in the app bar.
class NotesProjectsController extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void set(Set<String> ids) => state = Set.unmodifiable(ids);

  void toggle(String id) {
    final next = {...state};
    if (!next.remove(id)) next.add(id);
    state = Set.unmodifiable(next);
  }
}

final notesProjectsProvider = NotifierProvider<NotesProjectsController, Set<String>>(
  NotesProjectsController.new,
);
