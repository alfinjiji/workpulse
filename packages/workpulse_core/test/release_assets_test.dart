import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

Map<String, Object?> _release(String tag, {bool prerelease = false, bool draft = false}) {
  final v = tag.substring(1);
  return {
    'tag_name': tag,
    'draft': draft,
    'prerelease': prerelease,
    'body': '### Added\n- Things',
    'published_at': '2026-11-30T10:00:00Z',
    'assets': [
      {
        'name': 'workpulse_${v}_amd64.deb',
        'size': 4321,
        'browser_download_url': 'https://github.com/o/r/releases/download/$tag/workpulse_${v}_amd64.deb',
      },
      {
        'name': 'SHA256SUMS',
        'size': 100,
        'browser_download_url': 'https://github.com/o/r/releases/download/$tag/SHA256SUMS',
      },
    ],
  };
}

void main() {
  group('compareVersions', () {
    test('rc sorts below its release and above the previous one', () {
      expect(compareVersions('1.0.0-rc.1', '1.0.0'), lessThan(0));
      expect(compareVersions('1.0.0-rc.1', '0.9.9'), greaterThan(0));
      expect(compareVersions('1.0.0-rc.2', '1.0.0-rc.1'), greaterThan(0));
      expect(compareVersions('2.0.0', '10.0.0'), lessThan(0));
    });
  });

  group('releaseFromGitHub', () {
    test('picks the .deb and the checksum file', () {
      final r = releaseFromGitHub(_release('v1.0.0'))!;
      expect(r.version, '1.0.0');
      expect(r.sizeBytes, 4321);
      expect(r.assetUrl!.path, endsWith('workpulse_1.0.0_amd64.deb'));
      expect(r.checksumUrl!.path, endsWith('SHA256SUMS'));
      expect(r.notes, '### Added\n- Things');
      expect(r.publishedAt, DateTime.utc(2026, 11, 30, 10));
    });

    test('skips drafts and non-version tags', () {
      expect(releaseFromGitHub(_release('v1.0.0', draft: true)), isNull);
      expect(releaseFromGitHub({'tag_name': 'nightly'}), isNull);
    });

    test('apt command for a version', () {
      expect(aptInstallCommand('1.2.0'), 'sudo apt install ./workpulse_1.2.0_amd64.deb');
    });
  });

  group('newestRelease', () {
    final page = [
      _release('v1.0.0-rc.1', prerelease: true),
      _release('v0.9.0'),
      _release('v1.1.0-rc.1', prerelease: true),
    ];

    test('ignores pre-releases unless asked', () {
      expect(newestRelease(page, current: '0.8.0')!.version, '0.9.0');
      expect(newestRelease(page, current: '0.8.0', prerelease: true)!.version, '1.1.0-rc.1');
    });

    test('null when nothing is newer than the running version', () {
      expect(newestRelease(page, current: '0.9.0'), isNull);
      expect(newestRelease(page, current: '1.1.0', prerelease: true), isNull);
    });

    test('rc → final release', () {
      expect(newestRelease([_release('v1.0.0')], current: '1.0.0-rc.1')!.version, '1.0.0');
    });
  });
}
