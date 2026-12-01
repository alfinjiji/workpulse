import 'package:meta/meta.dart';

import 'github.dart';

/// A WorkPulse project: one repo, its board, and (on Linux) its local folder.
@immutable
class Project {
  const Project({
    required this.id,
    required this.name,
    this.repo,
    this.boardTitle,
    this.boardId,
    this.localPath,
    this.composeFile,
    this.appUrl,
  });
  final String id;
  final String name;
  final RepoRef? repo;
  final String? boardTitle;

  /// Projects (v2) node id of the linked board.
  final String? boardId;
  final String? localPath;
  final String? composeFile;
  final Uri? appUrl;

  bool get hasLocalStack => localPath != null && composeFile != null;

  /// The `docker compose -p` name: the repo name, lower-cased, with anything
  /// compose rejects replaced by `-`.
  String get composeProject {
    final n = id.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '-');
    return RegExp(r'^[a-z0-9]').hasMatch(n) ? n : 'p$n';
  }

  Project withLocal({required String localPath, required String composeFile}) => Project(
    id: id,
    name: name,
    repo: repo,
    boardTitle: boardTitle,
    boardId: boardId,
    localPath: localPath,
    composeFile: composeFile,
    appUrl: appUrl,
  );

  @override
  bool operator ==(Object other) => other is Project && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
