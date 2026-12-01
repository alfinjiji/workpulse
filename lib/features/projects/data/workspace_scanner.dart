import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

import '../domain/local_workspace.dart';

export '../domain/local_workspace.dart';

/// Finds compose projects under the workspace roots (to depth 3).
class WorkspaceScanner {
  WorkspaceScanner({String? home, this.maxDepth = 3}) : home = home ?? Platform.environment['HOME'] ?? '';

  final String home;
  final int maxDepth;

  static const composeNames = ['compose.yaml', 'compose.yml', 'docker-compose.yml', 'docker-compose.yaml'];
  static const _skip = {'node_modules', 'build', 'dist', 'vendor', 'target'};

  String expand(String root) => root == '~' || root.startsWith('~/') ? home + root.substring(1) : root;

  Future<List<LocalWorkspace>> scan(List<String> roots) async {
    final found = <LocalWorkspace>[];
    for (final root in roots) {
      await _walk(Directory(expand(root)), 0, found);
    }
    found.sort((a, b) => a.path.compareTo(b.path));
    return found;
  }

  Future<void> _walk(Directory dir, int depth, List<LocalWorkspace> found) async {
    if (!dir.existsSync()) return;
    for (final name in composeNames) {
      final f = File(p.join(dir.path, name));
      if (f.existsSync()) {
        found.add(LocalWorkspace(path: dir.path, composeFile: f.path, repo: await originOf(dir.path)));
        return; // A stack's own sub-folders are not separate projects.
      }
    }
    if (depth >= maxDepth) return;
    final List<FileSystemEntity> children;
    try {
      children = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final c in children.whereType<Directory>()) {
      final n = p.basename(c.path);
      if (n.startsWith('.') || _skip.contains(n)) continue;
      await _walk(c, depth + 1, found);
    }
  }

  /// `git remote get-url origin`, parsed into owner/name for github.com.
  Future<RepoRef?> originOf(String path) async {
    final git = p.join(path, '.git');
    if (!Directory(git).existsSync() && !File(git).existsSync()) return null;
    try {
      final r = await Process.run('git', ['remote', 'get-url', 'origin'], workingDirectory: path);
      return r.exitCode == 0 ? parseGitHubRemote((r.stdout as String).trim()) : null;
    } on ProcessException {
      return null;
    }
  }
}

/// `git@github.com:o/r.git`, `https://github.com/o/r(.git)`, `ssh://git@github.com/o/r`.
RepoRef? parseGitHubRemote(String url) {
  final m = RegExp(r'github\.com[:/]+([^/\s]+)/([^/\s]+?)(?:\.git)?/?$').firstMatch(url);
  return m == null ? null : RepoRef(m.group(1)!, m.group(2)!);
}
