import 'package:meta/meta.dart';

import 'github.dart';

/// One compose folder of a project.
@immutable
class ComposeStack {
  const ComposeStack({
    required this.dir,
    required this.composeFile,
    required this.name,
    this.label = '',
    this.enabled = true,
  });

  /// Folder `docker compose` runs in.
  final String dir;
  final String composeFile;

  /// The `docker compose -p` name, which its containers and volumes carry.
  final String name;

  /// Short folder name shown in lists (`infra/runners`).
  final String label;

  /// Unticked folders stay listed but are not started.
  final bool enabled;

  ComposeStack copyWith({String? name, bool? enabled}) => ComposeStack(
    dir: dir,
    composeFile: composeFile,
    name: name ?? this.name,
    label: label,
    enabled: enabled ?? this.enabled,
  );
}

/// One linked repo, its board, and (on Linux) its local folders. Repos the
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
    List<ComposeStack>? stacks,
  }) : _stacks = stacks; // ignore: prefer_initializing_formals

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

  /// The repo folder on this machine: where its terminal opens.
  final String? localPath;

  /// Compose file in [localPath], for a project with that single stack.
  final String? composeFile;
  final Uri? appUrl;
  final List<ComposeStack>? _stacks;

  /// The compose folders of this project.
  List<ComposeStack> get stacks =>
      _stacks ??
      [
        if (localPath != null && composeFile != null)
          ComposeStack(dir: localPath!, composeFile: composeFile!, name: composeProject),
      ];

  /// The folders Start brings up.
  List<ComposeStack> get enabledStacks => stacks.where((s) => s.enabled).toList();

  /// Compose project names of [enabledStacks].
  List<String> get composeProjects => [for (final s in enabledStacks) s.name];

  /// A project that exists only on this machine (no repo, no board).
  bool get isLocalOnly => id.startsWith(localIdPrefix);
  static const localIdPrefix = 'local:';

  /// The repo's visibility on GitHub; null when unknown (linked before
  /// WorkPulse recorded it).
  final bool? isPrivate;

  /// Known to be public (self-hosted runners must never serve it).
  bool get isPublic => isPrivate == false;

  bool get hasLocalStack => enabledStacks.isNotEmpty;

  /// The default `docker compose -p` name: the repo name, lower-cased, with
  /// anything compose rejects replaced by `-`.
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
  Project copyWith({
    String? name,
    String? Function()? group,
    String? localPath,
    String? composeFile,
    List<ComposeStack>? stacks,
  }) => Project(
    id: id,
    name: name ?? this.name,
    group: group == null ? this.group : group(),
    repo: repo,
    boardTitle: boardTitle,
    boardId: boardId,
    localPath: localPath ?? this.localPath,
    composeFile: composeFile ?? this.composeFile,
    appUrl: appUrl,
    isPrivate: isPrivate,
    stacks: stacks ?? _stacks,
  );

  Project withLocal({required String localPath, required String composeFile}) =>
      copyWith(localPath: localPath, composeFile: composeFile);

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
