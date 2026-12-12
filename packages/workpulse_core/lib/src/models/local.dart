import 'package:meta/meta.dart';

import 'github.dart';
import 'project.dart';

/// A folder on this machine: a repo root, a compose folder, or both.
@immutable
class LocalFolder {
  const LocalFolder({required this.path, this.composeFile, this.repoRoot, this.repo, this.declaredName});

  /// Absolute path.
  final String path;

  /// Null for a repo root (or chosen folder) without a compose file.
  final String? composeFile;

  /// The git top level holding [path], if any.
  final String? repoRoot;

  /// The GitHub repo of [repoRoot]'s `origin`, if any.
  final RepoRef? repo;

  /// `name:` of the compose file, or `COMPOSE_PROJECT_NAME` of its `.env`.
  final String? declaredName;

  String get name => path.substring(path.lastIndexOf('/') + 1);
}

/// What Docker already holds, so a folder keeps its containers and volumes.
@immutable
class ComposeEvidence {
  const ComposeEvidence({this.byDir = const {}, this.withVolumes = const {}});

  /// Compose project of existing containers, by their working folder.
  final Map<String, String> byDir;

  /// Compose projects that own volumes.
  final Set<String> withVolumes;
}

/// Something the user removed from Local, so it can be restored.
@immutable
class HiddenEntry {
  const HiddenEntry(this.key, this.label);
  final String key;
  final String label;
}

/// Everything the Local page shows.
@immutable
class LocalSnapshot {
  const LocalSnapshot({
    this.projects = const [],
    this.localOnly = const [],
    this.hiddenProjects = const {},
    this.others = const [],
    this.hidden = const [],
  });

  /// Linked repos, with their local folders.
  final List<Project> projects;

  /// Projects that exist only on this machine.
  final List<Project> localOnly;

  /// Ids removed from the Local page.
  final Set<String> hiddenProjects;

  /// Compose folders no project claims.
  final List<LocalFolder> others;
  final List<HiddenEntry> hidden;

  List<Project> get all => [...projects, ...localOnly];

  /// Projects the Local page lists.
  List<Project> get visible => all.where((p) => !hiddenProjects.contains(p.id)).toList();
}
