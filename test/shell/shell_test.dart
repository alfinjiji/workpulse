import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/shell/sidebar.dart';
import 'package:workpulse/core/shell/window_controls.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'package:workpulse/features/terminal/presentation/terminal_controller.dart';

import '../helpers/pump_app.dart';

void main() {
  String location(ProviderContainer container) => container.read(routerProvider).state.uri.path;

  testWidgets('every sidebar item navigates to its route', (tester) async {
    // With every preview on, so every screen shows.
    final container = await pumpApp(
      tester,
      overrides: [
        pipelinesEnabledProvider.overrideWithValue(true),
        agentsEnabledProvider.overrideWithValue(true),
        hostedAppsEnabledProvider.overrideWithValue(true),
      ],
    );
    expect(location(container), AppRoute.board.path);

    for (final r in AppRoute.values.where((r) => r.inSidebar)) {
      await tester.tap(find.byKey(Key('nav.${r.name}')));
      await tester.pumpAndSettle();
      expect(location(container), r.path, reason: r.label);
      // The placeholder page shows the route's label as its title.
      expect(find.text(r.label), findsWidgets);
    }
  });

  testWidgets("resource meter, bell and the update tile's What's new navigate", (tester) async {
    final container = await pumpApp(tester);

    await tester.tap(find.byKey(const Key('sidebar.resources')));
    await tester.pumpAndSettle();
    expect(location(container), AppRoute.usage.path);

    await tester.tap(find.byKey(const Key('titlebar.bell')));
    await tester.pumpAndSettle();
    expect(location(container), AppRoute.notifications.path);

    await tester.tap(find.byKey(const Key('update.tile.whatsNew')));
    await tester.pumpAndSettle();
    expect(location(container), AppRoute.update.path);
  });

  testWidgets('title bar pill shows the running project with container count', (tester) async {
    await pumpApp(tester);
    expect(find.text('nestofar'), findsWidgets);
    expect(find.text('4/4 running'), findsOneWidget);
    expect(find.text('No project running'), findsNothing);
  });

  testWidgets('title bar pill shows "No project running" when idle', (tester) async {
    final engine = FakeDockerEngine(running: const {});
    await pumpApp(
      tester,
      overrides: [projectSwitcherProvider.overrideWithValue(FakeProjectSwitcher(FakeComposeRunner(engine)))],
    );
    expect(find.text('No project running'), findsOneWidget);
    // No `n/n running` count anywhere in the title bar, and no sidebar badge.
    expect(find.textContaining(RegExp(r'^\d+/\d+ running$')), findsNothing);
    expect(find.text('running'), findsNothing);
  });

  testWidgets('pill follows a project switch', (tester) async {
    final container = await pumpApp(tester);
    await tester.runAsync(() => container.read(projectSwitcherProvider).activate(Seed.coreBe));
    await tester.pumpAndSettle();
    expect(find.text('5/5 running'), findsOneWidget);
    expect(find.text('4/4 running'), findsNothing);
  });

  testWidgets('unread dot reflects notifications', (tester) async {
    final container = await pumpApp(tester);
    expect(find.byKey(const Key('titlebar.unreadDot')), findsOneWidget);
    await container.read(notificationCenterProvider).markAllRead();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('titlebar.unreadDot')), findsNothing);
  });

  testWidgets('update tile can be dismissed; settings dot stays', (tester) async {
    await pumpApp(tester);
    expect(find.byKey(const Key('update.tile')), findsOneWidget);
    await tester.tap(find.byKey(const Key('update.tile.dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update.tile')), findsNothing);
    expect(find.byKey(const Key('sidebar.settingsDot')), findsOneWidget);
  });

  testWidgets('a dismissed update stays dismissed after a restart, until the next version', (tester) async {
    final settings = MemorySettingsStore();
    await pumpApp(tester, settings: settings);
    await tester.tap(find.byKey(const Key('update.tile.dismiss')));
    await tester.pumpAndSettle();
    expect(settings.values[DismissedUpdate.key], '1.2.0');

    await tester.pumpWidget(const SizedBox()); // "restart"
    await pumpApp(tester, settings: settings);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update.tile')), findsNothing);

    settings.values[DismissedUpdate.key] = '1.1.9';
    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, settings: settings);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update.tile')), findsOneWidget);
  });

  testWidgets('keyboard: Ctrl+digit opens sidebar screens, Ctrl+, Settings, Ctrl+Shift+N notifications', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final items = sidebarRoutes(Capabilities.linux, pipelines: true);
    for (final (i, r) in items.take(3).indexed) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(
        [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3][i],
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(location(container), r.path);
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(location(container), AppRoute.settings.path);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(location(container), AppRoute.notifications.path);
  });

  testWidgets('clicking a project selects it and opens the board', (tester) async {
    final container = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav.vault')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('project.amip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project.amip')));
    await tester.pumpAndSettle();
    expect(container.read(selectedProjectProvider), 'amip');
    expect(location(container), AppRoute.board.path);
  });

  testWidgets('title bar switcher selects a project without leaving the page', (tester) async {
    final container = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav.terminal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('titlebar.project')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('titlebar.project.amip')).last);
    await tester.pumpAndSettle();
    expect(container.read(selectedProjectProvider), 'amip');
    expect(location(container), AppRoute.terminal.path);
    expect(find.text('Host shell in amip'), findsOneWidget); // the terminal follows it
  });

  testWidgets('the selected project is remembered across restarts', (tester) async {
    final settings = MemorySettingsStore();
    final first = await pumpApp(tester, settings: settings);
    first.read(selectedProjectProvider.notifier).select('expense-tracker');
    expect(settings.values[SelectedProject.key], 'expense-tracker');

    await tester.pumpWidget(const SizedBox()); // "restart"
    final second = await pumpApp(tester, settings: settings);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(second.read(selectedProjectProvider), 'expense-tracker');
  });

  testWidgets('a remembered project that was unlinked falls back to the first', (tester) async {
    final settings = MemorySettingsStore()..values[SelectedProject.key] = 'gone';
    final container = await pumpApp(tester, settings: settings);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(container.read(selectedProjectProvider), Seed.projects.first.id);
  });

  testWidgets('window controls call through', (tester) async {
    final window = NoopWindowControls();
    await pumpApp(tester, window: window);
    await tester.tap(find.bySemanticsLabel('Minimise'));
    await tester.tap(find.bySemanticsLabel('Maximise'));
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.drag(find.byKey(const Key('titlebar.dragArea')), const Offset(40, 0));
    await tester.pump(const Duration(seconds: 1)); // let the double-tap timer expire
    expect(window.calls, ['minimize', 'toggleMaximize', 'close', 'startDrag']);
  });

  testWidgets('closing the window with open terminal sessions asks first', (tester) async {
    final window = NoopWindowControls();
    final container = await pumpApp(tester, window: window);
    await container.read(terminalTabsProvider.notifier).openHost(Seed.nestofar);
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('End terminal sessions?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(window.calls, isEmpty);

    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('end-sessions')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(window.calls, ['close']);
  });

  testWidgets('Android capabilities hide Docker routes and the meter', (tester) async {
    await pumpApp(tester, capabilities: Capabilities.android);
    expect(find.byKey(const Key('nav.local')), findsNothing);
    expect(find.byKey(const Key('sidebar.resources')), findsNothing);
    expect(find.byKey(const Key('titlebar.pill')), findsNothing);
  });
}
