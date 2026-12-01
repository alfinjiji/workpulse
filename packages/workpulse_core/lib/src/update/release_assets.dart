import '../models/release.dart';

/// How this copy of WorkPulse was installed.
enum InstallKind {
  /// Installed from the `.deb` with apt: updates are installed the same way.
  deb,

  /// A development build: show new releases, nothing to install.
  dev,
}

/// The package a release ships: `workpulse_<version>_amd64.deb`.
String debAssetName(String version) => 'workpulse_${version}_amd64.deb';

/// The command that installs [version] once its `.deb` is downloaded.
String aptInstallCommand(String version) => 'sudo apt install ./${debAssetName(version)}';

/// The checksum file the release workflow writes next to the package.
const kChecksumAsset = 'SHA256SUMS';

/// One entry of `GET /repos/{owner}/{repo}/releases` → [Release], with its
/// `.deb`. Drafts and tags that are not versions give null.
Release? releaseFromGitHub(Map<String, Object?> json) {
  if (json['draft'] == true) return null;
  final tag = json['tag_name'];
  if (tag is! String || !_versionTag.hasMatch(tag)) return null;
  final version = tag.startsWith('v') ? tag.substring(1) : tag;
  final assets = (json['assets'] as List? ?? const []).whereType<Map<String, Object?>>();
  Map<String, Object?>? named(String name) => assets.where((a) => a['name'] == name).firstOrNull;
  final deb = named(debAssetName(version));
  final sums = named(kChecksumAsset);
  Uri? url(Map<String, Object?>? a) => switch (a?['browser_download_url']) {
    final String s => Uri.tryParse(s),
    _ => null,
  };
  return Release(
    version: version,
    notes: (json['body'] as String? ?? '').trim(),
    publishedAt:
        DateTime.tryParse(json['published_at'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
    prerelease: json['prerelease'] == true,
    assetUrl: url(deb),
    checksumUrl: url(sums),
    sizeBytes: (deb?['size'] as num?)?.toInt() ?? 0,
  );
}

final _versionTag = RegExp(r'^v?\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$');

/// The newest release in [releases] (a `/releases` page), skipping
/// pre-releases unless [prerelease], that is newer than [current].
Release? newestRelease(
  Iterable<Map<String, Object?>> releases, {
  required String current,
  bool prerelease = false,
}) {
  Release? best;
  for (final json in releases) {
    final r = releaseFromGitHub(json);
    if (r == null || (r.prerelease && !prerelease)) continue;
    if (best == null || compareVersions(r.version, best.version) > 0) best = r;
  }
  return best != null && compareVersions(best.version, current) > 0 ? best : null;
}
