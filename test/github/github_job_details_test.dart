import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/features/deployments/data/github_actions_provider.dart';
import 'package:workpulse_core/workpulse_core.dart';

const repo = RepoRef('alfinjiji', 'expence-tracker');
const base = '/repos/alfinjiji/expence-tracker';

class _Journal implements RuntimeStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  final requests = <http.BaseRequest>[];
  late http.Client gh;
  var logAnswer = 302;

  setUp(() {
    requests.clear();
    logAnswer = 302;
    gh = MockClient((req) async {
      requests.add(req);
      final path = req.url.path;
      if (req.url.host == 'logs.example') return http.Response('2026-12-21T11:45:07Z hello\n', 200);
      if (path == '$base/actions/jobs/7/logs') {
        return switch (logAnswer) {
          302 => http.Response('', 302, headers: {'location': 'https://logs.example/job/7?sig=abc'}),
          200 => http.Response('inline log', 200),
          _ => http.Response(jsonEncode({'message': 'Not Found'}), 404),
        };
      }
      if (path == '$base/check-runs/7/annotations') {
        return http.Response(
          jsonEncode([
            {
              'annotation_level': 'failure',
              'message': 'The job was not started because your spending limit needs to be increased.',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(jsonEncode({'message': 'Not Found'}), 404);
    });
  });

  GitHubActionsProvider make() => GitHubActionsProvider(
    client: GitHubClient(http: gh, token: () async => 'tok'),
    cache: MemoryApiCache(),
    repoOf: (id) async => id == 'et' ? repo : null,
    hosts: () async => const [],
    journal: _Journal(),
    delay: (_) async {},
  );

  test("a job's log follows GitHub's redirect without the token", () async {
    final ci = make();
    expect((await ci.jobLog('et', 7)).valueOrNull, '2026-12-21T11:45:07Z hello\n');
    expect(requests.first.headers['Authorization'], 'Bearer tok');
    expect(requests.last.url.host, 'logs.example');
    expect(requests.last.headers.containsKey('Authorization'), isFalse);
    await ci.dispose();
  });

  test('a log served inline is read as text; no log yet is Ok(null)', () async {
    final ci = make();
    logAnswer = 200;
    expect((await ci.jobLog('et', 7)).valueOrNull, 'inline log');
    logAnswer = 404;
    final r = await ci.jobLog('et', 7);
    expect(r.isOk, isTrue);
    expect(r.valueOrNull, isNull);
    await ci.dispose();
  });

  test("a job's annotations come from its check run", () async {
    final ci = make();
    final r = await ci.jobAnnotations('et', 7);
    expect(r.valueOrNull?.single.isBillingBlock, isTrue);
    await ci.dispose();
  });
}
