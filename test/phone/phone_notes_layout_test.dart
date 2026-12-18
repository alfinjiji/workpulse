import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/layout/phone_scope.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/features/pulls/presentation/project_filter.dart';
import 'package:workpulse_core/workpulse_core.dart';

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
    testWidgets('$view fits a small phone with large text', (tester) async {
      await pumpSmallPhone(tester, '/notes?view=$view');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the project filter opens as a sheet inside a small phone, Done in reach', (tester) async {
    await pumpSmallPhone(tester, '/notes?view=sticky');
    var selected = <String>{};
    // At the right edge, where the popup used to run off the screen.
    unawaited(
      Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => PhoneScope(
            phone: true,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: StatefulBuilder(
                  builder: (context, setState) => ProjectFilterButton(
                    projects: const [
                      Project(id: 'a', name: 'alpha'),
                      Project(id: 'b', name: 'beta'),
                    ],
                    selected: selected,
                    counts: const {'a': 1, 'b': 2},
                    onToggle: (id) => setState(() => selected = {...selected}..add(id)),
                    onAll: () => setState(() => selected = {}),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('projectFilter.button')));
    await tester.pumpAndSettle();

    final done = find.byKey(const Key('projectFilter.done'));
    final rect = tester.getRect(done);
    expect(rect.right, lessThanOrEqualTo(smallPhone.width));
    expect(rect.bottom, lessThanOrEqualTo(smallPhone.height));

    await tester.tap(find.byKey(const Key('projectFilter.b')));
    await tester.pump();
    final box = tester.widget<Icon>(
      find.descendant(of: find.byKey(const Key('projectFilter.b')), matching: find.byType(Icon)).first,
    );
    expect(box.icon, Icons.check_box, reason: 'the sheet shows the tap at once');
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(selected, {'b'});
    expect(tester.takeException(), isNull);
  });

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
