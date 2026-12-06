import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
}
