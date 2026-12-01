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

/// How this process was installed: `$APPIMAGE` is set by the AppImage
/// runtime; the `.deb` puts the bundle under `/opt/workpulse`.
InstallKind detectInstallKind({Map<String, String>? env, String? executable}) {
  final e = env ?? Platform.environment;
  if ((e['APPIMAGE'] ?? '').isNotEmpty) return InstallKind.appImage;
  final exe = executable ?? Platform.resolvedExecutable;
  if (exe.startsWith('/opt/workpulse/') || exe.startsWith('/usr/')) return InstallKind.deb;
  return InstallKind.dev;
}

/// Checks GitHub Releases for a newer version and, for AppImage installs,
/// downloads it next to the running file, verifies it against `SHA256SUMS`,
/// and swaps it in with a rename (the running copy stays mapped until exit).
class GitHubUpdater implements Updater {
  GitHubUpdater({
    required http.Client http,
    this.currentVersion = kAppVersion,
    InstallKind? installKind,
    String? appImagePath,
    Uri? api,
    Future<void> Function(String path)? relaunch,
  }) : _http = http,
       installKind = installKind ?? detectInstallKind(),
       _appImage = appImagePath ?? Platform.environment['APPIMAGE'],
       _api = api ?? Uri.parse('https://api.github.com'),
       _relaunch = relaunch ?? _defaultRelaunch;

  final http.Client _http;
  final String? _appImage;
  final Uri _api;
  final Future<void> Function(String path) _relaunch;
  static final _log = Logger('updater');

  @override
  final String currentVersion;

  @override
  final InstallKind installKind;

  /// The verified download waiting to replace [_appImage].
  String? _staged;

  static const _headers = {
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'WorkPulse',
    'X-GitHub-Api-Version': '2022-11-28',
  };

  @override
  Future<Release?> latest({bool prerelease = false}) async {
    // `/releases/latest` never returns a pre-release, so list when they are wanted.
    final path = prerelease
        ? '/repos/$kReleaseRepo/releases?per_page=30'
        : '/repos/$kReleaseRepo/releases/latest';
    final res = await _http.get(_api.resolve(path), headers: _headers).timeout(const Duration(seconds: 20));
    if (res.statusCode == 404) return null; // nothing published yet
    if (res.statusCode == 403 || res.statusCode == 429) {
      throw const NetworkFailure('GitHub rate limit reached; the next check retries');
    }
    if (res.statusCode != 200) throw NetworkFailure('GitHub releases: HTTP ${res.statusCode}');
    final json = jsonDecode(res.body);
    final page = json is List ? json.whereType<Map<String, Object?>>() : [json as Map<String, Object?>];
    final r = newestRelease(page, current: currentVersion, kind: installKind, prerelease: prerelease);
    _log.info('Latest release: ${r?.version ?? 'none newer than $currentVersion'}');
    return r;
  }

  @override
  Stream<double> download(Release release) {
    final out = StreamController<double>();
    unawaited(
      _download(release, out.add).then(
        (_) => out.close(),
        onError: (Object e, StackTrace st) {
          _log.warning('Update download failed: $e');
          out.addError(e is AppFailure ? e.message : e, st);
          return out.close();
        },
      ),
    );
    return out.stream;
  }

  Future<void> _download(Release release, void Function(double) progress) async {
    final target = _appImage;
    final name = assetNameFor(installKind, release.version);
    if (installKind != InstallKind.appImage || target == null || name == null) {
      throw const UnknownFailure('Only the AppImage updates itself. Download the new version from GitHub.');
    }
    final asset = release.assetUrl;
    final sumsUrl = release.checksumUrl;
    if (asset == null || sumsUrl == null) {
      throw UnknownFailure('Release ${release.version} has no $name or $kChecksumAsset');
    }

    final sums = await _http.get(sumsUrl, headers: {'User-Agent': 'WorkPulse'});
    if (sums.statusCode != 200) throw NetworkFailure('$kChecksumAsset: HTTP ${sums.statusCode}');

    // Same directory as the running file so the final rename is atomic.
    final dir = p.dirname(target);
    final part = File(p.join(dir, '.workpulse-${release.version}.part'));
    final req = http.Request('GET', asset)..headers['User-Agent'] = 'WorkPulse';
    final res = await _http.send(req);
    if (res.statusCode != 200) throw NetworkFailure('$name: HTTP ${res.statusCode}');
    final total = res.contentLength ?? release.sizeBytes;

    IOSink sink;
    try {
      sink = part.openWrite();
    } on FileSystemException catch (e) {
      throw UnknownFailure("Can't write to $dir (${e.osError?.message ?? e.message})");
    }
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
      await _delete(part);
      rethrow;
    }

    final digest = await sha256Hex(part.openRead());
    if (verifySha256Sums(sums: sums.body, fileName: name, digestHex: digest) case Err(:final error)) {
      await _delete(part);
      throw error;
    }
    final chmod = await Process.run('chmod', ['755', part.path]);
    if (chmod.exitCode != 0) throw UnknownFailure('chmod failed: ${chmod.stderr}');
    _staged = part.path;
    progress(1);
  }

  @override
  Future<void> install({bool restart = true}) async {
    final staged = _staged;
    final target = _appImage;
    if (staged == null || target == null) throw const UnknownFailure('Nothing downloaded to install');
    await File(staged).rename(target);
    _staged = null;
    _log.info('Installed update over $target (restart: $restart)');
    if (restart) await _relaunch(target);
  }

  static Future<void> _delete(File f) async {
    try {
      await f.delete();
    } on FileSystemException {
      // already gone
    }
  }

  static Future<void> _defaultRelaunch(String path) async {
    await Process.start(path, const [], mode: ProcessStartMode.detached);
    exit(0);
  }
}
