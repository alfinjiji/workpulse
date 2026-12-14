import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/projects/data/github_project_registry.dart';

import '../github/fixtures.dart';
import '../helpers/pump_app.dart';

void main() {
  testWidgets('live GitHub with nothing linked: link a repo from the empty board', (tester) async {
    final store = MemorySettingsStore();
    final client = GitHubClient(
      http: MockClient(
        (_) async => json({
          'data': {
            'viewer': {
              'login': 'alfinjiji',
              'projectsV2': {'nodes': <Object>[]},
              'repositories': {
                'nodes': [
                  {
                    'name': 'nestofar',
                    'owner': {'login': 'alfinjiji'},
                    'projectsV2': {
                      'nodes': [
                        {'id': 'R1', 'title': 'Roadmap', 'number': 10, 'closed': false},
                      ],
                    },
                  },
                ],
              },
            },
          },
        }),
      ),
      token: () async => 't',
    );
    final registry = GitHubProjectRegistry(store, client);
    await pumpApp(tester, settings: store, overrides: [githubRegistryProvider.overrideWithValue(registry)]);

    expect(find.text('Link your first repository'), findsOneWidget);
    await tester.tap(find.text('Link a repository'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('link.repo.alfinjiji/nestofar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('link.save')));
    await tester.pumpAndSettle();

    expect(store.values[GitHubProjectRegistry.key], [
      {'owner': 'alfinjiji', 'name': 'nestofar', 'boardId': 'R1', 'boardTitle': 'Roadmap', 'pos': 0},
    ]);
    expect(find.byKey(const Key('project.nestofar')), findsOneWidget); // sidebar picks it up
  });
}
