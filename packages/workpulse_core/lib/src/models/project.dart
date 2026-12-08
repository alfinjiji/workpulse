import 'package:meta/meta.dart';

import 'github.dart';

/// One linked repo, its board, and (on Linux) its local folder. Repos the
/// user combined share a [group] (e.g. `nestofar-fe` + `nestofar-be` →
/// "Nestofar") and show as one project; see [ProjectGroup].
@immutable
class Project {
  const Project({
    required this.id,
    required this.name,
    this.group,
    this.repo,
    this.boardTitle,
    this.boardId,
    this.localPath,
    this.composeFile,
    this.appUrl,
    this.isPrivate,
  });

  /// Stable id (the repo name): keys the vault tab, compose project, … It
  /// never changes when the project is renamed.
  final String id;

  /// Display name: the user's name for it, else the repo name.
  final String name;

  /// Name of the combined project this repo belongs to, if any.
  final String? group;
  final RepoRef? repo;
  final String? boardTitle;

  /// Projects (v2) node id of the linked board.
  final String? boardId;
  final String? localPath;
  final String? composeFile;
  final Uri? appUrl;

  /// The repo's visibility on GitHub; null when unknown (linked before
  /// WorkPulse recorded it).
  final bool? isPrivate;

  /// Known to be public (self-hosted runners must never serve it).
  bool get isPublic => isPrivate == false;

  bool get hasLocalStack => localPath != null && composeFile != null;

  /// The `docker compose -p` name: the repo name, lower-cased, with anything
  /// compose rejects replaced by `-`.
  String get composeProject {
    final n = id.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '-');
    return RegExp(r'^[a-z0-9]').hasMatch(n) ? n : 'p$n';
  }

  /// Key of the project this repo shows under (itself when not combined).
  String get groupId => group == null ? id : 'group:${group!.toLowerCase()}';

  /// Name shown for that project.
  String get groupName => group ?? name;

  /// [name], prefixed with the combined project's name when there is one
  /// ("Nestofar · nestofar-fe"): for lists of repos.
  String get label => group == null || group == name ? name : '$group · $name';

  /// [group] is a function so it can be cleared (`group: () => null`).
  Project copyWith({String? name, String? Function()? group}) => Project(
    id: id,
    name: name ?? this.name,
    group: group == null ? this.group : group(),
    repo: repo,
    boardTitle: boardTitle,
    boardId: boardId,
    localPath: localPath,
    composeFile: composeFile,
    appUrl: appUrl,
    isPrivate: isPrivate,
  );

  Project withLocal({required String localPath, required String composeFile}) => Project(
    id: id,
    name: name,
    group: group,
    repo: repo,
    boardTitle: boardTitle,
    boardId: boardId,
    localPath: localPath,
    composeFile: composeFile,
    appUrl: appUrl,
    isPrivate: isPrivate,
  );

  @override
  bool operator ==(Object other) => other is Project && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Linked repos as the user sees them: one entry per combined project (or
/// lone repo), members in link order.
@immutable
class ProjectGroup {
  const ProjectGroup({required this.id, required this.name, required this.members});
  final String id;
  final String name;
  final List<Project> members;

  /// The repo whose board the project shows (the first one with a board).
  Project get primary => members.firstWhere((p) => p.boardId != null, orElse: () => members.first);
  bool get isCombined => members.length > 1;
  bool contains(String projectId) => members.any((p) => p.id == projectId);

  static List<ProjectGroup> of(Iterable<Project> projects) {
    final byId = <String, List<Project>>{};
    for (final p in projects) {
      (byId[p.groupId] ??= []).add(p);
    }
    return [
      for (final e in byId.entries) ProjectGroup(id: e.key, name: e.value.first.groupName, members: e.value),
    ];
  }

  /// The group holding [projectId], if any.
  static ProjectGroup? find(Iterable<Project> projects, String projectId) =>
      of(projects).where((g) => g.contains(projectId)).firstOrNull;
}
