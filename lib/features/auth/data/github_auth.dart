import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';
import '../../../core/secure_storage.dart';

/// Sign in with GitHub through the OAuth device flow, or with a personal
/// access token. The token lives only in the system keyring.
class GitHubDeviceFlowAuth implements GitHubAuth {
  GitHubDeviceFlowAuth({
    required this.clientId,
    required http.Client http,
    required SecureStore store,
    required GitHubClient api,
    Uri? web,
    Future<void> Function(Duration)? sleep,
  }) : _http = http,
       _store = store,
       _api = api,
       _web = web ?? Uri.parse('https://github.com'),
       _sleep = sleep ?? Future<void>.delayed;

  /// From `--dart-define=GITHUB_CLIENT_ID=...` (an OAuth App with Device Flow on).
  final String clientId;
  final http.Client _http;
  final SecureStore _store;
  final GitHubClient _api;
  final Uri _web;
  final Future<void> Function(Duration) _sleep;
  static const scopes = 'repo project read:org';

  final _account = StreamController<GitHubAccount?>.broadcast();
  GitHubAccount? _current;
  bool _loaded = false;
  final _cancelled = <String>{};

  @override
  Stream<GitHubAccount?> watchAccount() async* {
    if (!_loaded) {
      _loaded = true;
      final token = await _store.read(SecureKeys.githubToken);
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
          if (token != null) return _adopt(token);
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

  Future<AppResult<GitHubAccount>> _adopt(String token) async {
    if (token.isEmpty) return const Err(AuthFailure('Paste a token first'));
    final me = await _fetchUser(token);
    if (me case Ok(:final value)) {
      await _store.write(SecureKeys.githubToken, token);
      _set(value);
    }
    return me;
  }

  @override
  Future<void> signOut() async {
    await _store.delete(SecureKeys.githubToken);
    _set(null);
  }
}
