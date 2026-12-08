import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A failed GitHub REST call. [message] never contains tokens.
class GitHubException implements Exception {
  GitHubException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

class RepoInfo {
  RepoInfo({required this.private, required this.visibility});
  final bool private;

  /// `private`, `internal` or `public`.
  final String? visibility;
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
}

/// [GitHubApi] over `dart:io` [HttpClient].
class HttpGitHubApi implements GitHubApi {
  HttpGitHubApi({required String token, Uri? baseUri, HttpClient? client})
    : _token = token,
      _base = baseUri ?? Uri.parse('https://api.github.com'),
      _client = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 20));

  final String _token;
  final Uri _base;
  final HttpClient _client;
  static const _timeout = Duration(seconds: 30);

  void close() => _client.close(force: true);

  @override
  Future<RepoInfo> getRepo(String repo) async {
    final body = await _send('GET', '/repos/$repo', what: 'read repo $repo') as Map<String, Object?>;
    return RepoInfo(private: body['private'] == true, visibility: body['visibility'] as String?);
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

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    required String what,
  }) async {
    final uri = _base.replace(path: path, queryParameters: query);
    try {
      final req = await _client.openUrl(method, uri).timeout(_timeout);
      req.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $_token')
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set('X-GitHub-Api-Version', '2022-11-28')
        ..set(HttpHeaders.userAgentHeader, 'workpulse-runner-agent');
      final res = await req.close().timeout(_timeout);
      final text = await res.transform(utf8.decoder).join().timeout(_timeout);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return text.isEmpty ? null : jsonDecode(text);
      }
      throw GitHubException('$what: ${res.statusCode} ${_errorMessage(text)}', statusCode: res.statusCode);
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
