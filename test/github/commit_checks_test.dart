import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/features/deployments/data/commit_checks.dart';
import 'package:workpulse_core/workpulse_core.dart';

Map<String, Object?> _check(String name, String? conclusion, {int suite = 1}) => {
  'name': name,
  'status': conclusion == null ? 'in_progress' : 'completed',
  'conclusion': conclusion,
  'check_suite': {'id': suite},
};

Map<String, Object?> _run(
  String file,
  int suite, {
  String event = 'push',
  String status = 'completed',
  String? conclusion = 'success',
}) => {
  'name': file,
  'event': event,
  'status': status,
  'conclusion': conclusion,
  'path': '.github/workflows/$file@refs/heads/main',
  'check_suite_id': suite,
};

/// Reads the checks of `c1`; a null list answers 403.
Future<BoardChecks> _read({
  required List<Map<String, Object?>> checks,
  List<Map<String, Object?>>? runs = const [],
  int? totalRuns,
  int perPage = 100,
}) {
  final client = MockClient((req) async {
    http.Response json(Object? v) => http.Response(jsonEncode(v), 200);
    final path = req.url.path;
    if (path.endsWith('/status')) return json({'total_count': 0, 'statuses': <Object?>[]});
    if (path.endsWith('/check-runs')) {
      final page = int.parse(req.url.queryParameters['page'] ?? '1');
      return json({
        'total_count': checks.length,
        'check_runs': checks.skip((page - 1) * perPage).take(perPage).toList(),
      });
    }
    if (path.endsWith('/actions/runs') && runs != null) {
      expect(req.url.queryParameters['head_sha'], 'c1');
      return json({'total_count': totalRuns ?? runs.length, 'workflow_runs': runs});
    }
    return http.Response('{"message":"denied"}', 403);
  });
  return CommitChecksReader(
    client: GitHubClient(http: client, token: () async => 'tok'),
    cache: MemoryApiCache(),
  ).read('acme/shop', 'c1');
}

void main() {
  test('a failed deploy run does not block the commit; a failed test does', () async {
    final runs = [_run('ci.yml', 1), _run('deploy.yml', 2, event: 'workflow_dispatch')];
    final deployFailed = await _read(
      checks: [_check('test', 'success'), _check('deploy', 'failure', suite: 2)],
      runs: runs,
    );
    expect(deployFailed.state, CiState.passed);
    final testFailed = await _read(
      checks: [_check('test', 'failure'), _check('deploy', 'success', suite: 2)],
      runs: runs,
    );
    expect((testFailed.state, testFailed.failing), (CiState.failed, 'test'));
  });

  test('a passed deploy run does not stand in for tests', () async {
    final checks = await _read(
      checks: [_check('deploy', 'success', suite: 2)],
      runs: [_run('deploy.yml', 2)],
    );
    expect((checks.state, checks.unread), (CiState.none, false));
  });

  test('tests inside a deploy.yml that runs on push still block', () async {
    final checks = await _read(
      checks: [_check('lint', 'success'), _check('test', 'failure', suite: 2)],
      runs: [
        _run('ci.yml', 1),
        _run('deploy.yml', 2, conclusion: 'failure'),
      ],
    );
    expect((checks.state, checks.failing), (CiState.failed, 'test'));
  });

  test('a workflow run without any job still counts', () async {
    final broken = _run('ci.yml', 3, conclusion: 'startup_failure');
    expect((await _read(checks: [], runs: [broken])).state, CiState.failed);
    final beside = await _read(checks: [_check('lint', 'success')], runs: [_run('lint.yml', 1), broken]);
    expect((beside.state, beside.failing), (CiState.failed, 'ci.yml'));
    final waiting = _run('ci.yml', 3, status: 'pending', conclusion: null);
    expect((await _read(checks: [], runs: [waiting])).state, CiState.running);
    final deploy = _run('deploy.yml', 4, event: 'workflow_dispatch', status: 'queued', conclusion: null);
    expect((await _read(checks: [], runs: [deploy])).state, CiState.none);
  });

  test('passed jobs do not hide a run that is unfinished or was cancelled', () async {
    final lint = _check('lint', 'success');
    final going = _run('ci.yml', 1, status: 'in_progress', conclusion: null);
    expect((await _read(checks: [lint], runs: [going])).state, CiState.running);
    final cancelled = await _read(
      checks: [lint, _check('test', 'skipped')],
      runs: [_run('ci.yml', 1, conclusion: 'cancelled')],
    );
    expect((cancelled.state, cancelled.failing), (CiState.failed, 'ci.yml'));
    // The failed job names the failure, not the run.
    final failed = await _read(
      checks: [lint, _check('test', 'failure')],
      runs: [_run('ci.yml', 1, conclusion: 'failure')],
    );
    expect(failed.failing, 'test');
  });

  test('when the workflow runs cannot be told apart, nothing reads as passed', () async {
    final denied = await _read(checks: [_check('test', 'success')], runs: null);
    expect((denied.state, denied.unread), (CiState.none, true));
    final cut = await _read(checks: [_check('test', 'success')], runs: [_run('ci.yml', 1)], totalRuns: 300);
    expect((cut.state, cut.unread), (CiState.none, true));
  });

  test('a failure past the first page is found', () async {
    final checks = await _read(
      checks: [for (var i = 0; i < 30; i++) _check('job $i', 'success'), _check('late', 'cancelled')],
      perPage: 20,
    );
    expect((checks.state, checks.failing), (CiState.failed, 'late'));
  });
}
