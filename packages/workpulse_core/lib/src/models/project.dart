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
    this.localPath,
    this.composeFile,
    this.appUrl,
  });
  final String id;
  final String name;
  final RepoRef? repo;
  final String? boardTitle;
  final String? localPath;
  final String? composeFile;
  final Uri? appUrl;

  bool get hasLocalStack => localPath != null && composeFile != null;

  @override
  bool operator ==(Object other) => other is Project && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
