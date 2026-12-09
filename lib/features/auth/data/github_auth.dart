import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';
import '../../../core/secure_storage.dart';

final _log = Logger('github_auth');

/// Sign in with GitHub through the OAuth device flow, or with a personal
/// access token. The token lives only in the system keyring.
class GitHubDeviceFlowAuth implements GitHubAuth {
  GitHubDeviceFlowAuth({
    required this.clientId,
    required http.Client http,
    required SecureStore store,
    required GitHubClient api,
    this.clientSecret = '',
    Uri? web,
    Future<void> Function(Duration)? sleep,
  }) : _http = http,
       _store = store,
       _api = api,
       _web = web ?? Uri.parse('https://github.com'),
       _sleep = sleep ?? Future<void>.delayed;

  /// From `--dart-define=GITHUB_CLIENT_ID=...` (an OAuth App with Device Flow on).
  final String clientId;

  /// Only needed to refresh expiring tokens of a GitHub App
  /// (`--dart-define=GITHUB_CLIENT_SECRET=...`); OAuth Apps' tokens don't expire.
  final String clientSecret;
  final http.Client _http;
  final SecureStore _store;
  final GitHubClient _api;
  final Uri _web;
  final Future<void> Function(Duration) _sleep;

  /// `repo` also covers Actions writes (deploy dispatch, re-run, cancel) and
  /// repo variables (`RUNS_ON_DEPLOY`); `workflow` is only needed to change
  /// workflow files, which WorkPulse never does.
  static const scopes = 'repo project read:org';

  final _account = StreamController<GitHubAccount?>.broadcast();
  GitHubAccount? _current;
  bool _loaded = false;
  final _cancelled = <String>{};

  @override
  Stream<GitHubAccount?> watchAccount() async* {
    if (!_loaded) {
      _loaded = true;
      String? token;
      try {
        token = await _store.read(SecureKeys.githubToken);
        if (token != null && await _expired()) token = await _refresh() ?? token;
      } on Object catch (e) {
        // Never treat an unreadable store as "signed out": nothing is deleted.
        _log.warning('Could not read the stored GitHub token: $e');
      }
      if (token != null) {
        // Offline at start-up: keep the stored login rather than signing out.
        final me = await _fetchUser(token);
        _current =
            me.valueOrNull ?? (me.errorOrNull is AuthFailure ? null : const GitHubAccount(login: 'you'));
        if (me.errorOrNull is AuthFailure) await _store.delete(SecureKeys.githubToken);
      }
    }
    yield _current;
    yield* _account.stream;
  }

  void _set(GitHubAccount? a) {
    _current = a;
    _account.add(a);
  }

  Future<AppResult<GitHubAccount>> _fetchUser(String token) async {
    final r = await _api.get('/user', token: token);
    return switch (r) {
      Ok(:final value) when value is Map<String, Object?> && value['login'] is String => Ok(
        GitHubAccount(
          login: value.str('login')!,
          name: value.str('name'),
          avatarUrl: value.str('avatar_url'),
        ),
      ),
      Ok() => const Err(UnknownFailure('Unexpected /user response')),
      Err(:final error) => Err(error),
    };
  }

  Future<AppResult<Map<String, Object?>>> _postForm(String path, Map<String, String> fields) async {
    try {
      final res = await _http.post(_web.resolve(path), headers: {'Accept': 'application/json'}, body: fields);
      final json = jsonDecode(res.body);
      return json is Map<String, Object?>
          ? Ok(json)
          : const Err(UnknownFailure('Unexpected GitHub response'));
    } on SocketException {
      return const Err(NetworkFailure("Can't reach github.com"));
    } on http.ClientException {
      return const Err(NetworkFailure("Can't reach github.com"));
    } on FormatException {
      return const Err(UnknownFailure('GitHub sent invalid JSON'));
    }
  }

  @override
  Future<AppResult<DeviceCode>> startDeviceFlow() async {
    if (clientId.isEmpty) {
      return const Err(
        AuthFailure(
          'This build has no GitHub OAuth client ID. Use a personal access token, or build with --dart-define=GITHUB_CLIENT_ID=…',
        ),
      );
    }
    final r = await _postForm('/login/device/code', {'client_id': clientId, 'scope': scopes});
    if (r case Err(:final error)) return Err(error);
    final j = r.valueOrNull!;
    if (j['device_code'] is! String) {
      return Err(AuthFailure(j.str('error_description') ?? 'GitHub refused the sign-in request'));
    }
    return Ok(
      DeviceCode(
        deviceCode: j.str('device_code')!,
        userCode: j.str('user_code')!,
        verificationUri: Uri.parse(j.str('verification_uri') ?? 'https://github.com/login/device'),
        expiresAt: DateTime.now().add(Duration(seconds: j.integer('expires_in') ?? 900)),
        interval: Duration(seconds: j.integer('interval') ?? 5),
      ),
    );
  }

  @override
  Future<AppResult<GitHubAccount>> completeDeviceFlow(DeviceCode code) async {
    var interval = code.interval;
    while (true) {
      await _sleep(interval);
      if (_cancelled.remove(code.deviceCode)) return const Err(AuthFailure('Sign-in was cancelled'));
      if (DateTime.now().isAfter(code.expiresAt)) {
        return const Err(AuthFailure('The code expired. Start over.'));
      }
      final r = await _postForm('/login/oauth/access_token', {
        'client_id': clientId,
        'device_code': code.deviceCode,
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
      });
      switch (r) {
        case Err(:final error) when error is NetworkFailure:
          continue; // keep polling through a blip
        case Err(:final error):
          return Err(error);
        case Ok(:final value):
          final token = value.str('access_token');
          if (token != null) {
            return _adopt(token, refresh: value.str('refresh_token'), expiresIn: value.integer('expires_in'));
          }
          switch (value.str('error')) {
            case 'authorization_pending':
              continue;
            case 'slow_down':
              interval += const Duration(seconds: 5);
            case 'expired_token':
              return const Err(AuthFailure('The code expired. Start over.'));
            case 'access_denied':
              return const Err(AuthFailure('Sign-in was denied on GitHub'));
            default:
              return Err(AuthFailure(value.str('error_description') ?? 'GitHub sign-in failed'));
          }
      }
    }
  }

  @override
  void cancelDeviceFlow(DeviceCode code) => _cancelled.add(code.deviceCode);

  @override
  Future<AppResult<GitHubAccount>> signInWithToken(String token) => _adopt(token.trim());

  Future<AppResult<GitHubAccount>> _adopt(String token, {String? refresh, int? expiresIn}) async {
    if (token.isEmpty) return const Err(AuthFailure('Paste a token first'));
    final me = await _fetchUser(token);
    if (me case Ok(:final value)) {
      await _saveToken(token, refresh: refresh, expiresIn: expiresIn);
      _set(value);
    }
    return me;
  }

  Future<void> _saveToken(String token, {String? refresh, int? expiresIn}) async {
    await _store.write(SecureKeys.githubToken, token);
    if (refresh == null) {
      await _store.delete(SecureKeys.githubRefresh);
    } else {
      final expiresAt = expiresIn == null ? null : DateTime.now().add(Duration(seconds: expiresIn));
      await _store.write(
        SecureKeys.githubRefresh,
        jsonEncode({'refresh': refresh, 'expiresAt': expiresAt?.toUtc().toIso8601String()}),
      );
    }
  }

  Future<Map<String, Object?>?> _refreshInfo() async {
    final raw = await _store.read(SecureKeys.githubRefresh);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map<String, Object?> && j['refresh'] is String ? j : null;
    } on FormatException {
      return null;
    }
  }

  /// True when the stored token is an expiring one past (or within a minute
  /// of) its expiry.
  Future<bool> _expired() async {
    final at = DateTime.tryParse('${(await _refreshInfo())?['expiresAt']}');
    return at != null && DateTime.now().isAfter(at.subtract(const Duration(minutes: 1)));
  }

  /// Swaps the refresh token for a new access token (GitHub Apps with
  /// expiring user tokens). Null when there is nothing to refresh or GitHub
  /// refused.
  Future<String?> _refresh() async {
    final info = await _refreshInfo();
    if (info == null) return null;
    final r = await _postForm('/login/oauth/access_token', {
      'client_id': clientId,
      if (clientSecret.isNotEmpty) 'client_secret': clientSecret,
      'grant_type': 'refresh_token',
      'refresh_token': info['refresh']! as String,
    });
    final token = r.valueOrNull?.str('access_token');
    if (token == null) {
      _log.warning('GitHub token refresh failed: ${r.errorOrNull?.message ?? r.valueOrNull?.str('error')}');
      return null;
    }
    await _saveToken(
      token,
      refresh: r.valueOrNull!.str('refresh_token') ?? info['refresh']! as String,
      expiresIn: r.valueOrNull!.integer('expires_in'),
    );
    _log.info('GitHub token refreshed');
    return token;
  }

  /// GitHub answered 401 to a request made with [usedToken]. Signs out only
  /// when that is still the stored token and it can't be refreshed; a 401 for
  /// an old token, or a request sent without one, changes nothing.
  Future<void> handleUnauthorized(String usedToken) async {
    final String? stored;
    try {
      stored = await _store.read(SecureKeys.githubToken);
    } on Object {
      return;
    }
    if (stored != usedToken) return;
    if (await _refresh() != null) return;
    _log.warning('GitHub rejected the stored token: signing out');
    await signOut();
  }

  @override
  Future<void> signOut() async {
    await _store.delete(SecureKeys.githubToken);
    await _store.delete(SecureKeys.githubRefresh);
    _set(null);
  }
}
