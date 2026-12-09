import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'fixtures.dart';

GitHubClient client(MockClient http, {void Function(String)? onUnauthorized, String? token = 'tok'}) =>
    GitHubClient(http: http, token: () async => token, onUnauthorized: onUnauthorized);

void main() {
  test('sends the token and reads the rate budget', () async {
    late http.Request seen;
    final c = client(
      MockClient((r) async {
        seen = r;
        return json({
          'data': {
            'rateLimit': {'remaining': 120, 'resetAt': '2026-11-29T12:00:00Z'},
            'viewer': {'login': 'a'},
          },
        });
      }),
    );
    final r = await c.graphql('query { viewer { login } }');
    expect(r.valueOrNull?['viewer'], {'login': 'a'});
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(c.budget!.remaining, 120);
    expect(c.budget!.isLow, isTrue);
  });

  test('GraphQL errors map to failures', () async {
    final c = client(
      MockClient(
        (_) async => json({
          'errors': [
            {'type': 'NOT_FOUND', 'message': 'gone'},
          ],
        }),
      ),
    );
    expect((await c.graphql('q')).errorOrNull, isA<NotFoundFailure>());
  });

  test('401 reports unauthorized with the token that was sent', () async {
    final used = <String>[];
    final c = client(
      MockClient((_) async => json({'message': 'Bad credentials'}, status: 401)),
      onUnauthorized: used.add,
    );
    expect((await c.get('/user')).errorOrNull, isA<AuthFailure>());
    expect(used, ['tok']);
  });

  test('401 for a request sent without a token does not report unauthorized', () async {
    final used = <String>[];
    final c = client(
      MockClient((_) async => json({'message': 'Requires authentication'}, status: 401)),
      onUnauthorized: used.add,
      token: null,
    );
    expect((await c.get('/user')).errorOrNull, isA<AuthFailure>());
    expect(used, isEmpty);
  });

  test('403 with an empty budget is a rate limit with the reset time', () async {
    final c = client(
      MockClient(
        (_) async =>
            json({}, status: 403, headers: {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '1800000000'}),
      ),
    );
    final f = (await c.get('/user')).errorOrNull;
    expect(f, isA<RateLimitedFailure>());
    expect((f! as RateLimitedFailure).resetAt, DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000));
  });

  test('network errors are NetworkFailure', () async {
    final c = client(MockClient((_) async => throw const SocketException('down')));
    expect((await c.graphql('q')).errorOrNull, isA<NetworkFailure>());
  });

  test('REST budget from the headers (core only), apart from GraphQL', () async {
    var resource = 'core';
    final c = client(
      MockClient(
        (_) async => json(
          {},
          headers: {
            'x-ratelimit-remaining': '42',
            'x-ratelimit-reset': '1800000000',
            'x-ratelimit-resource': resource,
          },
        ),
      ),
    );
    await c.get('/user');
    expect(c.restBudget!.remaining, 42);
    expect(c.restBudget!.isLow, isTrue);
    expect(c.budget, isNull);
    resource = 'search';
    c.restBudget = null;
    await c.get('/search/issues');
    expect(c.restBudget, isNull);
  });

  test('getCached: If-None-Match with the cached ETag; 304 serves the cached body', () async {
    final sent = <String?>[];
    var status = 200;
    final c = client(
      MockClient((r) async {
        sent.add(r.headers['If-None-Match']);
        return status == 304
            ? http.Response('', 304)
            : json(
                [
                  {'id': 1},
                ],
                headers: {'etag': 'W/"v1"'},
              );
      }),
    );
    final cache = MemoryApiCache();
    expect((await c.getCached('/repos/o/r/deployments', cache)).valueOrNull, [
      {'id': 1},
    ]);
    status = 304;
    expect((await c.getCached('/repos/o/r/deployments', cache)).valueOrNull, [
      {'id': 1},
    ]);
    expect(sent, [null, 'W/"v1"']);
  });

  test('403: secondary limits (retry-after) are rate limits, others are no access', () async {
    var res = http.Response('{}', 403, headers: {'retry-after': '30'});
    final c = client(MockClient((_) async => res));
    expect((await c.get('/x')).errorOrNull, isA<RateLimitedFailure>());
    res = http.Response('{}', 403, headers: {'x-ratelimit-remaining': '10'});
    final f = (await c.get('/x')).errorOrNull;
    expect(f, isA<UnknownFailure>());
    expect(f!.message, contains('403'));
  });
}
