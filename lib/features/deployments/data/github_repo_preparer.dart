import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';

/// The branch Prepare repo opens its pull request from.
const kPrepareBranch = 'workpulse/prepare-deploy';

/// Prepare repo over GitHub's REST API: reads the files [proposeRecipe]
/// looks at from the default branch, then opens a pull request from
/// [kPrepareBranch] with the recipe (and the deploy workflow when the
/// sign-in may write workflows). Never touches the default branch.
class GitHubRepoPreparer implements RepoPreparer {
  GitHubRepoPreparer({required GitHubClient client}) : _gh = client;

  final GitHubClient _gh;

  @override
  Future<AppResult<RepoProposal>> propose(Project project) async {
    final repo = project.repo;
    if (repo == null) return const Err(NotFoundFailure('This project has no GitHub repo'));
    final meta = await _gh.get('/repos/${repo.fullName}');
    if (meta case Err(:final error)) return Err(error);
    final branch = switch (meta) {
      Ok(value: {'default_branch': final String b}) => b,
      _ => 'main',
    };
    final files = <String, String>{};
    // Every workflow too: an existing deploy (an SSH step) may be in any of them.
    final paths = {...kPrepareProbeFiles, ...await _workflows(repo, branch)};
    await Future.wait([
      for (final path in paths)
        _file(repo, path, branch).then((text) {
          if (text != null) files[path] = text;
        }),
    ]);
    return Ok(proposeRecipe(repo, files));
  }

  /// The workflow files on [ref] (at most 20).
  Future<List<String>> _workflows(RepoRef repo, String ref) async {
    final r = await _gh.get(
      '/repos/${repo.fullName}/contents/$kWorkflowsDir?ref=${Uri.encodeQueryComponent(ref)}',
    );
    if (r case Ok(value: final List<Object?> l)) {
      return [
        for (final e in l)
          if (e case {'type': 'file', 'path': final String path}
              when path.endsWith('.yml') || path.endsWith('.yaml'))
            path,
      ].take(20).toList();
    }
    return const [];
  }

  Future<String?> _file(RepoRef repo, String path, String ref) async {
    final r = await _gh.get('/repos/${repo.fullName}/contents/$path?ref=${Uri.encodeQueryComponent(ref)}');
    return switch (r) {
      Ok(value: {'content': final String c, 'encoding': 'base64'}) => _decode(c),
      _ => null,
    };
  }

  static String? _decode(String c) {
    try {
      return utf8.decode(base64.decode(c.replaceAll(RegExp(r'\s'), '')));
    } on FormatException {
      return null;
    }
  }

  @override
  Future<AppResult<Uri>> openPullRequest(Project project, RepoProposal proposal) async {
    final repo = proposal.repo.fullName;
    final meta = await _gh.get('/repos/$repo');
    if (meta case Err(:final error)) return Err(error);
    final base = switch (meta) {
      Ok(value: {'default_branch': final String b}) => b,
      _ => 'main',
    };
    final head = await _gh.get('/repos/$repo/git/ref/heads/${Uri.encodeComponent(base)}');
    final sha = switch (head) {
      Ok(value: {'object': {'sha': final String s}}) => s,
      _ => null,
    };
    if (sha == null) return Err(head.errorOrNull ?? UnknownFailure("Couldn't read $base of $repo"));

    // A branch left from an earlier Prepare is moved to the current base.
    final created = await _gh.post('/repos/$repo/git/refs', {
      'ref': 'refs/heads/$kPrepareBranch',
      'sha': sha,
    });
    if (created case Err(:final error)) {
      final moved = await _gh.patch('/repos/$repo/git/refs/heads/$kPrepareBranch', {
        'sha': sha,
        'force': true,
      });
      if (moved.isErr) {
        return Err(UnknownFailure("Couldn't create the branch $kPrepareBranch: ${error.message}"));
      }
    }

    final recipe = await _put(repo, kDeployRecipePath, proposal.recipeYaml, 'Add WorkPulse deploy recipe');
    if (recipe case Err(:final error)) return Err(error);
    for (final MapEntry(key: path, value: text) in proposal.files.entries) {
      final r = await _put(repo, path, text, 'Add $path for WorkPulse');
      if (r case Err(:final error)) return Err(error);
    }
    // Writing workflows needs the `workflow` scope, which WorkPulse doesn't ask
    // for. A workflow that already deploys is kept.
    final workflowAdded =
        proposal.writeWorkflow &&
        (await _put(repo, kDeployWorkflowPath, proposal.workflowYaml, 'Add deploy workflow')).isOk;

    final existing = await _gh.get(
      '/repos/$repo/pulls?head=${proposal.repo.owner}:$kPrepareBranch&state=open',
    );
    if (existing case Ok(value: final List<Object?> l) when l.isNotEmpty) {
      if (l.first case {'html_url': final String url}) return Ok(Uri.parse(url));
    }
    final pr = await _gh.post('/repos/$repo/pulls', {
      'title': 'Deploy with WorkPulse: checks, deploy recipe${workflowAdded ? ' and workflow' : ''}',
      'head': kPrepareBranch,
      'base': base,
      'body': prBody(proposal, workflowAdded: workflowAdded),
    });
    return switch (pr) {
      Ok(value: {'html_url': final String url}) => Ok(Uri.parse(url)),
      Ok() => const Err(UnknownFailure("GitHub didn't return the pull request")),
      Err(:final error) => Err(error),
    };
  }

  /// Creates or replaces [path] on [kPrepareBranch].
  Future<AppResult<void>> _put(String repo, String path, String text, String message) async {
    final current = await _gh.get('/repos/$repo/contents/$path?ref=$kPrepareBranch');
    final sha = switch (current) {
      Ok(value: {'sha': final String s}) => s,
      _ => null,
    };
    final r = await _gh.put('/repos/$repo/contents/$path', {
      'message': message,
      'branch': kPrepareBranch,
      'content': base64.encode(utf8.encode(text)),
      'sha': ?sha,
    });
    return switch (r) {
      Ok() => const Ok(null),
      Err(:final error) => Err(error),
    };
  }
}

/// The pull request description: what was detected, what to check, and the
/// workflow's text when it couldn't be added.
String prBody(RepoProposal p, {required bool workflowAdded}) {
  final b = StringBuffer()
    ..writeln('Prepared by WorkPulse → Deployments → Release board → **Prepare**.')
    ..writeln()
    ..writeln(
      'With this, WorkPulse can run the checks and deploy this repo from a laptop or a runner host when ',
    )
    ..writeln('GitHub Actions minutes run out, and show its versions on the Release board.')
    ..writeln()
    ..writeln('- Detected: ${p.detected.isEmpty ? 'nothing' : p.detected.join(', ')}')
    ..writeln(
      '- Checks: ${p.recipe.checks.isEmpty ? 'none' : p.recipe.checks.map((c) => '`${c.run}`').join(', ')}',
    )
    ..writeln('- Deploy: `${p.recipe.command}`')
    ..writeln(
      '- Secret names: ${p.recipe.env.isEmpty ? 'none' : p.recipe.env.map((e) => '`$e`').join(', ')}',
    );
  if (p.files.isNotEmpty) b.writeln('- Adds: ${p.files.keys.map((f) => '`$f`').join(', ')}');
  b.writeln();
  if (p.notes.isNotEmpty) {
    b.writeln('Check before merging:');
    for (final n in p.notes) {
      b.writeln('- [ ] $n');
    }
    b.writeln();
  }
  b.writeln(
    'After merging: create the GitHub Environments `staging` and `prod` with these secrets, and bind ',
  );
  b.writeln('the same names to vault entries in WorkPulse (Settings → Pipelines → deploy secrets).');
  if (!workflowAdded && p.writeWorkflow) {
    b
      ..writeln()
      ..writeln(
        '`$kDeployWorkflowPath` could not be added (the sign-in may not change workflows). Add it by hand:',
      )
      ..writeln()
      ..writeln('```yaml')
      ..write(p.workflowYaml)
      ..writeln('```');
  }
  return b.toString();
}
