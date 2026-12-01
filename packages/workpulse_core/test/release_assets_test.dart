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
        'name': 'workpulse-$v-x86_64.AppImage',
        'size': 98765,
        'url': 'https://api.github.com/repos/o/r/releases/assets/11',
        'browser_download_url': 'https://github.com/o/r/releases/download/$tag/workpulse-$v-x86_64.AppImage',
      },
      {
        'name': 'workpulse_${v}_amd64.deb',
        'size': 4321,
        'browser_download_url': 'https://github.com/o/r/releases/download/$tag/workpulse_${v}_amd64.deb',
      },
      {
        'name': 'SHA256SUMS',
        'size': 200,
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
    test('picks the asset for the install kind and the checksum file', () {
      final app = releaseFromGitHub(_release('v1.0.0'), InstallKind.appImage)!;
      expect(app.version, '1.0.0');
      expect(app.sizeBytes, 98765);
      expect(
        app.assetUrl.toString(),
        'https://api.github.com/repos/o/r/releases/assets/11',
      ); // works when private
      expect(app.checksumUrl!.path, endsWith('SHA256SUMS'));
      expect(app.notes, '### Added\n- Things');
      expect(app.publishedAt, DateTime.utc(2026, 11, 30, 10));

      final deb = releaseFromGitHub(_release('v1.0.0'), InstallKind.deb)!;
      expect(deb.assetUrl!.path, endsWith('workpulse_1.0.0_amd64.deb'));
      expect(releaseFromGitHub(_release('v1.0.0'), InstallKind.dev)!.assetUrl, isNull);
    });

    test('skips drafts and non-version tags', () {
      expect(releaseFromGitHub(_release('v1.0.0', draft: true), InstallKind.appImage), isNull);
      expect(releaseFromGitHub({'tag_name': 'nightly'}, InstallKind.appImage), isNull);
    });
  });

  group('newestRelease', () {
    final page = [
      _release('v1.0.0-rc.1', prerelease: true),
      _release('v0.9.0'),
      _release('v1.1.0-rc.1', prerelease: true),
    ];

    test('ignores pre-releases unless asked', () {
      expect(newestRelease(page, current: '0.8.0', kind: InstallKind.appImage)!.version, '0.9.0');
      expect(
        newestRelease(page, current: '0.8.0', kind: InstallKind.appImage, prerelease: true)!.version,
        '1.1.0-rc.1',
      );
    });

    test('null when nothing is newer than the running version', () {
      expect(newestRelease(page, current: '0.9.0', kind: InstallKind.appImage), isNull);
      expect(newestRelease(page, current: '1.1.0', kind: InstallKind.appImage, prerelease: true), isNull);
    });

    test('rc → final release', () {
      expect(
        newestRelease([_release('v1.0.0')], current: '1.0.0-rc.1', kind: InstallKind.appImage)!.version,
        '1.0.0',
      );
    });
  });

  group('checksums', () {
    const helloHex = '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824'; // sha256("hello")
    final sums =
        '$helloHex  workpulse-1.0.0-x86_64.AppImage\n'
        '${'a' * 64} *workpulse_1.0.0_amd64.deb\n'
        'not a checksum line\n';

    test('parses text and binary mode lines', () {
      expect(parseSha256Sums(sums), {
        'workpulse-1.0.0-x86_64.AppImage': helloHex,
        'workpulse_1.0.0_amd64.deb': 'a' * 64,
      });
    });

    test('sha256Hex hashes a chunked stream', () async {
      expect(await sha256Hex(Stream.fromIterable(['hel'.codeUnits, 'lo'.codeUnits])), helloHex);
    });

    test('good checksum verifies', () async {
      final digest = await sha256Hex(Stream.value('hello'.codeUnits));
      expect(
        verifySha256Sums(sums: sums, fileName: 'workpulse-1.0.0-x86_64.AppImage', digestHex: digest).isOk,
        isTrue,
      );
      expect(
        verifySha256Sums(
          sums: sums,
          fileName: 'workpulse-1.0.0-x86_64.AppImage',
          digestHex: digest.toUpperCase(),
        ).isOk,
        isTrue,
      );
    });

    test('bad checksum is rejected', () async {
      final digest = await sha256Hex(Stream.value('hellO'.codeUnits));
      final r = verifySha256Sums(sums: sums, fileName: 'workpulse-1.0.0-x86_64.AppImage', digestHex: digest);
      expect(r.errorOrNull!.message, contains('Checksum mismatch'));
    });

    test('a file missing from SHA256SUMS is rejected', () {
      final r = verifySha256Sums(sums: sums, fileName: 'other.AppImage', digestHex: helloHex);
      expect(r.errorOrNull!.message, contains('not listed'));
    });
  });
}
