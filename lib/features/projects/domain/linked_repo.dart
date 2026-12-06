import 'package:workpulse_core/workpulse_core.dart';

/// A repo the user linked, with its Projects (v2) board, the name the user
/// gave it ([alias]) and the combined project it belongs to ([group]).
class LinkedRepo {
  const LinkedRepo({
    required this.owner,
    required this.name,
    this.boardId,
    this.boardTitle,
    this.alias,
    this.group,
  });
  final String owner;
  final String name;
  final String? boardId;
  final String? boardTitle;
  final String? alias;
  final String? group;

  String get fullName => '$owner/$name';

  Project toProject() => Project(
    id: name,
    name: alias ?? name,
    group: group,
    repo: RepoRef(owner, name),
    boardId: boardId,
    boardTitle: boardTitle,
  );

  LinkedRepo copyWith({
    String? boardId,
    String? boardTitle,
    String? Function()? alias,
    String? Function()? group,
  }) => LinkedRepo(
    owner: owner,
    name: name,
    boardId: boardId ?? this.boardId,
    boardTitle: boardTitle ?? this.boardTitle,
    alias: alias == null ? this.alias : alias(),
    group: group == null ? this.group : group(),
  );

  Map<String, Object?> toJson() => {
    'owner': owner,
    'name': name,
    'boardId': boardId,
    'boardTitle': boardTitle,
    if (alias != null) 'alias': alias,
    if (group != null) 'group': group,
  };

  static LinkedRepo? fromJson(Object? j) {
    if (j is! Map || j['owner'] is! String || j['name'] is! String) return null;
    return LinkedRepo(
      owner: j['owner'] as String,
      name: j['name'] as String,
      boardId: j['boardId'] is String ? j['boardId'] as String : null,
      boardTitle: j['boardTitle'] is String ? j['boardTitle'] as String : null,
      alias: j['alias'] is String ? j['alias'] as String : null,
      group: j['group'] is String ? j['group'] as String : null,
    );
  }
}

/// A board the user can link, found on a repo or on the user / an org.
class BoardChoice {
  const BoardChoice({required this.id, required this.title, required this.number, required this.owner});
  final String id;
  final String title;
  final int number;
  final String owner;
}

class RepoChoice {
  const RepoChoice({required this.owner, required this.name, required this.boards});
  final String owner;
  final String name;
  final List<BoardChoice> boards;
  String get fullName => '$owner/$name';
}
