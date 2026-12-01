import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// The version baked in by the release build (`--dart-define=WORKPULSE_VERSION=1.0.0`).
const kAppVersion = String.fromEnvironment('WORKPULSE_VERSION', defaultValue: '0.1.0');

/// Where releases are published.
const kReleaseRepo = 'alfinjiji/workpulse';

/// The release page for [version], where its `.deb` is downloaded.
Uri releasePage(String version) => Uri.parse('https://github.com/$kReleaseRepo/releases/tag/v$version');

/// How this process was installed: the `.deb` puts the bundle under
/// `/opt/workpulse`; anything else is a development build.
InstallKind detectInstallKind({String? executable}) {
  final exe = executable ?? Platform.resolvedExecutable;
  if (exe.startsWith('/opt/workpulse/') || exe.startsWith('/usr/')) return InstallKind.deb;
  return InstallKind.dev;
}

/// Checks GitHub Releases for a version newer than the running one. The
/// update itself is installed with apt from the release's `.deb`.
///
/// The repository is private, so requests carry the GitHub sign-in token (it
/// has `repo` scope); without it GitHub answers 404.
class GitHubUpdater implements Updater {
  GitHubUpdater({
    required http.Client http,
    this.currentVersion = kAppVersion,
    InstallKind? installKind,
    Uri? api,
    Future<String?> Function()? token,
  }) : _http = http,
       _token = token ?? _noToken,
       installKind = installKind ?? detectInstallKind(),
       _api = api ?? Uri.parse('https://api.github.com');

  final http.Client _http;
  final Uri _api;
  final Future<String?> Function() _token;
  static final _log = Logger('updater');

  @override
  final String currentVersion;

  @override
  final InstallKind installKind;

  static Future<String?> _noToken() async => null;

  Future<Map<String, String>> _headers() async {
    final token = await _token();
    return {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'WorkPulse',
      'X-GitHub-Api-Version': '2022-11-28',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  @override
  Future<Release?> latest({bool prerelease = false}) async {
    // `/releases/latest` never returns a pre-release, so list when they are wanted.
    final path = prerelease
        ? '/repos/$kReleaseRepo/releases?per_page=30'
        : '/repos/$kReleaseRepo/releases/latest';
    final headers = await _headers();
    final signedIn = headers.containsKey('Authorization');
    final res = await _http.get(_api.resolve(path), headers: headers).timeout(const Duration(seconds: 20));
    if (res.statusCode == 401) {
      throw const AuthFailure('GitHub sign-in expired. Sign in again to check for updates.');
    }
    // A private repository answers 404 to anyone without access.
    if (res.statusCode == 404 && !signedIn) {
      throw const AuthFailure('Sign in to GitHub to check for updates.');
    }
    if (res.statusCode == 404) return null; // nothing published yet
    if (res.statusCode == 403 || res.statusCode == 429) {
      throw const NetworkFailure('GitHub rate limit reached; the next check retries');
    }
    if (res.statusCode != 200) throw NetworkFailure('GitHub releases: HTTP ${res.statusCode}');
    final json = jsonDecode(res.body);
    final page = json is List ? json.whereType<Map<String, Object?>>() : [json as Map<String, Object?>];
    final r = newestRelease(page, current: currentVersion, prerelease: prerelease);
    _log.info('Latest release: ${r?.version ?? 'none newer than $currentVersion'}');
    return r;
  }
}
