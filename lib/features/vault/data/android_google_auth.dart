import 'dart:async';
import 'dart:convert';

import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/secure_storage.dart';
import 'google_auth.dart';

final _log = Logger('google.android');

/// What to tell the user when Android Google sign-in fails.
String googleSignInError(Object e) {
  final text = '$e';
  if (e is GoogleSignInException && e.code == GoogleSignInExceptionCode.canceled) {
    return 'Google sign-in was cancelled';
  }
  // The Google Cloud project has no Android OAuth client for this app's
  // package and signing key (status 8 UNREGISTERED_ON_API_CONSOLE, or 10).
  if (text.contains('UNREGISTERED_ON_API_CONSOLE') ||
      text.contains('DEVELOPER_ERROR') ||
      text.contains('[10]')) {
    return "Google sign-in isn't set up for this app yet. In Google Cloud, add an Android OAuth client "
        'for dev.workpulse.workpulse with the SHA-1 of the key that signed this APK '
        '(docs/android/README.md, "Google sign-in setup"). Google is optional: the vault, notes '
        'and settings sync through GitHub without it.';
  }
  return 'Google sign-in failed: $text';
}

/// Gets an access token for [scopes]: for [email] when known, showing the
/// system account and consent sheet only when [prompt] is set. Null when
/// access was never granted and [prompt] is false.
typedef GoogleTokenSource = Future<String?> Function({
  required List<String> scopes,
  String? email,
  required bool prompt,
});

/// Google on Android: the system's authorization sheet (Play services) with
/// the same scopes as the desktop. The Android OAuth client in the same Cloud
/// project is matched by package name and signing key, so there is nothing to
/// build in; Drive's app data is shared with the desktop through that project.
///
/// The account's email (from `userinfo.email`) is kept with the granted
/// scopes, so later tokens come silently, also in the background check.
class AndroidGoogleAuth implements GoogleAccount {
  AndroidGoogleAuth({
    required http.Client http,
    required SecureStore store,
    GoogleTokenSource? tokens,
    Future<void> Function(String token)? clearToken,
    DateTime Function()? clock,
  }) : _http = http,
       _store = store,
       _tokens = tokens ?? _platformTokens,
       _clear = clearToken ?? _platformClear,
       _now = clock ?? DateTime.now;

  static const emailScope = 'https://www.googleapis.com/auth/userinfo.email';
  static const scopes = [...GoogleAuth.scopes, emailScope];

  /// Tokens last an hour; take a fresh one a little before that.
  static const tokenLife = Duration(minutes: 50);

  final http.Client _http;
  final SecureStore _store;
  final GoogleTokenSource _tokens;
  final Future<void> Function(String) _clear;
  final DateTime Function() _now;
  final _connected = ValueStream<bool>(false);
  Future<void>? _restoring;
  _Grant? _grant;
  String? _token;
  DateTime? _tokenAt;

  @override
  bool get configured => true;

  @override
  Stream<bool> watchConnected() async* {
    await (_restoring ??= _restore());
    yield* _connected.stream;
  }

  Future<void> _restore() async {
    final raw = await _store.read(SecureKeys.googleToken);
    if (raw == null) return;
    try {
      _grant = _Grant.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      _connected.value = true;
    } on Object catch (e) {
      _log.warning('stored Google grant unreadable: $e');
      await _store.delete(SecureKeys.googleToken);
    }
  }

  @override
  Future<AppResult<void>> connect() async {
    try {
      final token = await _tokens(scopes: scopes, email: null, prompt: true);
      if (token == null) return const Err(AuthFailure('Google access was not granted'));
      final email = await _email(token);
      final grant = _Grant(email: email, scopes: scopes);
      await _store.write(SecureKeys.googleToken, jsonEncode(grant.toJson()));
      _grant = grant;
      _remember(token);
      _connected.value = true;
      return const Ok(null);
    } on Object catch (e) {
      _log.warning('Google sign-in failed: $e');
      return Err(AuthFailure(googleSignInError(e)));
    }
  }

  /// The account the grant is for, so refreshes pick the same one.
  Future<String?> _email(String token) async {
    try {
      final r = await _http.get(
        Uri.https('www.googleapis.com', '/oauth2/v3/userinfo'),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (r.statusCode != 200) return null;
      return (jsonDecode(r.body) as Map<String, dynamic>)['email'] as String?;
    } on Object catch (e) {
      _log.warning('Google account email unavailable: $e');
      return null;
    }
  }

  @override
  Future<void> disconnect() async {
    final token = _token;
    _grant = null;
    _token = null;
    _tokenAt = null;
    _connected.value = false;
    await _store.delete(SecureKeys.googleToken);
    if (token != null) {
      try {
        await _clear(token);
        await _http.post(Uri.https('oauth2.googleapis.com', '/revoke', {'token': token}));
      } on Object {
        // Best effort: the grant is already gone from this device.
      }
    }
  }

  @override
  Future<bool> hasScope(String scope) async {
    await (_restoring ??= _restore());
    return _grant?.scopes.contains(scope) ?? false;
  }

  @override
  Future<http.Client> client() async {
    await (_restoring ??= _restore());
    if (_grant == null) throw const AuthFailure('Connect Google in Settings → Accounts to use the vault');
    return _BearerClient(this, _http);
  }

  void _remember(String token) {
    _token = token;
    _tokenAt = _now();
  }

  /// A current token, silently; [fresh] drops the cached one first (after a 401).
  Future<String> _accessToken({bool fresh = false}) async {
    final grant = _grant ?? (throw const AuthFailure('Google is not connected'));
    if (fresh && _token != null) {
      try {
        await _clear(_token!);
      } on Object {
        // The next token is fetched either way.
      }
      _token = null;
    }
    final at = _tokenAt;
    if (_token != null && at != null && _now().difference(at) < tokenLife) return _token!;
    final token = await _tokens(scopes: grant.scopes, email: grant.email, prompt: false);
    if (token == null) {
      throw const AuthFailure('Google access was removed. Reconnect Google in Settings → Accounts');
    }
    _remember(token);
    return token;
  }

  static bool _initialised = false;

  static Future<String?> _platformTokens({
    required List<String> scopes,
    String? email,
    required bool prompt,
  }) async {
    final platform = GoogleSignInPlatform.instance;
    if (!_initialised) {
      await platform.init(const InitParameters());
      _initialised = true;
    }
    final data = await platform.clientAuthorizationTokensForScopes(
      ClientAuthorizationTokensForScopesParameters(
        request: AuthorizationRequestDetails(
          scopes: scopes,
          userId: null,
          email: email,
          promptIfUnauthorized: prompt,
        ),
      ),
    );
    return data?.accessToken;
  }

  static Future<void> _platformClear(String token) => GoogleSignInPlatform.instance.clearAuthorizationToken(
    ClearAuthorizationTokenParams(accessToken: token),
  );
}

class _Grant {
  const _Grant({required this.email, required this.scopes});

  factory _Grant.fromJson(Map<String, dynamic> json) => _Grant(
    email: json['email'] as String?,
    scopes: [for (final s in json['scopes'] as List<dynamic>) s as String],
  );

  final String? email;
  final List<String> scopes;

  Map<String, dynamic> toJson() => {'kind': 'android', 'email': email, 'scopes': scopes};
}

/// Adds the bearer token; on a 401 takes a fresh token and tries once more.
class _BearerClient extends http.BaseClient {
  _BearerClient(this._auth, this._inner);

  final AndroidGoogleAuth _auth;
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    Future<http.StreamedResponse> attempt(String token) {
      final copy = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..headers['Authorization'] = 'Bearer $token'
        ..followRedirects = request.followRedirects
        ..bodyBytes = body;
      return _inner.send(copy);
    }

    final first = await attempt(await _auth._accessToken());
    if (first.statusCode != 401) return first;
    await first.stream.drain<void>();
    return attempt(await _auth._accessToken(fresh: true));
  }

  @override
  void close() {}
}
