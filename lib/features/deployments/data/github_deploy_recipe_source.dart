import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';

/// Reads `.workpulse/deploy.yml` from the repo's default branch on GitHub:
/// what a deploy of main uses, whatever the local checkout holds. Falls back
/// to [fallback] (the local clone) when the project has no repo, GitHub
/// can't be reached, or the default branch has no recipe.
class GitHubDeployRecipeSource implements DeployRecipeSource {
  GitHubDeployRecipeSource({required GitHubClient client, required DeployRecipeSource fallback})
    : _client = client,
      _fallback = fallback;

  final GitHubClient _client;
  final DeployRecipeSource _fallback;

  @override
  Future<AppResult<DeployRecipe?>> load(Project project) async {
    final repo = project.repo;
    if (repo == null) return _local(project, null);
    final file = '${repo.fullName}: $kDeployRecipePath';
    final r = await _client.get('/repos/${repo.fullName}/contents/$kDeployRecipePath');
    switch (r) {
      case Ok(value: {'content': final String c, 'encoding': 'base64'}):
        final String text;
        try {
          text = utf8.decode(base64.decode(c.replaceAll(RegExp(r'\s'), '')));
        } on FormatException {
          return Err(UnknownFailure('$file: not valid UTF-8'));
        }
        try {
          return Ok(
            parseDeployRecipe(text, file: file).withOrigin('${repo.fullName} on GitHub (default branch)'),
          );
        } on FormatException catch (e) {
          return Err(UnknownFailure(e.message.startsWith(file) ? e.message : '$file: ${e.message}'));
        }
      case Ok():
        return Err(UnknownFailure('$file: not a file'));
      case Err(error: NotFoundFailure()):
        return _local(project, 'not on the default branch');
      case Err(:final error):
        return _local(project, 'GitHub: ${error.message}');
    }
  }

  /// The local clone's recipe, labelled with why GitHub's wasn't used.
  Future<AppResult<DeployRecipe?>> _local(Project project, String? why) async {
    final r = await _fallback.load(project);
    if (r case Ok(value: final recipe?)) {
      final where = '${project.localPath}/$kDeployRecipePath (local clone${why == null ? '' : '; $why'})';
      return Ok(recipe.withOrigin(where));
    }
    return r;
  }
}
