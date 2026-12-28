import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/api_cache.dart';
import '../../../core/github/github_client.dart';

/// The workflow file WorkPulse dispatches deploys with
/// (docs/pipelines/deploy-contract.md).
const kDeployWorkflowFile = 'deploy.yml';

/// Whether a workflow run's `path` is the deploy workflow.
bool isDeployWorkflowPath(Object? path) =>
    path is String && path.split('@').first.endsWith('/$kDeployWorkflowFile');

/// Reads everything GitHub knows about a commit's checks: all its check runs
/// and statuses, without the deploys started by hand. The Release board, Sync
/// prod and the Deploy dialog all use this, so they can't disagree.
class CommitChecksReader {
  CommitChecksReader({required GitHubClient client, required ApiCache cache}) : _gh = client, _cache = cache;

  final GitHubClient _gh;
  final ApiCache _cache;

  Future<AppResult<Object?>> _get(String path) => _gh.getCached(path, _cache);

  /// The checks of the commit [sha] in the repo [r] (`owner/name`). What
  /// can't be read makes the result [BoardChecks.unread], never passed.
  Future<BoardChecks> read(String r, String sha) async {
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
    final runs = await _get('/repos/$r/actions/runs?head_sha=$sha&per_page=100');
    final read = list(runs, 'workflow_runs');
    if (cutOff(runs, read.length)) incomplete = true;
    // Deploys started by hand say how a deploy went, not whether the commit
    // is good: a failed one must not block deploying again. A deploy
    // workflow that runs on push may hold the repo's tests, so its failures
    // count; but no deploy run that passed stands in for tests.
    final dispatched = <int>{}, deploys = <int>{};
    final explained = {
      for (final c in checkRuns)
        if (c['status'] != 'completed' || !_passes(c)) ?_suiteOf(c),
    };
    for (final run in read) {
      final suite = run['check_suite_id'];
      if (isDeployWorkflowPath(run['path'])) {
        if (suite is int) (run['event'] == 'workflow_dispatch' ? dispatched : deploys).add(suite);
        if (run['event'] == 'workflow_dispatch') continue;
      }
      // The jobs listed so far may all have passed while the run hasn't: a
      // later job isn't listed until it starts, a cancelled run may never
      // list it, and a run that couldn't start has no jobs at all.
      final running = run['status'] != 'completed';
      // With jobs missing from the list, why it failed isn't known (it may be
      // billing): the result is unread then, which blocks too.
      if (running || (!incomplete && !_passes(run) && !explained.contains(suite))) {
        checkRuns.add({'name': run['name'], 'status': run['status'], 'conclusion': run['conclusion']});
      }
    }
    checkRuns.removeWhere((c) {
      final suite = _suiteOf(c);
      return dispatched.contains(suite) ||
          (deploys.contains(suite) && c['status'] == 'completed' && _passes(c));
    });
    return checksOfCommit(
      checkRuns: checkRuns,
      statuses: statuses,
      notStarted: await _notStarted(r, checkRuns),
      incomplete: incomplete,
    );
  }

  static bool _passes(Map<String, Object?> c) => RunConclusion.parse(c['conclusion'])?.passes ?? false;

  static int? _suiteOf(Map<String, Object?> c) => switch (c['check_suite']) {
    {'id': final int id} => id,
    _ => null,
  };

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

    for (final c in checkRuns.where((c) => c['conclusion'] == 'failure')) {
      if (!await says(c, isJobNotStartedMessage)) continue;
      out.add(c['id']);
      if (_suiteOf(c) case final int suite) refusedSuites.add(suite);
    }
    for (final c in checkRuns.where((c) => c['conclusion'] == 'cancelled')) {
      if (!refusedSuites.contains(_suiteOf(c))) continue;
      if (await says(c, isMatrixCancelledMessage)) out.add(c['id']);
    }
    return out;
  }

  static const _maxAnnotationReads = 12;
  static const _maxCheckPages = 5;
}
