import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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

  testWidgets('other projects: stopped cards, and amip needs setup', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    expect(find.byKey(const Key('local.card.core-be')), findsOneWidget);
    expect(find.text('~/work/lula-core-be · 5 services'), findsOneWidget);
    expect(find.text('needs setup'), findsOneWidget);
    expect(find.text('No compose file found in ~/projects/amip'), findsOneWidget);
  });

  testWidgets('starting another project warns, then switches', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await tester.ensureVisible(find.byKey(const Key('local.start.core-be')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('local.start.core-be')));
    await tester.pumpAndSettle();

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
    expect(inActive(find.text('core-be')), findsOneWidget);
    expect(inActive(find.text('ACTIVE')), findsOneWidget);
    expect(find.text('5/5 running'), findsOneWidget); // title bar pill
    expect(find.byKey(const Key('local.card.nestofar')), findsOneWidget);
  });

  testWidgets('cancelling the warning changes nothing', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await tester.ensureVisible(find.byKey(const Key('local.start.expense-tracker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('local.start.expense-tracker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(inActive(find.text('nestofar')), findsOneWidget);
    expect(find.text('4/4 running'), findsOneWidget);
  });

  testWidgets('Down stops the stack; then Start needs no warning', (tester) async {
    await pumpApp(tester);
    await openLocal(tester);
    await tester.tap(find.byKey(const Key('local.down')));
    await tester.pumpAndSettle();
    expect(find.text('No project is running. Start one below.'), findsOneWidget);
    expect(find.text('No project running'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('local.start.nestofar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('local.start.nestofar')));
    await tester.pumpAndSettle();
    expect(find.text('Switch to nestofar?'), findsNothing);
    expect(inActive(find.text('ACTIVE')), findsOneWidget);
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
    await tester.tap(find.text('Add workspace root'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('workspace-root-input')), '~/code/');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Workspace roots: ~/projects, ~/work, ~/code ·'), findsOneWidget);
  });
}
