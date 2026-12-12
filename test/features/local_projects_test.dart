import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse_core/workpulse_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/features/docker/presentation/switch_warning_dialog.dart';
import 'package:workpulse/features/terminal/presentation/terminal_controller.dart';

import '../helpers/pump_app.dart';

void main() {
  Future<void> openLocal(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('nav.local')));
    await tester.pumpAndSettle();
  }

  Finder inActive(Finder f) => find.descendant(of: find.byKey(const Key('local.active')), matching: f);

  /// The page is a lazy ListView: scroll so [f] is built and on screen.
  Future<void> scrollTo(WidgetTester tester, Finder f, {double by = 300}) async {
    await tester.scrollUntilVisible(f, by, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
  }

  Future<void> scrollToTop(WidgetTester tester) =>
      scrollTo(tester, find.byKey(const Key('local.active')), by: -300);

  /// Brings the Start button of [id] on screen and presses it.
  Future<void> start(WidgetTester tester, String id) async {
    await scrollTo(tester, find.byKey(Key('local.start.$id')));
    await tester.tap(find.byKey(Key('local.start.$id')));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the active project with containers, roles and actions', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    expect(inActive(find.text('nestofar')), findsOneWidget);
    expect(inActive(find.text('ACTIVE')), findsOneWidget);
    for (final t in ['php · app', 'nginx · web', 'mysql · database', 'redis · cache']) {
      expect(inActive(find.text(t)), findsOneWidget, reason: t);
    }
    expect(inActive(find.text('running · healthy')), findsOneWidget);
    expect(find.text('Open app · :8080 ↗'), findsOneWidget);
    expect(find.text('4/4 containers running'), findsOneWidget);
  });

  testWidgets('other projects: stopped cards with their folders, and amip needs setup', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await scrollTo(tester, find.byKey(const Key('local.card.core-be')));
    expect(find.text('~/work/lula-core-be · 5 containers'), findsOneWidget);
    await scrollTo(tester, find.text('No compose file found in ~/projects/amip'));
    expect(find.text('needs setup'), findsOneWidget);
  });

  testWidgets('starting another project warns, then switches', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await start(tester, 'core-be');

    expect(find.text('Switch to core-be?'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(SwitchWarningDialog), matching: find.text('nestofar-mysql-1')),
      findsOneWidget,
    );
    expect(
      find.text('Named volumes are kept, so the nestofar database is still there next time.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Stop nestofar & start core-be'));
    await tester.pumpAndSettle();
    await scrollToTop(tester);
    expect(inActive(find.text('core-be')), findsOneWidget);
    expect(inActive(find.text('ACTIVE')), findsOneWidget);
    expect(find.text('5/5 running'), findsOneWidget); // title bar pill
    await scrollTo(tester, find.byKey(const Key('local.card.nestofar')));
  });

  testWidgets('cancelling the warning changes nothing', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await start(tester, 'expense-tracker');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await scrollToTop(tester);
    expect(inActive(find.text('nestofar')), findsOneWidget);
    expect(find.text('4/4 running'), findsOneWidget);
  });

  testWidgets('Down stops the stack; then Start needs no warning', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await tester.tap(find.byKey(const Key('local.down')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('local.active')), findsNothing);
    expect(find.text('No project running'), findsOneWidget);

    await start(tester, 'nestofar');
    expect(find.text('Switch to nestofar?'), findsNothing);
    await scrollToTop(tester);
    expect(inActive(find.text('ACTIVE')), findsOneWidget);
  });

  group('stopped containers', () {
    Finder stopped(String id) => find.byKey(Key('stopped.$id'));

    testWidgets('lists every compose project; the menu removes one after confirming', (tester) async {
      await pumpApp(tester);
      await openLocal(tester);
      await scrollTo(tester, find.byKey(const Key('stopped.core-be-redis.menu')));
      expect(find.text('STOPPED CONTAINERS · 8'), findsOneWidget); // core-be 5 + expense-tracker 3
      expect(stopped('core-be-redis'), findsOneWidget);

      await tester.tap(find.byKey(const Key('stopped.core-be-redis.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stopped.core-be-redis.remove')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Remove core-be-redis-1?'), findsOneWidget);
      expect(find.textContaining('Volumes are kept'), findsOneWidget);
      expect(find.byKey(const Key('remove.activeWarning')), findsNothing);

      await tester.tap(find.byKey(const Key('remove.confirm')));
      await tester.pumpAndSettle();
      expect(stopped('core-be-redis'), findsNothing);
      expect(find.text('Removed core-be-redis-1'), findsOneWidget);
      expect(find.text('STOPPED CONTAINERS · 7'), findsOneWidget);
    });

    testWidgets('cancelling keeps the container', (tester) async {
      await pumpApp(tester);
      await openLocal(tester);
      await scrollTo(tester, find.byKey(const Key('stopped.core-be-api.menu')));
      await tester.tap(find.byKey(const Key('stopped.core-be-api.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stopped.core-be-api.remove')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(stopped('core-be-api'), findsOneWidget);
    });

    testWidgets('Remove all warns about the running project, then empties the list', (tester) async {
      final c = await pumpApp(tester);
      await openLocal(tester);
      // A container of the running project that has stopped (e.g. a finished one-off job).
      await tester.runAsync(() => c.read(dockerEngineProvider).stop('nestofar-redis'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('container.nestofar-redis.remove')), findsOneWidget);
      await scrollTo(tester, find.byKey(const Key('stopped.removeAll')));
      expect(find.text('STOPPED CONTAINERS · 9'), findsOneWidget);
      await scrollTo(tester, find.text('RUNNING PROJECT'));
      await scrollTo(tester, find.byKey(const Key('stopped.removeAll')), by: -300);
      await tester.tap(find.byKey(const Key('stopped.removeAll')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Remove 9 stopped containers?'), findsOneWidget);
      expect(find.byKey(const Key('remove.activeWarning')), findsOneWidget);
      expect(find.textContaining('1 of them belong to nestofar, the running project'), findsOneWidget);

      await tester.tap(find.byKey(const Key('remove.confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('local.stopped')), findsNothing);
      expect(find.text('Removed 9 containers'), findsOneWidget);
      await scrollToTop(tester);
      expect(find.text('3/3 containers running'), findsOneWidget);
      await scrollTo(tester, find.textContaining('~/work/lula-core-be'));
    });
  });

  testWidgets('Down shows progress while it runs, then says it is done', (tester) async {
    final engine = FakeDockerEngine();
    final compose = FakeComposeRunner(engine, latency: const Duration(seconds: 1));
    await pumpApp(
      tester,
      overrides: [
        dockerEngineProvider.overrideWithValue(engine),
        projectSwitcherProvider.overrideWithValue(FakeProjectSwitcher(compose, active: Seed.nestofar)),
      ],
    );
    await openLocal(tester);
    await tester.tap(find.byKey(const Key('local.down')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Taking down…'), findsOneWidget);
    expect(inActive(find.text('STOPPING 0/4')), findsOneWidget);
    expect(inActive(find.byType(LinearProgressIndicator)), findsOneWidget);
    final restart = tester.widget<OutlinedButton>(find.byKey(const Key('local.restartAll')));
    expect(restart.onPressed, isNull, reason: 'other actions wait while Down runs');

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('nestofar is down · 4 containers removed'), findsOneWidget);
    expect(find.byKey(const Key('local.active')), findsNothing);
    expect(find.text('Taking down…'), findsNothing);
  });

  testWidgets('Stop keeps the containers and says so', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await tester.tap(find.byKey(const Key('local.stop')));
    await tester.pumpAndSettle();
    expect(find.text('Stopped 4 containers of nestofar; they are kept'), findsOneWidget);
    expect(find.text('0/4 containers running'), findsOneWidget);
  });

  testWidgets('Logs opens the container log', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await tester.tap(find.text('Logs').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('GET /health 200'), findsOneWidget);
  });

  testWidgets('Shell opens a container tab in the terminal', (tester) async {
    final c = await pumpApp(tester);
    await openLocal(tester);
    await tester.tap(find.text('Shell').first);
    await tester.pumpAndSettle();
    expect(c.read(routerProvider).state.uri.path, AppRoute.terminal.path);
    final tabs = c.read(terminalTabsProvider).tabs;
    expect(tabs.single.title, 'nestofar-app-1');
  });

  testWidgets('workspace roots can be added and shown in the header', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await tester.tap(find.byKey(const Key('local.roots')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('workspace-root-input')), '~/code/');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Roots: ~/projects, ~/work, ~/code ·'), findsOneWidget);
  });

  testWidgets('a combined project runs all its repos together', (tester) async {
    final c = await pumpApp(tester);
    await tester.runAsync(
      () => c.read(projectRegistryProvider).setGroup(['nestofar', 'core-be'], 'Nestofar'),
    );
    await tester.pumpAndSettle();
    await openLocal(tester);
    await start(tester, 'core-be');

    // No "Switch to …?" warning: core-be joins nestofar instead of replacing it.
    expect(find.byType(SwitchWarningDialog), findsNothing);
    // One card for the combined project, with a section per repo.
    expect(find.byKey(const Key('local.active.group:nestofar')), findsOneWidget);
    expect(find.byKey(const Key('local.card.group:nestofar')), findsNothing);
    expect(inActive(find.byKey(const Key('local.shell.~/projects/nestofar'))), findsOneWidget);
    expect(inActive(find.byKey(const Key('local.shell.~/work/lula-core-be'))), findsOneWidget);
    expect(find.byKey(const Key('local.stopOthers')), findsNothing); // neither counts as a stray
    final running = await tester.runAsync(() => c.read(dockerEngineProvider).watchRunningProjects().first);
    expect(running, {'nestofar', 'core-be'});
    expect(c.read(switchStateProvider).value!.stack.map((p) => p.id), ['core-be', 'nestofar']);
  });

  group('local projects', () {
    const shop = LocalFolder(path: '/w/shop', composeFile: '/w/shop/compose.yaml');

    testWidgets('a folder can be added as local-only, removed and restored', (tester) async {
      await pumpApp(
        tester,
        overrides: [
          workspaceSourceProvider.overrideWithValue(FakeWorkspaceSource([shop])),
        ],
      );
      await openLocal(tester);
      await scrollTo(tester, find.byKey(const Key('local.addOther./w/shop')));
      await tester.tap(find.byKey(const Key('local.addOther./w/shop')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('add.detected')), findsOneWidget);
      await tester.tap(find.byKey(const Key('add.save')));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.byKey(const Key('local.card.local:/w/shop')), by: -300);

      await scrollTo(tester, find.byKey(const Key('local.menu.local:/w/shop')));
      await tester.tap(find.byKey(const Key('local.menu.local:/w/shop')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('local.menu.remove')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('local.remove.confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('local.card.local:/w/shop')), findsNothing);

      await scrollTo(tester, find.byKey(const Key('local.hidden')));
      await tester.tap(find.byKey(const Key('local.hidden')));
      await tester.pumpAndSettle();
      final restore = find.byKey(const Key('local.restore.project:local:/w/shop'));
      await scrollTo(tester, restore);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('local.hidden')), findsNothing);
    });

    testWidgets('unticking a folder leaves its project without a Start button', (tester) async {
      await pumpApp(tester);
      await openLocal(tester);
      const tick = Key('local.tick.~/work/lula-core-be');
      await scrollTo(tester, find.byKey(tick));
      await tester.tap(find.byKey(tick));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byKey(tick)).value, isFalse);
      expect(find.byKey(const Key('local.start.core-be')), findsNothing);
    });
  });
}
