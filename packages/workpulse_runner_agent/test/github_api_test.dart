import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

void main() {
  late HttpServer server;
  late HttpGitHubApi api;
  final requests = <HttpRequest>[];
  late void Function(HttpRequest req) handler;

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests.add(req);
      handler(req);
      await req.response.close();
    });
    api = HttpGitHubApi(token: 'ghp_secret', baseUri: Uri.parse('http://127.0.0.1:${server.port}/api/v3'));
  });

  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  test('listRuns sends the filter and If-None-Match; 304 is not modified', () async {
    handler = (req) {
      if (req.headers.value(HttpHeaders.ifNoneMatchHeader) == '"v1"') {
        req.response.statusCode = 304;
        return;
      }
      req.response.headers.set(HttpHeaders.etagHeader, '"v1"');
      req.response.write(
        jsonEncode({
          'total_count': 1,
          'workflow_runs': [
            {
              'id': 7,
              'name': 'Deploy',
              'event': 'workflow_dispatch',
              'status': 'queued',
              'head_branch': 'main',
              'display_title': 'Deploy prod (main)',
              'updated_at': '2026-12-08T10:00:00Z',
            },
          ],
        }),
      );
    };
    final first = await api.listRuns('o/r', status: 'queued');
    expect(first.notModified, isFalse);
    expect(first.etag, '"v1"');
    final run = first.value!.single;
    expect(
      (run.id, run.event, run.headBranch, run.displayTitle),
      (7, 'workflow_dispatch', 'main', 'Deploy prod (main)'),
    );
    expect(requests.first.uri.path, '/api/v3/repos/o/r/actions/runs');
    expect(requests.first.uri.queryParameters, containsPair('status', 'queued'));
    expect(requests.first.headers.value(HttpHeaders.authorizationHeader), 'Bearer ghp_secret');

    final second = await api.listRuns('o/r', status: 'queued', etag: first.etag);
    expect(second.notModified, isTrue);
    expect(second.etag, '"v1"');
  });

  test('listRunJobs parses labels and created_at', () async {
    handler = (req) => req.response.write(
      jsonEncode({
        'total_count': 2,
        'jobs': [
          {
            'id': 70,
            'run_id': 7,
            'name': 'deploy',
            'status': 'queued',
            'labels': ['self-hosted', 'workpulse', 'wp-deploy'],
            'created_at': '2026-12-08T09:59:00Z',
            'started_at': '2026-12-08T09:59:00Z',
          },
          {'id': 71, 'name': 'no dates', 'status': 'queued'},
        ],
      }),
    );
    final res = await api.listRunJobs('o/r', 7);
    final job = res.value!.single;
    expect((job.id, job.runId, job.status), (70, 7, 'queued'));
    expect(job.labels, ['self-hosted', 'workpulse', 'wp-deploy']);
    expect(job.createdAt, DateTime.utc(2026, 12, 8, 9, 59));
    expect(requests.single.uri.path, '/api/v3/repos/o/r/actions/runs/7/jobs');
  });

  test('rate limit answers become RateLimitException with the reset time', () async {
    handler = (req) {
      req.response.statusCode = 403;
      req.response.headers
        ..set('x-ratelimit-remaining', '0')
        ..set('x-ratelimit-reset', '1796724000');
      req.response.write(jsonEncode({'message': 'API rate limit exceeded'}));
    };
    await expectLater(
      api.listRuns('o/r', status: 'queued'),
      throwsA(
        isA<RateLimitException>()
            .having(
              (e) => e.retryAt,
              'retryAt',
              DateTime.fromMillisecondsSinceEpoch(1796724000000, isUtc: true),
            )
            .having((e) => e.message, 'message', isNot(contains('ghp_secret'))),
      ),
    );
  });

  test('rateLimitRetryAt', () {
    final now = DateTime.utc(2026, 12, 8, 10);
    expect(HttpGitHubApi.rateLimitRetryAt(statusCode: 404, now: now), isNull);
    expect(HttpGitHubApi.rateLimitRetryAt(statusCode: 403, now: now), isNull, reason: 'a plain 403');
    expect(
      HttpGitHubApi.rateLimitRetryAt(statusCode: 403, retryAfter: '30', now: now),
      now.add(const Duration(seconds: 30)),
    );
    expect(HttpGitHubApi.rateLimitRetryAt(statusCode: 429, now: now), now.add(const Duration(minutes: 1)));
    expect(
      HttpGitHubApi.rateLimitRetryAt(statusCode: 403, remaining: '0', reset: '1796724000', now: now),
      DateTime.fromMillisecondsSinceEpoch(1796724000000, isUtc: true),
    );
  });
}
