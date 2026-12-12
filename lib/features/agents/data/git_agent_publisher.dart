import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';
import 'git_workspace.dart';

/// Pushes an agent's branch with the user's own git credentials and opens
/// the PR through the signed-in GitHub client. Only `agent/*` branches are
/// ever pushed, never with `--force`.
class GitAgentPublisher implements AgentPublisher {
  GitAgentPublisher({
    required GitHubClient client,
    this.git = 'git',
    this.pushTimeout = const Duration(minutes: 2),
  }) : _gh = client;

  final GitHubClient _gh;
  final String git;
  final Duration pushTimeout;

  @override
  Future<AppResult<int>> openPr(Worktree worktree, {required String title, required String body}) async {
    if (!isAgentBranch(worktree.branch)) return Err(UnknownFailure('Refusing to push ${worktree.branch}'));
    final push = await _git([
      'push',
      '--set-upstream',
      'origin',
      'HEAD:refs/heads/${worktree.branch}',
    ], worktree.path);
    if (!push.ok) return Err(UnknownFailure("Couldn't push ${worktree.branch}: ${push.err.trim()}"));
    final repo = worktree.repo.fullName;
    final info = await _gh.get('/repos/$repo');
    final base = switch (info) {
      Ok(value: {'default_branch': final String b}) => b,
      _ => 'main',
    };
    final r = await _gh.post('/repos/$repo/pulls', {
      'title': title,
      'head': worktree.branch,
      'base': base,
      'body': body,
      'maintainer_can_modify': true,
    });
    return switch (r) {
      Ok(value: {'number': final int n}) => Ok(n),
      Ok() => const Err(UnknownFailure('GitHub did not return the PR number')),
      Err(:final error) => Err(error),
    };
  }

  @override
  Future<AppResult<void>> merge(RepoRef repo, int prNumber) async {
    final r = await _gh.put('/repos/${repo.fullName}/pulls/$prNumber/merge', {'merge_method': 'squash'});
    return switch (r) {
      Ok() => const Ok(null),
      Err(:final error) => Err(error),
    };
  }

  Future<({bool ok, String err})> _git(List<String> args, String dir) async {
    try {
      final proc = await Process.start(
        git,
        args,
        workingDirectory: dir,
        environment: const {'GIT_TERMINAL_PROMPT': '0', 'LC_ALL': 'C'},
      );
      final err = proc.stderr.transform(utf8.decoder).join();
      unawaited(proc.stdout.drain<void>());
      final code = await proc.exitCode.timeout(
        pushTimeout,
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      return (ok: code == 0, err: await err);
    } on ProcessException catch (e) {
      return (ok: false, err: e.message);
    }
  }
}
