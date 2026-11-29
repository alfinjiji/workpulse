import 'package:workpulse_core/workpulse_core.dart';

/// A repo the user linked, with its Projects (v2) board.
class LinkedRepo {
  const LinkedRepo({required this.owner, required this.name, this.boardId, this.boardTitle});
  final String owner;
  final String name;
  final String? boardId;
  final String? boardTitle;

  String get fullName => '$owner/$name';

  Project toProject() =>
      Project(id: name, name: name, repo: RepoRef(owner, name), boardId: boardId, boardTitle: boardTitle);

  Map<String, Object?> toJson() => {
    'owner': owner,
    'name': name,
    'boardId': boardId,
    'boardTitle': boardTitle,
  };

  static LinkedRepo? fromJson(Object? j) {
    if (j is! Map || j['owner'] is! String || j['name'] is! String) return null;
    return LinkedRepo(
      owner: j['owner'] as String,
      name: j['name'] as String,
      boardId: j['boardId'] is String ? j['boardId'] as String : null,
      boardTitle: j['boardTitle'] is String ? j['boardTitle'] as String : null,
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
