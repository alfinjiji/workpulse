import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/projects/domain/linked_repo.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

void main() {
  group('Settings → Pipelines', () {
    testWidgets('hidden while pipelines are off', (tester) async {
      final store = MemorySettingsStore()..values[AppSettingsController.key] = {'pipelinesEnabled': false};
      final c = await pumpApp(tester, settings: store);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(c.read(appSettingsProvider).pipelinesEnabled, isFalse);
      await tapKey(tester, 'nav.settings');
      expect(find.byKey(const Key('settings.tab.pipelines')), findsNothing);
      expect(find.text('Pipelines'), findsNothing);
    });

    testWidgets('the preview switch shows the tab and persists', (tester) async {
      final store = MemorySettingsStore()..values[AppSettingsController.key] = {'pipelinesEnabled': false};
      final c = await pumpApp(tester, settings: store);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tapKey(tester, 'nav.settings');
      await tapKey(tester, 'settings.tab.updates');
      await tapKey(tester, 'switch.Pipelines preview');
      expect(c.read(pipelinesEnabledProvider), isTrue);
      expect((store.values[AppSettingsController.key]! as Map)['pipelinesEnabled'], isTrue);
      expect(find.byKey(const Key('settings.tab.pipelines')), findsOneWidget);

      // Turning it off while the tab is open falls back to another tab.
      await tapKey(tester, 'settings.tab.pipelines');
      expect(find.byKey(const Key('settings.pipeline.nestofar')), findsOneWidget);
      c.read(appSettingsProvider.notifier).update((s) => s.copyWith(pipelinesEnabled: false));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings.tab.pipelines')), findsNothing);
      expect(find.byKey(const Key('settings.pipeline.nestofar')), findsNothing);
    });

    testWidgets('each linked repo has a switch that saves; public repos are disabled', (tester) async {
      final settings = MemorySettingsStore()..values[AppSettingsController.key] = {'pipelinesEnabled': true};
      final pipelines = FakePipelineProjectStore(const []);
      final c = await pumpApp(
        tester,
        settings: settings,
        overrides: [pipelineProjectStoreProvider.overrideWithValue(pipelines)],
      );
      await tapKey(tester, 'nav.settings');
      await tapKey(tester, 'settings.tab.pipelines');

      for (final p in Seed.projects) {
        expect(find.byKey(Key('settings.pipeline.${p.id}')), findsOneWidget);
      }
      Switch switchOf(String label) => tester.widget<Switch>(find.byKey(Key('switch.Pipelines for $label')));
      expect(switchOf('nestofar').value, isFalse);

      await tapKey(tester, 'switch.Pipelines for nestofar');
      final saved = await tester.runAsync(() => pipelines.watch().first);
      expect(saved!.single.projectId, 'nestofar');
      expect(saved.single.repo, const RepoRef('alfinjiji', 'nestofar'));
      expect(saved.single.enabled, isTrue);
      expect(saved.single.hostMode, HostMode.pool);
      expect(switchOf('nestofar').value, isTrue);

      await tapKey(tester, 'switch.Pipelines for nestofar');
      expect((await tester.runAsync(() => pipelines.watch().first))!.single.enabled, isFalse);

      // amip is public: its switch can't be turned on, and says why.
      expect(switchOf('amip').onChanged, isNull);
      expect(find.textContaining('self-hosted runners never serve public repos'), findsOneWidget);
      expect(c.read(appSettingsProvider).pipelinesEnabled, isTrue);
    });
  });

  test('linked repos keep their visibility; unknown is not public', () {
    const pub = LinkedRepo(owner: 'a', name: 'x', isPrivate: false);
    final back = LinkedRepo.fromJson(pub.toJson())!;
    expect(back.isPrivate, isFalse);
    expect(back.toProject().isPublic, isTrue);
    expect(back.toProject().withLocal(localPath: '/x', composeFile: 'c.yaml').isPublic, isTrue);
    final old = LinkedRepo.fromJson({'owner': 'a', 'name': 'y'})!;
    expect(old.isPrivate, isNull);
    expect(old.toProject().isPublic, isFalse);
    expect(old.toJson().containsKey('private'), isFalse);
  });
}
