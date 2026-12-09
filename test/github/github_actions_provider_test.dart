import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/features/deployments/data/github_actions_provider.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Recorded from a sandbox repo with `gh api` (emails replaced).
Object? fixture(String name) =>
    jsonDecode(File('test/fixtures/github_actions/$name.json').readAsStringSync());

const repo = RepoRef('alfinjiji', 'wp-pipeline-sandbox');
const base = '/repos/alfinjiji/wp-pipeline-sandbox';
const deployRunId = 48117372305;
const ciRunId = 48116834988;
const actionsDeployId = 8385875747;
const localDeployId = 8385875341;

/// A fake GitHub: answers `path?query` from [bodies] with an ETag per body
/// (`304` when the client sends it back), counting what was sent.
class FakeGitHub {
  FakeGitHub(this.bodies);

  final Map<String, Object?> bodies;
  final requests = <String>[];
  var full = 0;
  var notModified = 0;
  var remaining = 4000;

  /// Answers every request with this instead (status, headers).
  http.Response? failWith;

  http.Client get client => MockClient((req) async {
    final key = req.url.query.isEmpty ? req.url.path : '${req.url.path}?${req.url.query}';
    requests.add(key);
    final fail = failWith;
    if (fail != null) return fail;
    if (!bodies.containsKey(key)) return http.Response('{"message":"Not Found"}', 404);
    final body = jsonEncode(bodies[key]);
    final etag = 'W/"${body.hashCode}"';
    final headers = {
      'x-ratelimit-remaining': '$remaining',
      'x-ratelimit-reset': '1800000000',
      'x-ratelimit-resource': 'core',
    };
    if (req.headers['If-None-Match'] == etag) {
      notModified++;
      return http.Response('', 304, headers: {...headers, 'etag': etag});
    }
    full++;
    remaining--;
    return http.Response(
      body,
      200,
      headers: {
        ...headers,
        'x-ratelimit-remaining': '$remaining',
        'etag': etag,
        'content-type': 'application/json',
      },
    );
  });
}

Map<String, Object?> recorded() => {
  '$base/actions/runs?per_page=30': fixture('runs'),
  '$base/actions/runs/$deployRunId/jobs?per_page=100': fixture('jobs_deploy'),
  '$base/actions/runs/$ciRunId/jobs?per_page=100': fixture('jobs_ci'),
  '$base/deployments?per_page=20': fixture('deployments'),
  '$base/deployments/$actionsDeployId/statuses?per_page=1': fixture('statuses_actions'),
  '$base/deployments/$localDeployId/statuses?per_page=1': fixture('statuses_local'),
};

({GitHubActionsProvider ci, GitHubClient client, MemoryApiCache cache, List<String> unauthorized}) make(
  FakeGitHub gh, {
  MemoryApiCache? cache,
  List<RunnerHost> hosts = const [],
  RepoRef? Function(String id)? repoOf,
  DateTime Function()? clock,
}) {
  final unauthorized = <String>[];
  final client = GitHubClient(http: gh.client, token: () async => 'tok', onUnauthorized: unauthorized.add);
  final c = cache ?? MemoryApiCache();
  final ci = GitHubActionsProvider(
    client: client,
    cache: c,
    repoOf: (id) async => repoOf != null ? repoOf(id) : (id == 'sandbox' ? repo : null),
    hosts: () async => hosts,
    clock: clock,
  );
  return (ci: ci, client: client, cache: c, unauthorized: unauthorized);
}

T ok<T>(AppResult<T> r) => switch (r) {
  Ok(:final value) => value,
  Err(:final error) => throw StateError('$error'),
};

void main() {
  group('mapping recorded responses', () {
    test('runs: name, number, status and the hosted runs have no host', () async {
      final gh = FakeGitHub(recorded());
      final (:ci, client: _, cache: _, unauthorized: _) = make(gh);
      final runs = await ci.watchRuns('sandbox').first;
      expect(runs.map((r) => (r.id, r.name, r.event)), [
        (deployRunId, 'Deploy', 'workflow_dispatch'),
        (ciRunId, 'CI', 'push'),
      ]);
      expect(runs.first.status, RunStatus.completed);
      expect(runs.first.conclusion, RunConclusion.failure);
      expect(runs.first.actor, 'alfinjiji');
      expect(runs.first.htmlUrl.toString(), endsWith('/actions/runs/$deployRunId'));
      expect(runs.every((r) => r.hostName == null), isTrue);
      await ci.dispose();
    });

    test('deployments: latest status, environment URL and where each ran', () async {
      final gh = FakeGitHub(recorded());
      final (:ci, client: _, cache: _, unauthorized: _) = make(gh);
      final list = await ci.watchDeployments('sandbox').first;
      final local = list.firstWhere((d) => d.id == localDeployId);
      final actions = list.firstWhere((d) => d.id == actionsDeployId);
      expect(local.source, DeploySource.local, reason: 'payload.source workpulse-local');
      expect(local.state, DeploymentState.success);
      expect(local.environmentUrl.toString(), 'https://staging.example.com');
      expect(local.description, 'Deployed from this machine');
      expect(actions.source, DeploySource.hosted);
      expect(actions.state, DeploymentState.failure);
      expect(actions.logUrl.toString(), contains('/actions/runs/$deployRunId/job/'));
      expect(actions.environment, 'staging');
      expect(actions.vaultEnv, VaultEnv.staging);
      await ci.dispose();
    });

    test('jobs of a run, with labels and runner', () async {
      final gh = FakeGitHub(recorded());
      final (:ci, client: _, cache: _, unauthorized: _) = make(gh);
      final jobs = ok(await ci.jobs('sandbox', deployRunId));
      expect(jobs.single.name, 'deploy');
      expect(jobs.single.labels, ['ubuntu-24.04']);
      expect(jobs.single.isSelfHosted, isFalse);
    });

    test('a self-hosted run is named after its host and its deployment ran on a runner', () async {
      final bodies = recorded();
      final runs = jsonDecode(jsonEncode(bodies['$base/actions/runs?per_page=30'])) as Map<String, Object?>;
      (runs['workflow_runs']! as List).first as Map<String, Object?>
        ..['status'] = 'in_progress'
        ..['conclusion'] = null;
      bodies['$base/actions/runs?per_page=30'] = runs;
      final jobs = jsonDecode(jsonEncode(fixture('jobs_deploy'))) as Map<String, Object?>;
      (jobs['jobs']! as List).first as Map<String, Object?>
        ..['status'] = 'in_progress'
        ..['labels'] = ['self-hosted', 'workpulse', 'wp-deploy']
        ..['runner_name'] = 'wp-home-sandbox-wp-deploy-1';
      bodies['$base/actions/runs/$deployRunId/jobs?per_page=100'] = jobs;
      final host = RunnerHost(
        id: 'home',
        name: 'Home server',
        status: HostStatus(
          hostId: 'home',
          hostName: 'Home server',
          updatedAt: DateTime.utc(2026, 12, 9),
          runners: const [
            HostRunner(
              name: 'wp-home-sandbox-wp-deploy-1',
              slotId: 'sandbox-wp-deploy-1',
              repo: 'alfinjiji/wp-pipeline-sandbox',
              runnerClass: 'wp-deploy',
              state: RunnerState.busy,
            ),
          ],
        ),
      );
      final gh = FakeGitHub(bodies);
      final (:ci, client: _, cache: _, unauthorized: _) = make(gh, hosts: [host]);
      final list = await ci.watchRuns('sandbox').first;
      expect(list.first.status, RunStatus.inProgress);
      expect(list.first.hostName, 'Home server');
      expect(list.last.hostName, isNull);
      final deploys = await ci.watchDeployments('sandbox').first;
      expect(deploys.firstWhere((d) => d.id == actionsDeployId).source, DeploySource.runner);

      // A runner WorkPulse doesn't know (yet) shows its own name.
      expect(
        placementOf(WorkflowJob.listFromJson(jobs), const [], settled: false).host,
        'wp-home-sandbox-wp-deploy-1',
      );
      await ci.dispose();
    });
  });

  group('requests and budget', () {
    test('200 then 304: unchanged lists come from the cache and use no budget', () async {
      final gh = FakeGitHub(recorded());
      final (:ci, :client, cache: _, unauthorized: _) = make(gh);
      ok(await ci.refresh('sandbox'));
      // runs + jobs of both (finished, looked up once) + deployments + 2 statuses
      expect(gh.full, 6);
      expect(client.restBudget!.remaining, 3994);
      expect(client.restBudget!.resetAt, DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000));

      gh.requests.clear();
      ok(await ci.refresh('sandbox'));
      expect(gh.full, 6, reason: 'nothing changed: every answer is a 304');
      expect(gh.notModified, gh.requests.length);
      expect(client.restBudget!.remaining, 3994);
      // Finished runs' jobs are known: not asked again.
      expect(gh.requests.where((r) => r.contains('/jobs')), isEmpty);
      expect(gh.requests, contains('$base/actions/runs?per_page=30'));
      final runs = await ci.watchRuns('sandbox').first;
      expect(runs, hasLength(2));
      await ci.dispose();
    });

    test('settled deployments older than a day are not asked again', () async {
      final bodies = recorded();
      final deployments = jsonDecode(jsonEncode(bodies['$base/deployments?per_page=20'])) as List;
      for (final d in deployments.cast<Map<String, Object?>>()) {
        d['created_at'] = '2026-01-01T00:00:00Z';
      }
      bodies['$base/deployments?per_page=20'] = deployments;
      final gh = FakeGitHub(bodies);
      final (:ci, client: _, cache: _, unauthorized: _) = make(gh);
      ok(await ci.refresh('sandbox'));
      gh.requests.clear();
      ok(await ci.refresh('sandbox'));
      expect(gh.requests.where((r) => r.contains('/statuses')), isEmpty);
      await ci.dispose();
    });

    test('401: sign-in expired, reported with the token', () async {
      final gh = FakeGitHub(recorded())..failWith = http.Response('{"message":"Bad credentials"}', 401);
      final (:ci, client: _, cache: _, :unauthorized) = make(gh);
      expect((await ci.refresh('sandbox')).errorOrNull, isA<AuthFailure>());
      expect(unauthorized, contains('tok'));
    });

    test('403 without a limit hit: no access (not a sign-in problem)', () async {
      final gh = FakeGitHub(recorded())
        ..failWith = http.Response(
          '{"message":"Resource not accessible"}',
          403,
          headers: {'x-ratelimit-remaining': '4000'},
        );
      final (:ci, client: _, cache: _, :unauthorized) = make(gh);
      final f = (await ci.refresh('sandbox')).errorOrNull;
      expect(f, isA<UnknownFailure>());
      expect(f!.message, contains('403'));
      expect(unauthorized, isEmpty);
    });

    test('404: the repo is gone or not visible to this sign-in', () async {
      final gh = FakeGitHub(recorded());
      final (:ci, client: _, cache: _, unauthorized: _) = make(
        gh,
        repoOf: (_) => const RepoRef('alfinjiji', 'gone'),
      );
      final f = (await ci.refresh('sandbox')).errorOrNull;
      expect(f, isA<NotFoundFailure>());
      expect(f!.message, contains('alfinjiji/gone'));
    });

    test('a project without pipelines on is not asked about', () async {
      final gh = FakeGitHub(recorded());
      final (:ci, client: _, cache: _, unauthorized: _) = make(gh);
      expect((await ci.refresh('other')).errorOrNull, isA<NotFoundFailure>());
      expect(gh.requests, isEmpty);
    });

    test('rate limited: 403 with an empty budget, and 429 with retry-after', () async {
      final gh = FakeGitHub(recorded())
        ..failWith = http.Response(
          '{"message":"API rate limit exceeded"}',
          403,
          headers: {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '1800000000'},
        );
      final (:ci, client: _, cache: _, unauthorized: _) = make(gh);
      final f = (await ci.refresh('sandbox')).errorOrNull;
      expect(f, isA<RateLimitedFailure>());
      expect((f! as RateLimitedFailure).resetAt, DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000));

      gh.failWith = http.Response('{"message":"secondary rate limit"}', 429, headers: {'retry-after': '60'});
      final before = DateTime.now();
      final g = (await ci.refresh('sandbox')).errorOrNull;
      expect(g, isA<RateLimitedFailure>());
      expect((g! as RateLimitedFailure).resetAt.isAfter(before.add(const Duration(seconds: 59))), isTrue);
    });

    test('writes are not available yet', () async {
      final (:ci, client: _, cache: _, unauthorized: _) = make(FakeGitHub(recorded()));
      expect((await ci.rerun('sandbox', ciRunId)).errorOrNull?.message, contains('#48'));
      expect((await ci.cancel('sandbox', ciRunId)).errorOrNull, isA<UnknownFailure>());
      expect(
        (await ci.dispatchDeploy('sandbox', VaultEnv.staging, ref: 'main')).errorOrNull,
        isA<UnknownFailure>(),
      );
    });
  });

  group('cache and polling', () {
    test('offline start shows the cached runs, then the error (banner)', () async {
      final cache = MemoryApiCache();
      final online = make(FakeGitHub(recorded()), cache: cache);
      ok(await online.ci.refresh('sandbox'));
      await online.ci.dispose();

      final offline = GitHubClient(
        http: MockClient((_) async => throw const SocketException('down')),
        token: () async => 'tok',
      );
      final ci = GitHubActionsProvider(client: offline, cache: cache, repoOf: (_) async => repo);
      final events = <Object>[];
      final done = Completer<void>();
      final sub = ci
          .watchRuns('sandbox')
          .listen(
            events.add,
            onError: (Object e) {
              events.add(e);
              done.complete();
            },
          );
      await done.future;
      expect((events.first as List<WorkflowRun>).map((r) => r.id), [deployRunId, ciRunId]);
      expect(events.last, isA<NetworkFailure>());
      await sub.cancel();
      await ci.dispose();
    });

    test('a new run appears within 30 s while shown; slower hidden or in the background', () {
      fakeAsync((async) {
        final bodies = recorded();
        final gh = FakeGitHub(bodies);
        final start = DateTime.utc(2026, 12, 9, 12);
        DateTime now() => start.add(async.elapsed);
        final (:ci, :client, cache: _, unauthorized: _) = make(gh, clock: now);
        final seen = <List<int>>[];
        final errors = <Object>[];
        final sub = ci
            .watchRuns('sandbox')
            .listen((l) => seen.add([for (final r in l) r.id]), onError: errors.add);
        async.flushMicrotasks();
        expect(seen.last, [deployRunId, ciRunId]);
        int runPolls() => gh.requests.where((r) => r == '$base/actions/runs?per_page=30').length;
        expect(runPolls(), 1);

        // A live run starts on GitHub.
        final runs = jsonDecode(jsonEncode(bodies['$base/actions/runs?per_page=30'])) as Map<String, Object?>;
        final live = Map<String, Object?>.of((runs['workflow_runs']! as List).first as Map<String, Object?>)
          ..['id'] = 1
          ..['status'] = 'in_progress'
          ..['conclusion'] = null;
        (runs['workflow_runs']! as List).insert(0, live);
        bodies['$base/actions/runs?per_page=30'] = runs;
        bodies['$base/actions/runs/1/jobs?per_page=100'] = fixture('jobs_deploy');
        async.elapse(const Duration(seconds: 30));
        expect(runPolls(), 2);
        expect(seen.last.first, 1);
        expect(gh.requests.last, '$base/actions/runs/1/jobs?per_page=100', reason: 'active runs: jobs read');

        // Hidden (Riverpod pauses the subscription): every 2 minutes.
        sub.pause();
        async.elapse(const Duration(seconds: 60));
        expect(runPolls(), 2);
        async.elapse(const Duration(seconds: 60));
        expect(runPolls(), 3);

        // Shown again after a while: polls at once, then every 30 s.
        async.elapse(const Duration(seconds: 40));
        sub.resume();
        async.flushMicrotasks();
        expect(runPolls(), 4);
        async.elapse(const Duration(seconds: 30));
        expect(runPolls(), 5);

        // App in the background: 2 minutes too.
        ci.foreground = false;
        async.elapse(const Duration(seconds: 119));
        expect(runPolls(), 5);
        async.elapse(const Duration(seconds: 1));
        expect(runPolls(), 6);
        ci.foreground = true;

        // A low REST budget: ×4.
        gh.remaining = 100;
        async.elapse(const Duration(seconds: 30));
        expect(client.restBudget!.isLow, isTrue);
        final low = runPolls();
        async.elapse(const Duration(seconds: 119));
        expect(runPolls(), low);
        async.elapse(const Duration(seconds: 1));
        expect(runPolls(), low + 1);

        // Rate limited: wait for the reset, not the interval.
        gh.failWith = http.Response(
          '{}',
          403,
          headers: {
            'x-ratelimit-remaining': '0',
            'x-ratelimit-reset': '${now().add(const Duration(minutes: 20)).millisecondsSinceEpoch ~/ 1000}',
          },
        );
        async.elapse(const Duration(minutes: 2));
        final limited = gh.requests.length;
        async.elapse(const Duration(minutes: 15));
        expect(gh.requests.length, limited);
        async.elapse(const Duration(minutes: 6));
        expect(gh.requests.length, greaterThan(limited));
        expect(errors.last, isA<RateLimitedFailure>(), reason: 'the screen shows the limit over its data');

        unawaited(sub.cancel());
        unawaited(ci.dispose());
        async.flushMicrotasks();
      });
    });
  });
}
