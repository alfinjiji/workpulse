import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/widgets/atoms.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';
import 'pipelines_settings_test.dart' show tapKey;

/// Settings → Pipelines editors (#60): host settings, a project's hosts /
/// parallel / overflow and the queue policy; field errors block saving, a
/// save pushes the affected hosts, an offline host shows Pending until it is
/// reachable again.
void main() {
  late FakeRunnerHostRepo hosts;
  late FakePipelineProjectStore projects;
  late FakePipelineQueueStore queue;

  Future<void> open(WidgetTester tester) async {
    hosts = FakeRunnerHostRepo();
    projects = FakePipelineProjectStore();
    queue = FakePipelineQueueStore();
    final settings = MemorySettingsStore()..values[AppSettingsController.key] = {'pipelinesEnabled': true};
    await pumpApp(
      tester,
      settings: settings,
      overrides: [
        runnerHostRepoProvider.overrideWithValue(hosts),
        pipelineProjectStoreProvider.overrideWithValue(projects),
        pipelineQueueStoreProvider.overrideWithValue(queue),
      ],
    );
    await tapKey(tester, 'nav.settings');
    await tapKey(tester, 'settings.tab.pipelines');
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pump();
  }

  bool enabled(WidgetTester tester, String key) =>
      tester.widget<FilledButton>(find.byKey(Key(key))).onPressed != null;

  String? errorOf(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).decoration?.errorText;

  String pill(WidgetTester tester, String hostId) => tester
      .widget<StatusPill>(
        find.descendant(
          of: find.byKey(Key('settings.host.$hostId.config')),
          matching: find.byType(StatusPill),
        ),
      )
      .label;

  testWidgets('host: invalid values show field errors and block Save; a valid save pushes', (tester) async {
    await open(tester);
    expect(pill(tester, 'home'), 'Applied v3');
    await tapKey(tester, 'settings.host.home.edit');
    expect(find.text('Home server settings'), findsOneWidget);

    await type(tester, 'hostSettings.cpuPerJob', '0');
    await type(tester, 'hostSettings.maxMemoryUsedPercent', '150');
    expect(errorOf(tester, 'hostSettings.cpuPerJob'), 'CPU per job must be more than 0');
    expect(errorOf(tester, 'hostSettings.maxMemoryUsedPercent'), contains('1 to 100'));
    expect(enabled(tester, 'hostSettings.save'), isFalse);

    await type(tester, 'hostSettings.cpuPerJob', '2');
    await type(tester, 'hostSettings.maxMemoryUsedPercent', '90');
    // Fixed 2 slots with 3 reserved: too many.
    await tapKey(tester, 'hostSettings.mode');
    await tester.tap(find.text('Fixed'));
    await tester.pump();
    await type(tester, 'hostSettings.slots', '2');
    await type(tester, 'hostSettings.reserved.prod-deploy', '2');
    expect(find.byKey(const Key('hostSettings.error.reserved')), findsOneWidget);
    expect(enabled(tester, 'hostSettings.save'), isFalse);
    await type(tester, 'hostSettings.reserved.prod-deploy', '1');
    expect(find.byKey(const Key('hostSettings.error.reserved')), findsNothing);

    await tapKey(tester, 'hostSettings.save');
    expect(hosts.actions, ['settings home']);
    final home = hosts.hosts.firstWhere((h) => h.id == 'home');
    expect(home.settings!.capacity.slotsMode, SlotsMode.fixed);
    expect(home.settings!.capacity.slots, 2);
    expect(home.settings!.capacity.maxMemoryUsedPercent, 90);
    expect(home.settings!.reserved, {prodDeploy: 1, stagingDeploy: 1});
    expect(pill(tester, 'home'), 'Applied v4');
  });

  testWidgets('host: an offline host shows Pending and applies once it is reachable', (tester) async {
    await open(tester);
    await tapKey(tester, 'settings.host.office.edit');
    await tapKey(tester, 'hostSettings.save');
    expect(pill(tester, 'office'), 'Pending (host offline)');
    expect(find.textContaining("can't be reached now"), findsOneWidget);

    // Back online: the next status read pushes it.
    hosts.hosts = [for (final h in hosts.hosts) h.id == 'office' ? h.copyWith(readError: () => null) : h];
    await tester.runAsync(hosts.refresh);
    await tester.pumpAndSettle();
    expect(pill(tester, 'office'), 'Applied v2');
  });

  testWidgets('project: pinned needs an enabled host; save pushes the hosts it may run on', (tester) async {
    await open(tester);
    await tapKey(tester, 'settings.pipeline.nestofar.edit');
    expect(find.text('Woodpecker (later)'), findsNothing); // in the closed dropdown
    await tester.tap(find.text('Pinned'));
    await tester.pump();
    expect(find.byKey(const Key('projectPipeline.error.pinnedHostIds')), findsOneWidget);
    expect(enabled(tester, 'projectPipeline.save'), isFalse);
    await tapKey(tester, 'projectPipeline.pin.home');
    expect(find.byKey(const Key('projectPipeline.error.pinnedHostIds')), findsNothing);

    await type(tester, 'projectPipeline.maxParallel', '0');
    expect(errorOf(tester, 'projectPipeline.maxParallel'), contains('1 to 16'));
    await type(tester, 'projectPipeline.maxParallel', '3');

    await tapKey(tester, 'projectPipeline.overflow');
    await tester.tap(find.text('Waited over N min').last);
    await tester.pumpAndSettle();
    await type(tester, 'projectPipeline.waitMinutes', '15');
    await type(tester, 'projectPipeline.minutesReserve', '300');
    await tapKey(tester, 'projectPipeline.save');

    final p = (await projects.watch().first).firstWhere((p) => p.projectId == 'nestofar');
    expect(p.hostMode, HostMode.pinned);
    expect(p.pinnedHostIds, ['home']);
    expect(p.maxParallel, 3);
    expect(p.overflow, const OverflowPolicy.afterWait(Duration(minutes: 15)));
    expect(p.overflowMinutesReserve, 300);
    // It ran on the pool (home and office) before: both get the new config; office is offline.
    expect(hosts.actions, unorderedEquals(['apply home', 'apply office']));
    expect(find.textContaining('Office desktop: pending (host offline)'), findsOneWidget);
  });

  testWidgets('queue: reorder classes, limits validated, save pushes every host', (tester) async {
    await open(tester);
    expect(enabled(tester, 'queue.save'), isTrue); // never saved: defaults can be saved
    await tapKey(tester, 'queue.up.ci-main');
    await type(tester, 'queue.limit.ci-pr', '0');
    expect(find.byKey(const Key('queue.error.limits')), findsOneWidget);
    expect(enabled(tester, 'queue.save'), isFalse);
    await type(tester, 'queue.limit.ci-pr', '2');
    await type(tester, 'queue.billingAccount', 'not a user');
    expect(errorOf(tester, 'queue.billingAccount'), 'A GitHub user name');
    await type(tester, 'queue.billingAccount', '');
    await tester.ensureVisible(find.byKey(const Key('queue.dispatch')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byKey(const Key('queue.dispatch')), matching: find.text('Priority')),
    );
    await tester.pump();
    await tapKey(tester, 'queue.save');

    expect(queue.value!.priorityDispatch, isTrue);
    expect(queue.value!.order, [prodDeploy, ciMain, stagingDeploy, ciPr, otherClass]);
    expect(queue.value!.limits, {ciPr: 2});
    expect(hosts.actions, unorderedEquals(['apply home', 'apply office']));
    expect(enabled(tester, 'queue.save'), isFalse); // nothing changed since
  });
}
