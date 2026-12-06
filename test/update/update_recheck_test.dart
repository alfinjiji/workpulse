import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/update/data/github_updater.dart';

void main() {
  test('a release published while the app runs is found by the next re-check', () async {
    var published = '0.3.0';
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return http.Response(
        jsonEncode({
          'tag_name': 'v$published',
          'body': '',
          'published_at': '2026-12-06T10:00:00Z',
          'prerelease': false,
          'assets': <Object>[],
        }),
        200,
      );
    });
    final container = ProviderContainer(
      overrides: [
        updaterProvider.overrideWithValue(GitHubUpdater(http: client, currentVersion: '0.3.0')),
        accountProvider.overrideWithValue(const AsyncData(null)),
        settingsStoreProvider.overrideWithValue(MemorySettingsStore()),
        updateCheckIntervalProvider.overrideWithValue(const Duration(milliseconds: 60)),
        updateCheckTickProvider.overrideWithValue(const Duration(milliseconds: 10)),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(latestReleaseProvider, (_, _) {});
    addTearDown(sub.close);

    expect(await container.read(latestReleaseProvider.future), isNull);
    published = '0.4.0';
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(container.read(latestReleaseProvider).value?.version, '0.4.0');
    expect(calls, greaterThanOrEqualTo(2));
  });
}
