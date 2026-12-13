import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

import 'checks_runner.dart';

/// A git worktree per task under `~/.workpulse/worktrees/<repo>/<branch>`,
/// made from the project's local clone on branch `agent/<issue>-<slug>`.
/// Removing one also deletes its build output (`.dart_tool`, `build/`), since
/// the whole directory goes.
class GitAgentWorkspace implements AgentWorkspace {
  GitAgentWorkspace({
    required Future<String?> Function(RepoRef repo) clonePath,
    required ChecksRunner checks,
    String? root,
    this.git = 'git',
  }) : _clonePath = clonePath,
       _checks = checks,
       root = root ?? p.join(Platform.environment['HOME'] ?? '', '.workpulse', 'worktrees');

  final Future<String?> Function(RepoRef repo) _clonePath;
  final ChecksRunner _checks;
  final String root;
  final String git;

  /// Where [repo]'s worktree for [branch] lives.
  String pathFor(RepoRef repo, String branch) =>
      p.join(root, repo.name, branch.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-'));

  /// True when [path] is a worktree that still exists (a run can resume in it).
  bool exists(String path) =>
      File(p.join(path, '.git')).existsSync() || Directory(p.join(path, '.git')).existsSync();

  @override
  Future<AppResult<Worktree>> open(RepoRef repo, String branch) async {
    if (!isAgentBranch(branch)) {
      return Err(UnknownFailure('Agents only work on agent/* branches, not $branch'));
    }
    final clone = await _clonePath(repo);
    if (clone == null || !Directory(clone).existsSync()) {
      return Err(
        NotFoundFailure(
          '${repo.fullName} has no local clone: set its folder in Settings → Accounts & projects',
        ),
      );
    }
    final path = pathFor(repo, branch);
    if (exists(path)) {
      await _refresh(path);
      return Ok(Worktree(repo: repo, path: path, branch: branch));
    }
    await Directory(p.dirname(path)).create(recursive: true);
    await _git(['worktree', 'prune'], clone);
    // Base new branches on the latest default branch when the fetch works.
    final fetched = (await _git(
      ['fetch', '--quiet', 'origin'],
      clone,
      timeout: const Duration(seconds: 60),
    )).ok;
    final hasBranch = (await _git(['rev-parse', '--verify', '--quiet', 'refs/heads/$branch'], clone)).ok;
    final r = hasBranch
        ? await _git(['worktree', 'add', path, branch], clone)
        : await _git(['worktree', 'add', '-b', branch, path, if (fetched) 'origin/HEAD'], clone);
    if (!r.ok) return Err(UnknownFailure("Couldn't create the worktree: ${r.err.trim()}"));
    return Ok(Worktree(repo: repo, path: path, branch: branch));
  }

  /// A branch cut for planning has no work yet, and may have waited at the
  /// plan gate: bring it up to the default branch. One with changes or
  /// commits of its own is left as it is.
  Future<void> _refresh(String path) async {
    final status = await _git(['status', '--porcelain'], path);
    if (!status.ok || status.out.trim().isNotEmpty) return;
    final ahead = await _git(['rev-list', '--count', 'origin/HEAD..HEAD'], path);
    if (!ahead.ok || ahead.out.trim() != '0') return;
    final fetched = await _git(['fetch', '--quiet', 'origin'], path, timeout: const Duration(seconds: 60));
    if (fetched.ok) await _git(['merge', '--ff-only', '--quiet', 'origin/HEAD'], path);
  }

  @override
  Future<AppResult<CheckReport>> runChecks(Worktree worktree) {
    if (!exists(worktree.path)) {
      return Future.value(Err(NotFoundFailure('The worktree ${worktree.path} is gone')));
    }
    return _checks.run(worktree.path);
  }

  @override
  Future<AppResult<String>> diff(Worktree worktree, {int maxChars = 6000}) async {
    if (!exists(worktree.path)) return Err(NotFoundFailure('The worktree ${worktree.path} is gone'));
    final base = await _git(['merge-base', 'HEAD', 'origin/HEAD'], worktree.path);
    // Committed and uncommitted changes since the branch left the default branch.
    final r = await _git([
      'diff',
      '--no-color',
      '-U2',
      if (base.ok) base.out.trim() else 'HEAD',
    ], worktree.path);
    if (!r.ok) return Err(UnknownFailure("Couldn't read the diff: ${r.err.trim()}"));
    final text = maskSecrets(r.out);
    return Ok(
      text.length > maxChars ? '${text.substring(0, maxChars)}\n[…diff cut at $maxChars characters]' : text,
    );
  }

  @override
  Future<AppResult<void>> remove(Worktree worktree) async {
    // A cleanup only knows the branch: the path follows from it.
    if (worktree.path.isEmpty) {
      return remove(
        Worktree(repo: worktree.repo, path: pathFor(worktree.repo, worktree.branch), branch: worktree.branch),
      );
    }
    final clone = await _clonePath(worktree.repo);
    if (clone != null && Directory(clone).existsSync()) {
      await _git(['worktree', 'remove', '--force', worktree.path], clone);
    }
    final dir = Directory(worktree.path);
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
    } on FileSystemException catch (e) {
      return Err(UnknownFailure("Couldn't delete ${worktree.path}: ${e.message}"));
    }
    if (clone != null && Directory(clone).existsSync()) await _git(['worktree', 'prune'], clone);
    return const Ok(null);
  }

  Future<({bool ok, String out, String err})> _git(
    List<String> args,
    String dir, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    try {
      final proc = await Process.start(
        git,
        args,
        workingDirectory: dir,
        environment: const {'GIT_TERMINAL_PROMPT': '0', 'LC_ALL': 'C'},
      );
      final out = proc.stdout.transform(utf8.decoder).join();
      final err = proc.stderr.transform(utf8.decoder).join();
      final code = await proc.exitCode.timeout(
        timeout,
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      return (ok: code == 0, out: await out, err: await err);
    } on ProcessException catch (e) {
      return (ok: false, out: '', err: e.message);
    }
  }
}

/// The branch agents use for issue [n]: `agent/<n>-<slug>`.
String agentBranch(int n, String title) {
  final slug = title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  final short = slug.length > 40 ? slug.substring(0, 40).replaceAll(RegExp(r'-+$'), '') : slug;
  return short.isEmpty ? 'agent/$n' : 'agent/$n-$short';
}

/// Agents only ever work on, and the app only pushes, `agent/*` branches.
bool isAgentBranch(String branch) =>
    branch.startsWith('agent/') && !branch.contains('..') && !RegExp(r'[\s~^:?*\[\\]').hasMatch(branch);
