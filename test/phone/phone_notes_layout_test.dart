import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/router/router.dart';

import '../helpers/pump_app.dart';

/// A small phone with the system font turned up: where the layout broke.
const smallPhone = Size(360, 780);

Future<dynamic> pumpSmallPhone(WidgetTester tester, String location) async {
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final c = await pumpApp(tester, capabilities: Capabilities.android, size: smallPhone);
  c.read(routerProvider).go(location);
  await tester.pumpAndSettle();
  return c;
}

void main() {
  for (final view in ['notes', 'todos', 'sticky']) {
    testWidgets('$view fits a small phone with large text, filter included', (tester) async {
      await pumpSmallPhone(tester, '/notes?view=$view');
      expect(tester.takeException(), isNull);

      // The project filter opens as a sheet inside the screen, Done in reach.
      await tester.tap(find.byKey(const Key('projectFilter.button')));
      await tester.pumpAndSettle();
      final done = find.byKey(const Key('projectFilter.done'));
      expect(done, findsOneWidget);
      final rect = tester.getRect(done);
      expect(rect.right, lessThanOrEqualTo(smallPhone.width));
      expect(rect.bottom, lessThanOrEqualTo(smallPhone.height));
      expect(find.byKey(const Key('projectFilter.search')), findsOneWidget);

      await tester.tap(find.byKey(const Key('projectFilter.core-be')));
      await tester.pump();
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(find.text('core-be'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the sync status is not cut short on a small phone', (tester) async {
    await pumpSmallPhone(tester, '/notes?view=sticky');
    final status = tester.widget<Text>(find.byKey(const Key('notes.syncStatus')));
    expect(status.maxLines, greaterThan(2));
  });

  testWidgets('New sticky and New task fit, without desktop shortcuts', (tester) async {
    await pumpSmallPhone(tester, '/notes?view=sticky');
    await tester.tap(find.byKey(const Key('notes.new')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: 'the Project dropdown used to overflow');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final c = await pumpSmallPhone(tester, '/notes?view=todos');
    expect(c, isNotNull);
    await tester.tap(find.byKey(const Key('notes.new')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('Ctrl+Enter saves'), findsNothing);
  });

  testWidgets('sticky colours for new stickies are finger-sized', (tester) async {
    await pumpSmallPhone(tester, '/notes?view=sticky');
    final dot = find.byKey(const Key('sticky.newColor.pink'));
    expect(tester.getSize(dot).width, greaterThanOrEqualTo(40));
  });
}
