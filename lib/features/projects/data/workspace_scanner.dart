import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

/// Finds compose folders and repo roots under the workspace roots (to depth 3).
class WorkspaceScanner implements WorkspaceSource {
  WorkspaceScanner({String? home, this.maxDepth = 3, this.docker = 'docker'})
    : home = home ?? Platform.environment['HOME'] ?? '';

  final String home;
  final int maxDepth;
  final String docker;

  static const composeNames = ['compose.yaml', 'compose.yml', 'docker-compose.yml', 'docker-compose.yaml'];
  static const _skip = {'node_modules', 'build', 'dist', 'vendor', 'target'};

  /// [path] with `~` expanded and no trailing slash.
  String expand(String path) {
    final t = path.trim().replaceFirst(RegExp(r'(?<=.)/+$'), '');
    return t == '~' || t.startsWith('~/') ? home + t.substring(1) : t;
  }

  @override
  Future<List<LocalFolder>> scan(List<String> roots) async {
    final found = <String, LocalFolder>{};
    final origins = <String, Future<RepoRef?>>{};
    for (final root in roots) {
      await _walk(Directory(expand(root)), 0, found, origins);
    }
    return found.values.toList()..sort((a, b) => a.path.compareTo(b.path));
  }

  @override
  Future<LocalFolder?> inspect(String path) async {
    final dir = Directory(expand(path));
    if (!dir.isAbsolute || !dir.existsSync()) return null;
    return _folder(dir, _composeFile(dir), {});
  }

  Future<void> _walk(
    Directory dir,
    int depth,
    Map<String, LocalFolder> found,
    Map<String, Future<RepoRef?>> origins,
  ) async {
    if (!dir.existsSync()) return;
    final compose = _composeFile(dir);
    if (compose != null || _isRepoRoot(dir)) found[dir.path] = await _folder(dir, compose, origins);
    // A stack's own sub-folders are not separate projects.
    if (compose != null || depth >= maxDepth) return;
    final List<FileSystemEntity> children;
    try {
      children = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final c in children.whereType<Directory>()) {
      final n = p.basename(c.path);
      if (n.startsWith('.') || _skip.contains(n)) continue;
      await _walk(c, depth + 1, found, origins);
    }
  }

  String? _composeFile(Directory dir) =>
      composeNames.map((n) => p.join(dir.path, n)).where((f) => File(f).existsSync()).firstOrNull;

  bool _isRepoRoot(Directory dir) {
    final git = p.join(dir.path, '.git');
    return Directory(git).existsSync() || File(git).existsSync();
  }

  /// The git top level holding [dir]. The home folder itself does not count:
  /// a dotfiles repo there would claim everything.
  String? _repoRoot(Directory dir) {
    var d = dir;
    while (d.path != home && d.parent.path != d.path) {
      if (_isRepoRoot(d)) return d.path;
      d = d.parent;
    }
    return null;
  }

  Future<LocalFolder> _folder(Directory dir, String? compose, Map<String, Future<RepoRef?>> origins) async {
    final root = _repoRoot(dir);
    return LocalFolder(
      path: dir.path,
      composeFile: compose,
      repoRoot: root,
      repo: root == null ? null : await (origins[root] ??= originOf(root)),
      declaredName: compose == null ? null : await declaredName(dir.path, compose),
    );
  }

  /// `git remote get-url origin`, parsed into owner/name for github.com.
  Future<RepoRef?> originOf(String path) async {
    try {
      final r = await Process.run('git', ['remote', 'get-url', 'origin'], workingDirectory: path);
      return r.exitCode == 0 ? parseGitHubRemote((r.stdout as String).trim()) : null;
    } on ProcessException {
      return null;
    }
  }

  /// The project name the folder itself asks for. A value built from variables
  /// is left to compose.
  static Future<String?> declaredName(String dir, String composeFile) async {
    Future<String?> match(String file, String pattern) async {
      try {
        final text = await File(file).readAsString();
        return RegExp(pattern, multiLine: true).firstMatch(text)?.group(1);
      } on FileSystemException {
        return null;
      }
    }

    const value = '["\']?([a-z0-9][a-z0-9_-]*)["\']?[ \\t]*(?:#.*)?\\r?\$';
    return await match(p.join(dir, '.env'), '^COMPOSE_PROJECT_NAME=$value') ??
        await match(composeFile, '^name:[ \\t]*$value');
  }

  @override
  Future<ComposeEvidence?> composeEvidence() async {
    const label = 'com.docker.compose.project';
    Future<List<String>?> lines(List<String> args) async {
      try {
        final r = await Process.run(docker, args).timeout(const Duration(seconds: 10));
        return r.exitCode == 0 ? (r.stdout as String).split('\n').where((l) => l.isNotEmpty).toList() : null;
      } on ProcessException {
        return null;
      } on TimeoutException {
        return null;
      }
    }

    final containers = await lines([
      'ps',
      '-a',
      '--filter',
      'label=$label',
      '--format',
      '{{.Label "$label.working_dir"}}\t{{.Label "$label"}}',
    ]);
    final volumes = await lines([
      'volume',
      'ls',
      '--filter',
      'label=$label',
      '--format',
      '{{.Label "$label"}}',
    ]);
    if (containers == null || volumes == null) return null;
    return ComposeEvidence(
      byDir: {
        for (final l in containers)
          if (l.split('\t') case [final dir, final name]) dir: name,
      },
      withVolumes: volumes.toSet(),
    );
  }
}

/// `git@github.com:o/r.git`, `https://github.com/o/r(.git)`, `ssh://git@github.com/o/r`.
RepoRef? parseGitHubRemote(String url) {
  final m = RegExp(r'github\.com[:/]+([^/\s]+)/([^/\s]+?)(?:\.git)?/?$').firstMatch(url);
  return m == null ? null : RepoRef(m.group(1)!, m.group(2)!);
}
