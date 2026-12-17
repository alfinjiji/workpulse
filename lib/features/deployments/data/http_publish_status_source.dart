import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';
import 'store_jwt.dart';

/// Reads each publish target's newest version from where it is published:
/// GitHub releases and GHCR through the GitHub sign-in, Docker Hub, npm,
/// pub.dev and PyPI over their public JSON APIs, Google Play and App Store
/// Connect with a key from the vault (the deploy secret the target names,
/// bound for prod). Every read is a GET (Play opens an edit and deletes it
/// again); nothing is changed.
class HttpPublishStatusSource implements PublishStatusSource {
  HttpPublishStatusSource({
    required http.Client http,
    required GitHubClient github,
    required VaultRepo vault,
    required DeploySecretBindingStore bindings,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 15),
  }) : _http = http,
       _gh = github,
       _vault = vault,
       _bindings = bindings,
       _clock = clock ?? DateTime.now;

  final http.Client _http;
  final GitHubClient _gh;
  final VaultRepo _vault;
  final DeploySecretBindingStore _bindings;
  final DateTime Function() _clock;
  final Duration timeout;

  static final _log = Logger('publish-status');

  @override
  Future<List<PublishStatus>> statuses(
    Project project,
    List<PublishTarget> targets, {
    ReleaseInfo? release,
  }) => Future.wait([for (final t in targets) _safe(project, t, release)]);

  Future<PublishStatus> _safe(Project project, PublishTarget t, ReleaseInfo? release) async {
    try {
      return await _one(project, t, release).timeout(timeout);
    } on TimeoutException {
      return PublishStatus(target: t, state: PublishState.error, detail: 'Timed out');
    } on Object catch (e) {
      _log.info('${t.kind.key} ${t.label}: $e');
      return PublishStatus(target: t, state: PublishState.error, detail: _short('$e'));
    }
  }

  Future<PublishStatus> _one(Project project, PublishTarget t, ReleaseInfo? release) async =>
      switch (t.kind) {
        PublishKind.githubRelease => PublishStatus(
          target: t,
          state: release == null
              ? PublishState.missing
              : release.draft || release.prerelease
              ? PublishState.rollingOut
              : PublishState.ok,
          version: release?.tag,
          detail: release == null
              ? 'No release yet'
              : release.draft
              ? 'Draft'
              : release.prerelease
              ? 'Pre-release'
              : null,
          url: release?.url,
        ),
        PublishKind.docker => _docker(t),
        PublishKind.npm => _registry(
          t,
          Uri.parse('https://registry.npmjs.org/${t.package!.replaceAll('/', '%2F')}'),
          (j) => _str(_path(j, ['dist-tags', 'latest'])),
          Uri.parse('https://www.npmjs.com/package/${t.package}'),
          token: await _secret(project, t),
        ),
        PublishKind.pub => _registry(
          t,
          Uri.parse('https://pub.dev/api/packages/${t.package}'),
          (j) => _str(_path(j, ['latest', 'version'])),
          Uri.parse('https://pub.dev/packages/${t.package}'),
        ),
        PublishKind.pypi => _registry(
          t,
          Uri.parse('https://pypi.org/pypi/${t.package}/json'),
          (j) => _str(_path(j, ['info', 'version'])),
          Uri.parse('https://pypi.org/project/${t.package}/'),
        ),
        PublishKind.play => _play(t, await _secret(project, t)),
        PublishKind.appstore => _appStore(t, await _secret(project, t)),
      };

  /// The vault value bound to [t]'s secret for prod (null: none, or the
  /// vault is locked).
  Future<String?> _secret(Project project, PublishTarget t) async {
    final name = t.secret;
    if (name == null || !_vault.isUnlocked) return null;
    final bindings = await _bindings.watch(project.id).first;
    final b = bindings.where((b) => b.envVar == name && b.environment == VaultEnv.prod).firstOrNull;
    if (b == null) return null;
    return (await _vault.reveal(b.vaultEntryId)).valueOrNull;
  }

  PublishStatus _needs(PublishTarget t) => PublishStatus(
    target: t,
    state: PublishState.needsCredential,
    detail: _vault.isUnlocked
        ? 'Bind ${t.secret} (prod) in Settings → Pipelines'
        : 'Unlock the vault to read ${t.kind.label}',
  );

  Future<Object?> _getJson(Uri url, {Map<String, String> headers = const {}}) async {
    final res = await _http.get(url, headers: {'Accept': 'application/json', ...headers});
    if (res.statusCode == 404) throw const _NotPublished();
    if (res.statusCode == 401 || res.statusCode == 403) throw const _Denied();
    if (res.statusCode >= 400) throw StateError('${url.host} returned ${res.statusCode}');
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  Future<PublishStatus> _registry(
    PublishTarget t,
    Uri api,
    String? Function(Object? json) version,
    Uri page, {
    String? token,
  }) async {
    try {
      final v = version(
        await _getJson(api, headers: {'Authorization': ?(token == null ? null : 'Bearer $token')}),
      );
      return PublishStatus(
        target: t,
        state: v == null ? PublishState.missing : PublishState.ok,
        version: v,
        url: page,
      );
    } on _NotPublished {
      return PublishStatus(target: t, state: PublishState.missing, detail: 'Not published');
    } on _Denied {
      return t.secret == null || token == null ? _needs(t) : _error(t, 'The token was refused');
    }
  }

  Future<PublishStatus> _docker(PublishTarget t) async {
    final image = t.image!;
    final parts = image.split('/');
    final hasHost = parts.length > 2 || (parts.length == 2 && parts.first.contains('.'));
    final host = hasHost ? parts.first : 'docker.io';
    final path = hasHost ? parts.sublist(1) : parts;
    if (host == 'ghcr.io' && path.length >= 2) {
      final owner = path.first;
      final name = Uri.encodeComponent(path.sublist(1).join('/'));
      for (final scope in ['users', 'orgs']) {
        final r = await _gh.get('/$scope/$owner/packages/container/$name/versions?per_page=10');
        switch (r) {
          case Ok(value: final List<Object?> versions):
            final tag = _newestTag(versions);
            return PublishStatus(
              target: t,
              state: tag == null ? PublishState.missing : PublishState.ok,
              version: tag,
              url: Uri.parse('https://github.com/$owner/${path.last}/pkgs/container/${path.last}'),
            );
          case Err(error: NotFoundFailure()):
            continue;
          case Err(error: AuthFailure() || UnknownFailure()):
            return PublishStatus(
              target: t,
              state: PublishState.needsCredential,
              detail: 'Sign in to GitHub with read:packages to see GHCR images',
            );
          case Err(:final error):
            return _error(t, error.message);
          case Ok():
            return _error(t, 'Unexpected answer from GitHub');
        }
      }
      return PublishStatus(target: t, state: PublishState.missing, detail: 'No package $image');
    }
    if (host == 'docker.io' || host == 'index.docker.io' || host == 'registry-1.docker.io') {
      final repo = path.length == 1 ? 'library/${path.first}' : path.join('/');
      try {
        final j = await _getJson(
          Uri.parse('https://hub.docker.com/v2/repositories/$repo/tags?page_size=10&ordering=last_updated'),
        );
        final results = j is Map ? j['results'] : null;
        final tags = [
          for (final r in results is List ? results : const [])
            if (r is Map && r['name'] is String) r['name'] as String,
        ];
        final tag = tags.where((n) => n != 'latest').firstOrNull ?? tags.firstOrNull;
        return PublishStatus(
          target: t,
          state: tag == null ? PublishState.missing : PublishState.ok,
          version: tag,
          url: Uri.parse('https://hub.docker.com/r/$repo'),
        );
      } on _NotPublished {
        return PublishStatus(target: t, state: PublishState.missing, detail: 'Not on Docker Hub');
      } on _Denied {
        return _error(t, 'Docker Hub refused (private image)');
      }
    }
    return _error(t, 'Only ghcr.io and Docker Hub images are read');
  }

  /// The newest version's first tag other than `latest`.
  static String? _newestTag(List<Object?> versions) {
    for (final v in versions) {
      final tags = _path(v, ['metadata', 'container', 'tags']);
      final list = tags is List ? tags.whereType<String>().toList() : const <String>[];
      final tag = list.where((t) => t != 'latest').firstOrNull ?? list.firstOrNull;
      if (tag != null) return tag;
    }
    return null;
  }

  // --- Google Play ------------------------------------------------------------------

  static const _playApi = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications';

  Future<PublishStatus> _play(PublishTarget t, String? secret) async {
    if (secret == null) return _needs(t);
    final Map<String, Object?> account;
    try {
      account = (jsonDecode(secret) as Map).cast<String, Object?>();
    } on Object {
      return _error(t, '${t.secret} is not a service account JSON');
    }
    final email = account['client_email'], key = account['private_key'];
    if (email is! String || key is! String) return _error(t, '${t.secret} has no client_email / private_key');
    final now = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
    final assertion = rs256Jwt(
      {
        'iss': email,
        'scope': 'https://www.googleapis.com/auth/androidpublisher',
        'aud': 'https://oauth2.googleapis.com/token',
        'iat': now,
        'exp': now + 600,
      },
      key,
      keyId: account['private_key_id'] as String?,
    );
    final tokenRes = await _http.post(
      Uri.parse('https://oauth2.googleapis.com/token'),
      body: {'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer', 'assertion': assertion},
    );
    if (tokenRes.statusCode != 200) {
      return _error(t, 'Google refused the service account (${tokenRes.statusCode})');
    }
    final token = _path(jsonDecode(tokenRes.body), ['access_token']);
    if (token == null) return _error(t, 'Google sent no access token');
    final auth = {'Authorization': 'Bearer $token', 'Accept': 'application/json'};
    final pkg = t.package!;
    final editRes = await _http.post(Uri.parse('$_playApi/$pkg/edits'), headers: auth);
    if (editRes.statusCode == 403 || editRes.statusCode == 401) {
      return _error(t, 'The service account has no access to $pkg');
    }
    if (editRes.statusCode == 404) {
      return PublishStatus(target: t, state: PublishState.missing, detail: 'No app $pkg');
    }
    if (editRes.statusCode >= 400) return _error(t, 'Google Play returned ${editRes.statusCode}');
    final edit = _path(jsonDecode(editRes.body), ['id']);
    try {
      final track = t.track ?? 'production';
      final res = await _http.get(Uri.parse('$_playApi/$pkg/edits/$edit/tracks/$track'), headers: auth);
      if (res.statusCode >= 400) return _error(t, 'Google Play returned ${res.statusCode} for $track');
      return playTrackStatus(t, jsonDecode(res.body));
    } finally {
      unawaited(
        _http
            .delete(Uri.parse('$_playApi/$pkg/edits/$edit'), headers: auth)
            .catchError((_) => http.Response('', 0)),
      );
    }
  }

  // --- App Store Connect ------------------------------------------------------------

  Future<PublishStatus> _appStore(PublishTarget t, String? secret) async {
    if (secret == null) return _needs(t);
    // `issuerId:keyId:` then the .p8 PEM (on the same line or the next).
    final m = RegExp(r'^\s*([0-9a-fA-F-]+):([A-Z0-9]+):\s*(-----BEGIN[\s\S]+)$').firstMatch(secret);
    if (m == null) return _error(t, '${t.secret} must be "issuerId:keyId:" followed by the .p8 key');
    final now = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
    final jwt = es256Jwt(
      {'iss': m.group(1), 'iat': now, 'exp': now + 600, 'aud': 'appstoreconnect-v1'},
      m.group(3)!,
      keyId: m.group(2)!,
    );
    final auth = {'Authorization': 'Bearer $jwt'};
    const api = 'https://api.appstoreconnect.apple.com/v1';
    try {
      final apps = await _getJson(
        Uri.parse('$api/apps?filter[bundleId]=${Uri.encodeQueryComponent(t.bundleId!)}&limit=1'),
        headers: auth,
      );
      final id = _path(apps, ['data', 0, 'id']);
      if (id == null) {
        return PublishStatus(target: t, state: PublishState.missing, detail: 'No app ${t.bundleId}');
      }
      final versions = await _getJson(
        Uri.parse(
          '$api/apps/$id/appStoreVersions?limit=1&fields[appStoreVersions]=versionString,appStoreState',
        ),
        headers: auth,
      );
      return appStoreVersionStatus(t, versions, Uri.parse('https://appstoreconnect.apple.com/apps/$id'));
    } on _Denied {
      return _error(t, 'App Store Connect refused the key');
    } on _NotPublished {
      return PublishStatus(target: t, state: PublishState.missing, detail: 'Not found');
    }
  }

  PublishStatus _error(PublishTarget t, String why) =>
      PublishStatus(target: t, state: PublishState.error, detail: _short(why));

  static String _short(String s) => s.length > 120 ? '${s.substring(0, 117)}…' : s;
}

/// The status of a Play track from `GET …/edits/{id}/tracks/{track}`: its
/// newest release (completed, in progress with its user fraction, halted).
PublishStatus playTrackStatus(PublishTarget t, Object? track) {
  final releases = _path(track, ['releases']);
  final list = releases is List
      ? releases.whereType<Map<Object?, Object?>>().toList()
      : const <Map<Object?, Object?>>[];
  if (list.isEmpty) {
    return PublishStatus(
      target: t,
      state: PublishState.missing,
      detail: 'Nothing on ${t.track ?? 'production'}',
    );
  }
  // In progress or halted releases sit next to the completed one: show those first.
  final r = list.where((r) => r['status'] != 'completed').firstOrNull ?? list.first;
  final codes = r['versionCodes'];
  final code = codes is List && codes.isNotEmpty ? '${codes.last}' : null;
  final name = r['name'] is String ? r['name']! as String : null;
  // The release name (usually the version name) fits the board; the code is the fallback.
  final version = name ?? code;
  final fraction = r['userFraction'];
  return switch (r['status']) {
    'completed' => PublishStatus(target: t, state: PublishState.ok, version: version),
    'inProgress' => PublishStatus(
      target: t,
      state: PublishState.rollingOut,
      version: version,
      detail: fraction is num ? '${(fraction * 100).round()}% rollout' : 'Rolling out',
    ),
    'halted' => PublishStatus(
      target: t,
      state: PublishState.failed,
      version: version,
      detail: 'Rollout halted',
    ),
    _ => PublishStatus(target: t, state: PublishState.rollingOut, version: version, detail: 'Draft'),
  };
}

/// The status of an app's newest App Store version from
/// `GET /v1/apps/{id}/appStoreVersions`.
PublishStatus appStoreVersionStatus(PublishTarget t, Object? versions, Uri? url) {
  final attrs = _path(versions, ['data', 0, 'attributes']);
  if (attrs is! Map) return PublishStatus(target: t, state: PublishState.missing, detail: 'No version yet');
  final v = attrs['versionString'] as String?;
  final state = '${attrs['appStoreState'] ?? attrs['appVersionState'] ?? ''}';
  final (s, detail) = switch (state) {
    'READY_FOR_SALE' || 'READY_FOR_DISTRIBUTION' => (PublishState.ok, null),
    'WAITING_FOR_REVIEW' || 'IN_REVIEW' || 'PENDING_APPLE_RELEASE' => (PublishState.inReview, 'In review'),
    'PENDING_DEVELOPER_RELEASE' => (PublishState.rollingOut, 'Waiting for release'),
    'REJECTED' || 'METADATA_REJECTED' || 'INVALID_BINARY' => (PublishState.failed, 'Rejected'),
    'PREPARE_FOR_SUBMISSION' || 'DEVELOPER_REJECTED' => (PublishState.rollingOut, 'Not submitted'),
    _ => (PublishState.rollingOut, state.isEmpty ? null : state.toLowerCase().replaceAll('_', ' ')),
  };
  return PublishStatus(target: t, state: s, version: v, detail: detail, url: url);
}

/// [json] at [path] (keys and list indexes), as a string for scalars.
String? _str(Object? v) => v is String ? v : null;

Object? _path(Object? json, List<Object> path) {
  Object? v = json;
  for (final k in path) {
    if (k is int && v is List && k < v.length) {
      v = v[k];
    } else if (k is String && v is Map) {
      v = v[k];
    } else {
      return null;
    }
  }
  return v is num || v is bool ? '$v' : v;
}

class _NotPublished implements Exception {
  const _NotPublished();
}

class _Denied implements Exception {
  const _Denied();
}
