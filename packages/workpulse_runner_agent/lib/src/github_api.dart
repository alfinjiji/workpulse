import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart' show actionsMinutesFromUsage;

/// A failed GitHub REST call. [message] never contains tokens.
class GitHubException implements Exception {
  GitHubException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

class RepoInfo {
  RepoInfo({required this.private, required this.visibility, this.defaultBranch});
  final bool private;

  /// `private`, `internal` or `public`.
  final String? visibility;
  final String? defaultBranch;
}

/// GitHub's rate limit is used up (403 / 429 with rate-limit headers): wait until [retryAt].
class RateLimitException extends GitHubException {
  RateLimitException(super.message, {required this.retryAt, super.statusCode});
  final DateTime retryAt;
}

/// The result of a conditional GET: [value] is null when GitHub answered 304 Not Modified
/// (free: does not count against the rate limit).
class Conditional<T> {
  Conditional(this.value, this.etag);
  final T? value;
  final String? etag;
  bool get notModified => value == null;
}

/// A workflow run from `GET /repos/{o}/{r}/actions/runs`, the fields dispatch needs.
class QueueRun {
  QueueRun({
    required this.id,
    required this.name,
    required this.event,
    required this.status,
    required this.updatedAt,
    this.headBranch,
    this.displayTitle,
  });
  final int id;
  final String name;
  final String event;
  final String status;
  final String? headBranch;
  final String? displayTitle;
  final String updatedAt;
}

/// A job from `GET /repos/{o}/{r}/actions/runs/{id}/jobs`.
class QueueJob {
  QueueJob({
    required this.id,
    required this.runId,
    required this.name,
    required this.status,
    required this.labels,
    required this.createdAt,
    this.startedAt,
    this.completedAt,
  });
  final int id;
  final int runId;
  final String name;
  final String status;
  final List<String> labels;
  final DateTime createdAt;
  final DateTime? startedAt;
  final DateTime? completedAt;

  /// Asked for a GitHub-hosted image (no `self-hosted` label).
  bool get hosted => labels.isNotEmpty && !labels.any((l) => l.toLowerCase() == 'self-hosted');
}

class RunnerInfo {
  RunnerInfo({required this.id, required this.name, required this.online, required this.busy});
  final int id;
  final String name;
  final bool online;
  final bool busy;
}

/// The slice of the GitHub REST API the agent needs. Every call uses the runner PAT.
abstract interface class GitHubApi {
  Future<RepoInfo> getRepo(String repo);

  /// `POST /repos/{o}/{r}/actions/runners/registration-token`.
  Future<String> registrationToken(String repo);

  /// All self-hosted runners registered on [repo].
  Future<List<RunnerInfo>> listRunners(String repo);

  Future<void> deleteRunner(String repo, int id);

  /// `GET /repos/{o}/{r}/actions/runs?status=<status>` (first 100), conditional on [etag].
  Future<Conditional<List<QueueRun>>> listRuns(String repo, {required String status, String? etag});

  /// `GET /repos/{o}/{r}/actions/runs/{id}/jobs` (first 100), conditional on [etag].
  Future<Conditional<List<QueueJob>>> listRunJobs(String repo, int runId, {String? etag});

  /// `GET /repos/{o}/{r}/actions/variables/{name}`: its value, null when it doesn't exist.
  Future<String?> getVariable(String repo, String name);

  /// `PATCH` the variable, or `POST` it when it doesn't exist yet.
  Future<void> putVariable(String repo, String name, String value);

  /// `DELETE /repos/{o}/{r}/actions/variables/{name}`; a missing variable is fine.
  Future<void> deleteVariable(String repo, String name);

  /// Actions minutes [account] used in [year]/[month]:
  /// `GET /users/{account}/settings/billing/usage?year=&month=` (enhanced billing platform; the
  /// PAT needs the account permission "Plan: read").
  Future<int> actionsMinutesUsed(String account, {required int year, required int month});
}

/// [GitHubApi] over `dart:io` [HttpClient].
class HttpGitHubApi implements GitHubApi {
  HttpGitHubApi({required String token, Uri? baseUri, HttpClient? client})
    : _token = token,
      _base = baseUri ?? Uri.parse('https://api.github.com'),
      _client = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 20));

  String _token;

  /// A rotated PAT (github.token changed on the host) is used from the next request on.
  set token(String value) => _token = value;
  final Uri _base;
  final HttpClient _client;
  static const _timeout = Duration(seconds: 30);

  void close() => _client.close(force: true);

  @override
  Future<RepoInfo> getRepo(String repo) async {
    final body = await _send('GET', '/repos/$repo', what: 'read repo $repo') as Map<String, Object?>;
    return RepoInfo(
      private: body['private'] == true,
      visibility: body['visibility'] as String?,
      defaultBranch: body['default_branch'] as String?,
    );
  }

  @override
  Future<String> registrationToken(String repo) async {
    final body = await _send(
      'POST',
      '/repos/$repo/actions/runners/registration-token',
      what: 'registration token for $repo',
    ) as Map<String, Object?>;
    final token = body['token'];
    if (token is! String || token.isEmpty) {
      throw GitHubException('registration token for $repo: response had no token');
    }
    return token;
  }

  @override
  Future<List<RunnerInfo>> listRunners(String repo) async {
    final out = <RunnerInfo>[];
    for (var page = 1; page < 50; page++) {
      final body = await _send(
        'GET',
        '/repos/$repo/actions/runners',
        query: {'per_page': '100', 'page': '$page'},
        what: 'list runners of $repo',
      ) as Map<String, Object?>;
      final runners = (body['runners'] as List<Object?>? ?? const []).cast<Map<String, Object?>>();
      for (final r in runners) {
        out.add(
          RunnerInfo(
            id: r['id']! as int,
            name: r['name']! as String,
            online: r['status'] == 'online',
            busy: r['busy'] == true,
          ),
        );
      }
      final total = body['total_count'] as int? ?? out.length;
      if (runners.isEmpty || out.length >= total) break;
    }
    return out;
  }

  @override
  Future<void> deleteRunner(String repo, int id) async {
    await _send('DELETE', '/repos/$repo/actions/runners/$id', what: 'delete runner $id of $repo');
  }

  @override
  Future<Conditional<List<QueueRun>>> listRuns(String repo, {required String status, String? etag}) async {
    final res = await _request(
      'GET',
      '/repos/$repo/actions/runs',
      query: {'status': status, 'per_page': '100', 'exclude_pull_requests': 'true'},
      etag: etag,
      what: '$status runs of $repo',
    );
    final body = res.body;
    if (body == null) return Conditional(null, res.etag ?? etag);
    final runs = <QueueRun>[];
    for (final r in ((body as Map<String, Object?>)['workflow_runs'] as List<Object?>? ?? const [])) {
      if (r is! Map<String, Object?> || r['id'] is! int) continue;
      runs.add(
        QueueRun(
          id: r['id']! as int,
          name: r['name'] as String? ?? '',
          event: r['event'] as String? ?? '',
          status: r['status'] as String? ?? '',
          headBranch: r['head_branch'] as String?,
          displayTitle: r['display_title'] as String?,
          updatedAt: r['updated_at'] as String? ?? '',
        ),
      );
    }
    return Conditional(runs, res.etag);
  }

  @override
  Future<Conditional<List<QueueJob>>> listRunJobs(String repo, int runId, {String? etag}) async {
    final res = await _request(
      'GET',
      '/repos/$repo/actions/runs/$runId/jobs',
      query: {'per_page': '100'},
      etag: etag,
      what: 'jobs of run $runId of $repo',
    );
    final body = res.body;
    if (body == null) return Conditional(null, res.etag ?? etag);
    final jobs = <QueueJob>[];
    for (final j in ((body as Map<String, Object?>)['jobs'] as List<Object?>? ?? const [])) {
      if (j is! Map<String, Object?> || j['id'] is! int) continue;
      final created =
          DateTime.tryParse(j['created_at'] as String? ?? '') ??
          DateTime.tryParse(j['started_at'] as String? ?? '');
      if (created == null) continue;
      jobs.add(
        QueueJob(
          id: j['id']! as int,
          runId: j['run_id'] as int? ?? runId,
          name: j['name'] as String? ?? '',
          status: j['status'] as String? ?? '',
          labels: [
            for (final l in (j['labels'] as List<Object?>? ?? const []))
              if (l is String) l,
          ],
          createdAt: created.toUtc(),
          startedAt: DateTime.tryParse(j['started_at'] as String? ?? '')?.toUtc(),
          completedAt: DateTime.tryParse(j['completed_at'] as String? ?? '')?.toUtc(),
        ),
      );
    }
    return Conditional(jobs, res.etag);
  }

  @override
  Future<String?> getVariable(String repo, String name) async {
    try {
      final body = await _send('GET', '/repos/$repo/actions/variables/$name', what: 'read $name of $repo');
      final value = (body as Map<String, Object?>?)?['value'];
      return value is String ? value : null;
    } on GitHubException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<void> putVariable(String repo, String name, String value) async {
    try {
      await _request(
        'PATCH',
        '/repos/$repo/actions/variables/$name',
        body: {'name': name, 'value': value},
        what: 'update $name of $repo',
      );
    } on GitHubException catch (e) {
      if (e.statusCode != 404) rethrow;
      await _request(
        'POST',
        '/repos/$repo/actions/variables',
        body: {'name': name, 'value': value},
        what: 'create $name of $repo',
      );
    }
  }

  @override
  Future<void> deleteVariable(String repo, String name) async {
    try {
      await _send('DELETE', '/repos/$repo/actions/variables/$name', what: 'delete $name of $repo');
    } on GitHubException catch (e) {
      if (e.statusCode != 404) rethrow;
    }
  }

  @override
  Future<int> actionsMinutesUsed(String account, {required int year, required int month}) async {
    final body = await _send(
      'GET',
      '/users/$account/settings/billing/usage',
      query: {'year': '$year', 'month': '$month'},
      what: 'billing usage of $account',
    );
    final minutes = actionsMinutesFromUsage(body);
    if (minutes == null) throw GitHubException('billing usage of $account: unexpected response');
    return minutes;
  }

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    required String what,
  }) async => (await _request(method, path, query: query, what: what)).body;

  /// [etag] makes it conditional: a 304 returns a null body. [body] is sent as JSON.
  Future<({Object? body, String? etag})> _request(
    String method,
    String path, {
    Map<String, String>? query,
    String? etag,
    Map<String, Object?>? body,
    required String what,
  }) async {
    final uri = _base.replace(
      path: '${_base.path.replaceAll(RegExp(r'/$'), '')}$path',
      queryParameters: query,
    );
    if (_token.isEmpty) {
      throw GitHubException('$what: no runner PAT (github.token in the config directory, or WP_RUNNER_PAT)');
    }
    try {
      final req = await _client.openUrl(method, uri).timeout(_timeout);
      req.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $_token')
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set('X-GitHub-Api-Version', '2022-11-28')
        ..set(HttpHeaders.userAgentHeader, 'workpulse-runner-agent');
      if (etag != null) req.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(_timeout);
      final text = await res.transform(utf8.decoder).join().timeout(_timeout);
      final resEtag = res.headers.value(HttpHeaders.etagHeader);
      if (res.statusCode == 304) return (body: null, etag: resEtag ?? etag);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return (body: text.isEmpty ? null : jsonDecode(text), etag: resEtag);
      }
      final message = '$what: ${res.statusCode} ${_errorMessage(text)}';
      final retryAt = rateLimitRetryAt(
        statusCode: res.statusCode,
        remaining: res.headers.value('x-ratelimit-remaining'),
        reset: res.headers.value('x-ratelimit-reset'),
        retryAfter: res.headers.value('retry-after'),
        now: DateTime.now(),
      );
      if (retryAt != null) throw RateLimitException(message, retryAt: retryAt, statusCode: res.statusCode);
      throw GitHubException(message, statusCode: res.statusCode);
    } on GitHubException {
      rethrow;
    } on TimeoutException {
      throw GitHubException('$what: timed out');
    } on IOException catch (e) {
      throw GitHubException('$what: network error ($e)');
    } on FormatException {
      throw GitHubException('$what: unreadable response');
    }
  }

  /// When a 403 / 429 is GitHub's rate limit: the time to retry (`retry-after` seconds, else
  /// `x-ratelimit-reset` epoch seconds when `x-ratelimit-remaining` is 0, else one minute as
  /// GitHub's docs advise for secondary limits). Null for other errors.
  static DateTime? rateLimitRetryAt({
    required int statusCode,
    String? remaining,
    String? reset,
    String? retryAfter,
    required DateTime now,
  }) {
    if (statusCode != 403 && statusCode != 429) return null;
    final after = int.tryParse(retryAfter ?? '');
    if (after != null) return now.add(Duration(seconds: after));
    final resetAt = int.tryParse(reset ?? '');
    if (remaining == '0' && resetAt != null) {
      return DateTime.fromMillisecondsSinceEpoch(resetAt * 1000, isUtc: true);
    }
    if (statusCode == 429) return now.add(const Duration(minutes: 1));
    return null;
  }

  /// GitHub errors are `{"message": "..."}`; never echo the raw body (it may be large or odd).
  static String _errorMessage(String body) {
    try {
      final m = jsonDecode(body);
      if (m is Map && m['message'] is String) return m['message'] as String;
    } on FormatException {
      // fall through
    }
    return '(no message)';
  }
}
