import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'api_cache.dart';

/// GitHub's hourly GraphQL or REST budget as last reported.
class RateBudget {
  const RateBudget({required this.remaining, required this.resetAt});
  final int remaining;
  final DateTime resetAt;

  /// Below this the pollers slow down.
  static const low = 500;
  bool get isLow => remaining < low;
}

/// Thin GraphQL v4 + REST client. Adds the token, maps errors to
/// [AppFailure], tracks the rate budget, and reports 401s so the app can
/// send the user back to sign-in.
class GitHubClient {
  GitHubClient({
    required http.Client http,
    required Future<String?> Function() token,
    this.onUnauthorized,
    Uri? api,
  }) : _http = http,
       _token = token,
       _api = api ?? Uri.parse('https://api.github.com');

  final http.Client _http;
  final Future<String?> Function() _token;
  final Uri _api;

  /// Called with the token a request was sent with when GitHub answered 401.
  /// Requests sent without a token never call it.
  final void Function(String token)? onUnauthorized;
  static final _log = Logger('github');

  /// The GraphQL budget (from queries that ask for `rateLimit`).
  RateBudget? budget;

  /// The REST (`core`) budget, from the `x-ratelimit-*` headers of REST
  /// responses. Separate from [budget]: GitHub counts them apart.
  RateBudget? restBudget;

  Map<String, String> _headers(String? token) => {
    'Accept': 'application/vnd.github+json',
    'Content-Type': 'application/json',
    'User-Agent': 'WorkPulse',
    'X-GitHub-Api-Version': '2022-11-28',
    if (token != null) 'Authorization': 'Bearer $token',
  };

  /// Runs a GraphQL query and returns its `data`. Reads `rateLimit` when the
  /// query asks for it.
  Future<AppResult<Map<String, Object?>>> graphql(
    String query, {
    Map<String, Object?> variables = const {},
    String? token,
  }) async {
    final used = token ?? await _token();
    final body = await _send(
      used,
      () => _http.post(
        _api.resolve('/graphql'),
        headers: _headers(used),
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    if (body case Err(:final error)) return Err(error);
    final json = (body as Ok<Object?, AppFailure>).value;
    if (json is! Map<String, Object?>) return const Err(UnknownFailure('Unexpected GitHub response'));
    final errors = json['errors'];
    if (errors is List && errors.isNotEmpty) {
      final first = errors.first as Map<String, Object?>;
      final message = '${first['message'] ?? 'GitHub error'}';
      _log.warning('GraphQL error: $message');
      return Err(switch (first['type']) {
        'NOT_FOUND' => NotFoundFailure(message),
        'RATE_LIMITED' => RateLimitedFailure(
          budget?.resetAt ?? DateTime.now().add(const Duration(hours: 1)),
          message,
        ),
        'FORBIDDEN' || 'INSUFFICIENT_SCOPES' => AuthFailure(message),
        _ => UnknownFailure(message),
      });
    }
    final data = json['data'];
    if (data is! Map<String, Object?>) return const Err(UnknownFailure('GitHub returned no data'));
    final rate = data['rateLimit'];
    if (rate is Map<String, Object?> && rate['remaining'] is int) {
      budget = RateBudget(
        remaining: rate['remaining']! as int,
        resetAt: DateTime.tryParse('${rate['resetAt']}') ?? DateTime.now().add(const Duration(hours: 1)),
      );
    }
    return Ok(data);
  }

  /// `GET` on the REST API, e.g. `/user`.
  Future<AppResult<Object?>> get(String path, {String? token}) async {
    final used = token ?? await _token();
    return _send(used, () => _http.get(_api.resolve(path), headers: _headers(used)));
  }

  /// A `GET` whose answer is text (a job log), with errors as for [get].
  /// GitHub answers such endpoints with a redirect to short-lived storage;
  /// that hop is followed without the token, which must not leave GitHub.
  Future<AppResult<String>> getText(String path, {String? token}) async {
    final used = token ?? await _token();
    String? location;
    final r = await _send(used, () async {
      final req = http.Request('GET', _api.resolve(path))
        ..headers.addAll(_headers(used))
        ..followRedirects = false;
      final res = await http.Response.fromStream(await _http.send(req));
      if (res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400)) {
        location = res.headers['location'];
        // An empty 200 so _send treats it as done; the hop follows below.
        return http.Response('', 200, headers: res.headers);
      }
      return res;
    }, text: true);
    if (r case Err(:final error)) return Err(error);
    final hop = location;
    if (hop == null) return Ok(r.valueOrNull as String? ?? '');
    try {
      final res = await _http
          .get(Uri.parse(hop), headers: const {'User-Agent': 'WorkPulse'})
          .timeout(const Duration(seconds: 30));
      if (res.statusCode >= 400) return Err(UnknownFailure('GitHub log storage returned ${res.statusCode}'));
      return Ok(utf8.decode(res.bodyBytes, allowMalformed: true));
    } on TimeoutException {
      return const Err(NetworkFailure('GitHub did not answer in time'));
    } on Exception catch (e) {
      return Err(NetworkFailure("Can't reach GitHub ($e)"));
    }
  }

  /// A conditional `GET`: sends the cached `ETag` as `If-None-Match`, serves
  /// the cached body on `304 Not Modified` (which GitHub doesn't count
  /// against the budget), and caches a `200` body with its new `ETag`.
  Future<AppResult<Object?>> getCached(String path, ApiCache cache, {String? token}) async {
    final key = 'rest:$path';
    final cached = await cache.readResponse(key);
    final used = token ?? await _token();
    String? etag;
    final r = await _send(
      used,
      () => _http.get(_api.resolve(path), headers: {..._headers(used), 'If-None-Match': ?cached?.etag}),
      notModified: cached == null ? null : () => cached.body,
      onResponse: (res) => etag = res.headers['etag'],
    );
    if (r case Ok(:final value) when etag != null && etag != cached?.etag) {
      await cache.writeResponse(key, (body: value, etag: etag!));
    }
    return r;
  }

  /// `POST` on the REST API with a JSON body, e.g. `/repos/o/r/labels`.
  /// An empty answer (`204 No Content`) is `Ok(null)`.
  Future<AppResult<Object?>> post(String path, Map<String, Object?> body, {String? token}) async {
    final used = token ?? await _token();
    return _send(
      used,
      () => _http.post(_api.resolve(path), headers: _headers(used), body: jsonEncode(body)),
      write: true,
    );
  }

  /// `PATCH` on the REST API with a JSON body, e.g. a repo variable.
  Future<AppResult<Object?>> patch(String path, Map<String, Object?> body, {String? token}) async {
    final used = token ?? await _token();
    return _send(
      used,
      () => _http.patch(_api.resolve(path), headers: _headers(used), body: jsonEncode(body)),
      write: true,
    );
  }

  /// `PUT` on the REST API with a JSON body, e.g. merging a pull request.
  Future<AppResult<Object?>> put(String path, Map<String, Object?> body, {String? token}) async {
    final used = token ?? await _token();
    return _send(
      used,
      () => _http.put(_api.resolve(path), headers: _headers(used), body: jsonEncode(body)),
      write: true,
    );
  }

  Future<AppResult<Object?>> _send(
    String? token,
    Future<http.Response> Function() request, {
    Object? Function()? notModified,
    void Function(http.Response res)? onResponse,
    bool write = false,
    bool text = false,
  }) async {
    final http.Response res;
    try {
      res = await request().timeout(const Duration(seconds: 30));
    } on SocketException catch (e) {
      return Err(NetworkFailure("Can't reach GitHub (${e.message})"));
    } on http.ClientException catch (e) {
      return Err(NetworkFailure("Can't reach GitHub (${e.message})"));
    } on TimeoutException {
      return const Err(NetworkFailure('GitHub did not answer in time'));
    }
    final remaining = int.tryParse(res.headers['x-ratelimit-remaining'] ?? '');
    final reset = int.tryParse(res.headers['x-ratelimit-reset'] ?? '');
    final resetAt = reset == null ? null : DateTime.fromMillisecondsSinceEpoch(reset * 1000);
    final resource = res.headers['x-ratelimit-resource'];
    if (remaining != null && resetAt != null && (resource == null || resource == 'core')) {
      restBudget = RateBudget(remaining: remaining, resetAt: resetAt);
    }
    if (res.statusCode == 304 && notModified != null) return Ok(notModified());
    if (res.statusCode == 401) {
      if (token != null) onUnauthorized?.call(token);
      return const Err(AuthFailure('GitHub sign-in expired. Please sign in again.'));
    }
    // Secondary limits send `retry-after` instead of an empty budget.
    final retryAfter = int.tryParse(res.headers['retry-after'] ?? '');
    if ((res.statusCode == 403 || res.statusCode == 429) &&
        (remaining == 0 || retryAfter != null || res.statusCode == 429)) {
      return Err(
        RateLimitedFailure(
          retryAfter != null
              ? DateTime.now().add(Duration(seconds: retryAfter))
              : resetAt ?? DateTime.now().add(const Duration(minutes: 15)),
          'GitHub rate limit reached',
        ),
      );
    }
    if (res.statusCode == 403) {
      if (!write) return const Err(UnknownFailure("GitHub refused access (403): this sign-in can't read it"));
      return Err(UnknownFailure("GitHub refused (403): ${_message(res) ?? "this sign-in can't change it"}"));
    }
    if (res.statusCode == 404) return const Err(NotFoundFailure('Not found on GitHub'));
    if (res.statusCode == 409) return Err(ConflictFailure(_message(res) ?? 'Conflict on GitHub (409)'));
    if (res.statusCode == 422) {
      return Err(UnknownFailure('GitHub rejected it (422): ${_message(res) ?? 'invalid request'}'));
    }
    if (res.statusCode >= 400) {
      return Err(UnknownFailure('GitHub returned ${res.statusCode}'));
    }
    onResponse?.call(res);
    if (text) return Ok(utf8.decode(res.bodyBytes, allowMalformed: true));
    if (res.bodyBytes.isEmpty) return const Ok(null);
    try {
      return Ok(jsonDecode(utf8.decode(res.bodyBytes)));
    } on FormatException {
      return const Err(UnknownFailure('GitHub sent invalid JSON'));
    }
  }
}

/// GitHub's `message` in an error body, if any.
String? _message(http.Response res) {
  try {
    final j = jsonDecode(utf8.decode(res.bodyBytes));
    final m = j is Map<String, Object?> ? j['message'] : null;
    return m is String && m.isNotEmpty ? m : null;
  } on FormatException {
    return null;
  }
}

/// Reads typed values out of decoded JSON without casts sprinkled around.
extension JsonRead on Map<String, Object?> {
  Map<String, Object?>? obj(String k) =>
      this[k] is Map<String, Object?> ? this[k]! as Map<String, Object?> : null;
  List<Map<String, Object?>> list(String k) =>
      (this[k] is List ? this[k]! as List : const <Object?>[]).whereType<Map<String, Object?>>().toList();
  String? str(String k) => this[k] is String ? this[k]! as String : null;
  int? integer(String k) => this[k] is int ? this[k]! as int : null;
  bool flag(String k) => this[k] == true;

  /// `{nodes: [...]}` → the node list.
  List<Map<String, Object?>> nodes(String k) => obj(k)?.list('nodes') ?? const [];
}
