import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/projects/data/github_project_registry.dart';
import 'package:workpulse/features/projects/presentation/link_repo_dialog.dart';

import '../helpers/pump_app.dart';
import 'phone_notes_layout_test.dart' show smallPhone;

Map<String, Object?> repo(String name, {bool private = false}) => {
  'name': name,
  'isPrivate': private,
  'owner': {'login': 'octo'},
  'projectsV2': {
    'nodes': [
      {'id': 'B_$name', 'title': 'A board with a rather long title for $name', 'number': 1, 'closed': false},
    ],
  },
};

void main() {
  testWidgets('Link a repository lists only repos not linked yet, and fits a small phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final client = MockClient(
      (req) async => http.Response(
        jsonEncode({
          'data': {
            'viewer': {
              'login': 'octo',
              'projectsV2': {'nodes': <Object?>[]},
              'repositories': {
                'nodes': [
                  repo('workpulse'),
                  repo('shop', private: true),
                  repo('workpulse-sync', private: true),
                  repo('blog'),
                ],
              },
            },
          },
        }),
        200,
      ),
    );
    final store = MemorySettingsStore();
    await store.write(GitHubProjectRegistry.key, [
      const LinkedRepo(owner: 'octo', name: 'workpulse', boardId: 'B_workpulse').toJson(),
    ]);
    final registry = GitHubProjectRegistry(store, GitHubClient(http: client, token: () async => 't'));
    final c = await pumpApp(
      tester,
      capabilities: Capabilities.android,
      size: smallPhone,
      overrides: [githubRegistryProvider.overrideWithValue(registry)],
    );
    expect(c, isNotNull);
    unawaited(
      showDialog<bool>(
        context: tester.element(find.byType(Scaffold).first),
        builder: (_) => const LinkRepoDialog(),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('link.repo.octo/shop')), findsOneWidget);
    expect(find.byKey(const Key('link.repo.octo/blog')), findsOneWidget);
    expect(find.byKey(const Key('link.repo.octo/workpulse')), findsNothing, reason: 'already linked');
    expect(find.byKey(const Key('link.repo.octo/workpulse-sync')), findsNothing, reason: 'the sync repo');
    expect(find.text('1 already linked repository is not listed.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('link.repo.octo/shop')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final save = tester.getRect(find.byKey(const Key('link.save')));
    expect(save.bottom, lessThanOrEqualTo(smallPhone.height));
    expect(save.right, lessThanOrEqualTo(smallPhone.width));
  });
}
