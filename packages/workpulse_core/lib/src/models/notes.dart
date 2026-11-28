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
