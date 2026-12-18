import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/features/notes/presentation/notes_filter.dart';
import 'package:workpulse/features/pulls/presentation/pulls_controller.dart';

import '../helpers/pump_app.dart';
import 'phone_screens_test.dart' show phone;

void main() {
  Future<void> openSwitcher(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('phone.project')));
    await tester.pumpAndSettle();
  }

  for (final location in ['/board', '/pulls', '/vault', '/notes?view=notes', '/notes?view=sticky']) {
    testWidgets('$location has the project switcher', (tester) async {
      final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
      c.read(routerProvider).go(location);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('phone.project')), findsOneWidget);
    });
  }

  testWidgets('switching project on the board selects it everywhere', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    await openSwitcher(tester);
    expect(find.byKey(const Key('phone.project.all')), findsNothing, reason: 'the board shows one project');
    await tester.tap(find.byKey(const Key('phone.project.amip')));
    await tester.pumpAndSettle();
    expect(c.read(selectedProjectProvider), 'amip');
  });

  testWidgets('pull requests can show one project or all', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    c.read(routerProvider).go(AppRoute.pulls.path);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('projectFilter.button')), findsNothing);

    await openSwitcher(tester);
    await tester.tap(find.byKey(const Key('phone.project.core-be')));
    await tester.pumpAndSettle();
    expect(c.read(pullsViewProvider).projectIds, {'core-be'});

    await openSwitcher(tester);
    await tester.tap(find.byKey(const Key('phone.project.all')));
    await tester.pumpAndSettle();
    expect(c.read(pullsViewProvider).projectIds, isEmpty);
    expect(find.text('All projects'), findsOneWidget);
  });

  testWidgets('stickies filter by project, General or all from the app bar', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    c.read(routerProvider).go('/notes?view=sticky');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('projectFilter.button')), findsNothing);

    await openSwitcher(tester);
    await tester.tap(find.byKey(const Key('phone.project.general')));
    await tester.pumpAndSettle();
    expect(c.read(notesProjectsProvider), {'general'});
    expect(find.text('General'), findsOneWidget);
  });

  testWidgets('Manage projects opens the Projects screen, which switches projects', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    await openSwitcher(tester);
    await tester.tap(find.byKey(const Key('phone.project.manage')));
    await tester.pumpAndSettle();
    final router = c.read(routerProvider);
    expect(router.state.uri.path, AppRoute.projects.path);

    await tester.tap(find.byKey(const Key('projects.expense-tracker')));
    await tester.pumpAndSettle();
    expect(c.read(selectedProjectProvider), 'expense-tracker');

    await tester.tap(find.byKey(const Key('phone.back')));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, AppRoute.more.path);
    expect(find.byKey(const Key('more.projects')), findsOneWidget);
  });

  testWidgets('a project can be recoloured from its menu', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: phone);
    c.read(routerProvider).go(AppRoute.projects.path);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('projects.menu.nestofar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('projects.action.color')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('projects.color.2')));
    await tester.pumpAndSettle();
    expect(c.read(appSettingsProvider).projectColors['nestofar'], 2);
  });

  testWidgets('the switcher title fits the app bar with a large system font', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = await pumpApp(tester, capabilities: Capabilities.android, size: const Size(360, 780));
    for (final location in ['/board', '/pulls', '/notes?view=sticky']) {
      c.read(routerProvider).go(location);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: location);
    }
  });
}
