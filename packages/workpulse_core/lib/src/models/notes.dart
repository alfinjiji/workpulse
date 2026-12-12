import 'package:meta/meta.dart';

@immutable
class Note {
  const Note({
    required this.id,
    required this.title,
    required this.body,
    required this.updatedAt,
    this.projectId,
    this.pinned = false,
  });
  final String id;

  /// Null means General.
  final String? projectId;
  final String title;

  /// Markdown.
  final String body;
  final bool pinned;
  final DateTime updatedAt;

  /// `#58`-style task references in the body.
  List<int> get taskRefs =>
      RegExp(r'(?<![\w&])#(\d+)\b').allMatches(body).map((m) => int.parse(m.group(1)!)).toSet().toList();

  Note copyWith({String? title, String? body, bool? pinned, String? projectId, DateTime? updatedAt}) => Note(
    id: id,
    projectId: projectId ?? this.projectId,
    title: title ?? this.title,
    body: body ?? this.body,
    pinned: pinned ?? this.pinned,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

enum StickyColor { yellow, pink, blue, green, purple }

@immutable
class Sticky {
  const Sticky({
    required this.id,
    required this.text,
    required this.position,
    required this.updatedAt,
    this.color = StickyColor.yellow,
    this.projectId,
    this.due,
    this.noteId,
  });
  final String id;
  final String text;
  final StickyColor color;
  final String? projectId;
  final DateTime? due;
  final int position;

  /// Set when the sticky was pinned from a note.
  final String? noteId;
  final DateTime updatedAt;

  Sticky copyWith({String? text, StickyColor? color, int? position, DateTime? due, DateTime? updatedAt}) =>
      Sticky(
        id: id,
        text: text ?? this.text,
        color: color ?? this.color,
        projectId: projectId,
        due: due ?? this.due,
        position: position ?? this.position,
        noteId: noteId,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

/// One task on a project's todo list.
@immutable
class Todo {
  const Todo({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.projectId,
    this.done = false,
    this.doneAt,
    this.due,
  });
  final String id;

  /// Null means General.
  final String? projectId;

  /// May hold several lines; lists show [firstLine].
  final String title;
  final bool done;
  final DateTime? doneAt;

  /// A date, without a time.
  final DateTime? due;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get firstLine => title.split('\n').first;

  /// Due before [now]'s date and still open.
  bool isOverdue(DateTime now) =>
      !done && due != null && due!.isBefore(DateTime(now.year, now.month, now.day));

  /// Done at [at], or open again.
  Todo completed(bool done, DateTime at) => Todo(
    id: id,
    projectId: projectId,
    title: title,
    done: done,
    doneAt: done ? at : null,
    due: due,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  /// The text, project and due date as edited; a null [projectId] or [due]
  /// clears it.
  Todo edited({required String title, required String? projectId, required DateTime? due}) => Todo(
    id: id,
    projectId: projectId,
    title: title,
    done: done,
    doneAt: doneAt,
    due: due,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  Todo stamped(DateTime at) => Todo(
    id: id,
    projectId: projectId,
    title: title.trim(),
    done: done,
    doneAt: doneAt,
    due: due,
    createdAt: createdAt,
    updatedAt: at,
  );
}

/// A todo list as it is shown: overdue and open by due date (undated last,
/// oldest first), completed by when they were done, newest first.
({List<Todo> overdue, List<Todo> open, List<Todo> completed}) sortTodos(Iterable<Todo> todos, DateTime now) {
  int byDue(Todo a, Todo b) {
    final (x, y) = (a.due, b.due);
    if (x != y) {
      if (x == null) return 1;
      if (y == null) return -1;
      return x.compareTo(y);
    }
    final created = a.createdAt.compareTo(b.createdAt);
    return created != 0 ? created : a.id.compareTo(b.id);
  }

  final overdue = [
    for (final t in todos)
      if (t.isOverdue(now)) t,
  ]..sort(byDue);
  final open = [
    for (final t in todos)
      if (!t.done && !t.isOverdue(now)) t,
  ]..sort(byDue);
  final completed = [
    for (final t in todos)
      if (t.done) t,
  ]..sort((a, b) => (b.doneAt ?? b.updatedAt).compareTo(a.doneAt ?? a.updatedAt));
  return (overdue: overdue, open: open, completed: completed);
}
