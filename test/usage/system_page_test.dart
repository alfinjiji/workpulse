import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/features/usage/presentation/system_page.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

/// A desktop whose CPU power counter is root-only.
class _LockedRapl implements SystemMonitor {
  @override
  Stream<ResourceSnapshot> watch(Duration every) => Stream.value(
    ResourceSnapshot(
      memTotal: 16 << 30,
      memUsed: 8 << 30,
      memDocker: 0,
      diskTotal: 500 << 30,
      diskUsed: 200 << 30,
      diskDocker: 0,
      at: DateTime(2026, 12, 15),
      power: pickPower(battery: null, raplW: null, raplExists: true),
    ),
  );
}

Future<ProviderContainer> _open(
  WidgetTester tester, {
  SystemTab? tab,
  List<dynamic> overrides = const [],
}) async {
  final c = await pumpApp(tester, overrides: overrides);
  await tester.tap(find.byKey(const Key('sidebar.resources')));
  await tester.pumpAndSettle();
  if (tab != null) {
    await tester.tap(find.byKey(Key('system.tab.${tab.name}')));
    await tester.pumpAndSettle();
  }
  return c;
}

/// Scrolls the tab's lazy list until [f] is built and on screen.
Future<void> _reveal(WidgetTester tester, Finder f) async {
  await tester.dragUntilVisible(f, find.byType(TabBody), const Offset(0, -300));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('overview: tiles, low-disk banner leads to Cleanup', (tester) async {
    await _open(tester);
    for (final t in ['cpu', 'memory', 'disk', 'battery']) {
      expect(find.byKey(Key('system.tile.$t')), findsOneWidget, reason: t);
    }
    expect(find.byKey(const Key('system.tile.power')), findsNothing); // shares the battery tile
    expect(find.byKey(const Key('system.overview.banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('system.overview.reviewCleanup')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('system.tab.cleanup')), findsOneWidget);
    await _reveal(tester, find.byKey(const Key('cleanup.run')));
  });

  testWidgets('CPU: history chart, one bar per core, processes grouped by project', (tester) async {
    await _open(tester, tab: SystemTab.cpu);
    expect(find.byKey(const Key('cpu.chart')), findsOneWidget);
    for (var i = 0; i < 8; i++) {
      expect(find.byKey(Key('cpu.core.$i')), findsOneWidget);
    }
    await tester.tap(find.text('By Docker project'));
    await tester.pumpAndSettle();
    expect(find.text('nestofar'), findsWidgets);
  });

  testWidgets('Storage: every disk, and the explorer drills into the biggest folder', (tester) async {
    await _open(tester, tab: SystemTab.storage);
    expect(find.textContaining('/media/backup'), findsOneWidget);
    await tester.tap(find.byKey(const Key('storage.scan')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('storage.folder.Videos')), findsOneWidget);
    await tester.tap(find.byKey(const Key('storage.folder..cache')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('storage.crumb..cache')), findsOneWidget);
    expect(find.byKey(const Key('storage.folder.pip')), findsOneWidget);
    await tester.tap(find.byKey(const Key('storage.crumb.dev')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('storage.folder.Videos')), findsOneWidget);
  });

  testWidgets('Cleanup: Safe is ticked, Review is not; confirm lists it, then shows what was freed', (
    tester,
  ) async {
    final cleaner = FakeDiskCleaner();
    await _open(tester, tab: SystemTab.cleanup, overrides: [diskCleanerProvider.overrideWithValue(cleaner)]);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cleanup.trash.size')), findsOneWidget);
    await _reveal(tester, find.byKey(const Key('cleanup.run')));
    expect(find.textContaining('Selected '), findsOneWidget);
    await tester.tap(find.byKey(const Key('cleanup.run')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Nothing you made is touched'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cleanup.confirm')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    expect(cleaner.cleaned, containsAll(['trash', 'thumbnails', 'npm']));
    expect(cleaner.cleaned, isNot(contains('stale-builds')));
    expect(cleaner.cleaned, isNot(contains('apt')));
    expect(find.text('Freed 3.4 GB'), findsWidgets); // per row
    await tester.dragUntilVisible(
      find.byKey(const Key('cleanup.result')),
      find.byType(TabBody),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cleanup.result')), findsOneWidget);
  });

  testWidgets('Cleanup: large files go to the Trash only when ticked', (tester) async {
    final cleaner = FakeDiskCleaner();
    await _open(tester, tab: SystemTab.cleanup, overrides: [diskCleanerProvider.overrideWithValue(cleaner)]);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await _reveal(tester, find.byKey(const Key('cleanup.largeFiles')));
    await tester.tap(find.byKey(const Key('cleanup.largeFiles')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    const iso = '/home/dev/Downloads/ubuntu-24.04.iso';
    await tester.tap(
      find.descendant(of: find.byKey(const Key('large.$iso')), matching: find.byType(Checkbox)),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('large.trash')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(cleaner.trashed, [iso]);
  });

  testWidgets('Power: battery health and the draw, labelled with its source', (tester) async {
    await _open(tester, tab: SystemTab.power);
    expect(find.byKey(const Key('power.battery')), findsOneWidget);
    expect(find.textContaining('312'), findsWidgets); // cycles
    expect(find.byKey(const Key('power.draw')), findsOneWidget);
  });

  testWidgets('Power: a locked RAPL counter can be opened up, after an explanation', (tester) async {
    final helper = FakePrivilegedHelper();
    await _open(
      tester,
      tab: SystemTab.power,
      overrides: [
        systemMonitorProvider.overrideWithValue(_LockedRapl()),
        privilegedHelperProvider.overrideWithValue(helper),
      ],
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('power.none')), findsOneWidget);
    await tester.tap(find.byKey(const Key('power.enableRapl')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('CVE-2020-8694'), findsOneWidget);
    await tester.tap(find.byKey(const Key('power.enableRapl.confirm')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(helper.runs.single.single, ['rapl-readable', 'on']);
  });

  testWidgets('title-bar glance opens the page and can be hidden', (tester) async {
    final c = await pumpApp(tester);
    expect(find.byKey(const Key('titlebar.glance')), findsOneWidget);
    await tester.tap(find.byKey(const Key('titlebar.glance')));
    await tester.pumpAndSettle();
    expect(find.text('This machine · CPU, memory, disks, battery and cleanup'), findsOneWidget);

    c
        .read(appSettingsProvider.notifier)
        .update((s) => s.copyWith(system: s.system.copyWith(showTitleGlance: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('titlebar.glance')), findsNothing);
  });

  testWidgets('Android: no System page, no glance', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android);
    expect(find.byKey(const Key('titlebar.glance')), findsNothing);
    expect(find.byKey(const Key('sidebar.resources')), findsNothing);
    c.read(routerProvider).go(AppRoute.usage.path);
    await tester.pumpAndSettle();
    expect(find.byType(SystemPage), findsNothing);
  });

  testWidgets('Settings › System: battery alert and auto-clean are editable', (tester) async {
    final c = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav.settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings.tab.system')));
    await tester.pumpAndSettle();
    expect(find.text('Warn when the battery is low'), findsOneWidget);
    await tester.tap(find.byKey(const Key('switch.Auto-clean')));
    await tester.pumpAndSettle();
    expect(c.read(appSettingsProvider).system.autoClean, isFalse);
  });
}
