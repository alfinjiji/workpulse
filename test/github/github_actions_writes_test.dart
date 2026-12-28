import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/features/deployments/data/github_actions_provider.dart';
import 'package:workpulse_core/workpulse_core.dart';

const repo = RepoRef('alfinjiji', 'wp-pipeline-sandbox');
const base = '/repos/alfinjiji/wp-pipeline-sandbox';
const pool = '["self-hosted","workpulse","wp-deploy"]';
const hosted = GitHubActionsProvider.hostedRunsOn;

/// A stateful fake of the GitHub REST endpoints the writes use. Every
/// request is logged as `METHOD path` (without the query).
class WriteGitHub {
  WriteGitHub();

  final log = <String>[];
  final bodies = <String, Map<String, Object?>>{};

  var private = true;
  var defaultBranch = 'main';

  /// Repo variables by name (absent: 404).
  final vars = <String, String>{};

  /// `.github/workflows/deploy.yml` on the default branch (absent: 404).
  String? workflowFile;

  /// Answers to `POST …/dispatches` (status, body); default 200 with run 77.
  (int, Object?) dispatchAnswer = (200, {'workflow_run_id': 77});

  /// Status of the run per id and its attempt.
  final runs = <int, Map<String, Object?>>{};

  /// Polls of a run's jobs before they show labels.
  var jobsAfter = 1;
  final _jobsPolls = <int, int>{};

  /// PATCHes of a variable that fail (with this status) before one succeeds.
  var failPatches = 0;
  var failPatchesFrom = 0;
  var patches = 0;

  /// Called on the GET of a run's jobs (to change the world meanwhile).
  void Function()? onJobsPoll;

  /// Answers to POST rerun / cancel.
  (int, Object?) rerunAnswer = (201, <String, Object?>{});
  (int, Object?) cancelAnswer = (202, <String, Object?>{});

  http.Response _json(int status, Object? body) => http.Response(
    body == null ? '' : jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  http.Client get client => MockClient((req) async {
    final path = req.url.path;
    final key = '${req.method} $path';
    log.add(key);
    if (req.body.isNotEmpty) bodies[key] = jsonDecode(req.body) as Map<String, Object?>;
    final variable = RegExp(r'/actions/variables/(\w+)$').firstMatch(path)?.group(1);
    final runId = int.tryParse(RegExp(r'/actions/runs/(\d+)').firstMatch(path)?.group(1) ?? '');
    switch ((req.method, path)) {
      case ('GET', base):
        return _json(200, {'default_branch': defaultBranch, 'private': private});
      case ('GET', _) when variable != null:
        final v = vars[variable];
        return v == null ? _json(404, {'message': 'Not Found'}) : _json(200, {'name': variable, 'value': v});
      case ('PATCH', _) when variable != null:
        patches++;
        if (patches > failPatchesFrom && failPatches > 0) {
          failPatches--;
          return _json(500, {'message': 'boom'});
        }
        vars[variable] = (jsonDecode(req.body) as Map<String, Object?>)['value']! as String;
        return _json(204, null);
      case ('GET', '$base/contents/.github/workflows/deploy.yml'):
        final file = workflowFile;
        if (file == null || req.url.queryParameters['ref'] != defaultBranch) {
          return _json(404, {'message': 'Not Found'});
        }
        return _json(200, {'encoding': 'base64', 'content': base64.encode(utf8.encode(file))});
      case ('POST', '$base/actions/workflows/deploy.yml/dispatches'):
        final (status, body) = dispatchAnswer;
        if (status == 200) {
          final id = (body! as Map<String, Object?>)['workflow_run_id']! as int;
          runs[id] = {'id': id, 'status': 'queued', 'run_attempt': 1, 'path': '.github/workflows/deploy.yml'};
          _labels[id] = vars['RUNS_ON_DEPLOY'] ?? hosted;
        }
        return _json(status, body);
      case ('GET', _) when path.endsWith('/jobs') && runId != null:
        onJobsPoll?.call();
        final polls = _jobsPolls[runId] = (_jobsPolls[runId] ?? 0) + 1;
        final run = runs[runId];
        if (deployJob != null && runId == 5) {
          return _json(200, {
            'total_count': totalJobs,
            'jobs': [
              {'id': 1, 'name': 'deploy / deploy prod', 'status': 'completed', 'conclusion': deployJob},
            ],
          });
        }
        if (run == null || polls < jobsAfter) return _json(200, {'total_count': 0, 'jobs': <Object?>[]});
        return _json(200, {
          'total_count': 1,
          'jobs': [
            {
              'id': 1,
              'run_attempt': run['run_attempt'],
              'status': 'queued',
              'labels': switch (jsonDecode(_labels[runId] ?? hosted)) {
                final String one => [one],
                final many => many,
              },
            },
          ],
        });
      case ('POST', _) when path.endsWith('/rerun') || path.endsWith('/rerun-failed-jobs'):
        final (status, body) = rerunAnswer;
        if (status < 300 && runId != null && runs[runId] != null) {
          final run = runs[runId]!;
          run['run_attempt'] = (run['run_attempt']! as int) + 1;
          run['status'] = 'queued';
          _labels[runId] = vars[_isDeploy(run) ? 'RUNS_ON_DEPLOY' : 'RUNS_ON'] ?? hosted;
          _jobsPolls[runId] = 0;
        }
        return _json(status, body);
      case ('POST', _) when path.endsWith('/cancel'):
        final (status, body) = cancelAnswer;
        if (status < 300 && runId != null) runs[runId]?['status'] = 'completed';
        return _json(status, body);
      case ('GET', _) when runId != null && path.endsWith('/runs/$runId'):
        final run = runs[runId];
        return run == null ? _json(404, {'message': 'Not Found'}) : _json(200, run);
      case ('GET', '$base/actions/runs'):
        if (req.url.queryParameters['head_sha'] case final sha?) {
          return _json(200, {
            'workflow_runs': [
              {
                ..._run(1, 'CI', '.github/workflows/ci.yml', sha, 'completed', 'success'),
                'check_suite_id': 11,
              },
              {
                ..._run(2, 'Deploy', '.github/workflows/deploy.yml', sha, 'completed', 'failure'),
                'event': 'workflow_dispatch',
                'check_suite_id': 12,
              },
            ],
          });
        }
        return _json(200, {'workflow_runs': <Object?>[]});
      case ('GET', '$base/deployments'):
        return _json(200, <Object?>[]);
      case ('GET', _) when path.startsWith('$base/commits/') && path.endsWith('/check-runs'):
        Map<String, Object?> check(String name, int suite, String conclusion) => {
          'name': name,
          'status': 'completed',
          'conclusion': conclusion,
          'check_suite': {'id': suite},
        };
        return _json(200, {
          'total_count': 2,
          'check_runs': [check('test', 11, ciConclusion), check('deploy', 12, 'failure')],
        });
      case ('GET', _) when path.startsWith('$base/commits/') && path.endsWith('/status'):
        return _json(200, {'total_count': 0, 'statuses': <Object?>[]});
      case ('GET', _) when path.startsWith('$base/commits/'):
        final ref = Uri.decodeComponent(path.substring('$base/commits/'.length));
        if (ref == 'nope') return _json(422, {'message': 'No commit found for SHA: nope'});
        return _json(200, {
          'sha': 'abcdef1234567890',
          'commit': {'message': 'Fix upload retries\n\nLonger body'},
        });
    }
    return _json(404, {'message': 'Not Found'});
  });

  final _labels = <int, String>{};

  /// How run 5's prod deploy job ended (null: it has none).
  String? deployJob;
  int totalJobs = 1;

  /// How the commit's CI job ended.
  var ciConclusion = 'success';

  static bool _isDeploy(Map<String, Object?> run) => '${run['path']}'.endsWith('/deploy.yml');

  static Map<String, Object?> _run(int id, String name, String path, String sha, String status, String c) => {
    'id': id,
    'name': name,
    'path': path,
    'head_sha': sha,
    'head_branch': 'main',
    'run_number': id,
    'event': 'push',
    'status': status,
    'conclusion': c,
    'created_at': '2026-12-01T10:00:00Z',
    'updated_at': '2026-12-01T10:01:00Z',
    'html_url': 'https://github.com/x',
  };

  /// Labels of the run's latest attempt (what GitHub placed it on).
  List<Object?> labelsOf(int runId) {
    final v = jsonDecode(_labels[runId]!);
    return v is String ? [v] : v as List<Object?>;
  }
}

class MemoryJournal implements RuntimeStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

({GitHubActionsProvider ci, MemoryJournal journal}) make(WriteGitHub gh, {bool hostedAllowed = true}) {
  final journal = MemoryJournal();
  final ci = GitHubActionsProvider(
    client: GitHubClient(http: gh.client, token: () async => 'tok'),
    cache: MemoryApiCache(),
    repoOf: (id) async => id == 'sandbox' ? repo : null,
    hosts: () async => const [],
    hostedAllowed: (_) async => hostedAllowed,
    journal: journal,
    delay: (_) async {},
  );
  return (ci: ci, journal: journal);
}

/// The writes only (no reads of the variable, repo or refresh).
List<String> writes(WriteGitHub gh) => gh.log.where((l) => !l.startsWith('GET')).toList();

void main() {
  group('dispatchDeploy', () {
    test(
      'host pool: dispatches deploy.yml from the default branch with the inputs, then refreshes',
      () async {
        final gh = WriteGitHub()
          ..defaultBranch = 'trunk'
          ..vars['RUNS_ON_DEPLOY'] = pool;
        final (:ci, journal: _) = make(gh);
        expect((await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: ' feat/x ')).isOk, isTrue);
        expect(gh.bodies['POST $base/actions/workflows/deploy.yml/dispatches'], {
          'ref': 'trunk',
          'inputs': {'environment': 'staging', 'ref': 'feat/x'},
          'return_run_details': true,
        });
        expect(writes(gh), ['POST $base/actions/workflows/deploy.yml/dispatches']);
        expect(gh.log, isNot(contains('GET $base/actions/variables/RUNS_ON_DEPLOY')));
        // Refreshed: the new run shows without waiting for the next poll.
        expect(gh.log.last, anyOf('GET $base/actions/runs', 'GET $base/deployments'));
        expect(gh.labelsOf(77), jsonDecode(pool));
        await ci.dispose();
      },
    );

    test('a checked commit is dispatched by SHA, never by branch name', () async {
      final gh = WriteGitHub()..defaultBranch = 'trunk';
      final (:ci, journal: _) = make(gh);
      final sha = 'a' * 40;
      expect((await ci.dispatchDeploy('sandbox', VaultEnv.prod, ref: 'main', sha: sha)).isOk, isTrue);
      expect(gh.bodies['POST $base/actions/workflows/deploy.yml/dispatches'], {
        'ref': 'trunk',
        'inputs': {'environment': 'prod', 'ref': sha},
        'return_run_details': true,
      });
      expect((await ci.dispatchDeploy('sandbox', VaultEnv.prod, ref: 'main', sha: 'abc')).isErr, isTrue);
      expect(
        (await ci.dispatchDeploy('sandbox', VaultEnv.prod, ref: 'main')).isErr,
        isTrue,
        reason: 'no commit',
      );
      await ci.dispose();
    });

    test('GitHub-hosted: switches RUNS_ON_DEPLOY, dispatches, waits for the job, puts it back', () async {
      final gh = WriteGitHub()
        ..vars['RUNS_ON_DEPLOY'] = pool
        ..jobsAfter = 3;
      final (:ci, :journal) = make(gh);
      final journaled = <String?>[];
      gh.onJobsPoll = () => journaled.add(journal.values.values.firstOrNull);
      final r = await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main', runOn: DeployTarget.hosted);
      expect(r.isOk, isTrue, reason: '${r.errorOrNull}');
      expect(gh.labelsOf(77), ['ubuntu-24.04']);
      expect(gh.vars['RUNS_ON_DEPLOY'], pool, reason: 'put back');
      expect(writes(gh), [
        'PATCH $base/actions/variables/RUNS_ON_DEPLOY',
        'POST $base/actions/workflows/deploy.yml/dispatches',
        'PATCH $base/actions/variables/RUNS_ON_DEPLOY',
      ]);
      // Waited for the job to be placed (3 polls) before putting it back.
      expect(gh.log.where((l) => l.endsWith('/runs/77/jobs')), hasLength(3));
      // The old value was noted while switched, and cleared after.
      expect(jsonDecode(journaled.first!), {'value': pool, 'set': hosted});
      expect(journal.values, isEmpty);
      await ci.dispose();
    });

    test('GitHub-hosted with no variable: already hosted, nothing to switch', () async {
      final gh = WriteGitHub();
      final (:ci, journal: _) = make(gh);
      expect(
        (await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main', runOn: DeployTarget.hosted)).isOk,
        isTrue,
      );
      expect(writes(gh), ['POST $base/actions/workflows/deploy.yml/dispatches']);
      expect(gh.vars, isEmpty);
      await ci.dispose();
    });

    test("never changes a public repo's variables", () async {
      final gh = WriteGitHub()
        ..private = false
        ..vars['RUNS_ON_DEPLOY'] = pool;
      final (:ci, journal: _) = make(gh);
      final r = await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main', runOn: DeployTarget.hosted);
      expect(r.errorOrNull, isA<ConflictFailure>());
      expect(r.errorOrNull!.message, contains('public'));
      expect(writes(gh), isEmpty);
      await ci.dispose();
    });

    test('overflow policy Never: refused before anything is sent', () async {
      final gh = WriteGitHub()..vars['RUNS_ON_DEPLOY'] = pool;
      final (:ci, journal: _) = make(gh, hostedAllowed: false);
      final r = await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main', runOn: DeployTarget.hosted);
      expect(r.errorOrNull?.message, contains('Never'));
      expect(gh.log, isEmpty);
      await ci.dispose();
    });

    group('a deploy.yml without the contract inputs', () {
      const handWritten = '''
on:
  push: {branches: [main]}
  workflow_dispatch:
    inputs:
      diagnose: {type: boolean, default: false}
jobs:
  build: {runs-on: ubuntu-latest}
  deploy: {needs: build, environment: production, runs-on: ubuntu-latest}
''';

      test('gets only the inputs it declares, run from the ref', () async {
        final gh = WriteGitHub()..workflowFile = handWritten;
        final (:ci, journal: _) = make(gh);
        expect((await ci.dispatchDeploy('sandbox', VaultEnv.prod, ref: 'main', sha: 'a' * 40)).isOk, isTrue);
        expect(gh.bodies['POST $base/actions/workflows/deploy.yml/dispatches'], {
          'ref': 'main',
          'inputs': <String, Object?>{},
          'return_run_details': true,
        });
        await ci.dispose();
      });

      test('another environment than its jobs deploy to is refused before anything is sent', () async {
        final gh = WriteGitHub()..workflowFile = handWritten;
        final (:ci, journal: _) = make(gh);
        final r = await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main');
        expect(
          r.errorOrNull?.message,
          allOf(contains("Couldn't start the deploy"), contains('always deploys to production')),
        );
        expect(writes(gh), isEmpty);
        await ci.dispose();
      });
    });

    test('a rejected dispatch (422) still puts the variable back and says why', () async {
      final gh = WriteGitHub()
        ..vars['RUNS_ON_DEPLOY'] = pool
        ..dispatchAnswer = (422, {'message': 'No ref found for: nope'});
      final (:ci, :journal) = make(gh);
      final r = await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'nope', runOn: DeployTarget.hosted);
      expect(
        r.errorOrNull?.message,
        allOf(contains("Couldn't start the deploy"), contains('No ref found for: nope')),
      );
      expect(gh.vars['RUNS_ON_DEPLOY'], pool);
      expect(journal.values, isEmpty);
      await ci.dispose();
    });

    test('403 and 404 in words', () async {
      final gh = WriteGitHub()..dispatchAnswer = (403, {'message': 'Resource not accessible by integration'});
      final (:ci, journal: _) = make(gh);
      final forbidden = (await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main')).errorOrNull!;
      expect(forbidden.message, allOf(contains('Resource not accessible'), contains('write access')));
      gh.dispatchAnswer = (404, {'message': 'Not Found'});
      final missing = (await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main')).errorOrNull!;
      expect(missing, isA<NotFoundFailure>());
      expect(missing.message, contains('no .github/workflows/deploy.yml on main'));
      expect(
        (await ci.dispatchDeploy('other', VaultEnv.staging, ref: 'main')).errorOrNull,
        isA<NotFoundFailure>(),
      );
      expect((await ci.dispatchDeploy('sandbox', VaultEnv.dev, ref: 'main')).isErr, isTrue);
      expect(
        (await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main', runOn: DeployTarget.laptop)).isErr,
        isTrue,
      );
      await ci.dispose();
    });

    test('a failed restore is kept and repaired before the next write', () async {
      final gh = WriteGitHub()
        ..vars['RUNS_ON_DEPLOY'] = pool
        ..failPatchesFrom = 1
        ..failPatches = 3;
      final (:ci, :journal) = make(gh);
      final r = await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main', runOn: DeployTarget.hosted);
      expect(
        r.errorOrNull?.message,
        allOf(contains('Started on GitHub-hosted'), contains("couldn't be put back")),
      );
      expect(gh.vars['RUNS_ON_DEPLOY'], hosted);
      expect(journal.values, hasLength(1));

      // A host-pool deploy must not go hosted: the switch is undone first.
      gh.log.clear();
      expect((await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main')).isOk, isTrue);
      expect(writes(gh), [
        'PATCH $base/actions/variables/RUNS_ON_DEPLOY',
        'POST $base/actions/workflows/deploy.yml/dispatches',
      ]);
      expect(gh.vars['RUNS_ON_DEPLOY'], pool);
      expect(journal.values, isEmpty);
      await ci.dispose();
    });

    test('a value changed by someone else meanwhile is left alone', () async {
      final gh = WriteGitHub()..vars['RUNS_ON_DEPLOY'] = pool;
      gh.onJobsPoll = () => gh.vars['RUNS_ON_DEPLOY'] = '["self-hosted","other"]';
      final (:ci, :journal) = make(gh);
      expect(
        (await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main', runOn: DeployTarget.hosted)).isOk,
        isTrue,
      );
      expect(gh.vars['RUNS_ON_DEPLOY'], '["self-hosted","other"]');
      expect(journal.values, isEmpty);
      await ci.dispose();
    });

    test('writes to one repo wait for a switch to finish', () async {
      final gh = WriteGitHub()
        ..vars['RUNS_ON_DEPLOY'] = pool
        ..jobsAfter = 2;
      final (:ci, journal: _) = make(gh);
      Future<AppResult<void>>? poolDeploy;
      // Started while RUNS_ON_DEPLOY is switched to GitHub-hosted.
      gh.onJobsPoll = () =>
          poolDeploy ??= ci.dispatchDeploy('sandbox', VaultEnv.prod, ref: 'main', sha: 'a' * 40);
      final hostedDeploy = await ci.dispatchDeploy(
        'sandbox',
        VaultEnv.staging,
        ref: 'main',
        runOn: DeployTarget.hosted,
      );
      expect(hostedDeploy.isOk, isTrue);
      expect((await poolDeploy!).isOk, isTrue);
      expect(writes(gh), [
        'PATCH $base/actions/variables/RUNS_ON_DEPLOY',
        'POST $base/actions/workflows/deploy.yml/dispatches',
        'PATCH $base/actions/variables/RUNS_ON_DEPLOY',
        'POST $base/actions/workflows/deploy.yml/dispatches',
      ]);
      expect(gh.vars['RUNS_ON_DEPLOY'], pool);
      await ci.dispose();
    });
  });

  group('re-run and cancel', () {
    test('re-run all or only the failed jobs; cancel; 409 in words', () async {
      final gh = WriteGitHub();
      gh.runs[5] = WriteGitHub._run(5, 'CI', '.github/workflows/ci.yml', 'a' * 40, 'completed', 'failure')
        ..['run_attempt'] = 1;
      final (:ci, journal: _) = make(gh);
      expect((await ci.rerun('sandbox', 5)).isOk, isTrue);
      expect((await ci.rerun('sandbox', 5, failedOnly: true)).isOk, isTrue);
      expect((await ci.cancel('sandbox', 5)).isOk, isTrue);
      expect(writes(gh), [
        'POST $base/actions/runs/5/rerun',
        'POST $base/actions/runs/5/rerun-failed-jobs',
        'POST $base/actions/runs/5/cancel',
      ]);
      gh.cancelAnswer = (409, {'message': 'Cannot cancel a workflow run that is completed.'});
      expect((await ci.cancel('sandbox', 5)).errorOrNull?.message, 'The run has already finished');
      gh.rerunAnswer = (403, {'message': 'Must have admin rights to Repository.'});
      expect(
        (await ci.rerun('sandbox', 5, failedOnly: true)).errorOrNull?.message,
        allOf(contains("Couldn't re-run the failed jobs"), contains('admin rights')),
      );
      await ci.dispose();
    });

    test('re-run on GitHub-hosted: cancels the stuck run, re-runs it with RUNS_ON_DEPLOY switched', () async {
      final gh = WriteGitHub()..vars['RUNS_ON_DEPLOY'] = pool;
      gh.runs[9] = {
        'id': 9,
        'name': 'Deploy',
        'event': 'workflow_dispatch',
        'display_title': 'Deploy staging (main)',
        'created_at': '2026-12-01T10:00:00Z',
        'status': 'queued',
        'run_attempt': 1,
        'path': '.github/workflows/deploy.yml',
      };
      final (:ci, :journal) = make(gh);
      final r = await ci.rerunOnHosted('sandbox', 9);
      expect(r.isOk, isTrue, reason: '${r.errorOrNull}');
      expect(writes(gh), [
        'POST $base/actions/runs/9/cancel',
        'PATCH $base/actions/variables/RUNS_ON_DEPLOY',
        'POST $base/actions/runs/9/rerun',
        'PATCH $base/actions/variables/RUNS_ON_DEPLOY',
      ]);
      expect(gh.labelsOf(9), ['ubuntu-24.04']);
      expect(gh.runs[9]!['run_attempt'], 2);
      expect(gh.vars['RUNS_ON_DEPLOY'], pool);
      expect(journal.values, isEmpty);
      await ci.dispose();
    });

    test('a run that deploys prod is never re-run', () async {
      final gh = WriteGitHub()..vars['RUNS_ON_DEPLOY'] = pool;
      Map<String, Object?> run(int id, String file) =>
          WriteGitHub._run(id, 'Run', '.github/workflows/$file', 'a' * 40, 'completed', 'failure')
            ..['run_attempt'] = 1;
      gh.runs[5] = run(5, 'ci.yml');
      gh.runs[9] = run(9, 'deploy.yml')..['status'] = 'queued';
      final (:ci, journal: _) = make(gh);
      expect((await ci.rerun('sandbox', 9)).errorOrNull?.message, kNoProdRerun);
      expect((await ci.rerunOnHosted('sandbox', 9)).errorOrNull?.message, kNoProdRerun);
      // CI that calls deploy.yml: the job says so.
      gh.deployJob = 'failure';
      expect((await ci.rerun('sandbox', 5, failedOnly: true)).errorOrNull?.message, kNoProdRerun);
      expect(writes(gh), isEmpty, reason: 'not even cancelled');
      gh.deployJob = 'skipped';
      // More jobs than could be read: any of them may deploy.
      gh.totalJobs = 900;
      expect((await ci.rerun('sandbox', 5)).errorOrNull?.message, contains("Couldn't read all"));
      expect(writes(gh), isEmpty);
      gh.totalJobs = 1;
      expect((await ci.rerun('sandbox', 5, failedOnly: true)).isOk, isTrue);
      await ci.dispose();
    });

    test('a CI run switches RUNS_ON; refused when the overflow policy is Never', () async {
      final gh = WriteGitHub()..vars['RUNS_ON'] = '["self-hosted","workpulse","wp-ci"]';
      gh.runs[4] = {
        'created_at': '2026-12-01T10:00:00Z',
        'id': 4,
        'status': 'completed',
        'run_attempt': 2,
        'path': '.github/workflows/ci.yml',
      };
      final (:ci, journal: _) = make(gh);
      expect((await ci.rerunOnHosted('sandbox', 4)).isOk, isTrue);
      expect(writes(gh), [
        'PATCH $base/actions/variables/RUNS_ON',
        'POST $base/actions/runs/4/rerun',
        'PATCH $base/actions/variables/RUNS_ON',
      ]);
      expect(gh.labelsOf(4), ['ubuntu-24.04']);
      await ci.dispose();

      final never = make(WriteGitHub(), hostedAllowed: false);
      expect((await never.ci.rerunOnHosted('sandbox', 4)).errorOrNull, isA<ConflictFailure>());
      await never.ci.dispose();
    });
  });

  group('ref lookup', () {
    test('default branch, head commit and CI state (deploy runs left out)', () async {
      final gh = WriteGitHub()..defaultBranch = 'trunk';
      final (:ci, journal: _) = make(gh);
      expect((await ci.defaultBranch('sandbox')).valueOrNull, 'trunk');
      final head = (await ci.refHead('sandbox', 'feat/x')).valueOrNull!;
      expect(gh.log, contains('GET $base/commits/feat%2Fx'));
      expect(
        (head.sha, head.shortSha, head.message, head.ci),
        ('abcdef1234567890', 'abcdef1', 'Fix upload retries', CiState.passed),
      );
      // A cancelled test run proves nothing: it doesn't read as passed.
      gh.ciConclusion = 'cancelled';
      final cancelled = (await ci.refHead('sandbox', 'feat/x')).valueOrNull!;
      expect((cancelled.ci, cancelled.checks.failing), (CiState.failed, 'test'));
      expect((await ci.refHead('sandbox', 'nope')).errorOrNull, isA<NotFoundFailure>());
      expect((await ci.refHead('sandbox', '  ')).errorOrNull, isA<NotFoundFailure>());
      await ci.dispose();
    });
  });

  group('GitHubClient writes', () {
    test('POST with no content is Ok(null); PATCH sends JSON; 409 and 422 carry GitHub\'s message', () async {
      final sent = <String>[];
      final client = GitHubClient(
        http: MockClient((req) async {
          sent.add('${req.method} ${req.url.path} ${req.body}');
          return switch (req.url.path) {
            '/a' => http.Response('', 204),
            '/b' => http.Response('', 204),
            '/c' => http.Response('{"message":"Cannot cancel"}', 409),
            _ => http.Response('{"message":"Bad input"}', 422),
          };
        }),
        token: () async => 'tok',
      );
      expect((await client.post('/a', {'x': 1})).valueOrNull, isNull);
      expect((await client.post('/a', {'x': 1})).isOk, isTrue);
      expect((await client.patch('/b', {'value': 'v'})).isOk, isTrue);
      expect(sent[2], 'PATCH /b {"value":"v"}');
      final conflict = (await client.post('/c', const {})).errorOrNull;
      expect(conflict, isA<ConflictFailure>());
      expect(conflict?.message, 'Cannot cancel');
      expect((await client.post('/d', const {})).errorOrNull?.message, 'GitHub rejected it (422): Bad input');
    });
  });
}
