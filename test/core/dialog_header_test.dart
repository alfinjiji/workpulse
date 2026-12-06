import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/theme/app_theme.dart';
import 'package:workpulse/core/widgets/atoms.dart';

void main() {
  Future<void> pumpDialog(WidgetTester tester, {Widget? subtitle}) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AppDialog(
                  title: 'New task',
                  subtitle: subtitle,
                  body: const Text('body'),
                  footer: const Text('footer'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 400));
  }

  for (final withSubtitle in [false, true]) {
    testWidgets('the close button sits in the top-right corner (subtitle: $withSubtitle)', (tester) async {
      await pumpDialog(tester, subtitle: withSubtitle ? const Text('alfinjiji/ad-gramam') : null);
      final header = tester.getRect(find.byKey(const Key('dialog.header')));
      final close = tester.getRect(find.byKey(const Key('dialog.close')));
      expect(header.right - close.right, 12);
      expect(close.center.dy, closeTo(header.center.dy, 0.5));
      await tester.tap(find.byKey(const Key('dialog.close')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('body'), findsNothing);
    });
  }
}
