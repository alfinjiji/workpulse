import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/projects/data/github_project_registry.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  group('GitHubProjectRegistry', () {
    late MemorySettingsStore store;
    late GitHubProjectRegistry registry;
    setUp(() {
      store = MemorySettingsStore();
      registry = GitHubProjectRegistry(
        store,
        GitHubClient(http: MockClient((_) async => throw 'offline'), token: () async => 't'),
      );
    });

    Future<List<Project>> projects() => registry.watchProjects().first;

    test('rename shows a new name; the id (vault tab) stays the repo name', () async {
      await registry.link(const LinkedRepo(owner: 'me', name: 'expence-tracker', boardId: 'B'));
      await registry.rename('expence-tracker', '  FinTrack ');
      final p = (await projects()).single;
      expect((p.id, p.name, p.repo!.fullName), ('expence-tracker', 'FinTrack', 'me/expence-tracker'));

      // Relinking (another board) keeps the name; clearing it goes back to the repo name.
      await registry.link(const LinkedRepo(owner: 'me', name: 'expence-tracker', boardId: 'B2'));
      expect((await projects()).single.name, 'FinTrack');
      await registry.rename('expence-tracker', '');
      expect((await projects()).single.name, 'expence-tracker');
    });

    test('setGroup combines repos (kept together) and splits them again', () async {
      for (final n in ['nestofar-fe', 'other', 'nestofar-be']) {
        await registry.link(LinkedRepo(owner: 'me', name: n, boardId: n == 'other' ? 'O' : 'N'));
      }
      await registry.setGroup(['nestofar-fe', 'nestofar-be'], 'Nestofar');
      final groups = ProjectGroup.of(await projects());
      expect([for (final g in groups) g.name], ['Nestofar', 'other']);
      expect([for (final m in groups.first.members) m.id], ['nestofar-fe', 'nestofar-be']);
      expect(groups.first.primary.id, 'nestofar-fe');
      expect((store.values[GitHubProjectRegistry.key]! as List).first, containsPair('group', 'Nestofar'));

      await registry.setGroup(['nestofar-fe', 'nestofar-be'], null);
      expect(ProjectGroup.of(await projects()), hasLength(3));
    });
  });

  group('Settings → Projects', () {
    Future<void> openSettings(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('nav.settings')));
      await tester.pumpAndSettle();
    }

    testWidgets('rename a project: the sidebar and board show the new name', (tester) async {
      await pumpApp(tester);
      await openSettings(tester);
      await tester.tap(find.byKey(const Key('settings.rename.expense-tracker')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byKey(const Key('rename.name')), 'FinTrack');
      await tester.pump();
      await tester.tap(find.byKey(const Key('rename.save')));
      await tester.pumpAndSettle();

      final sidebarItem = find.byKey(const Key('project.expense-tracker'));
      expect(find.descendant(of: sidebarItem, matching: find.text('FinTrack')), findsOneWidget);
      await tester.ensureVisible(sidebarItem);
      await tester.pumpAndSettle();
      await tester.tap(sidebarItem);
      await tester.pumpAndSettle();
      expect(find.text('FinTrack'), findsWidgets); // board title
      expect(find.text('github.com/alfinjiji/expense-tracker'), findsOneWidget);
    });

    testWidgets('combine two repos: one sidebar entry, one board, a repo picker for new issues', (
      tester,
    ) async {
      await pumpApp(tester);
      await openSettings(tester);
      await tester.tap(find.byKey(const Key('settings.projectMenu.nestofar')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Combine with other repos…'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('combine.pick.core-be')));
      await tester.enterText(find.byKey(const Key('combine.name')), 'Nestofar');
      await tester.pump();
      expect(find.textContaining('Board: NestOfAR roadmap (from nestofar)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('combine.save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('project.core-be')), findsNothing);
      final entry = find.byKey(const Key('project.nestofar'));
      expect(find.descendant(of: entry, matching: find.text('Nestofar')), findsOneWidget);
      expect(find.descendant(of: entry, matching: find.text('2 repos')), findsOneWidget);

      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text('github.com/alfinjiji/nestofar  ·  github.com/alfinjiji/core-be'), findsOneWidget);
      await tester.tap(find.text('New task'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('newTask.repo')), findsOneWidget);
      await tester.tap(
        find.descendant(of: find.byKey(const Key('newTask.repo')), matching: find.text('core-be')),
      );
      await tester.pump();
      expect(find.text('alfinjiji/core-be'), findsOneWidget); // dialog subtitle follows the pick
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Split again.
      await openSettings(tester);
      await tester.tap(find.byKey(const Key('settings.projectMenu.nestofar')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Split into separate projects'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('project.core-be')), findsOneWidget);
    });
  });
}
