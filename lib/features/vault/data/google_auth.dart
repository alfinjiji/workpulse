import 'dart:async';
import 'dart:convert';

import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/secure_storage.dart';

final _log = Logger('google');

/// A connected Google account with the vault and app-data scopes. Desktop
/// uses [GoogleAuth] (browser, loopback); Android uses `AndroidGoogleAuth`.
abstract interface class GoogleAccount {
  /// Whether this build can sign in at all.
  bool get configured;

  /// Emits nothing until the saved grant has been restored.
  Stream<bool> watchConnected();

  /// Asks the user for access (browser or the system account sheet).
  Future<AppResult<void>> connect();

  /// Forgets (and revokes) the grant.
  Future<void> disconnect();

  /// Whether the grant includes [scope].
  Future<bool> hasScope(String scope);

  /// An authorised client, or an [AuthFailure] when not connected.
  Future<http.Client> client();
}

/// Google sign-in: the installed-app loopback flow with two narrow scopes,
/// `drive.file` (the vault Sheet: only files WorkPulse created) and
/// `drive.appdata` (the hidden notes sync file). The refresh token is kept in
/// the system keyring.
class GoogleAuth implements GoogleAccount {
  GoogleAuth({
    required String clientId,
    required String clientSecret,
    required http.Client http,
    required SecureStore store,
    required Future<void> Function(Uri) openBrowser,
  }) : _id = ClientId(clientId, clientSecret.isEmpty ? null : clientSecret),
       // googleapis_auth closes the base client when its auth client is
       // closed (on reconnect and disconnect). The base is the app-wide
       // client GitHub and the updater also use, so it must stay open.
       _http = _KeepOpen(http),
       _store = store,
       _open = openBrowser;

  static const driveFile = 'https://www.googleapis.com/auth/drive.file';
  static const driveAppData = 'https://www.googleapis.com/auth/drive.appdata';
  static const scopes = [driveFile, driveAppData];

  final ClientId _id;
  final http.Client _http;
  final SecureStore _store;
  final Future<void> Function(Uri) _open;
  final _connected = ValueStream<bool>(false);
  AutoRefreshingAuthClient? _client;
  Future<void>? _restoring;

  @override
  bool get configured => _id.identifier.isNotEmpty;

  /// Emits nothing until the saved token has been restored, so the UI never
  /// shows "Connect" for an account that is already connected.
  @override
  Stream<bool> watchConnected() async* {
    await (_restoring ??= _restore());
    yield* _connected.stream;
  }

  Future<void> _restore() async {
    final raw = await _store.read(SecureKeys.googleToken);
    if (raw == null) return;
    try {
      _use(AccessCredentials.fromJson(jsonDecode(raw) as Map<String, dynamic>));
    } on Object catch (e) {
      _log.warning('stored Google token unreadable: $e');
      await _store.delete(SecureKeys.googleToken);
    }
  }

  /// Opens the consent page in the browser and waits for the redirect.
  @override
  Future<AppResult<void>> connect() async {
    if (!configured) {
      return const Err(AuthFailure('Google sign-in is not configured (build with GOOGLE_CLIENT_ID)'));
    }
    try {
      final creds = await obtainAccessCredentialsViaUserConsent(_id, scopes, _http, (url) {
        unawaited(_open(Uri.parse(url)));
      });
      await _save(creds);
      _use(creds);
      return const Ok(null);
    } on Object catch (e) {
      return Err(AuthFailure('Google sign-in failed: $e'));
    }
  }

  /// Forgets (and revokes) the token. The Sheet itself is kept.
  @override
  Future<void> disconnect() async {
    final token = _client?.credentials.refreshToken ?? _client?.credentials.accessToken.data;
    _client?.close();
    _client = null;
    _connected.value = false;
    await _store.delete(SecureKeys.googleToken);
    if (token != null) {
      try {
        await _http.post(Uri.https('oauth2.googleapis.com', '/revoke', {'token': token}));
      } on Object {
        // Best effort: the token is already gone from this device.
      }
    }
  }

  /// Whether the current grant includes [scope]. A connection made before
  /// notes sync existed lacks `drive.appdata` until the user reconnects.
  @override
  Future<bool> hasScope(String scope) async {
    await (_restoring ??= _restore());
    return _client?.credentials.scopes.contains(scope) ?? false;
  }

  /// An authorised client, or an [AuthFailure] when not connected.
  @override
  Future<http.Client> client() async {
    await (_restoring ??= _restore());
    return _client ?? (throw const AuthFailure('Connect Google in Settings → Accounts to use the vault'));
  }

  void _use(AccessCredentials creds) {
    _client?.close();
    final c = autoRefreshingClient(_id, creds, _http);
    c.credentialUpdates.listen(_save);
    _client = c;
    _connected.value = true;
  }

  Future<void> _save(AccessCredentials c) => _store.write(SecureKeys.googleToken, jsonEncode(c.toJson()));
}

/// Forwards requests to [_inner] but ignores [close], so closing an auth
/// client built on it cannot close the shared app client.
class _KeepOpen extends http.BaseClient {
  _KeepOpen(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _inner.send(request);

  @override
  void close() {}
}
