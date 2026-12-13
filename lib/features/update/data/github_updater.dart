import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

/// The version baked in by the release build (`--dart-define=WORKPULSE_VERSION=1.0.0`).
const kAppVersion = String.fromEnvironment('WORKPULSE_VERSION', defaultValue: '0.1.0');

/// Where releases are published.
const kReleaseRepo = 'alfinjiji/workpulse';

/// The release page for [version], where its `.deb` is downloaded.
Uri releasePage(String version) => Uri.parse('https://github.com/$kReleaseRepo/releases/tag/v$version');

/// How this process was installed: the `.deb` puts the bundle under
/// `/opt/workpulse`, Android runs the APK; anything else is a development build.
InstallKind detectInstallKind({String? executable, bool? android}) {
  if (android ?? Platform.isAndroid) return InstallKind.apk;
  final exe = executable ?? Platform.resolvedExecutable;
  if (exe.startsWith('/opt/workpulse/') || exe.startsWith('/usr/')) return InstallKind.deb;
  return InstallKind.dev;
}

/// Runs a program and waits for it (injected in tests).
typedef RunProcess = Future<ProcessResult> Function(String executable, List<String> arguments);

/// Checks GitHub Releases for a version newer than the running one, then
/// installs it: downloads the release's `.deb`, checks it against
/// `SHA256SUMS`, and runs `apt-get install` through `pkexec`, which shows the
/// system's administrator password prompt.
///
/// The repository is private, so requests carry the GitHub sign-in token (it
/// has `repo` scope); without it GitHub answers 404. Files come through the
/// API's asset endpoint, which redirects to a signed storage URL.
class GitHubUpdater implements Updater {
  GitHubUpdater({
    required http.Client http,
    this.currentVersion = kAppVersion,
    InstallKind? installKind,
    Uri? api,
    Future<String?> Function()? token,
    Future<Directory> Function()? downloadDir,
    RunProcess? run,
    Future<void> Function()? relaunch,
  }) : _http = http,
       _downloadDir = downloadDir ?? (() => Directory.systemTemp.createTemp('workpulse-update-')),
       _run = run ?? Process.run,
       _relaunch = relaunch ?? _defaultRelaunch,
       _token = token ?? _noToken,
       installKind = installKind ?? detectInstallKind(),
       _api = api ?? Uri.parse('https://api.github.com');

  final http.Client _http;
  final Uri _api;
  final Future<String?> Function() _token;
  final Future<Directory> Function() _downloadDir;
  final RunProcess _run;
  final Future<void> Function() _relaunch;
  static final _log = Logger('updater');

  @override
  final String currentVersion;

  @override
  final InstallKind installKind;

  static Future<String?> _noToken() async => null;

  /// Verified `.deb` files by version, waiting for [install].
  final _downloaded = <String, String>{};

  Future<Map<String, String>> _headers({String accept = 'application/vnd.github+json'}) async {
    final token = await _token();
    return {
      'Accept': accept,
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

  /// GET for a release asset. The API answers with a redirect to a signed
  /// storage URL, which must be fetched without the GitHub token.
  Future<http.StreamedResponse> _asset(Uri url) async {
    final first = http.Request('GET', url)
      ..followRedirects = false
      ..headers.addAll(await _headers(accept: 'application/octet-stream'));
    final res = await _http.send(first);
    final location = res.headers['location'];
    if (res.statusCode >= 300 && res.statusCode < 400 && location != null) {
      await res.stream.drain<void>();
      return _http.send(http.Request('GET', url.resolve(location))..headers['User-Agent'] = 'WorkPulse');
    }
    return res;
  }

  @override
  Stream<double> download(Release release) {
    final out = StreamController<double>();
    unawaited(
      _download(release, out.add).then(
        (_) => out.close(),
        onError: (Object e, StackTrace st) {
          _log.warning('Update download failed: $e');
          out.addError(e is AppFailure ? e : UnknownFailure('$e'), st);
          return out.close();
        },
      ),
    );
    return out.stream;
  }

  Future<void> _download(Release release, void Function(double) progress) async {
    if (installKind != InstallKind.deb) {
      throw const UnknownFailure('Development build: install a release package to update.');
    }
    final name = debAssetName(release.version);
    final asset = release.assetUrl;
    final sumsUrl = release.checksumUrl;
    if (asset == null || sumsUrl == null) {
      throw UnknownFailure('Release ${release.version} has no $name or $kChecksumAsset');
    }

    final sumsRes = await _asset(sumsUrl);
    final sums = await sumsRes.stream.bytesToString();
    if (sumsRes.statusCode != 200) throw NetworkFailure('$kChecksumAsset: HTTP ${sumsRes.statusCode}');

    final res = await _asset(asset);
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw NetworkFailure('$name: HTTP ${res.statusCode}');
    }
    final total = res.contentLength ?? release.sizeBytes;
    final dir = await _downloadDir();
    final file = File(p.join(dir.path, name));
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) progress((received / total).clamp(0, 0.99));
      }
      await sink.close();
    } catch (_) {
      await sink.close().catchError((_) {});
      await _delete(file);
      rethrow;
    }

    final digest = await sha256Hex(file.openRead());
    if (verifySha256Sums(sums: sums, fileName: name, digestHex: digest) case Err(:final error)) {
      await _delete(file);
      throw error;
    }
    _downloaded[release.version] = file.path;
    progress(1);
  }

  @override
  Future<void> install(Release release) async {
    final path = _downloaded[release.version];
    if (path == null) throw const UnknownFailure('Download the update first');
    _log.info('Installing ${release.version} from $path');
    final ProcessResult result;
    try {
      // pkexec shows the desktop's password prompt and runs apt as root.
      result = await _run('pkexec', [
        '/usr/bin/env',
        'DEBIAN_FRONTEND=noninteractive',
        'apt-get',
        'install',
        '-y',
        '--allow-downgrades',
        path,
      ]);
    } on ProcessException {
      throw UnknownFailure(
        'pkexec is not available. Install it yourself: ${aptInstallCommand(release.version)}',
      );
    }
    switch (result.exitCode) {
      case 0:
        _downloaded.remove(release.version);
        await _delete(File(path));
        _log.info('Installed ${release.version}');
      case 126:
        throw const AuthFailure('Update cancelled: the password prompt was closed.');
      case 127:
        throw const AuthFailure('Update not authorised: the administrator password was not accepted.');
      default:
        final detail = '${result.stderr}'.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull;
        throw UnknownFailure('apt could not install the update${detail == null ? '' : ': $detail'}');
    }
  }

  @override
  Future<void> restart() => _relaunch();

  static Future<void> _delete(File f) async {
    try {
      await f.delete();
    } on FileSystemException {
      // already gone
    }
  }

  /// Starts the installed binary (apt replaced it in place) and quits.
  static Future<void> _defaultRelaunch() async {
    const installed = '/opt/workpulse/workpulse';
    final exe = File(installed).existsSync() ? installed : Platform.resolvedExecutable;
    await Process.start(exe, const [], mode: ProcessStartMode.detached);
    exit(0);
  }
}
