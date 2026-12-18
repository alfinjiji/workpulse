import 'package:meta/meta.dart';

@immutable
class Release {
  const Release({
    required this.version,
    required this.notes,
    required this.publishedAt,
    this.prerelease = false,
    this.assetUrl,
    this.checksumUrl,
    this.sizeBytes = 0,
    this.apkUrl,
    this.apkSizeBytes = 0,
  });
  final String version;
  final String notes;
  final DateTime publishedAt;
  final bool prerelease;
  final Uri? assetUrl;
  final Uri? checksumUrl;
  final int sizeBytes;

  /// The Android package's browser download link (the phone's browser
  /// downloads it and Android's installer takes over); null when the
  /// release has none.
  final Uri? apkUrl;
  final int apkSizeBytes;
}

/// Compares two `X.Y.Z[-pre]` versions. A pre-release sorts below its release.
int compareVersions(String a, String b) {
  (List<int>, String?) parse(String v) {
    final s = v.startsWith('v') ? v.substring(1) : v;
    final dash = s.indexOf('-');
    final core = dash == -1 ? s : s.substring(0, dash);
    final pre = dash == -1 ? null : s.substring(dash + 1);
    final nums = core.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    while (nums.length < 3) {
      nums.add(0);
    }
    return (nums, pre);
  }

  final (an, ap) = parse(a);
  final (bn, bp) = parse(b);
  for (var i = 0; i < 3; i++) {
    final c = an[i].compareTo(bn[i]);
    if (c != 0) return c;
  }
  if (ap == bp) return 0;
  if (ap == null) return 1;
  if (bp == null) return -1;
  return ap.compareTo(bp);
}
