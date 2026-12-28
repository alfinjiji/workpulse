import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/api_cache.dart';
import '../../../core/github/github_client.dart';

/// The Release board from GitHub's REST API (conditional requests, so
/// unchanged data costs no rate budget; no Actions minutes either): the
/// default branch's checks, deployments with their latest status, the
/// newest release and tags, the recipe on the default branch, and the
/// publish targets' status from [publish].
class GitHubReleaseBoardSource implements ReleaseBoardSource {
  GitHubReleaseBoardSource({
    required GitHubClient client,
    required ApiCache cache,
    required PublishStatusSource publish,
    DateTime Function()? clock,
  }) : _gh = client,
       _cache = cache,
       _publish = publish,
       _clock = clock ?? DateTime.now;

  final GitHubClient _gh;
  final ApiCache _cache;
  final PublishStatusSource _publish;
  final DateTime Function() _clock;

  Future<AppResult<Object?>> _get(String path) => _gh.getCached(path, _cache);

  @override
  Future<AppResult<RepoBoardSnapshot>> load(Project project) async {
    final repo = project.repo;
    if (repo == null) return const Err(NotFoundFailure('This project has no GitHub repo'));
    final r = repo.fullName;
    final info = await _get('/repos/$r');
    if (info case Err(:final error)) return Err(error);
    final meta = info.valueOrNull is Map
        ? (info.valueOrNull! as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final branch = meta['default_branch'] is String ? meta['default_branch']! as String : 'main';

    final results = await Future.wait([
      _head(r, branch),
      _deployments(r),
      _get('/repos/$r/releases?per_page=5'),
      _get('/repos/$r/tags?per_page=50'),
      _recipe(r, branch),
    ]);
    final head = results[0] as (String?, BoardChecks);
    final deployments = results[1] as List<Deployment>;
    final release = switch (results[2]) {
      Ok(value: final List<Object?> list) =>
        list
            .whereType<Map<String, Object?>>()
            .where((j) => j['draft'] != true)
            .map(ReleaseInfo.fromJson)
            .nonNulls
            .firstOrNull,
      _ => null,
    };
    final tags = <String, String>{
      if (results[3] case Ok(value: final List<Object?> list))
        for (final t in list.reversed.whereType<Map<String, Object?>>())
          if (t['commit'] case {'sha': final String sha} when t['name'] is String) sha: t['name']! as String,
    };
    final (recipe, recipeError) = results[4] as (DeployRecipe?, String?);
    final behindBy = await _prodBehindBy(r, head: head.$1, deployments: deployments, tags: tags);
    final publish = recipe == null || recipe.publish.isEmpty
        ? const <PublishStatus>[]
        : await _publish.statuses(project, recipe.publish, release: release);
    return Ok(
      RepoBoardSnapshot(
        projectId: project.id,
        repo: repo,
        fetchedAt: _clock(),
        defaultBranch: branch,
        headSha: head.$1,
        checks: head.$2,
        deployments: deployments,
        release: release,
        tagsBySha: tags,
        recipe: recipe,
        recipeError: recipeError,
        publish: publish,
        isPrivate: meta['private'] != false,
        prodBehindBy: behindBy,
      ),
    );
  }

  /// Commits the default branch's [head] is ahead of prod's last successful
  /// deploy (GitHub compare); null when prod was never deployed or it can't
  /// be read. Only full SHAs go into the URL.
  Future<int?> _prodBehindBy(
    String r, {
    required String? head,
    required List<Deployment> deployments,
    required Map<String, String> tags,
  }) async {
    final prod = lastGoodVersion(deployments, VaultEnv.prod, tags)?.sha;
    if (head == null || prod == null || !isFullCommitSha(head) || !isFullCommitSha(prod)) return null;
    if (prod == head) return 0;
    return switch (await _get('/repos/$r/compare/$prod...$head')) {
      Ok(value: {'ahead_by': final int n}) => n,
      _ => null,
    };
  }

  /// The default branch's head commit and what its checks say.
  Future<(String?, BoardChecks)> _head(String r, String branch) async {
    final b = await _get('/repos/$r/branches/${Uri.encodeComponent(branch)}');
    final sha = switch (b) {
      Ok(value: {'commit': {'sha': final String sha}}) => sha,
      _ => null,
    };
    if (sha == null) return (null, BoardChecks.none);
    // A list that failed to load or was cut off could hide a failed check.
    var incomplete = false;
    final status = await _get('/repos/$r/commits/$sha/status?per_page=100');
    List<Map<String, Object?>> list(AppResult<Object?> res, String key) => switch (res) {
      Ok(value: final Map<String, Object?> j) when j[key] is List =>
        (j[key]! as List).whereType<Map<String, Object?>>().toList(),
      _ => const [],
    };
    bool cutOff(AppResult<Object?> res, int read) => switch (res) {
      Ok(value: {'total_count': final int total}) => read < total,
      Ok(value: Map<String, Object?>()) => false,
      _ => true,
    };
    final statuses = list(status, 'statuses');
    if (cutOff(status, statuses.length)) incomplete = true;
    final checkRuns = <Map<String, Object?>>[];
    for (var page = 1; ; page++) {
      final runs = await _get(
        '/repos/$r/commits/$sha/check-runs?per_page=100${page == 1 ? '' : '&page=$page'}',
      );
      final read = list(runs, 'check_runs');
      checkRuns.addAll(read);
      if (!cutOff(runs, checkRuns.length)) break;
      if (read.isEmpty || page == _maxCheckPages) {
        incomplete = true;
        break;
      }
    }
    return (
      sha,
      checksOfCommit(
        checkRuns: checkRuns,
        statuses: statuses,
        notStarted: await _notStarted(r, checkRuns),
        incomplete: incomplete,
      ),
    );
  }

  /// The jobs GitHub never started (Actions billing): they fail within
  /// seconds with one annotation saying so. A refused matrix job also cancels
  /// the rest of its matrix, so those count too, but only next to a refused
  /// job of the same workflow run: any other cancelled job still blocks.
  /// Workflow steps can write annotations too, so the text alone is not
  /// enough: the job must also have had no runner and no steps.
  /// At most a few are read.
  Future<Set<Object?>> _notStarted(String r, List<Map<String, Object?>> checkRuns) async {
    final out = <Object?>{};
    final refusedSuites = <int>{};
    var asked = 0;

    Future<bool> says(Map<String, Object?> c, bool Function(String) matches) async {
      final output = c['output'];
      if (c['id'] is! int ||
          output is! Map<String, Object?> ||
          output['annotations_count'] is! int ||
          output['annotations_count'] == 0) {
        return false;
      }
      final start = DateTime.tryParse('${c['started_at']}'), end = DateTime.tryParse('${c['completed_at']}');
      if (start == null || end == null || end.difference(start) > const Duration(minutes: 1)) return false;
      if (asked++ >= _maxAnnotationReads) return false;
      final res = await _get('/repos/$r/check-runs/${c['id']}/annotations');
      final said = switch (res) {
        Ok(value: final List<Object?> l) => l.any(
          (a) => a is Map<String, Object?> && matches('${a['message']}'),
        ),
        _ => false,
      };
      if (!said) return false;
      // For GitHub Actions, a check run's id is its job's id.
      return switch (await _get('/repos/$r/actions/jobs/${c['id']}')) {
        Ok(value: {'steps': final List<Object?> steps, 'runner_name': final Object? runner}) =>
          steps.isEmpty && (runner == null || runner == ''),
        _ => false,
      };
    }

    int? suiteOf(Map<String, Object?> c) => switch (c['check_suite']) {
      {'id': final int id} => id,
      _ => null,
    };

    for (final c in checkRuns.where((c) => c['conclusion'] == 'failure')) {
      if (!await says(c, isJobNotStartedMessage)) continue;
      out.add(c['id']);
      if (suiteOf(c) case final int suite) refusedSuites.add(suite);
    }
    for (final c in checkRuns.where((c) => c['conclusion'] == 'cancelled')) {
      if (!refusedSuites.contains(suiteOf(c))) continue;
      if (await says(c, isMatrixCancelledMessage)) out.add(c['id']);
    }
    return out;
  }

  static const _maxAnnotationReads = 12;
  static const _maxCheckPages = 5;

  /// Recent deployments; the newest per environment get their latest status.
  Future<List<Deployment>> _deployments(String r) async {
    final res = await _get('/repos/$r/deployments?per_page=30');
    final list = switch (res) {
      Ok(value: final List<Object?> l) => l.whereType<Map<String, Object?>>().toList(),
      _ => const <Map<String, Object?>>[],
    };
    final seen = <String>{};
    final out = <Deployment>[];
    for (final d in list) {
      final env = '${d['environment']}'.toLowerCase();
      if (!seen.add(env)) continue;
      final statuses = await _get('/repos/$r/deployments/${d['id']}/statuses?per_page=1');
      final latest = switch (statuses) {
        Ok(value: final List<Object?> s) when s.isNotEmpty && s.first is Map<String, Object?> =>
          s.first! as Map<String, Object?>,
        _ => null,
      };
      try {
        out.add(Deployment.fromJson(d, latestStatus: latest));
      } on FormatException {
        continue;
      }
    }
    return out;
  }

  /// `.workpulse/deploy.yml` on [branch]: (recipe, null), (null, why it
  /// doesn't parse) or (null, null) when there is none.
  Future<(DeployRecipe?, String?)> _recipe(String r, String branch) async {
    final res = await _get('/repos/$r/contents/$kDeployRecipePath?ref=${Uri.encodeQueryComponent(branch)}');
    final content = switch (res) {
      Ok(value: {'content': final String c, 'encoding': 'base64'}) => c,
      _ => null,
    };
    if (content == null) return (null, null);
    try {
      final text = utf8.decode(base64.decode(content.replaceAll(RegExp(r'\s'), '')));
      return (parseDeployRecipe(text, file: '$kDeployRecipePath on $branch'), null);
    } on FormatException catch (e) {
      return (null, e.message);
    }
  }

  @override
  Future<AppResult<ActionsMinutes>> actionsMinutes({required String account, required int included}) async {
    final now = _clock();
    final query = 'year=${now.year}&month=${now.month}';
    AppResult<Object?> res = await _gh.get('/users/$account/settings/billing/usage?$query');
    if (res case Err(error: NotFoundFailure())) {
      res = await _gh.get('/organizations/$account/settings/billing/usage?$query');
    }
    switch (res) {
      case Err(:final error):
        return Err(error);
      case Ok(:final value):
        final used = actionsMinutesFromUsage(value);
        if (used == null) return const Err(UnknownFailure('GitHub sent no Actions usage'));
        return Ok(ActionsMinutes(used: used, included: included, resetsOn: ActionsMinutes.nextReset(now)));
    }
  }
}
