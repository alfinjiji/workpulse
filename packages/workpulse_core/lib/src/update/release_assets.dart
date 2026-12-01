import 'dart:async';

import 'package:cryptography/cryptography.dart';

import '../failures.dart';
import '../models/release.dart';
import '../result.dart';

/// How this copy of WorkPulse was installed, which decides how it updates.
enum InstallKind {
  /// Runs from an AppImage (`$APPIMAGE` is set): replace the file and restart.
  appImage,

  /// Installed from the `.deb`: the package manager owns the files, so the
  /// update opens the download instead.
  deb,

  /// A development build: show the release, but never touch the binary.
  dev,
}

/// The asset file name a release ships for [kind] (null for [InstallKind.dev]).
String? assetNameFor(InstallKind kind, String version) => switch (kind) {
  InstallKind.appImage => 'workpulse-$version-x86_64.AppImage',
  InstallKind.deb => 'workpulse_${version}_amd64.deb',
  InstallKind.dev => null,
};

/// The checksum file the release workflow writes next to the binaries.
const kChecksumAsset = 'SHA256SUMS';

/// One entry of `GET /repos/{owner}/{repo}/releases` → [Release], with the
/// download that fits [kind]. Drafts and tags that are not versions give null.
Release? releaseFromGitHub(Map<String, Object?> json, InstallKind kind) {
  if (json['draft'] == true) return null;
  final tag = json['tag_name'];
  if (tag is! String || !_versionTag.hasMatch(tag)) return null;
  final version = tag.startsWith('v') ? tag.substring(1) : tag;
  final assets = (json['assets'] as List? ?? const []).whereType<Map<String, Object?>>();
  Map<String, Object?>? named(String? name) =>
      name == null ? null : assets.where((a) => a['name'] == name).firstOrNull;
  final binary = named(assetNameFor(kind, version));
  final sums = named(kChecksumAsset);
  // The API asset URL works for private repositories (with a token and
  // `Accept: application/octet-stream`); the browser link does not.
  Uri? url(Map<String, Object?>? a) => switch (a?['url'] ?? a?['browser_download_url']) {
    final String s => Uri.tryParse(s),
    _ => null,
  };
  return Release(
    version: version,
    notes: (json['body'] as String? ?? '').trim(),
    publishedAt:
        DateTime.tryParse(json['published_at'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
    prerelease: json['prerelease'] == true,
    assetUrl: url(binary),
    checksumUrl: url(sums),
    sizeBytes: (binary?['size'] as num?)?.toInt() ?? 0,
  );
}

final _versionTag = RegExp(r'^v?\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$');

/// The newest release in [releases] (a `/releases` page), skipping
/// pre-releases unless [prerelease], that is newer than [current].
Release? newestRelease(
  Iterable<Map<String, Object?>> releases, {
  required String current,
  required InstallKind kind,
  bool prerelease = false,
}) {
  Release? best;
  for (final json in releases) {
    final r = releaseFromGitHub(json, kind);
    if (r == null || (r.prerelease && !prerelease)) continue;
    if (best == null || compareVersions(r.version, best.version) > 0) best = r;
  }
  return best != null && compareVersions(best.version, current) > 0 ? best : null;
}

/// `sha256sum` output (`<hex>  <name>` or `<hex> *<name>`) → name → hex.
Map<String, String> parseSha256Sums(String text) {
  final out = <String, String>{};
  for (final line in text.split('\n')) {
    final m = _sumLine.firstMatch(line.trim());
    if (m != null) out[m.group(2)!] = m.group(1)!.toLowerCase();
  }
  return out;
}

final _sumLine = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$');

/// SHA-256 of a byte stream, as lowercase hex.
Future<String> sha256Hex(Stream<List<int>> bytes) async {
  final sink = Sha256().newHashSink();
  await for (final chunk in bytes) {
    sink.add(chunk);
  }
  sink.close();
  final hash = await sink.hash();
  return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Checks [digestHex] against the [fileName] line of a `SHA256SUMS` file.
AppResult<void> verifySha256Sums({
  required String sums,
  required String fileName,
  required String digestHex,
}) {
  final expected = parseSha256Sums(sums)[fileName];
  if (expected == null) return Err(UnknownFailure('$fileName is not listed in $kChecksumAsset'));
  if (expected != digestHex.toLowerCase()) {
    return Err(
      UnknownFailure('Checksum mismatch for $fileName: the download is corrupt or was tampered with'),
    );
  }
  return const Ok(null);
}
